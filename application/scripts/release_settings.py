"""Check the destination before publishing or deploying images."""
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


def check_repository(ecr, uri):
    name = uri.split("/", 1)[1]
    repo, = ecr.describe_repositories(repositoryNames=[name])["repositories"]
    if repo["repositoryUri"] != uri or repo["imageTagMutability"] != "IMMUTABLE":
        raise ValueError("Unexpected registry or mutable ECR repository")


def image_digest(ecr, uri, tag):
    name = uri.split("/", 1)[1]
    image, = ecr.describe_images(repositoryName=name, imageIds=[{"imageTag": tag}])["imageDetails"]
    digest = image["imageDigest"]
    if not re.fullmatch(r"sha256:[a-f0-9]{64}", digest):
        raise ValueError("ECR did not return a valid image digest")
    return f"{uri}@{digest}"


if __name__ == "__main__":
    check_destination(os.environ)
