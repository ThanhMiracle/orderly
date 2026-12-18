"""Check the destination before logging into ECR or writing a deployment lock."""
import os
import re


def check_destination(env):
    stage = env["APP_ENV"]
    if stage not in ("dev", "staging", "production"):
        raise ValueError("Unknown deployment environment")
    region = env["AWS_REGION"]
    registry, _, repository = env["ECR_REPOSITORY_PREFIX"].partition("/")
    account = registry.split(".")[0]
    if not re.fullmatch(r"[0-9]{12}", account) or registry != f"{account}.dkr.ecr.{region}.amazonaws.com":
        raise ValueError("ECR registry does not match AWS_REGION")
    if not re.fullmatch(r"[a-z0-9-]+-" + stage, repository):
        raise ValueError("ECR repository does not match APP_ENV")
    if env["RELEASE_BUCKET"] != f"{repository}-{account}-{region}-releases":
        raise ValueError("Release bucket does not match the environment's ECR prefix")


if __name__ == "__main__":
    check_destination(os.environ)
