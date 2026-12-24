import asyncio
from unittest.mock import AsyncMock
from uuid import uuid4

from conftest import login

from orderly import db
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
        "phone": account["phone"], "current_password": account["password"],
    })
    assert response.status_code == 200
    assert response.headers["Cache-Control"] == "no-store"
    return response.json()["code"]


def reset(client, phone, code):
    return client.post("/api/auth/reset-password", json={
        "phone": phone, "code": code, "password": "ReplacementPassword123",
    })


def test_saved_code_resets_password_and_ends_sessions(client):
    account, _ = register(client, "090 123 4568")
    original_token = client.cookies.get(COOKIE)
    rejected = client.post("/api/auth/recovery-code", json={"phone": account["phone"], "current_password": "wrong"})
    assert rejected.status_code == 400
    assert client.get("/api/auth/recovery-code").json()["has_code"] is False
    code = create_code(client, account)
    row = db.fetch_one("SELECT recovery_code_digest FROM users WHERE email = %s", (account["email"],))
    assert len(row["recovery_code_digest"]) == 64
    assert row["recovery_code_digest"] != code
    assert client.get("/api/auth/recovery-code").json() == {"phone": "+84901234568", "has_code": True}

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
        wrong_code = reset(client, "+84901234568", "0" * 32)
        wrong_phone = reset(client, "0901234569", code)
        assert wrong_code.status_code == wrong_phone.status_code == 400
        assert wrong_code.json() == wrong_phone.json()
        assert reset(client, "+84 90 123 4568", code.replace("-", "").lower()).status_code == 204
        assert client.portal.call(next_event).startswith("event: session.ended")
    finally:
        client.portal.call(stream.aclose)

    assert reset(client, account["phone"], code).status_code == 400
    for token in (original_token, second_token):
        assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"}).status_code == 401
    assert client.post("/api/auth/login", json={"email": account["email"], "password": account["password"]}).status_code == 401
    login(client, account["email"], "ReplacementPassword123")
    assert client.get("/api/auth/recovery-code").json() == {"phone": "+84901234568", "has_code": False}


def test_replacing_code_and_shared_phone(client):
    phone = "+12025550102"
    first, _ = register(client, phone)
    old_code = create_code(client, first)
    new_code = create_code(client, first)
    second, _ = register(client, phone)
    second_code = create_code(client, second)

    assert reset(client, phone, old_code).status_code == 400
    assert reset(client, phone, new_code).status_code == 204
    login(client, second["email"], second["password"])
    assert client.get("/api/auth/recovery-code").json()["has_code"] is True
    assert reset(client, phone, second_code).status_code == 204
