"""Offline release and rollback tests. No AWS credentials or running Docker required."""
import hashlib
import json
import subprocess
import unittest
from unittest.mock import Mock, mock_open, patch

from publish import publish
from release_settings import check_destination
from rollout import Rollout, UncertainCommand, validate_build


TAG = "a" * 40 + "-123-1"
PREFIX = "123456789012.dkr.ecr.ap-southeast-1.amazonaws.com/orderly"
BUILD = {
    "release": TAG,
    "git_sha": TAG[:40],
    "backend_image": PREFIX + "-backend@sha256:" + "1" * 64,
    "web_image": PREFIX + "-web@sha256:" + "2" * 64,
    "compose": {"docker-compose.ec2.yml": "base", "docker-compose.release.yml": "override"},
    "compose_revision": hashlib.sha256(b"baseoverride").hexdigest(),
    "migrations": {"0001.sql": "checksum"},
}


class ReleaseTests(unittest.TestCase):
    def test_only_local_releases_can_be_deployed(self):
        validate_build(BUILD, TAG, PREFIX, "dev")
        staged = dict(BUILD, environment="staging")
        validate_build(staged, TAG, PREFIX, "staging")
        for field in ("backend_image", "web_image", "compose_revision", "release", "environment"):
            with self.subTest(field=field), self.assertRaises(RuntimeError):
                validate_build(dict(staged, **{field: "different"}), TAG, PREFIX, "staging")
        with self.assertRaisesRegex(RuntimeError, "environment"):
            validate_build(BUILD, TAG, PREFIX, "staging")
        with self.assertRaisesRegex(RuntimeError, "environment"):
            validate_build(staged, TAG, PREFIX, "production")

    def test_staging_rejects_dev_settings(self):
        env = dict(APP_ENV="staging", AWS_REGION="ap-southeast-1", ECR_REPOSITORY_PREFIX=PREFIX + "-staging",
                   RELEASE_BUCKET="orderly-staging-123456789012-ap-southeast-1-releases")
        check_destination(env)
        with self.assertRaisesRegex(ValueError, "ECR repository"):
            check_destination(dict(env, ECR_REPOSITORY_PREFIX=PREFIX + "-dev"))
        with self.assertRaisesRegex(ValueError, "bucket"):
            check_destination(dict(env, RELEASE_BUCKET=env["RELEASE_BUCKET"].replace("staging", "dev")))

    @patch("publish.subprocess.run")
    @patch("publish.Path.read_text", return_value="compose")
    @patch("rollout.boto3.client")
    def test_staging_publishes_and_deploys_its_own_release(self, client, read, run):
        env = dict(APP_ENV="staging", AWS_REGION="ap-southeast-1", ECR_REPOSITORY_PREFIX=PREFIX + "-staging",
                   RELEASE_BUCKET="orderly-staging-123456789012-ap-southeast-1-releases",
                   GITHUB_SHA=TAG[:40], RELEASE_TAG=TAG, GITHUB_RUN_ID="123", GITHUB_RUN_ATTEMPT="1",
                   GITHUB_STEP_SUMMARY="summary", APP_CONFIG_SECRET_ID="config", TARGET_GROUP_ARN="tg")
        ecr, s3 = Mock(), Mock()
        registry = PREFIX.split("/")[0]
        ecr.describe_repositories.side_effect = lambda repositoryNames: {
            "repositories": [{"repositoryUri": f"{registry}/{repositoryNames[0]}", "imageTagMutability": "IMMUTABLE"}]
        }
        ecr.describe_images.return_value = {"imageDetails": [{"imageDigest": "sha256:" + "1" * 64}]}
        with patch("builtins.open", mock_open()):
            publish(ecr, s3, env)
        manifest = s3.put_object.call_args.kwargs
        self.assertEqual(manifest["Bucket"], env["RELEASE_BUCKET"])
        self.assertEqual(manifest["Key"], f"builds/{TAG}.json")
        rollout = Rollout(env)
        rollout.read = Mock(return_value=json.loads(manifest["Body"]))
        client.return_value.describe_secret.return_value = {"VersionIdsToStages": {"1": ["AWSCURRENT"]}}
        release = rollout.choose(None)
        rollout.read.assert_called_once_with(f"builds/{TAG}.json")
        self.assertEqual(release["environment"], "staging")
        for service in ("backend", "web"):
            self.assertTrue(release[f"{service}_image"].startswith(f"{PREFIX}-staging-{service}@sha256:"))

    @patch("rollout.boto3.client")
    def test_production_reads_only_its_own_build_at_main_head(self, client):
        rollout = Rollout.__new__(Rollout)
        rollout.stage = "production"
        rollout.env = dict(RELEASE_TAG=TAG, GITHUB_SHA=TAG[:40], ECR_REPOSITORY_PREFIX=PREFIX,
                           APP_CONFIG_SECRET_ID="config", PRODUCTION_DRILL_EVIDENCE="https://example.org/report")
        rollout.read = Mock(return_value=dict(BUILD, environment="production"))
        client.return_value.describe_secret.return_value = {"VersionIdsToStages": {"1": ["AWSCURRENT"]}}
        self.assertEqual(rollout.choose(None)["release"], TAG)
        rollout.read.assert_called_once_with(f"builds/{TAG}.json")
        rollout.env["GITHUB_SHA"] = "b" * 40
        with self.assertRaisesRegex(RuntimeError, "current main"):
            rollout.choose(None)

    def test_no_mutable_tags_or_rewritten_migrations(self):
        with self.assertRaises(RuntimeError):
            validate_build(dict(BUILD, backend_image=PREFIX + "-backend:latest"), TAG, PREFIX, "dev")
        with self.assertRaises(RuntimeError):
            validate_build(BUILD, TAG, PREFIX, "dev", previous={"migrations": {"0001.sql": "old"}})

    @patch("publish.subprocess.run")
    @patch("publish.Path.read_text", return_value="compose")
    def test_failed_second_push_or_immutable_replay_never_commits_pair(self, read, run):
        ecr, s3 = Mock(), Mock()
        ecr.describe_repositories.side_effect = lambda repositoryNames: {
            "repositories": [{"repositoryUri": PREFIX.rsplit("/", 1)[0] + "/" + repositoryNames[0],
                              "imageTagMutability": "IMMUTABLE"}]
        }
        ecr.describe_images.return_value = {"imageDetails": [{"imageDigest": "sha256:" + "0" * 64}]}
        env = dict(APP_ENV="dev", ECR_REPOSITORY_PREFIX=PREFIX, RELEASE_TAG=TAG, GITHUB_SHA=TAG[:40], GITHUB_RUN_ID="123")
        for push in (2, 4):
            run.side_effect = [None] * (push - 1) + [RuntimeError("immutable")]
            with self.assertRaisesRegex(RuntimeError, "immutable"):
                publish(ecr, s3, env)
            s3.put_object.assert_not_called()


class SsmCommandTests(unittest.TestCase):
    @patch("rollout.Path.read_text", return_value='cat >/dev/null\nprintf "%s\\n" "$@"\n')
    def test_child_reading_stdin_does_not_consume_deploy_script(self, _read_script):
        rollout = Rollout.__new__(Rollout)
        rollout.env = dict(AWS_REGION="ap-southeast-1", LOG_GROUP="/orderly/staging log")
        rollout.stage = "staging"
        rollout.bucket = "staging-releases"
        rollout.run = "123-1"
        rollout.ssm = Mock()
        rollout.ssm.send_command.return_value = {"Command": {"CommandId": "test-command"}}
        rollout.ssm.get_command_invocation.return_value = {"Status": "Success", "ResponseCode": 0}

        key = "staging/runs/123-1.json"
        rollout.command("i-test", key, "apply")
        shell, = rollout.ssm.send_command.call_args.kwargs["Parameters"]["commands"]
        result = subprocess.run(["sh", "-c", shell], text=True, capture_output=True, check=True, timeout=5)

        self.assertEqual(result.stdout.splitlines(), [
            "ap-southeast-1", "staging", "staging-releases", key, "apply", "/orderly/staging log",
        ])


class DevTests(unittest.TestCase):
    def setUp(self):
        self.r = Rollout.__new__(Rollout)
        self.r.stage = "dev"
        self.r.fleet = False
        self.r.nodes = ["dev-node"]
        self.r.env = dict(OPERATION="deploy", ALB_URL="https://dev.example.org", EC2_INSTANCE_ID="dev-node",
                          ECR_REPOSITORY_PREFIX=PREFIX)
        self.r.command = Mock()
        self.smoke = self.enterContext(patch("rollout.smoke"))

    def test_dev_redeploy_does_not_require_a_local_stable_pointer(self):
        old = dict(key="stable", release="old")
        self.r.deploy(old, dict(key="candidate", release="new"))
        self.assertEqual([call.args for call in self.r.command.call_args_list],
                         [("dev-node", "candidate", "migrate"), ("dev-node", "candidate", "apply")])
        self.smoke.assert_called_with(self.r.env["ALB_URL"], "new", checkout=False)

    def test_dev_redeploy_restores_stable_release_if_candidate_fails(self):
        self.r.command.side_effect = [None, RuntimeError("candidate failed"), None]
        with self.assertRaisesRegex(RuntimeError, "candidate failed"):
            self.r.deploy(dict(key="stable", release="old"), dict(key="candidate", release="new"))
        self.r.command.assert_called_with("dev-node", "stable", "apply")
        self.smoke.assert_called_with(self.r.env["ALB_URL"], "old")

    def test_seed_only_uses_stable_dev_image_without_promoting_a_release(self):
        self.r.env["OPERATION"] = "seed"
        self.r.stable = "dev/stable.json"
        key = "dev/runs/123-1.json"
        stable = dict(BUILD, key=key, environment="dev")
        self.r.read = Mock(side_effect=[stable, stable])
        self.r.put = Mock()
        self.r.run_locked()
        self.smoke.assert_called_once_with(self.r.env["ALB_URL"], TAG)
        self.r.command.assert_called_once_with("dev-node", key, "seed")
        self.r.put.assert_not_called()

    def test_seed_only_requires_an_allowed_environment_and_matching_stable_manifest(self):
        self.r.env["OPERATION"] = "seed"
        self.r.stable = "dev/stable.json"
        stable = dict(BUILD, key="dev/runs/123-1.json", environment="dev")
        self.r.read = Mock(side_effect=[stable, dict(stable, seed="true")])
        with self.assertRaisesRegex(RuntimeError, "does not match"):
            self.r.run_locked()
        self.r.stage = "production"
        self.r.read = Mock(return_value=stable)
        with self.assertRaisesRegex(RuntimeError, "available on dev"):
            self.r.run_locked()
        self.r.command.assert_not_called()


class RollingTests(unittest.TestCase):
    def setUp(self):
        r = self.r = Rollout.__new__(Rollout)
        r.env = dict(ALB_URL="https://test.invalid", DB_IDENTIFIER="test", OPERATION="deploy")
        r.nodes = ["a", "b"]
        r.fleet = True
        r.stage = "staging"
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
        def command(node, key, mode):
            if mode == "apply":
                self.assertNotIn(node, self.serving)
                self.calls.append((node, key))
                if node == bad_node and key == "candidate":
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

    def test_initial_staging_rollout_waits_until_cloudwatch_is_ok(self):
        self.prepare_initial_rollout()

        def describe_alarms(AlarmNames):
            state = "ALARM" if self.elapsed < 180 else "OK"
            return {"MetricAlarms": [{"AlarmName": name, "StateValue": state} for name in AlarmNames]}

        self.r.cw.describe_alarms.side_effect = describe_alarms

        self.r.deploy(None, self.new)

        self.assertEqual(self.elapsed, 360)
        self.assertEqual(self.serving, {"a", "b"})

    def test_initial_staging_rollout_stops_if_alarm_stays_active(self):
        self.prepare_initial_rollout()
        self.r.cw.describe_alarms.return_value = {
            "MetricAlarms": [{"AlarmName": "staging-alb-healthy", "StateValue": "ALARM"}],
        }

        with self.assertRaisesRegex(RuntimeError, "CloudWatch gate failed.*staging-alb-healthy=ALARM"):
            self.r.deploy(None, self.new)

        self.assertEqual(self.elapsed, 300)
        self.assertEqual(self.serving, set())

    def test_staging_seed_runs_once_using_the_stable_release(self):
        prefix = PREFIX + "-staging"
        self.r.env.update(OPERATION="seed", ECR_REPOSITORY_PREFIX=prefix)
        self.r.stable = "staging/stable.json"
        key = "staging/runs/123-1.json"
        stable = dict(BUILD, environment="staging", key=key,
                      backend_image=BUILD["backend_image"].replace(PREFIX, prefix),
                      web_image=BUILD["web_image"].replace(PREFIX, prefix))
        self.r.read = Mock(side_effect=[stable, stable])
        self.r.put = Mock()

        self.r.run_locked()

        self.r.members.assert_called_once_with()
        self.r.command.assert_called_once_with("a", key, "seed")
        self.smoke.assert_called_once_with(self.r.env["ALB_URL"], TAG)
        self.r.put.assert_not_called()
        self.r.alb.deregister_targets.assert_not_called()
        self.r.alb.register_targets.assert_not_called()

    def test_staging_seed_requires_its_own_stable_release(self):
        self.r.env["OPERATION"] = "seed"
        self.r.stable = "staging/stable.json"
        self.r.read = Mock(return_value=None)

        with self.assertRaisesRegex(RuntimeError, "Deploy a stable staging release before seeding"):
            self.r.run_locked()

        self.r.command.assert_not_called()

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
        self.assertFalse(any(c.args[2] == "migrate" for c in self.r.command.call_args_list))
