import asyncio
from pathlib import Path
from unittest.mock import AsyncMock
from uuid import uuid4

import psycopg

from conftest import login

from orderly import db
from orderly.config import settings
from orderly.deps import COOKIE
from orderly.routers.orders import _event_stream


def register(client, phone):
    account = {"email": f"{uuid4().hex}@example.com", "password": "OriginalPassword123",
               "full_name": "Recovery Test", "phone": phone}
    response = client.post("/api/auth/register", json=account)
    assert response.status_code == 201
    return account, response.json()


def create_code(client, account):
    response = client.post("/api/auth/recovery-code", json={
        "current_password": account["password"],
    })
    assert response.status_code == 200
    assert response.headers["Cache-Control"] == "no-store"
    return response.json()["code"]


def reset(client, phone, code, ip="192.0.2.10"):
    return client.post("/api/auth/reset-password", json={
        "phone": phone, "code": code, "password": "ReplacementPassword123",
    }, headers={"X-Forwarded-For": ip})


def test_saved_code_resets_password_and_ends_sessions(client):
    account, _ = register(client, "090 123 4578")
    original_token = client.cookies.get(COOKIE)
    rejected = client.post("/api/auth/recovery-code", json={"phone": account["phone"], "current_password": "wrong"})
    assert rejected.status_code == 400
    assert client.get("/api/auth/recovery-code").json()["has_code"] is False
    code = create_code(client, account)
    row = db.fetch_one("SELECT recovery_code_digest FROM users WHERE email = %s", (account["email"],))
    assert len(row["recovery_code_digest"]) == 64
    assert row["recovery_code_digest"] != code
    assert client.get("/api/auth/recovery-code").json() == {"phone": "+84901234578", "has_code": True}

    user = login(client, account["email"], account["password"])
    second_token = client.cookies.get(COOKIE)
    request = AsyncMock()
    request.is_disconnected.return_value = False
    request.headers = {"authorization": f"Bearer {second_token}"}
    stream = _event_stream(request, user=user).body_iterator

    async def next_event():
        async with asyncio.timeout(3):
            async for chunk in stream:
                if chunk.startswith("event:"):
                    return chunk

    try:
        assert client.portal.call(next_event).startswith("event: access")
        client.cookies.clear()
        assert client.post("/api/auth/recovery-code", json={
            "phone": account["phone"], "current_password": account["password"],
        }).status_code == 401
        wrong_code = reset(client, "+84901234578", "0" * 32)
        wrong_phone = reset(client, "0901234579", code)
        assert wrong_code.status_code == wrong_phone.status_code == 400
        assert wrong_code.json() == wrong_phone.json()
        assert reset(client, "+84 90 123 4578", code.replace("-", "").lower()).status_code == 204
        assert client.portal.call(next_event).startswith("event: session.ended")
    finally:
        client.portal.call(stream.aclose)

    assert reset(client, account["phone"], code).status_code == 400
    for token in (original_token, second_token):
        assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"}).status_code == 401
    assert client.post("/api/auth/login", json={"email": account["email"], "password": account["password"]}).status_code == 401
    login(client, account["email"], "ReplacementPassword123")
    assert client.get("/api/auth/recovery-code").json() == {"phone": "+84901234578", "has_code": False}


def test_replacing_code_and_account_without_login_phone(client):
    phone = "+12025550102"
    first, _ = register(client, phone)
    old_code = create_code(client, first)
    new_code = create_code(client, first)
    second, _ = register(client, phone)
    assert client.get("/api/auth/recovery-code").json() == {"phone": None, "has_code": False}
    assert client.post("/api/auth/recovery-code", json={
        "phone": phone, "current_password": second["password"],
    }).status_code == 409

    assert reset(client, phone, old_code).status_code == 400
    assert reset(client, phone, new_code).status_code == 204
    login(client, second["email"], second["password"])
    assert client.get("/api/auth/recovery-code").json()["has_code"] is False


def test_changing_login_phone_revokes_old_codes(client):
    old_phone, new_phone = "+12025550124", "+12025550125"
    account, _ = register(client, old_phone)
    old_code = create_code(client, account)
    login_phone = "/api/auth/login-phone"
    assert client.put(login_phone, json={"phone": old_phone, "current_password": account["password"]}).status_code == 200
    assert client.get("/api/auth/recovery-code").json() == {"phone": old_phone, "has_code": True}

    assert client.put(login_phone, json={"phone": new_phone, "current_password": account["password"]}).status_code == 200
    assert client.get("/api/auth/recovery-code").json() == {"phone": new_phone, "has_code": False}
    assert client.post("/api/auth/recovery-code", json={
        "phone": old_phone, "current_password": account["password"],
    }).status_code == 400
    ip = "192.0.2.11"
    assert reset(client, old_phone, old_code, ip).status_code == 400
    assert reset(client, new_phone, old_code, ip).status_code == 400

    new_code = create_code(client, account)
    assert reset(client, old_phone, new_code, ip).status_code == 400
    assert reset(client, new_phone, new_code, ip).status_code == 204


def test_migration_clears_recovery_codes_for_other_numbers():
    migration = Path(__file__).resolve().parents[1] / "migrations/20261224_user_recovery_login_phone.sql"
    schema = "recovery_test_" + uuid4().hex
    with psycopg.connect(settings.database_url) as conn:
        conn.execute(f"CREATE SCHEMA {schema}")
        conn.execute(f"SET LOCAL search_path = {schema}")
        conn.execute(
            """CREATE TABLE users (
                id integer PRIMARY KEY, login_phone text, recovery_phone text, recovery_code_digest text,
                CONSTRAINT users_recovery_code_requires_phone
                    CHECK (recovery_code_digest IS NULL OR recovery_phone IS NOT NULL)
            )"""
        )
        conn.execute(
            """INSERT INTO users VALUES
                (1, '+12025550114', '+12025550114', 'matching'),
                (2, '+12025550115', '+12025550116', 'stale'),
                (3, NULL, '+12025550117', 'unassigned')"""
        )
        conn.execute(migration.read_text())
        assert conn.execute(
            "SELECT recovery_phone, recovery_code_digest FROM users ORDER BY id"
        ).fetchall() == [("+12025550114", "matching"), (None, None), (None, None)]
        conn.execute("UPDATE users SET login_phone = '+12025550118' WHERE id = 1")
        assert conn.execute(
            "SELECT recovery_phone, recovery_code_digest FROM users WHERE id = 1"
        ).fetchone() == (None, None)
        conn.rollback()
