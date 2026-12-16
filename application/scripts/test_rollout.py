"""Offline release and rollback tests. No AWS credentials or running Docker required."""
import hashlib
import unittest
from unittest.mock import Mock, patch

from publish import publish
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
    def test_only_verified_build_can_be_promoted(self):
        staged = dict(BUILD, environment="staging")
        validate_build(BUILD, TAG, PREFIX, staged)
        for field in ("backend_image", "web_image", "compose_revision", "release", "environment"):
            with self.subTest(field=field), self.assertRaises(RuntimeError):
                validate_build(BUILD, TAG, PREFIX, dict(staged, **{field: "different"}))

    def test_no_mutable_tags_or_rewritten_migrations(self):
        with self.assertRaises(RuntimeError):
            validate_build(dict(BUILD, backend_image=PREFIX + "-backend:latest"), TAG, PREFIX)
        with self.assertRaises(RuntimeError):
            validate_build(BUILD, TAG, PREFIX, previous={"migrations": {"0001.sql": "old"}})

    @patch("publish.subprocess.run")
    @patch("publish.Path.read_text", return_value="compose")
    def test_failed_second_push_or_immutable_replay_never_commits_pair(self, read, run):
        ecr, s3 = Mock(), Mock()
        ecr.describe_repositories.side_effect = lambda repositoryNames: {
            "repositories": [{"repositoryUri": PREFIX.rsplit("/", 1)[0] + "/" + repositoryNames[0],
                              "imageTagMutability": "IMMUTABLE"}]
        }
        ecr.describe_images.return_value = {"imageDetails": [{"imageDigest": "sha256:" + "0" * 64}]}
        env = dict(ECR_REPOSITORY_PREFIX=PREFIX, RELEASE_TAG=TAG, GITHUB_SHA=TAG[:40], GITHUB_RUN_ID="123")
        for push in (2, 4):
            run.side_effect = [None] * (push - 1) + [RuntimeError("immutable")]
            with self.assertRaisesRegex(RuntimeError, "immutable"):
                publish(ecr, s3, env)
            s3.put_object.assert_not_called()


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
        self.enterContext(patch("rollout.time")).monotonic.side_effect = iter(range(0, 20000, 200))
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
