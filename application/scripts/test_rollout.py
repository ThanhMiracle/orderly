"""Offline release and rollback tests. No AWS credentials or running Docker required."""
import base64
import hashlib
import io
import json
from pathlib import Path
import socket
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, mock_open, patch
from urllib.error import HTTPError
from urllib.response import addinfourl

from botocore.exceptions import ClientError

from publish import publish
from release_history import ReleaseHistory, record
from release_settings import check_destination
from rollout import Rollout, UncertainCommand, build_from_tag, smoke


TAG = "a" * 40 + "-123-1"
PREFIX = "123456789012.dkr.ecr.ap-southeast-1.amazonaws.com/orderly"
BUILD = {
    "release": TAG,
    "git_sha": TAG[:40],
    "environment": "dev",
    "backend_image": PREFIX + "-dev-backend@sha256:" + "1" * 64,
    "web_image": PREFIX + "-dev-web@sha256:" + "2" * 64,
    "compose": {"docker-compose.ec2.yml": "base", "docker-compose.release.yml": "override"},
    "compose_revision": hashlib.sha256(b"baseoverride").hexdigest(),
    "migrations": {"0001.sql": "checksum"},
}
CURRENT = dict(BUILD, deployment="123-1", previous=None, config_secret_id="config",
               config_secret_version="v" * 32, seed="false")


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        self.env = dict(APP_ENV="staging", AWS_REGION="ap-southeast-1", ECR_REPOSITORY_PREFIX=PREFIX + "-staging",
                        RELEASE_TAG=TAG, GITHUB_STEP_SUMMARY="summary")
        self.ecr = Mock()
        self.ecr.describe_repositories.side_effect = lambda repositoryNames: {
            "repositories": [{"repositoryUri": PREFIX.split("/")[0] + "/" + repositoryNames[0],
                              "imageTagMutability": "IMMUTABLE"}]
        }
        self.ecr.describe_images.return_value = {"imageDetails": [{"imageDigest": "sha256:" + "1" * 64}]}

    def test_staging_rejects_dev_settings(self):
        check_destination(self.env)
        with self.assertRaisesRegex(ValueError, "ECR repository"):
            check_destination(dict(self.env, ECR_REPOSITORY_PREFIX=PREFIX + "-dev"))
        with self.assertRaisesRegex(ValueError, "registry"):
            check_destination(dict(self.env, AWS_REGION="us-east-1"))

    @patch("publish.subprocess.run")
    def test_staging_publishes_only_two_images(self, run):
        with patch("builtins.open", mock_open()) as summary:
            publish(self.ecr, self.env)
        self.assertEqual([c.args[0] for c in run.call_args_list if c.args[0][1] == "push"],
                         [["docker", "push", f"{PREFIX}-staging-{service}:{TAG}"] for service in ("backend", "web")])
        self.assertIn(TAG, summary().write.call_args_list[0].args[0])

    @patch("publish.subprocess.run")
    def test_failed_push_does_not_advertise_release(self, run):
        for push in (2, 4):
            run.side_effect = [None] * (push - 1) + [RuntimeError("immutable")]
            with patch("builtins.open") as summary, self.assertRaisesRegex(RuntimeError, "immutable"):
                publish(self.ecr, self.env)
            summary.assert_not_called()

    def test_deploy_reads_both_digests_and_files_at_tag_commit(self):
        sha = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
        tag = sha + "-123-1"
        build = build_from_tag(self.ecr, tag, PREFIX + "-staging", "staging")
        for service in ("backend", "web"):
            self.ecr.describe_images.assert_any_call(repositoryName=f"orderly-staging-{service}",
                                                     imageIds=[{"imageTag": tag}])
            self.assertTrue(build[service + "_image"].startswith(f"{PREFIX}-staging-{service}@sha256:"))
        self.assertIn("docker-compose.release.yml", build["compose"])
        self.assertIn("0001_schema.sql", build["migrations"])

    def test_reject_invalid_tag_incomplete_pair_or_mutable_repository(self):
        with self.assertRaisesRegex(RuntimeError, "Invalid release"):
            build_from_tag(self.ecr, "latest", PREFIX, "dev")
        self.ecr.describe_images.side_effect = [self.ecr.describe_images.return_value, RuntimeError("missing web")]
        with self.assertRaisesRegex(RuntimeError, "missing web"):
            build_from_tag(self.ecr, TAG, PREFIX, "dev")
        self.ecr.describe_repositories.side_effect = None
        self.ecr.describe_repositories.return_value = {"repositories": [
            {"repositoryUri": PREFIX + "-backend", "imageTagMutability": "MUTABLE"}]}
        with self.assertRaisesRegex(ValueError, "mutable"):
            build_from_tag(self.ecr, TAG, PREFIX, "dev")

    @patch("rollout.boto3.client")
    def test_production_requires_main_head_and_unchanged_migrations(self, client):
        rollout = Rollout.__new__(Rollout)
        rollout.stage = "production"
        rollout.env = dict(RELEASE_TAG=TAG, GITHUB_SHA=TAG[:40], APP_CONFIG_SECRET_ID="config",
                           PRODUCTION_DRILL_EVIDENCE="https://example.org/report")
        rollout.build = Mock(return_value=dict(BUILD, environment="production"))
        client.return_value.describe_secret.return_value = {"VersionIdsToStages": {"1": ["AWSCURRENT"]}}
        self.assertEqual(rollout.choose(None)["release"], TAG)
        with self.assertRaisesRegex(RuntimeError, "Migration history"):
            rollout.choose({"migrations": {"0001.sql": "old"}})
        rollout.env["GITHUB_SHA"] = "b" * 40
        with self.assertRaisesRegex(RuntimeError, "current main"):
            rollout.choose(None)


class SmokeTests(unittest.TestCase):
    url = "https://staging.example.org"

    def setUp(self):
        self.sleep = self.enterContext(patch("rollout.time.sleep"))
        self.open = self.enterContext(patch("rollout.urllib.request.build_opener")).return_value.open

    def response(self, path, body):
        return addinfourl(io.BytesIO(body), {}, self.url + path)

    def test_dns_failure_stops_before_aws_calls(self):
        env = dict(APP_ENV="staging", AWS_REGION="ap-southeast-1", ECR_REPOSITORY_PREFIX=PREFIX + "-staging",
                   ALB_URL=self.url)
        with patch("rollout.socket.getaddrinfo", side_effect=socket.gaierror()), patch("rollout.boto3.client") as client:
            with self.assertRaisesRegex(RuntimeError, "Cannot resolve ALB_URL"):
                Rollout(env)
        client.assert_not_called()

    def test_transient_gateway_failure_retries_only_failed_get(self):
        self.open.side_effect = [
            HTTPError(self.url, 502, "Bad Gateway", {}, None),
            self.response("/", b'<div id="root">'),
            self.response("/api/ready", b'{"status":"ok","version":"new"}'),
            self.response("/api/menu", b'{"items":[]}'),
        ]
        smoke(self.url, "new")
        self.sleep.assert_called_once_with(5)
        self.assertEqual([call.args[0].selector for call in self.open.call_args_list], ["/", "/", "/api/ready", "/api/menu"])

    def test_persistent_gateway_failure_blocks_release(self):
        self.open.side_effect = HTTPError(self.url, 502, "Bad Gateway", {}, None)
        with self.assertRaisesRegex(RuntimeError, "5 attempts .*HTTP 502"):
            smoke(self.url)
        self.assertEqual(self.open.call_count, 5)

    def test_checkout_is_never_replayed(self):
        self.open.side_effect = [
            self.response("/", b'<div id="root">'),
            self.response("/api/ready", b'{"status":"ok","version":"new"}'),
            self.response("/api/menu", b'{"items":[{"id":1,"is_available":true}]}'),
            self.response("/api/stores", b'[{"id":1}]'),
            HTTPError(self.url, 502, "Bad Gateway", {}, None),
        ]
        with self.assertRaises(HTTPError):
            smoke(self.url, "new", checkout=True)
        self.assertEqual(self.open.call_args.args[0].get_method(), "POST")
        self.sleep.assert_not_called()


class SsmCommandTests(unittest.TestCase):
    def test_existing_local_deployments_and_empty_replacement(self):
        script = Path(__file__).with_name("deploy-ec2.sh").read_text()
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            def inspect(mode):
                result = subprocess.run(["bash", "-s", "--", "region", "dev", mode, "logs", "-"],
                                        input=script.replace("/opt/orderly", temp), text=True,
                                        capture_output=True, check=True, timeout=5)
                return json.loads(result.stdout)
            self.assertIsNone(inspect("current"))
            for doc in [CURRENT, dict(CURRENT, deployment="124-1", previous="dev/runs/123-1.json")]:
                folder = root / "releases" / doc["deployment"]
                folder.mkdir()
                (folder / "manifest.json").write_text(json.dumps(doc))
            (root / "current").symlink_to("releases/124-1")
            self.assertEqual(inspect("current")["previous"], "123-1")
            self.assertNotIn("compose", inspect("current"))
            self.assertEqual(inspect("previous")["deployment"], "123-1")

    @patch("rollout.Path.read_text", return_value='cat >/dev/null\nprintf "%s\\n" "$@"\n')
    def test_child_reading_stdin_does_not_consume_deploy_script(self, _read_script):
        rollout = Rollout.__new__(Rollout)
        rollout.env = dict(AWS_REGION="ap-southeast-1", LOG_GROUP="/orderly/dev log")
        rollout.stage = "dev"
        rollout.run = "123-1"
        rollout.ssm = Mock()
        rollout.ssm.send_command.return_value = {"Command": {"CommandId": "test-command"}}
        rollout.ssm.get_command_invocation.return_value = {"Status": "Success", "ResponseCode": 0}

        rollout.command("i-test", CURRENT, "apply")
        shell, = rollout.ssm.send_command.call_args.kwargs["Parameters"]["commands"]
        result = subprocess.run(["sh", "-c", shell], text=True, capture_output=True, check=True, timeout=5)
        *args, payload = result.stdout.splitlines()
        self.assertEqual(args, ["ap-southeast-1", "dev", "apply", "/orderly/dev log"])
        self.assertEqual(json.loads(base64.b64decode(payload)), CURRENT)


class DevTests(unittest.TestCase):
    def setUp(self):
        self.r = Rollout.__new__(Rollout)
        self.r.stage = "dev"
        self.r.history = Mock()
        self.r.history.read.return_value = None
        self.r.saved = None
        self.r.fleet = False
        self.r.nodes = ["dev-node"]
        self.r.env = dict(OPERATION="deploy", ALB_URL="https://dev.example.org", EC2_INSTANCE_ID="dev-node",
                          APP_CONFIG_SECRET_ID="config")
        self.r.command = Mock()
        self.r.build = Mock(return_value=BUILD)
        self.smoke = self.enterContext(patch("rollout.smoke"))

    def test_dev_first_deployment(self):
        self.r.deploy(None, CURRENT)
        self.assertEqual([call.args for call in self.r.command.call_args_list],
                         [("dev-node", CURRENT, "migrate"), ("dev-node", CURRENT, "apply")])
        self.smoke.assert_called_with(self.r.env["ALB_URL"], TAG, checkout=False)

    def test_dev_redeploy_restores_running_release_if_candidate_fails(self):
        self.r.command.side_effect = [None, RuntimeError("candidate failed"), None]
        with self.assertRaisesRegex(RuntimeError, "candidate failed"):
            self.r.deploy(CURRENT, dict(release="new"))
        self.r.command.assert_called_with("dev-node", CURRENT, "apply")
        self.smoke.assert_called_with(self.r.env["ALB_URL"], TAG)

    def test_seed_only_uses_verified_current_image(self):
        self.r.env["OPERATION"] = "seed"
        self.r.command.return_value = CURRENT
        self.r.execute()
        self.smoke.assert_called_once_with(self.r.env["ALB_URL"], TAG)
        self.r.command.assert_called_with("dev-node", CURRENT, "seed")

    def test_seed_rejects_changed_image_or_production(self):
        self.r.env["OPERATION"] = "seed"
        self.r.command.return_value = dict(CURRENT, web_image="unexpected")
        with self.assertRaisesRegex(RuntimeError, "web_image"):
            self.r.execute()
        self.r.stage = "production"
        with self.assertRaisesRegex(RuntimeError, "available on dev"):
            self.r.execute()

    def test_rollback_uses_previous_pinned_configuration(self):
        self.r.env["OPERATION"] = "rollback"
        self.r.active = self.r.nodes
        self.r.command.return_value = CURRENT
        old = dict(CURRENT, deployment="124-1", previous="123-1", config_secret_version="other")
        self.assertEqual(self.r.choose(old), CURRENT)
        self.r.command.assert_called_once_with("dev-node", None, "previous")
        self.r.stage = "production"
        self.r.command.return_value = dict(CURRENT, environment="production")
        self.r.build.return_value = dict(BUILD, environment="production")
        with self.assertRaisesRegex(RuntimeError, "Confirm"):
            self.r.choose(old)


    def use_history(self):
        self.r.run = "456-1"
        new_tag = "b" * 40 + "-124-1"
        self.stable = dict(CURRENT, tracked=True, deployment="124-1", previous="123-1", config_secret_version="z"*32,
                           release=new_tag, git_sha="b"*40)
        self.r.history.read.return_value = {"stable": record(self.stable), "previous": record(CURRENT)}
        self.r.build.side_effect = lambda tag: dict(BUILD, release=tag, git_sha=tag[:40])
        self.r.command.side_effect = lambda node, deployment, mode: self.stable if mode == "current" else None
        self.r.env.update(OPERATION="rollback", RELEASE_TAG="")

    def test_rollback_from_parameter_store_after_local_history_was_pruned(self):
        self.use_history()
        with tempfile.TemporaryDirectory() as folder:
            summary = Path(folder) / "summary"
            self.r.env["GITHUB_STEP_SUMMARY"] = summary
            self.r.execute()
            self.assertIn("Stable `" + TAG + "`", summary.read_text())
            self.assertIn("Rollback `" + self.stable["release"] + "`", summary.read_text())
        self.assertEqual([c.args[2] for c in self.r.command.call_args_list], ["current", "apply"])
        restored = self.r.command.call_args.args[1]
        self.assertEqual(restored, dict(CURRENT, deployment="456-1", previous="124-1", tracked=True))
        self.r.history.promote.assert_called_once_with(restored, self.stable, create=False)

    def test_wrong_rollback_confirmation_and_changed_digest_never_apply(self):
        self.use_history()
        self.r.env["RELEASE_TAG"] = self.stable["release"]
        with self.assertRaisesRegex(RuntimeError, "Confirm"):
            self.r.execute()
        self.r.env["RELEASE_TAG"] = TAG
        self.r.history.read.return_value["previous"]["web_image"] = "unexpected"
        with self.assertRaisesRegex(RuntimeError, "web_image"):
            self.r.execute()
        self.assertTrue(all(c.args[2] == "current" for c in self.r.command.call_args_list))
        self.r.history.promote.assert_not_called()

    def test_production_requires_exact_previous_id_before_rollback(self):
        self.use_history()
        self.r.stage = "production"
        previous = dict(CURRENT, environment="production")
        self.r.saved = {"previous": record(previous)}
        self.r.build.side_effect = None
        self.r.build.return_value = dict(BUILD, environment="production")
        for tag in ("", self.stable["release"]):
            self.r.env["RELEASE_TAG"] = tag
            with self.assertRaisesRegex(RuntimeError, "Confirm"):
                self.r.choose(self.stable)
        self.r.env["RELEASE_TAG"] = TAG
        self.assertEqual(self.r.choose(self.stable), previous)

    def test_no_previous_release_does_not_deploy(self):
        self.r.env["OPERATION"] = "rollback"
        self.r.command.return_value = CURRENT
        self.r.history.read.return_value = {"stable": record(CURRENT), "previous": None}
        with self.assertRaisesRegex(RuntimeError, "No previous deployment"):
            self.r.execute()
        self.r.command.assert_called_once_with("dev-node", None, "current")
        self.r.history.promote.assert_not_called()

    def test_drift_and_failed_rollout_do_not_advance_history(self):
        self.use_history()
        self.r.command.side_effect = [CURRENT]
        with self.assertRaisesRegex(RuntimeError, "disagree"):
            self.r.execute()
        self.r.command.side_effect = [self.stable, RuntimeError("apply failed"), None]
        with self.assertRaisesRegex(RuntimeError, "apply failed"):
            self.r.execute()
        self.r.command.assert_called_with("dev-node", self.stable, "apply")
        self.r.history.promote.assert_not_called()

    def test_unverified_first_deployment_is_not_used_for_seed_or_rollback(self):
        self.r.command.return_value = dict(CURRENT, tracked=True)
        for operation in ("seed", "rollback"):
            self.r.env["OPERATION"] = operation
            with self.assertRaisesRegex(RuntimeError, "Missing Parameter Store"):
                self.r.execute()
        self.r.history.promote.assert_not_called()

    def test_same_release_redeploy_preserves_rollback_target(self):
        self.use_history()
        self.r.env["OPERATION"] = "deploy"
        self.r.choose = Mock(return_value=dict(self.stable))
        self.r.execute()
        promoted, previous = self.r.history.promote.call_args.args
        self.assertEqual(promoted["previous"], "123-1")
        self.assertEqual(previous, record(CURRENT))

    def test_uncertain_promotion_does_not_start_another_deployment(self):
        self.use_history()
        self.r.history.promote.side_effect = TimeoutError()
        with self.assertRaisesRegex(UncertainCommand, "before retrying"):
            self.r.execute()
        self.assertEqual([c.args[2] for c in self.r.command.call_args_list], ["current", "apply"])


class HistoryTests(unittest.TestCase):
    def setUp(self):
        self.ssm = Mock()
        self.history = ReleaseHistory(self.ssm, PREFIX + "-dev")

    def test_only_missing_parameter_allows_legacy_lookup(self):
        self.ssm.get_parameter.side_effect = ClientError({"Error": {"Code": "ParameterNotFound"}}, "GetParameter")
        self.assertIsNone(self.history.read())
        self.ssm.get_parameter.side_effect = ClientError({"Error": {"Code": "AccessDenied"}}, "GetParameter")
        with self.assertRaises(ClientError):
            self.history.read()

    def test_reads_empty_terraform_parameter(self):
        empty = {"stable": None, "previous": None}
        self.ssm.get_parameter.return_value = {"Parameter": {"Value": json.dumps(empty)}}
        self.assertEqual(self.history.read(), empty)
        empty["previous"] = record(CURRENT)
        self.ssm.get_parameter.return_value = {"Parameter": {"Value": json.dumps(empty)}}
        with self.assertRaisesRegex(RuntimeError, "Inconsistent"):
            self.history.read()

    def test_one_scoped_parameter_contains_only_release_identifiers(self):
        newer = dict(CURRENT, deployment="124-1", previous="123-1")
        self.history.promote(newer, CURRENT, create=True)
        kwargs = self.ssm.put_parameter.call_args.kwargs
        self.assertEqual(kwargs["Name"], "/orderly/orderly-dev/deployments")
        self.assertFalse(kwargs["Overwrite"])
        self.assertLessEqual(len(kwargs["Value"].encode()), 4096)
        self.assertNotIn("docker-compose", kwargs["Value"])
        self.assertNotIn("migrations", kwargs["Value"])
        self.ssm.get_parameter.return_value = {"Parameter": kwargs}
        self.assertEqual(self.history.read(), {"stable": record(newer), "previous": record(CURRENT)})
        broken = json.loads(kwargs["Value"])
        broken["previous"]["deployment"] = "987-1"
        kwargs["Value"] = json.dumps(broken)
        with self.assertRaisesRegex(RuntimeError, "Inconsistent"):
            self.history.read()


class RollingTests(unittest.TestCase):
    def setUp(self):
        r = self.r = Rollout.__new__(Rollout)
        r.env = dict(ALB_URL="https://test.invalid", DB_IDENTIFIER="test", OPERATION="deploy")
        r.nodes = ["a", "b"]
        r.fleet = True
        r.stage = "staging"
        r.history = Mock()
        r.history.read.return_value = None
        r.tg = "tg"
        r.alb = Mock()
        r.alarms = Mock()
        r.members = Mock(return_value=r.nodes)
        r.command = Mock()
        self.serving = {"a", "b"}
        self.calls = []
        r.alb.describe_target_health.side_effect = lambda **kw: {"TargetHealthDescriptions": [
            {"Target": {"Id": n}, "TargetHealth": {"State": "healthy"}} for n in self.serving
        ]}

        def drain(TargetGroupArn, Targets):
            node = Targets[0]["Id"]
            self.serving.discard(node)
            self.assertTrue(self.serving, "last healthy target drained")

        r.alb.deregister_targets.side_effect = drain
        r.alb.register_targets.side_effect = lambda **kw: self.serving.add(kw["Targets"][0]["Id"])
        self.old = dict(key="stable", release="old")
        self.new = dict(key="candidate", release="new")
        self.smoke = self.enterContext(patch("rollout.smoke"))
        self.clock = self.enterContext(patch("rollout.time"))
        self.clock.monotonic.side_effect = iter(range(0, 20000, 200))
        db = self.enterContext(patch("rollout.boto3.client")).return_value
        db.describe_db_instances.return_value = {"DBInstances": [
            {"BackupRetentionPeriod": 7, "LatestRestorableTime": "today"}
        ]}

    def fail_at(self, bad_node, error=RuntimeError):
        def command(node, deployment, mode):
            if mode == "apply":
                self.assertNotIn(node, self.serving)
                self.calls.append((node, deployment["key"]))
                if node == bad_node and deployment["key"] == "candidate":
                    raise error("SSM failure")
        self.r.command.side_effect = command

    def prepare_initial_rollout(self):
        self.serving.clear()
        self.r.env.update(INITIALIZE="true", ROLLOUT_ALARMS="staging-alb-healthy")
        self.r.alb.deregister_targets.side_effect = lambda TargetGroupArn, Targets: self.serving.discard(Targets[0]["Id"])
        del self.r.alarms
        self.r.cw = Mock()
        self.elapsed = 0
        self.clock.monotonic.side_effect = lambda: self.elapsed

        def sleep(seconds):
            self.elapsed += seconds

        self.clock.sleep.side_effect = sleep

    def test_initialization_does_not_discard_a_healthy_deployment(self):
        self.r.env["INITIALIZE"] = "true"
        with self.assertRaisesRegex(RuntimeError, "empty fleet"):
            self.r.execute()
        self.r.command.assert_not_called()

    def test_initialization_can_retry_after_failed_first_rollout(self):
        self.prepare_initial_rollout()
        self.r.run = "999-1"
        self.r.choose = Mock(return_value=dict(self.new))
        self.r.deploy = Mock()
        self.r.execute()
        self.r.command.assert_not_called()
        self.r.deploy.assert_called_once_with(None, dict(self.new, deployment="999-1", previous=None, tracked=True))
        self.r.history.promote.assert_called_once_with(self.r.deploy.call_args.args[1], None, create=True)

    def test_first_rollout_overwrites_empty_terraform_parameter(self):
        self.prepare_initial_rollout()
        self.r.history.read.return_value = {"stable": None, "previous": None}
        self.r.run = "999-1"
        self.r.choose = Mock(return_value=dict(self.new))
        self.r.deploy = Mock()
        self.r.execute()
        new = dict(self.new, deployment="999-1", previous=None, tracked=True)
        self.r.deploy.assert_called_once_with(None, new)
        self.r.history.promote.assert_called_once_with(new, None, create=False)

    def test_initial_staging_rollout_waits_until_cloudwatch_is_ok(self):
        self.prepare_initial_rollout()

        def describe_alarms(AlarmNames):
            state = "ALARM" if self.elapsed < 180 else "OK"
            return {"MetricAlarms": [{"AlarmName": name, "StateValue": state} for name in AlarmNames]}

        self.r.cw.describe_alarms.side_effect = describe_alarms

        self.r.deploy(None, self.new)

        self.assertEqual(self.elapsed, 360)
        self.assertEqual(self.serving, {"a", "b"})

    def test_initial_rollout_drains_unready_targets_together_before_public_checks(self):
        self.prepare_initial_rollout()
        self.r.cw.describe_alarms.return_value = {
            "MetricAlarms": [{"AlarmName": "staging-alb-healthy", "StateValue": "OK"}]}
        unready = {"a", "b"}

        def drain(TargetGroupArn, Targets):
            unready.difference_update(target["Id"] for target in Targets)

        self.r.alb.deregister_targets.side_effect = drain
        self.r.targets = Mock(side_effect=lambda: {
            **dict.fromkeys(unready, "unhealthy"), **dict.fromkeys(self.serving, "healthy")})
        self.smoke.side_effect = lambda *args, **kwargs: self.assertEqual(self.serving, {"a", "b"})
        self.r.deploy(None, self.new)
        self.r.alb.deregister_targets.assert_called_once()
        self.assertFalse(unready)
        self.smoke.assert_any_call(self.r.env["ALB_URL"], "new", checkout=True)

    def test_initialization_rechecks_empty_fleet_after_migration(self):
        self.prepare_initial_rollout()
        self.r.command.side_effect = lambda *_: self.serving.add("a")
        with self.assertRaisesRegex(RuntimeError, "empty fleet"):
            self.r.deploy(None, self.new)
        self.r.alb.deregister_targets.assert_not_called()

    def test_initial_staging_rollout_stops_if_alarm_stays_active(self):
        self.prepare_initial_rollout()
        self.r.cw.describe_alarms.return_value = {
            "MetricAlarms": [{"AlarmName": "staging-alb-healthy", "StateValue": "ALARM"}],
        }

        with self.assertRaisesRegex(RuntimeError, "CloudWatch gate failed.*staging-alb-healthy=ALARM"):
            self.r.deploy(None, self.new)

        self.assertEqual(self.elapsed, 300)
        self.assertEqual(self.serving, set())

    def test_staging_seed_runs_once_using_the_current_release(self):
        self.r.env["OPERATION"] = "seed"
        self.r.deployed = Mock(return_value=(CURRENT, ["a", "b"]))
        self.r.execute()
        self.r.command.assert_called_once_with("a", CURRENT, "seed")
        self.smoke.assert_called_once_with(self.r.env["ALB_URL"], TAG)
        self.r.alb.deregister_targets.assert_not_called()

    def test_staging_seed_requires_a_running_release(self):
        self.r.env["OPERATION"] = "seed"
        self.r.command.return_value = None
        with self.assertRaisesRegex(RuntimeError, "Deploy a stable staging release before seeding"):
            self.r.execute()

    def test_replacement_uses_running_release_without_migration_or_drain_of_source(self):
        self.serving.remove("b")
        self.r.env["OPERATION"] = "repair"
        self.r.deployed = Mock(return_value=(CURRENT, ["a"]))
        self.r.execute()
        self.assertEqual([c.args for c in self.r.command.call_args_list],
                         [("a", CURRENT, "check"), ("b", CURRENT, "apply")])
        self.assertEqual(self.serving, {"a", "b"})

    def test_mixed_fleet_blocks_deploy(self):
        self.r.command.side_effect = [CURRENT, dict(CURRENT, deployment="456-1")]
        with self.assertRaisesRegex(RuntimeError, "Inconsistent"):
            self.r.execute()
        self.r.alb.deregister_targets.assert_not_called()

    def test_success_migrates_once_and_orders_only_in_staging(self):
        self.fail_at(None)
        self.r.deploy(self.old, self.new)
        self.assertEqual(self.calls, [("a", "candidate"), ("b", "candidate")])
        self.assertEqual(sum(c.args[2] == "migrate" for c in self.r.command.call_args_list), 1)
        self.smoke.assert_any_call(self.r.env["ALB_URL"], "new", checkout=True)

    def test_first_failure_keeps_second_serving(self):
        self.fail_at("a")
        with self.assertRaisesRegex(RuntimeError, "SSM failure"):
            self.r.deploy(self.old, self.new)
        self.assertEqual(self.calls, [("a", "candidate"), ("a", "stable")])
        self.assertEqual(self.serving, {"a", "b"})

    def test_second_failure_restores_both_in_reverse_order(self):
        self.fail_at("b")
        with self.assertRaisesRegex(RuntimeError, "SSM failure"):
            self.r.deploy(self.old, self.new)
        self.assertEqual(self.calls, [("a", "candidate"), ("b", "candidate"), ("b", "stable"), ("a", "stable")])
        self.assertEqual(self.serving, {"a", "b"})

    def test_ambiguous_command_never_retries_or_rejoins(self):
        self.fail_at("a", UncertainCommand)
        with self.assertRaises(UncertainCommand):
            self.r.deploy(self.old, self.new)
        self.assertEqual(self.calls, [("a", "candidate")])
        self.assertEqual(self.serving, {"b"})

    def test_no_spare_capacity_blocks_before_migration(self):
        self.r.env["MIN_SERVING_TARGETS"] = "2"
        with self.assertRaisesRegex(RuntimeError, "spare capacity"):
            self.r.deploy(self.old, self.new)
        self.r.command.assert_not_called()
        self.r.alb.deregister_targets.assert_not_called()

    def test_manual_rollback_never_migrates(self):
        self.r.env["OPERATION"] = "rollback"
        self.r.deploy(self.old, self.new)
        self.assertFalse(any(c.args[2] in ("migrate", "seed") for c in self.r.command.call_args_list))
        self.smoke.assert_any_call(self.r.env["ALB_URL"], "new", checkout=False)
        self.assertFalse(any(c.kwargs.get("checkout") for c in self.smoke.call_args_list))
        self.r.alarms.assert_any_call(initializing_release="new")

    def test_repair_all_replaced_nodes_from_saved_release(self):
        self.serving.clear()
        self.r.env.update(OPERATION="repair", APP_CONFIG_SECRET_ID="config")
        stable = dict(CURRENT, environment="staging")
        self.r.history.read.return_value = {"stable": record(stable), "previous": None}
        self.r.command.return_value = None
        self.r.build = Mock(return_value=dict(BUILD, environment="staging"))
        self.r.alb.deregister_targets.side_effect = lambda **kw: None
        self.r.execute()
        self.assertEqual(self.serving, {"a", "b"})
        self.assertEqual([c.args[2] for c in self.r.command.call_args_list], ["current", "current", "apply", "apply"])
        self.r.history.promote.assert_not_called()
