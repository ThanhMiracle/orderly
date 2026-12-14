"""Load database credentials before starting a backend container command."""

import json
import os
import sys


def main() -> None:
    command = sys.argv[1:]
    if not command:
        raise SystemExit("A backend command is required.")

    if secret_id := os.environ.get("APP_SECRET_ID"):
        if os.environ.get("DATABASE_URL"):
            raise SystemExit("Unset DATABASE_URL when using APP_SECRET_ID.")

        import boto3
        from botocore.exceptions import BotoCoreError, ClientError

        try:
            client = boto3.client("secretsmanager")
            response = client.get_secret_value(SecretId=secret_id)
        except ClientError as exc:
            code = exc.response["Error"]["Code"]
            raise SystemExit(f"Failed to load the database secret from AWS ({code}).") from None
        except BotoCoreError as exc:
            raise SystemExit(f"Failed to load the database secret from AWS ({type(exc).__name__}).") from None

        secret_string = response.get("SecretString", "")
        try:
            secret = json.loads(secret_string)
        except json.JSONDecodeError:
            raise SystemExit("The database secret must be a JSON string.") from None
        if not isinstance(secret, dict):
            raise SystemExit("The database secret must be a JSON object.")

        url = secret.get("database_url")
        if not isinstance(url, str) or not url.startswith(("postgresql://", "postgres://")):
            raise SystemExit("The database_url field must contain a PostgreSQL connection URL.")

        os.environ["DATABASE_URL"] = url

    os.execvp(command[0], command)


if __name__ == "__main__":
    main()
