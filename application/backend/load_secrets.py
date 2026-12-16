"""Load EC2 application settings and database credentials before starting the backend."""

import json
import os
import sys

import boto3
from botocore.exceptions import BotoCoreError, ClientError


def read_secret(client, secret_id: str, label: str, version: str = "") -> dict:
    params = {"SecretId": secret_id}
    if version:
        params["VersionId"] = version
    try:
        response = client.get_secret_value(**params)
    except ClientError as exc:
        code = exc.response["Error"]["Code"]
        raise SystemExit(f"Failed to load the {label} secret from AWS ({code}).") from None
    except BotoCoreError as exc:
        raise SystemExit(f"Failed to load the {label} secret from AWS ({type(exc).__name__}).") from None

    try:
        secret = json.loads(response.get("SecretString", ""))
    except (TypeError, ValueError):
        raise SystemExit(f"The {label} secret must be a JSON object.") from None
    if not isinstance(secret, dict):
        raise SystemExit(f"The {label} secret must be a JSON object.")
    return secret


def apply_config(config: dict) -> None:
    # Only these settings may enter the backend process environment.
    fields = ("AWS_DEFAULT_REGION", "APP_SECRET_ID", "MEDIA_BUCKET", "REDIS_URL",
              "COOKIE_SECURE", "SEED_DEMO_DATA")
    for field in fields:
        value = config.get(field)
        if not isinstance(value, str) or not value.strip() or any(c in value for c in "\r\n\0"):
            raise SystemExit(f"Invalid or missing application setting: {field}")
    if config["AWS_DEFAULT_REGION"] != os.environ.get("AWS_DEFAULT_REGION"):
        raise SystemExit("Application region must match the deployment region.")
    for field in ("COOKIE_SECURE", "SEED_DEMO_DATA"):
        if config[field] not in ("true", "false"):
            raise SystemExit(f"{field} must be true or false.")

    # Manual deployments and rollback can override the secret's seed default.
    seed = os.environ.get("SEED_DEMO_DATA") or config["SEED_DEMO_DATA"]
    if seed not in ("true", "false"):
        raise SystemExit("SEED_DEMO_DATA override must be true or false.")
    if os.getenv("APP_ENV") == "production":
        if seed != "false" or config["SEED_DEMO_DATA"] != "false":
            raise SystemExit("SEED_DEMO_DATA is forbidden in production.")
        allow_http = config.get("ALLOW_HTTP", "false")
        if allow_http not in ("true", "false"):
            raise SystemExit("ALLOW_HTTP must be true or false.")
        expected_cookie_secure = "false" if allow_http == "true" else "true"
        if config["COOKIE_SECURE"] != expected_cookie_secure:
            raise SystemExit("COOKIE_SECURE must match the configured ALB protocol.")
    os.environ.update({field: config[field] for field in fields})
    os.environ["SEED_DEMO_DATA"] = seed
    os.environ["S3_REGION"] = config["AWS_DEFAULT_REGION"]


def main() -> None:
    command = sys.argv[1:]
    if not command:
        raise SystemExit("A backend command is required.")

    if os.getenv("APP_ENV") == "production" and os.getenv("SEED_DEMO_DATA", "false") != "false":
        raise SystemExit("SEED_DEMO_DATA is forbidden in production.")

    config_id = os.environ.get("APP_CONFIG_SECRET_ID")
    if config_id or os.environ.get("APP_SECRET_ID"):
        if os.environ.get("DATABASE_URL"):
            raise SystemExit("Unset DATABASE_URL when using Secrets Manager.")

        try:
            client = boto3.client("secretsmanager")
        except BotoCoreError as exc:
            raise SystemExit(f"Failed to initialize Secrets Manager ({type(exc).__name__}).") from None

        if config_id:
            version = os.environ.get("APP_CONFIG_SECRET_VERSION", "")
            apply_config(read_secret(client, config_id, "application", version))
        secret = read_secret(client, os.environ["APP_SECRET_ID"], "database")
        url = secret.get("database_url")
        if not isinstance(url, str) or not url.startswith(("postgresql://", "postgres://")) or "\0" in url:
            raise SystemExit("The database_url field must contain a PostgreSQL connection URL.")

        os.environ["DATABASE_URL"] = url

    os.execvp(command[0], command)


if __name__ == "__main__":
    main()
