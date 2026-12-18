"""Tests run against a real PostgreSQL and Redis (docker compose or the CI service containers).

DATABASE_URL must point at a throwaway database: the tests reset its schema.
"""
import os

import psycopg
import pytest

os.environ.setdefault("COOKIE_SECURE", "false")
os.environ.setdefault("STORAGE", "local")
os.environ.setdefault("MEDIA_DIR", "/tmp/orderly-media")
os.environ.setdefault("LOGIN_RATE_LIMIT", "1000")


@pytest.fixture(scope="session", autouse=True)
def database():
    from orderly import migrate, seed
    from orderly.cache import r
    from orderly.config import settings

    with psycopg.connect(settings.database_url, autocommit=True) as c:
        c.execute("DROP SCHEMA public CASCADE; CREATE SCHEMA public;")
    r.flushdb()
    migrate.main()
    with pytest.MonkeyPatch.context() as env:
        env.setenv("APP_ENV", "local")
        seed.main()
    yield


@pytest.fixture(scope="session")
def client():
    # One app per test session: the DB pool is opened on startup and cannot be reopened after shutdown.
    from fastapi.testclient import TestClient

    from orderly.main import app

    with TestClient(app) as c:
        yield c


def login(client, email, password):
    res = client.post("/api/auth/login", json={"email": email, "password": password})
    assert res.status_code == 200, res.text
    return res.json()
