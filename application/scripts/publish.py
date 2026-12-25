"""Push only the two verified images, sharing an immutable ECR tag."""
import os
import subprocess

import boto3

from release_settings import check_destination, check_repository, image_digest


def publish(ecr, env):
    check_destination(env)
    prefix = env["ECR_REPOSITORY_PREFIX"]
    tag = env["RELEASE_TAG"]
    images = []
    for service in ("backend", "web"):
        uri = f"{prefix}-{service}"
        check_repository(ecr, uri)
        ref = f"{uri}:{tag}"
        subprocess.run(["docker", "tag", f"orderly-{service}:{tag}", ref], check=True)
        subprocess.run(["docker", "push", ref], check=True)
        images.append(image_digest(ecr, uri, tag))
    with open(env["GITHUB_STEP_SUMMARY"], "a") as summary:
        print(f"### {env['APP_ENV']} release `{tag}`\n\n`{images[0]}`\n\n`{images[1]}`", file=summary)


if __name__ == "__main__":
    publish(boto3.client("ecr"), os.environ)
