import asyncio
import json
import uuid
from unittest.mock import AsyncMock

from conftest import login


def new_customer(client):
    email = f"t{uuid.uuid4().hex[:8]}@example.com"
    res = client.post("/api/auth/register", json={"email": email, "password": "Password1!", "full_name": "Test User"})
    assert res.status_code == 201, res.text
    return email


def test_health_and_ready(client):
    assert client.get("/health").json()["status"] == "ok"
    ready = client.get("/api/ready").json()
    assert ready["checks"] == {"database": "ok", "redis": "ok"}


def test_menu_is_cached_in_redis(client):
    first = client.get("/api/menu")
    second = client.get("/api/menu")
    items = first.json()["items"]
    assert len(items) == 15
    # Seeded photos live in the media bucket like uploads, never in the web build.
    assert all(i["image_url"].startswith("/media/items/") for i in items)
    assert second.headers["X-Cache"] == "HIT"


def test_register_login_logout(client):
    email = new_customer(client)
    assert client.get("/api/auth/me").json()["email"] == email
    client.post("/api/auth/logout")
    assert client.get("/api/auth/me").status_code == 401
    assert client.post("/api/auth/login", json={"email": email, "password": "wrong-password"}).status_code == 401


def test_order_flow_with_first_order_promo(client):
    new_customer(client)
    body = {"store_id": 1, "items": [{"item_id": 1, "quantity": 2, "options": {"size": "L"}}], "promo_code": "chaoban"}
    order = client.post("/api/orders", json=body)
    assert order.status_code == 201, order.text
    o = order.json()
    assert o["subtotal"] == (29000 + 8000) * 2
    assert o["discount"] == 14800  # 20% of 74.000
    assert o["status"] == "pending"
    assert o["points_earned"] == 5
    assert client.get("/api/auth/me").json()["points"] == 5
    # The first-order code cannot be used twice.
    again = client.post("/api/orders", json=body)
    assert again.status_code == 400

    second = client.post("/api/orders", json={**body, "promo_code": None})
    assert second.status_code == 201
    assert second.json()["points_earned"] == 7
    assert client.get("/api/auth/me").json()["points"] == 12
    cancel = f"/api/orders/{second.json()['code']}/cancel"
    assert client.post(cancel).status_code == 200
    assert client.post(cancel).status_code == 409
    assert client.get("/api/auth/me").json()["points"] == 5

    # Staff moves it through the pipeline; skipping a step is rejected.
    login(client, "staff@orderly.vn", "Staff@123")
    code = o["code"]
    assert client.post(f"/api/staff/orders/{code}/status", json={"status": "ready"}).status_code == 409
    for status in ("preparing", "ready", "completed"):
        res = client.post(f"/api/staff/orders/{code}/status", json={"status": status})
        assert res.status_code == 200 and res.json()["status"] == status


def test_guest_checkout_and_tracking(client):
    client.post("/api/auth/logout")
    body = {"store_id": 1, "items": [{"item_id": 1, "quantity": 1}]}
    assert client.post("/api/orders", json=body).status_code == 422
    contact = {"guest_name": "  Nguyễn An  ", "guest_phone": "+84 (912) 345-678"}
    assert client.post("/api/orders", json={**body, **contact, "guest_name": "  "}).status_code == 422
    assert client.post("/api/orders", json={**body, **contact, "guest_phone": "abc 123"}).status_code == 422
    assert client.post("/api/orders", json={**body, **contact, "promo_code": "CHAOBAN"}).status_code == 401

    res = client.post("/api/orders", json={**body, **contact})
    assert res.status_code == 201, res.text
    order = res.json()
    assert order["user_id"] is None
    assert order["points_earned"] == 0
    assert order["total"] == 29000
    assert "guest_token_hash" not in order
    assert "HttpOnly" in res.headers["set-cookie"]
    assert client.get("/api/auth/me").status_code == 401
    assert client.get("/api/orders").status_code == 401

    path = f"/api/orders/{order['code']}"
    assert client.get(path.lower()).json()["status"] == "pending"
    assert client.get(path, headers={"Cookie": ""}).status_code == 404
    assert client.get(f"{path}/events", headers={"Cookie": ""}).status_code == 404
    assert client.get("/api/events").status_code == 401
    assert client.post(f"{path}/cancel", headers={"Cookie": ""}).status_code == 404

    another = client.post("/api/orders", json={**body, **contact}).json()
    cancelled = client.post(f"/api/orders/{another['code']}/cancel")
    assert cancelled.status_code == 200 and cancelled.json()["status"] == "cancelled"
    assert client.get(path).status_code == 200

    login(client, "staff@orderly.vn", "Staff@123")
    ticket = next(o for o in client.get("/api/staff/orders?store_id=1").json() if o["code"] == order["code"])
    assert ticket["customer_name"] == "Nguyễn An"
    assert ticket["guest_phone"] == "+84912345678"
    assert client.post(f"/api/chat/orders/{order['code']}").status_code == 404
    prepared = client.post(f"/api/staff/orders/{order['code']}/status", json={"status": "preparing"})
    assert prepared.status_code == 200
    client.post("/api/auth/logout")
    assert client.get(path).json()["status"] == "preparing"
    assert client.post(f"{path}/cancel").status_code == 409


def test_guest_stream_only_shows_its_own_order(client):
    from orderly.routers.orders import guest_order_events

    client.post("/api/auth/logout")
    body = {"store_id": 1, "items": [{"item_id": 1, "quantity": 1}], "guest_name": "An", "guest_phone": "0901234567"}
    code, other = [client.post("/api/orders", json=body).json()["code"] for _ in range(2)]
    cookie = f"orderly_guest_{code}"
    wrong_cookie = f"{cookie}={client.cookies[f'orderly_guest_{other}']}"
    assert client.get(f"/api/orders/{code}/events", headers={"Cookie": wrong_cookie}).status_code == 404

    # TestClient buffers streaming responses. Read the iterator on the app's event loop instead.
    request = AsyncMock()
    request.cookies = client.cookies
    request.is_disconnected.return_value = False
    stream = guest_order_events(code, request).body_iterator

    async def next_event():
        async with asyncio.timeout(3):
            async for chunk in stream:
                if chunk.startswith("event:"):
                    return chunk

    try:
        assert client.portal.call(next_event).startswith("event: ready")
        login(client, "staff@orderly.vn", "Staff@123")
        for target in (other, code):
            res = client.post(f"/api/staff/orders/{target}/status", json={"status": "preparing"})
            assert res.status_code == 200
        event, data = client.portal.call(next_event).strip().splitlines()
        assert event == "event: order.updated"
        order = json.loads(data.removeprefix("data: "))["order"]
        assert order["code"] == code and order["status"] == "preparing"
        assert "guest_token_hash" not in order
    finally:
        client.portal.call(stream.aclose)


def test_customer_cannot_use_staff_or_admin_api(client):
    new_customer(client)
    assert client.get("/api/staff/orders").status_code == 403
    assert client.patch("/api/staff/items/15/availability", json={"is_available": False}).status_code == 403
    assert client.get("/api/admin/stats").status_code == 403


def test_staff_can_toggle_availability(client):
    login(client, "staff@orderly.vn", "Staff@123")
    assert client.patch("/api/admin/items/15/availability", json={"is_available": False}).status_code == 403
    client.get("/api/menu")

    path = "/api/staff/items/15/availability"
    unavailable = client.patch(path, json={"is_available": False})
    assert unavailable.status_code == 200
    assert unavailable.json()["is_available"] is False
    menu = client.get("/api/menu")
    assert menu.headers["X-Cache"] == "MISS"
    assert next(item for item in menu.json()["items"] if item["id"] == 15)["is_available"] is False

    available = client.patch(path, json={"is_available": True})
    assert available.status_code == 200
    assert available.json()["is_available"] is True


def test_admin_edit_invalidates_menu_cache(client):
    login(client, "admin@orderly.vn", "Admin@123")
    client.get("/api/menu")
    res = client.patch("/api/admin/items/15/availability", json={"is_available": False})
    assert res.status_code == 200
    menu = client.get("/api/menu")
    assert menu.headers["X-Cache"] == "MISS"
    assert next(i for i in menu.json()["items"] if i["id"] == 15)["is_available"] is False
    client.patch("/api/admin/items/15/availability", json={"is_available": True})


def test_login_rate_limit(client, monkeypatch):
    from orderly import config
    from orderly.routers import auth

    monkeypatch.setattr(auth, "settings", config.Settings(login_rate_limit_per_minute=3))
    ip = {"X-Forwarded-For": f"10.9.{uuid.uuid4().int % 250}.1"}
    codes = [client.post("/api/auth/login", json={"email": "x@example.com", "password": "nope"}, headers=ip).status_code for _ in range(5)]
    assert codes[:3] == [401, 401, 401] and codes[3:] == [429, 429]
