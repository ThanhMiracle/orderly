"""One writer per environment. Never start a second SSM command after an ambiguous timeout."""
import base64
import http.cookiejar
import hashlib
import json
import os
from pathlib import Path
import re
import shlex
import socket
import subprocess
import time
import urllib.error
import urllib.parse
import urllib.request

import boto3

from release_history import ReleaseHistory, record
from release_settings import check_destination, check_repository, image_digest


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


def check_alb_dns(url):
    host = urllib.parse.urlsplit(url).hostname
    require(host, "Missing hostname in ALB_URL")
    for attempt in range(4):
        try:
            socket.getaddrinfo(host, None, type=socket.SOCK_STREAM)
            return
        except socket.gaierror as exc:
            if attempt == 3:
                raise RuntimeError(
                    f"Cannot resolve ALB_URL host {host}. Check github_deploy_variables.ALB_URL for this environment."
                ) from exc
            time.sleep(5)


def smoke(url, version=None, checkout=False):
    client = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(http.cookiejar.CookieJar()))

    def request(path, payload=None):
        data = json.dumps(payload).encode() if payload is not None else None
        req = urllib.request.Request(url.rstrip("/") + path, data, {"Content-Type": "application/json"})
        # An order may already exist if the gateway lost the response to a POST.
        for attempt in range(5):
            try:
                with client.open(req, timeout=10) as resp:
                    require(resp.geturl() == req.full_url, "Unexpected redirect")
                    return json.load(resp) if path != "/" else resp.read()
            except urllib.error.HTTPError as exc:
                exc.close()
                if payload is not None or exc.code not in (502, 503, 504):
                    raise
                reason = f"HTTP {exc.code}"
            except urllib.error.URLError as exc:
                if payload is not None or not isinstance(exc.reason, socket.gaierror):
                    raise
                reason = "DNS lookup failed"
            if attempt == 4:
                raise RuntimeError(f"GET {req.full_url} failed after 5 attempts ({reason})")
            print(f"GET {req.full_url}: {reason}. Retrying in 5 seconds.", flush=True)
            time.sleep(5)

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


def build_from_tag(ecr, tag, prefix, stage):
    require(re.fullmatch(r"[a-f0-9]{40}-[0-9]+-[0-9]+", tag), "Invalid release ID")
    sha = tag.split("-")[0]
    build = {"environment": stage, "release": tag, "git_sha": sha}
    for service in ("backend", "web"):
        uri = f"{prefix}-{service}"
        check_repository(ecr, uri)
        build[f"{service}_image"] = image_digest(ecr, uri, tag)

    # Deploy the Compose files and migration history from the image commit, even on a later dispatch.
    def git(*args):
        return subprocess.check_output(["git", *args], cwd=Path(__file__).resolve().parents[2])

    files = ("docker-compose.ec2.yml", "docker-compose.release.yml")
    build["compose"] = {name: git("show", f"{sha}:application/{name}").decode() for name in files}
    build["compose_revision"] = hashlib.sha256("".join(build["compose"].values()).encode()).hexdigest()
    migrations = f"{sha}:application/backend/migrations"
    names = git("ls-tree", "--name-only", "-z", migrations).decode().split("\0")
    build["migrations"] = {
        name: hashlib.sha256(git("show", f"{migrations}/{name}")).hexdigest()
        for name in names if name.endswith(".sql")
    }
    return build


class Rollout:
    def __init__(self, env):
        check_destination(env)
        check_alb_dns(env["ALB_URL"])
        self.ecr = boto3.client("ecr")
        self.env = env
        self.stage = env["APP_ENV"]
        self.fleet = self.stage != "dev"
        self.run = f"{env['GITHUB_RUN_ID']}-{env['GITHUB_RUN_ATTEMPT']}"
        # Run Command does not accept a client token. Do not resend after a lost response.
        from botocore.config import Config
        self.ssm = boto3.client("ssm", config=Config(retries={"total_max_attempts": 1}))
        self.history = ReleaseHistory(self.ssm, env["ECR_REPOSITORY_PREFIX"])
        if self.fleet:
            self.asg = boto3.client("autoscaling")
            self.alb = boto3.client("elbv2")
            self.tg = env["TARGET_GROUP_ARN"]
            self.cw = boto3.client("cloudwatch")

    def build(self, tag):
        return build_from_tag(self.ecr, tag, self.env["ECR_REPOSITORY_PREFIX"], self.stage)

    def deployed(self, nodes, mode):
        # Inspect only identifiers. Never execute Compose supplied by another EC2 instance.
        records = {}
        for node in nodes:
            doc = self.command(node, None, mode)
            if doc is not None:
                records[node] = doc
        if not records:
            return None, []
        first = next(iter(records.values()))
        require(all(record(doc) == record(first) for doc in records.values()), "Inconsistent deployments across EC2 instances")
        if mode == "current" and any(doc.get("tracked") for doc in records.values()) and not self.saved:
            # Local readiness precedes ALB checks. An interrupted first deploy is not a stable release.
            if not self.fleet and not first.get("previous") and self.env.get("OPERATION") == "deploy":
                return None, []
            raise RuntimeError("Missing Parameter Store history. Verify the last rollout before retrying.")
        return self.verified(first), list(records)

    def verified(self, first):
        require(first["environment"] == self.stage, "Unexpected deployment environment")
        require(first["config_secret_id"] == self.env["APP_CONFIG_SECRET_ID"], "Unexpected config secret")
        require(re.fullmatch(r"[a-zA-Z0-9-]{32,64}", first["config_secret_version"]), "Invalid config version")
        require(re.fullmatch(r"[0-9]+-[0-9]+", first["deployment"]), "Invalid deployment ID")
        build = self.build(first["release"])
        for field in ("environment", "backend_image", "web_image", "compose_revision"):
            require(first[field] == build[field], f"Unexpected deployed {field}")
        return dict(build, deployment=first["deployment"], previous=first["previous"], seed="false",
                    config_secret_id=first["config_secret_id"],
                    config_secret_version=first["config_secret_version"])

    def choose(self, old):
        env = self.env
        if env.get("OPERATION") == "rollback":
            require(old and old.get("previous"), "No previous deployment")
            if self.saved:
                build = self.verified(self.saved["previous"])
            else:
                # First run after upgrading an installation with local manifests.
                build, _ = self.deployed(self.active, "previous")
            require(build and build["deployment"] == old["previous"], "Previous deployment unavailable")
            if self.stage == "production" or env.get("RELEASE_TAG"):
                require(build["release"] == env.get("RELEASE_TAG"), "Confirm the previous stable release ID")
            return build
        build = self.build(env["RELEASE_TAG"])
        if old:
            require(old["migrations"].items() <= build["migrations"].items(), "Migration history changed")
        if self.stage == "production":
            require(build["git_sha"] == env["GITHUB_SHA"], "Production release must match the current main commit")
            require(env.get("PRODUCTION_DRILL_EVIDENCE", "").startswith("https://"), "Missing production drill report")
        secret = env["APP_CONFIG_SECRET_ID"]
        versions = boto3.client("secretsmanager").describe_secret(SecretId=secret)["VersionIdsToStages"]
        version, = [k for k, labels in versions.items() if "AWSCURRENT" in labels]
        return dict(build, config_secret_id=secret, config_secret_version=version,
                    seed="false" if self.stage == "production" else env.get("SEED_DEMO_DATA", ""))

    def command(self, node, deployment, mode):
        payload = base64.b64encode(json.dumps(deployment).encode()).decode() if deployment else "-"
        args = [self.env["AWS_REGION"], self.stage, mode, self.env["LOG_GROUP"], payload]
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
            print(f"{node} {mode} SSM {command_id}", flush=True)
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
        if mode in {"current", "previous"}:
            return json.loads(info["StandardOutputContent"])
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

    def drain_initial_fleet(self):
        # ASG registers new hosts before Docker starts. Drain them together while the fleet is empty.
        states = self.targets()
        require("healthy" not in states.values(), "Explicit initialization requires an empty fleet")
        targets = [{"Id": node} for node, state in states.items() if state != "draining"]
        if targets:
            self.alb.deregister_targets(TargetGroupArn=self.tg, Targets=targets)
        wait_for(lambda: not self.targets(), 390, "Initial ALB drain timeout")

    def update(self, node, deployment, initial=False, recovering=False):
        if self.fleet:
            if not initial:
                self.capacity(node if recovering else None)
                if not recovering and self.env.get("OPERATION") != "rollback":
                    self.alarms()
            params = {"TargetGroupArn": self.tg, "Targets": [{"Id": node}]}
            if not initial or recovering:
                self.alb.deregister_targets(**params)
                wait_for(lambda: node not in self.targets(), 390, "ALB drain timeout")
            if not initial:
                self.capacity(node)
        self.command(node, deployment, "apply")
        if self.fleet:
            self.alb.register_targets(**params)
            wait_for(lambda: self.targets().get(node) == "healthy", 240, "Target failed health checks")
        if not initial and not recovering and self.env.get("OPERATION") != "rollback":
            smoke(self.env["ALB_URL"])

    def deploy(self, old, new):
        rollback = self.env.get("OPERATION") == "rollback"
        if self.fleet:
            if old:
                self.capacity()
                if not rollback:
                    self.alarms()
            else:
                require(self.env.get("INITIALIZE") == "true" and "healthy" not in self.targets().values(),
                        "Explicit initialization requires an empty fleet")
            db, = boto3.client("rds").describe_db_instances(DBInstanceIdentifier=self.env["DB_IDENTIFIER"])["DBInstances"]
            require(db["BackupRetentionPeriod"] > 0 and db.get("LatestRestorableTime"), "RDS PITR unavailable")
            self.check_reserve()
        if not rollback:
            self.command(self.nodes[0], new, "migrate")
        if self.fleet and not old:
            self.drain_initial_fleet()
        if self.fleet and old and not rollback:
            for node in self.nodes:
                self.command(node, old, "check")
            smoke(self.env["ALB_URL"], old["release"])
        changed = []
        try:
            for node in self.nodes:
                if self.fleet and old:
                    self.capacity()
                changed.append(node)
                self.update(node, new, initial=not old)
            if self.fleet and not old:
                self.capacity()
            smoke(self.env["ALB_URL"], new["release"], checkout=self.stage == "staging" and not rollback)
            if self.fleet:
                if rollback or (self.stage == "staging" and not old):
                    # Alarms can still reflect the faulty release during recovery.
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
                    self.command(node, new, "check")
                self.capacity()
        except UncertainCommand:
            raise
        except Exception:
            try:
                if old:
                    print(f"Restoring {old['release']}", flush=True)
                    for node in reversed(changed):
                        self.update(node, old, recovering=True)
                    smoke(self.env["ALB_URL"], old["release"])
                elif self.fleet:
                    # Initialization was admitted only when there were zero healthy targets.
                    for node in changed:
                        self.alb.deregister_targets(TargetGroupArn=self.tg, Targets=[{"Id": node}])
            except Exception as exc:
                raise UncertainCommand("Recovery incomplete. Reconcile fleet before retrying") from exc
            raise

    def repair(self, old):
        require(self.fleet and old, "Repair requires a running fleet")
        states = self.targets()
        require(all(states.get(node) == "healthy" for node in self.active), "Unhealthy source instance")
        for node in self.active:
            self.command(node, old, "check")
        if self.active:
            smoke(self.env["ALB_URL"], old["release"])
        for node in self.nodes:
            if node not in self.active:
                require(states.get(node) != "healthy", "Healthy target lacks local deployment information")
                self.update(node, old, initial=True, recovering=True)
        self.capacity()
        smoke(self.env["ALB_URL"], old["release"])

    def execute(self):
        operation = self.env.get("OPERATION", "deploy")
        require(operation in {"deploy", "rollback", "seed", "repair"}, "Invalid operation")
        if operation == "seed":
            require(self.stage in {"dev", "staging"}, "Seed-only is available on dev and staging")
        self.nodes = self.members() if self.fleet else [self.env["EC2_INSTANCE_ID"]]
        history = self.history.read()
        self.saved = history if history and history["stable"] is not None else None
        if self.fleet and operation == "deploy" and self.env.get("INITIALIZE") == "true":
            # A failed first rollout can leave local directories on deregistered nodes.
            # deploy() checks the target group again before running migrations.
            require("healthy" not in self.targets().values(), "Explicit initialization requires an empty fleet")
            require(not self.saved, "A stable deployment exists. Use repair to recover the fleet.")
            old, self.active = None, []
        else:
            old, self.active = self.deployed(self.nodes, "current")
            if self.saved:
                if old:
                    require(record(old) == self.saved["stable"],
                            "EC2 and Parameter Store disagree. Reconcile the last rollout before retrying.")
                else:
                    old = self.verified(self.saved["stable"])
                old["tracked"] = True
        if operation == "seed":
            require(old and self.active, f"Deploy a stable {self.stage} release before seeding")
            smoke(self.env["ALB_URL"], old["release"])
            self.command(self.active[0], old, "seed")
            return
        if operation == "repair":
            self.repair(old)
            return
        new = self.choose(old)
        previous = old
        # A redeploy of the same pair and config should not consume the rollback slot.
        if operation == "deploy" and old and all(old[k] == new[k] for k in ("release", "config_secret_version")):
            if self.saved:
                previous = self.saved["previous"]
            elif old.get("previous"):
                previous, _ = self.deployed(self.active, "previous")
                require(previous and previous["deployment"] == old["previous"], "Previous deployment unavailable")
            else:
                previous = None
        new.update(deployment=self.run, previous=previous["deployment"] if previous else None, tracked=True)
        target = previous["release"] if previous else None
        print(f"Candidate {new['release']} rollback {target}", flush=True)
        if self.fleet and old and len(self.active) < len(self.nodes):
            self.repair(old)
        self.deploy(old, new)
        try:
            self.history.promote(new, previous, create=history is None)
        except Exception as exc:
            raise UncertainCommand(f"Verify {self.history.name} and deployment {self.run} before retrying") from exc
        print(f"Deployed {new['release']}", flush=True)
        if self.env.get("GITHUB_STEP_SUMMARY"):
            with open(self.env["GITHUB_STEP_SUMMARY"], "a") as summary:
                print(f"### {self.stage} {operation}\n\nStable `{new['release']}`\n\n"
                      f"Rollback `{target or 'unavailable'}`", file=summary)


if __name__ == "__main__":
    Rollout(os.environ).execute()
