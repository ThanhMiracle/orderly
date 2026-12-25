from pathlib import Path
from uuid import uuid4

import psycopg

from orderly.config import settings


def register(client, phone, password):
    email = f"{uuid4().hex}@example.com"
    result = client.post("/api/auth/register", json={
        "email": email, "phone": phone, "password": password, "full_name": "Phone Login",
    })
    assert result.status_code == 201
    return result.json()


def test_login_by_email_or_normalized_phone(client):
    password = "PhonePassword123"
    user = register(client, "090 123-4568", password)
    assert user["login_phone"] == "+84901234568"

    for credentials in (
        {"email": user["email"].upper()},
        {"identifier": user["email"]},
        {"identifier": "+84 (90) 123-4568"},
        {"phone": "0901234568"},
    ):
        client.post("/api/auth/logout")
        login = client.post("/api/auth/login", json={**credentials, "password": password})
        assert login.status_code == 200
        assert login.json()["id"] == client.get("/api/auth/me").json()["id"] == user["id"]

    client.post("/api/auth/logout")
    wrong_password = client.post("/api/auth/login", json={"identifier": "0901234568", "password": "wrong"})
    unknown_phone = client.post("/api/auth/login", json={"identifier": "0901234569", "password": password})
    assert wrong_password.status_code == unknown_phone.status_code == 401
    assert wrong_password.json() == unknown_phone.json()
    assert client.get("/api/auth/me").status_code == 401


def test_shared_contact_and_reauthenticated_login_phone_update(client):
    phone = "+12025550115"
    first = register(client, phone, "FirstPassword123")
    assert first["login_phone"] == phone
    second = register(client, phone, "SecondPassword123")
    assert second["login_phone"] is None
    assert client.post("/api/auth/login", json={"identifier": phone, "password": "SecondPassword123"}).status_code == 401
    assert client.post("/api/auth/login", json={"email": second["email"], "password": "SecondPassword123"}).status_code == 200

    path = "/api/auth/login-phone"
    assert client.put(path, json={"phone": phone, "current_password": "SecondPassword123"}).status_code == 409
    new_phone = "+12025550116"
    assert client.put(path, json={"phone": new_phone, "current_password": "wrong"}).status_code == 400
    assert client.put(path, json={"phone": new_phone, "current_password": "SecondPassword123"}).json() == {
        "login_phone": new_phone,
    }
    assert client.get(path).json() == {"login_phone": new_phone}
    client.post("/api/auth/logout")
    assert client.put(path, json={"phone": new_phone, "current_password": "SecondPassword123"}).status_code == 401
    assert client.post("/api/auth/login", json={"identifier": new_phone, "password": "SecondPassword123"}).json()["id"] == second["id"]


def test_backfill_only_assigns_valid_unshared_numbers():
    migration = Path(__file__).resolve().parents[1] / "migrations/20261224_user_login_phone.sql"
    with psycopg.connect(settings.database_url) as conn:
        conn.execute("CREATE TEMP TABLE users (id BIGINT PRIMARY KEY, phone TEXT, deleted_at TIMESTAMPTZ)")
        conn.execute(
            """INSERT INTO users VALUES
               (1, '090 123-4568', NULL),
               (2, '+84 (90) 123-4568', NULL),
               (3, '091.222.3333', NULL),
               (4, '090 111 2222', now()),
               (5, 'unknown', NULL),
               (6, '090 111 2222', NULL)"""
        )
        conn.execute(migration.read_text())
        result = conn.execute("SELECT id, login_phone FROM users ORDER BY id").fetchall()
        assert result == [(1, None), (2, None), (3, "+84912223333"), (4, None), (5, None), (6, "+84901112222")]
