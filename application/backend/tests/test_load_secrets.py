import json
import os
from unittest.mock import Mock, call, patch

import pytest

import load_secrets


@pytest.fixture
def secrets(monkeypatch):
    client = Mock()
    monkeypatch.setattr(load_secrets.boto3, "client", Mock(return_value=client))
    monkeypatch.setattr(load_secrets.sys, "argv", ["load_secrets.py", "python", "-m", "orderly.migrate"])
    monkeypatch.setattr(load_secrets.os, "execvp", Mock())
    with patch.dict(os.environ, {
        "APP_CONFIG_SECRET_ID": "app-config",
        "APP_CONFIG_SECRET_VERSION": "config-version",
        "AWS_DEFAULT_REGION": "ap-southeast-1",
    }, clear=True):
        yield client


@pytest.fixture
def config():
    return {
        "AWS_DEFAULT_REGION": "ap-southeast-1",
        "APP_SECRET_ID": "database",
        "MEDIA_BUCKET": "test-media",
        "REDIS_URL": "rediss://cache:6379/0",
        "APP_PORT": "80",
        "COOKIE_SECURE": "false",
        "SEED_DEMO_DATA": "true",
        "AWS_ACCESS_KEY_ID": "ignored",
    }


@pytest.mark.parametrize("override,expected", [("", "true"), ("false", "false"), ("true", "true")])
def test_loads_pinned_config_and_current_db_secret(secrets, config, override, expected):
    os.environ["SEED_DEMO_DATA"] = override
    if override == "true":
        config["SEED_DEMO_DATA"] = "false"
    secrets.get_secret_value.side_effect = [
        {"SecretString": json.dumps(config)},
        {"SecretString": json.dumps({"database_url": "postgresql://db/orderly"})},
    ]
    load_secrets.main()

    assert secrets.get_secret_value.call_args_list == [
        call(SecretId="app-config", VersionId="config-version"),
        call(SecretId="database"),
    ]
    assert os.environ["DATABASE_URL"] == "postgresql://db/orderly"
    assert os.environ["SEED_DEMO_DATA"] == expected
    assert os.environ["S3_REGION"] == "ap-southeast-1"
    for field in ("MEDIA_BUCKET", "REDIS_URL", "COOKIE_SECURE"):
        assert os.environ[field] == config[field]
    assert "AWS_ACCESS_KEY_ID" not in os.environ
    load_secrets.os.execvp.assert_called_once_with("python", ["python", "-m", "orderly.migrate"])


@pytest.mark.parametrize("field", ["APP_SECRET_ID", "REDIS_URL", "COOKIE_SECURE", "SEED_DEMO_DATA"])
def test_rejects_bad_settings_without_logging_values(secrets, config, field):
    config[field] = "private\ninvalid"
    secrets.get_secret_value.return_value = {"SecretString": json.dumps(config)}
    with pytest.raises(SystemExit, match=field) as error:
        load_secrets.main()
    assert "private" not in str(error.value)
    secrets.get_secret_value.assert_called_once()
    load_secrets.os.execvp.assert_not_called()


def test_local_compose_needs_no_aws(secrets):
    del os.environ["APP_CONFIG_SECRET_ID"]
    os.environ["DATABASE_URL"] = "postgresql://local/orderly"
    load_secrets.main()
    load_secrets.boto3.client.assert_not_called()
    load_secrets.os.execvp.assert_called_once()


@pytest.mark.parametrize("override,setting", [("true", "false"), ("false", "true")])
def test_production_forbids_demo_data(secrets, config, override, setting):
    os.environ.update(APP_ENV="production", SEED_DEMO_DATA=override)
    config.update(SEED_DEMO_DATA=setting, COOKIE_SECURE="true")
    secrets.get_secret_value.return_value = {"SecretString": json.dumps(config)}
    with pytest.raises(SystemExit, match="SEED_DEMO_DATA"):
        load_secrets.main()
    load_secrets.os.execvp.assert_not_called()


@pytest.mark.parametrize(
    "allow_http,cookie_secure,accepted",
    [(None, "true", True), (None, "false", False),
     ("true", "false", True), ("true", "true", False)],
)
def test_production_cookie_matches_alb_protocol(secrets, config, allow_http, cookie_secure, accepted):
    os.environ["APP_ENV"] = "production"
    config.update(SEED_DEMO_DATA="false", COOKIE_SECURE=cookie_secure)
    if allow_http is not None:
        config["ALLOW_HTTP"] = allow_http
    secrets.get_secret_value.side_effect = [
        {"SecretString": json.dumps(config)},
        {"SecretString": json.dumps({"database_url": "postgresql://db/orderly"})},
    ]

    if accepted:
        load_secrets.main()
        assert os.environ["COOKIE_SECURE"] == cookie_secure
        load_secrets.os.execvp.assert_called_once()
    else:
        with pytest.raises(SystemExit, match="COOKIE_SECURE"):
            load_secrets.main()
        load_secrets.os.execvp.assert_not_called()
