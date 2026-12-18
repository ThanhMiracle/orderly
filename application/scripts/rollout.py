"""One writer per environment. Never start a second SSM command after an ambiguous timeout."""
import http.cookiejar
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import time
import urllib.request

import boto3
from botocore.exceptions import ClientError
from release_settings import check_destination


class UncertainCommand(RuntimeError):
    pass


def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)


def wait_for(condition, seconds, reason):
    end = time.monotonic() + seconds
    while not condition():
        require(time.monotonic() < end, reason)
        time.sleep(5)


def smoke(url, version=None, checkout=False):
    client = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))

    def request(path, payload=None):
        data = json.dumps(payload).encode() if payload is not None else None
        req = urllib.request.Request(url.rstrip("/") + path, data, {"Content-Type": "application/json"})
        with client.open(req, timeout=10) as resp:
            require(resp.geturl() == req.full_url, "Unexpected redirect")
            return json.load(resp) if path != "/" else resp.read()

    require(b'id="root"' in request("/"), "Missing web app")
    ready = request("/api/ready")
    require(ready["status"] == "ok" and (not version or ready["version"] == version), "ALB readiness failed")
    items = request("/api/menu")["items"]
    require(isinstance(items, list), "Invalid menu")
    if checkout:
        stores = request("/api/stores")
        require(isinstance(stores, list) and stores, "Staging checkout requires an active store")
        store = stores[0]
        item = next((i for i in items if i["is_available"]), None)
        require(item is not None, "Staging checkout requires an available menu item")
        order = request("/api/orders", {"store_id": store["id"], "items": [{"item_id": item["id"], "quantity": 1}],
                                       "guest_name": "CI Staging", "guest_phone": "0900000000"})
        path = "/api/orders/" + order["code"]
        try:
            require(request(path)["status"] == "pending", "Guest order unavailable")
        finally:
            require(request(path + "/cancel", {})["status"] == "cancelled", "Guest cancellation failed")


def validate_build(build, tag, prefix, stage, previous=None):
    # The original dev publisher used the same dev repositories without a stage field.
    require(build.get("environment", "dev") == stage, "Wrong release environment")
    require(re.fullmatch(r"[a-f0-9]{40}-[0-9]+-[0-9]+", tag) and
            build["release"] == tag and build["git_sha"] == tag.split("-")[0], "Invalid release")
    compose = "".join(build["compose"][name] for name in ("docker-compose.ec2.yml", "docker-compose.release.yml"))
    require(hashlib.sha256(compose.encode()).hexdigest() == build["compose_revision"], "Compose hash mismatch")
    for service in ("backend", "web"):
        require(re.fullmatch(re.escape(prefix + "-" + service) + r"@sha256:[a-f0-9]{64}",
                             build[service + "_image"]), "Unexpected image")
    if previous:
        require(previous["migrations"].items() <= build["migrations"].items(), "Migration history changed")


class Rollout:
    def __init__(self, env):
        check_destination(env)
        self.env = env
        self.stage = env["APP_ENV"]
        self.fleet = self.stage != "dev"
        self.bucket = env["RELEASE_BUCKET"]
        self.run = f"{env['GITHUB_RUN_ID']}-{env['GITHUB_RUN_ATTEMPT']}"
        self.stable = f"{self.stage}/stable.json"
        self.s3 = boto3.client("s3")
        # Run Command does not accept a client token. Do not resend after a lost response.
        from botocore.config import Config
        self.ssm = boto3.client("ssm", config=Config(retries={"total_max_attempts": 1}))
        if self.fleet:
            self.asg = boto3.client("autoscaling")
            self.alb = boto3.client("elbv2")
            self.tg = env["TARGET_GROUP_ARN"]
            self.cw = boto3.client("cloudwatch")

    def read(self, key, optional=False):
        try:
            return json.load(self.s3.get_object(Bucket=self.bucket, Key=key)["Body"])
        except ClientError as e:
            if optional and e.response["Error"]["Code"] == "NoSuchKey":
                return None
            raise

    def put(self, key, doc, replace=False):
        self.s3.put_object(Bucket=self.bucket, Key=key, Body=json.dumps(doc).encode(),
                           **({} if replace else {"IfNoneMatch": "*"}))

    def choose(self, old):
        env = self.env
        if env.get("OPERATION") == "rollback":
            require(old and old.get("previous"), "No previous stable deployment")
            build = self.read(old["previous"])
            require(build["environment"] == self.stage and build["key"] == old["previous"], "Wrong rollback manifest")
            validate_build(build, build["release"], env["ECR_REPOSITORY_PREFIX"], self.stage)
            if self.stage == "production" or env.get("RELEASE_TAG"):
                require(build["release"] == env.get("RELEASE_TAG"), "Confirm the previous stable release ID")
            return dict(build, seed="false")
        tag = env["RELEASE_TAG"]
        require(re.fullmatch(r"[a-f0-9]{40}-[0-9]+-[0-9]+", tag), "Invalid release ID")
        build = self.read(f"builds/{tag}.json")
        validate_build(build, tag, env["ECR_REPOSITORY_PREFIX"], self.stage, old)
        if self.stage == "production":
            require(build["git_sha"] == env["GITHUB_SHA"], "Production release must match the current main commit")
            require(env.get("PRODUCTION_DRILL_EVIDENCE", "").startswith("https://"), "Missing production drill report")
        secret = env["APP_CONFIG_SECRET_ID"]
        versions = boto3.client("secretsmanager").describe_secret(SecretId=secret)["VersionIdsToStages"]
        version, = [k for k, labels in versions.items() if "AWSCURRENT" in labels]
        return dict(build, config_secret_id=secret, config_secret_version=version,
                    seed="false" if self.stage == "production" else env.get("SEED_DEMO_DATA", ""))

    def command(self, node, key, mode):
        args = [self.env["AWS_REGION"], self.stage, self.bucket, key, mode, self.env["LOG_GROUP"]]
        script = Path(__file__).with_name("deploy-ec2.sh").read_text()
        # Give Bash a separate script descriptor so Compose cannot consume it through stdin.
        shell = f"bash /dev/fd/3 {shlex.join(args)} 3<<'ORDERLY_SCRIPT' </dev/null\n{script}\nORDERLY_SCRIPT"
        command_id = "unknown"
        try:
            result = self.ssm.send_command(
                InstanceIds=[node], DocumentName="AWS-RunShellScript", TimeoutSeconds=120,
                Comment=f"Orderly {self.stage} {self.run} {mode}",
                CloudWatchOutputConfig={"CloudWatchLogGroupName": self.env["LOG_GROUP"], "CloudWatchOutputEnabled": True},
                Parameters={"commands": [shell], "executionTimeout": ["900"]})
            command_id = result["Command"]["CommandId"]
            print(f"{node} {mode} {key} SSM {command_id}", flush=True)
            for _ in range(210):
                try:
                    info = self.ssm.get_command_invocation(CommandId=command_id, InstanceId=node)
                    if info["Status"] in {"Success", "Failed", "Cancelled", "TimedOut"}:
                        break
                except self.ssm.exceptions.InvocationDoesNotExist:
                    pass
                time.sleep(5)
            else:
                raise TimeoutError()
        except Exception as exc:
            raise UncertainCommand(f"Reconcile SSM {command_id} on {node} before retrying") from exc
        if info["Status"] in {"Cancelled", "TimedOut"}:
            raise UncertainCommand(f"Check {command_id} on {node} before retrying")
        require(info["Status"] == "Success" and info["ResponseCode"] == 0,
                f"{node} {mode} failed, see SSM {command_id} (exit {info['ResponseCode']})")
        if mode in {"migrate", "seed"}:
            for line in info.get("StandardOutputContent", "").splitlines():
                if line in {"seed: done", "seed: data already present, skipping", "seed: staging checkout data ready",
                            "seed: staging stores and menu ready", "seed: admin ready"}:
                    print(line, flush=True)

    def members(self):
        group, = self.asg.describe_auto_scaling_groups(AutoScalingGroupNames=[self.env["ASG_NAME"]])["AutoScalingGroups"]
        nodes = group["Instances"]
        require(self.tg in group["TargetGroupARNs"] and group["HealthCheckType"] == "EC2", "Unexpected ASG policy")
        require(len(nodes) == group["DesiredCapacity"] >= 2 and len({n["AvailabilityZone"] for n in nodes}) >= 2
                and all(n["LifecycleState"] == "InService" and n["HealthStatus"] == "Healthy" for n in nodes),
                "Fleet is changing or lacks two healthy AZs")
        return sorted(n["InstanceId"] for n in nodes)

    def targets(self):
        require(self.members() == self.nodes, "ASG membership changed")
        rows = self.alb.describe_target_health(TargetGroupArn=self.tg)["TargetHealthDescriptions"]
        require(all(r["Target"]["Id"] in self.nodes for r in rows), "Unexpected ALB target")
        return {r["Target"]["Id"]: r["TargetHealth"]["State"] for r in rows}

    def check_reserve(self):
        minimum = int(self.env.get("MIN_SERVING_TARGETS") or "1")
        require(0 < minimum < len(self.nodes), "Insufficient spare capacity for one-at-a-time rollout")

    def capacity(self, node=None):
        states = self.targets()
        self.check_reserve()
        require(all(states.get(n) == "healthy" for n in self.nodes if n != node), "Insufficient healthy capacity")
        return states

    def alarms(self, initializing_release=None):
        names = self.env["ROLLOUT_ALARMS"].split(",")
        deadline = time.monotonic() + 300 if initializing_release else None
        previous = None
        while True:
            alarms = self.cw.describe_alarms(AlarmNames=names)["MetricAlarms"]
            states = {alarm["AlarmName"]: alarm["StateValue"] for alarm in alarms}
            pending = {name: states.get(name, "missing") for name in names if states.get(name) != "OK"}
            if not pending:
                return
            details = ", ".join(f"{name}={state}" for name, state in pending.items())
            require(deadline is not None and time.monotonic() < deadline, f"CloudWatch gate failed ({details})")
            if pending != previous:
                print(f"Waiting for CloudWatch alarms to return to OK ({details})", flush=True)
                previous = pending
            self.capacity()
            smoke(self.env["ALB_URL"], initializing_release)
            time.sleep(15)

    def update(self, node, key, initial=False, recovering=False):
        if self.fleet:
            if not initial:
                self.capacity(node if recovering else None)
                if not recovering:
                    self.alarms()
            params = {"TargetGroupArn": self.tg, "Targets": [{"Id": node}]}
            self.alb.deregister_targets(**params)
            wait_for(lambda: node not in self.targets(), 390, "ALB drain timeout")
            if not initial:
                self.capacity(node)
        self.command(node, key, "apply")
        if self.fleet:
            self.alb.register_targets(**params)
            wait_for(lambda: self.targets().get(node) == "healthy", 240, "Target failed health checks")
        if not recovering:
            smoke(self.env["ALB_URL"])

    def deploy(self, old, new):
        key = new["key"]
        if self.fleet:
            if old:
                self.capacity()
                self.alarms()
            else:
                require(self.env.get("INITIALIZE") == "true" and "healthy" not in self.targets().values(),
                        "Explicit initialization requires an empty fleet")
            db, = boto3.client("rds").describe_db_instances(DBInstanceIdentifier=self.env["DB_IDENTIFIER"])["DBInstances"]
            require(db["BackupRetentionPeriod"] > 0 and db.get("LatestRestorableTime"), "RDS PITR unavailable")
            self.check_reserve()
        if self.env.get("OPERATION") != "rollback":
            self.command(self.nodes[0], key, "migrate")
        if self.fleet and old:
            for node in self.nodes:
                self.command(node, old["key"], "check")
            smoke(self.env["ALB_URL"], old["release"])
        changed = []
        try:
            for node in self.nodes:
                if self.fleet and old:
                    self.capacity()
                changed.append(node)
                self.update(node, key, initial=not old)
            smoke(self.env["ALB_URL"], new["release"], checkout=self.stage == "staging")
            if self.fleet:
                if self.stage == "staging" and not old:
                    # ALB target health is checked directly before CloudWatch has evaluated the new data.
                    self.alarms(initializing_release=new["release"])
                deadline = time.monotonic() + max(120, int(self.env.get("OBSERVE_SECONDS") or 180))
                while True:
                    self.capacity()
                    self.alarms()
                    smoke(self.env["ALB_URL"], new["release"])
                    if time.monotonic() >= deadline:
                        break
                    time.sleep(15)
                for node in self.nodes:
                    self.command(node, key, "check")
                self.capacity()
        except UncertainCommand:
            raise
        except Exception:
            try:
                if old:
                    print(f"Restoring {old['release']} from {old['key']}", flush=True)
                    for node in reversed(changed):
                        self.update(node, old["key"], recovering=True)
                    smoke(self.env["ALB_URL"], old["release"])
                elif self.fleet:
                    # Initialization was admitted only when there were zero healthy targets.
                    for node in changed:
                        self.alb.deregister_targets(TargetGroupArn=self.tg, Targets=[{"Id": node}])
            except Exception as exc:
                raise UncertainCommand("Recovery incomplete. Reconcile fleet before releasing lock") from exc
            raise

    def run_locked(self):
        old = self.read(self.stable, optional=True)
        if self.env.get("OPERATION") == "seed":
            require(self.stage in {"dev", "staging"}, "Seed-only is available on dev and staging")
            require(old and old.get("environment") == self.stage, f"Deploy a stable {self.stage} release before seeding")
            key = old.get("key")
            require(isinstance(key, str) and re.fullmatch(rf"{self.stage}/runs/[0-9]+-[0-9]+\.json", key)
                    and self.read(key) == old, f"Stable {self.stage} release does not match its run manifest")
            validate_build(old, old["release"], self.env["ECR_REPOSITORY_PREFIX"], self.stage)
            smoke(self.env["ALB_URL"], old["release"])
            node = self.members()[0] if self.stage == "staging" else self.env["EC2_INSTANCE_ID"]
            self.command(node, key, "seed")
            return
        new = self.choose(old)
        new.update(environment=self.stage, workflow_run_id=self.env["GITHUB_RUN_ID"], deployment=self.run,
                   key=f"{self.stage}/runs/{self.run}.json", previous=old["key"] if old else None,
                   actor=self.env["GITHUB_ACTOR"], drill=self.env.get("PRODUCTION_DRILL_EVIDENCE", ""))
        print(f"Candidate {new['release']} rollback {new['previous']}", flush=True)
        self.nodes = self.members() if self.fleet else [self.env["EC2_INSTANCE_ID"]]
        self.put(new["key"], new)
        self.deploy(old, new)
        try:
            self.put(self.stable, new, replace=True)
        except Exception as exc:
            raise UncertainCommand("Verify stable pointer and fleet before releasing lock") from exc
        print(f"Stable {new['release']} {new['key']}", flush=True)

    def execute(self):
        lock = f"{self.stage}/inflight.json"
        self.put(lock, {"run": self.run})
        try:
            self.run_locked()
        except UncertainCommand:
            # Leave the durable lock for operator reconciliation, also on runner termination.
            raise
        except Exception:
            self.s3.delete_object(Bucket=self.bucket, Key=lock)
            raise
        self.s3.delete_object(Bucket=self.bucket, Key=lock)


if __name__ == "__main__":
    Rollout(os.environ).execute()
