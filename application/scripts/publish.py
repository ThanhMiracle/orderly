"""Publish the exact local images which passed CI. Commit the pair last."""
import hashlib
import json
import os
import re
from pathlib import Path
import subprocess

import boto3


def publish(ecr, s3, env):
    prefix = env["ECR_REPOSITORY_PREFIX"]
    registry, repository = prefix.split("/", 1)
    tag = env["RELEASE_TAG"]
    manifest = {"release": tag, "git_sha": env["GITHUB_SHA"], "build_run_id": env["GITHUB_RUN_ID"],
                "environment": env["APP_ENV"]}
    files = ["docker-compose.ec2.yml", "docker-compose.release.yml"]
    manifest["compose"] = {name: Path(name).read_text() for name in files}
    manifest["compose_revision"] = hashlib.sha256("".join(manifest["compose"].values()).encode()).hexdigest()
    manifest["migrations"] = {
        path.name: hashlib.sha256(path.read_bytes()).hexdigest()
        for path in sorted(Path("backend/migrations").glob("*.sql"))
    }
    for service in ("backend", "web"):
        name = f"{repository}-{service}"
        repo = ecr.describe_repositories(repositoryNames=[name])["repositories"][0]
        if repo["repositoryUri"] != f"{registry}/{name}" or repo["imageTagMutability"] != "IMMUTABLE":
            raise ValueError("Unexpected registry or mutable ECR repository")
        ref = f"{registry}/{name}:{tag}"
        subprocess.run(["docker", "tag", f"orderly-{service}:{tag}", ref], check=True)
        subprocess.run(["docker", "push", ref], check=True)
        digest = ecr.describe_images(repositoryName=name, imageIds=[{"imageTag": tag}])["imageDetails"][0]["imageDigest"]
        if not re.fullmatch(r"sha256:[a-f0-9]{64}", digest):
            raise ValueError("ECR did not return a valid image digest")
        manifest[f"{service}_image"] = f"{registry}/{name}@{digest}"
    s3.put_object(Bucket=env["RELEASE_BUCKET"], Key=f"builds/{tag}.json",
                  Body=json.dumps(manifest).encode(), IfNoneMatch="*")
    with open(env["GITHUB_STEP_SUMMARY"], "a") as summary:
        print(f"### {manifest['environment']} release `{tag}`\n\n`{manifest['backend_image']}`\n\n`{manifest['web_image']}`", file=summary)


if __name__ == "__main__":
    publish(boto3.client("ecr"), boto3.client("s3"), os.environ)
