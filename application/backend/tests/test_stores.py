"""Branch management, staff assignment and isolation between pickup locations."""
import asyncio
from unittest.mock import AsyncMock
from uuid import uuid4

from conftest import login

from orderly.deps import COOKIE
from orderly.routers.orders import _event_stream

STORE = {"name": "Orderly Bến Thành", "address": "55 Lê Lợi", "open_hours": "06:30 - 22:00"}


def admin(client):
    return login(client, "admin@orderly.vn", "Admin@123")


def order(client, store_id):
    r = client.post("/api/orders", json={"store_id": store_id, "items": [{"item_id": 1, "quantity": 1}]})
    assert r.status_code == 201
    return r.json()


def test_manage_stores_and_checkout(client):
    path = "/api/admin/stores"
    client.post("/api/auth/logout")
    assert client.post(path, json=STORE).status_code == 401
    for email, password in (("khach@orderly.vn", "Khach@123"), ("staff@orderly.vn", "Staff@123")):
        login(client, email, password)
        assert client.post(path, json=STORE).status_code == 403
        assert client.patch(path + "/1", json={"address": "new"}).status_code == 403

    admin(client)
    for invalid in ({"name": "  "}, {"address": "  "}, {"open_hours": "25:12 - 26:59"}):
        assert client.post(path, json={**STORE, **invalid}).status_code == 422
    created = client.post(path, json={**STORE, "name": "  " + STORE["name"]})
    assert created.status_code == 201
    store = created.json()
    assert store == {**STORE, "id": store["id"]}
    assert client.post(path, json={**STORE, "name": STORE["name"].lower()}).status_code == 409

    edit = f"{path}/{store['id']}"
    assert client.patch(edit, json={"address": "  "}).status_code == 422
    assert client.patch(edit, json={"address": "X", "name": "Y"}).status_code == 422
    assert client.patch(path + "/99999", json={"address": "X"}).status_code == 404
    moved = {**store, "address": "99 Lê Lợi"}
    assert client.patch(edit, json={"address": " 99 Lê Lợi "}).json() == moved
    assert moved in client.get("/api/stores").json()
    login(client, "khach@orderly.vn", "Khach@123")
    ticket = order(client, store["id"])
    assert ticket["store"]["address"] == moved["address"]
    admin(client)
    assert ticket["code"] in {o["code"] for o in client.get("/api/staff/orders").json()}


def test_delete_store_preserves_orders_and_unassigns_staff(client):
    employee = client.post("/api/auth/register", json={
        "email": f"closing-{uuid4().hex}@example.com", "password": "Password1!", "full_name": "Barista",
    }).json()
    admin(client)
    store = client.post("/api/admin/stores", json={**STORE, "name": "Orderly Chi nhánh đóng"}).json()
    path = f"/api/admin/stores/{store['id']}"
    assignment = f"/api/admin/users/{employee['id']}/store"
    assert client.patch(f"/api/admin/users/{employee['id']}/role", json={"role": "staff"}).status_code == 200
    assert client.patch(assignment, json={"store_id": store["id"]}).status_code == 200

    login(client, "khach@orderly.vn", "Khach@123")
    ticket = order(client, store["id"])
    assert client.delete(path).status_code == 403
    client.post("/api/auth/logout")
    assert client.delete(path).status_code == 401

    admin(client)
    assert client.delete(path).status_code == 409
    assert store in client.get("/api/stores").json()
    status_path = f"/api/staff/orders/{ticket['code']}/status"
    for status in ("preparing", "ready"):
        assert client.post(status_path, json={"status": status}).status_code == 200
        assert client.delete(path).status_code == 409
    assert client.post(status_path, json={"status": "completed"}).status_code == 200
    assert client.delete(path).status_code == 204
    assert client.delete(path).status_code == 404
    assert client.patch(assignment, json={"store_id": store["id"]}).status_code == 404
    assert store not in client.get("/api/stores").json()

    login(client, employee["email"], "Password1!")
    assert client.get("/api/auth/me").json()["store_id"] is None
    assert client.get("/api/staff/orders").status_code == 403
    login(client, "khach@orderly.vn", "Khach@123")
    saved = client.get(f"/api/orders/{ticket['code']}").json()
    assert saved["status"] == "completed"
    assert saved["store"] == {key: store[key] for key in ("id", "name", "address")}
    checkout = client.post("/api/orders", json={
        "store_id": store["id"], "items": [{"item_id": 1, "quantity": 1}],
    })
    assert checkout.status_code == 400


def test_assignment_scopes_orders_chat_and_live_events(client):
    email = f"employee-{uuid4().hex}@example.com"
    password = "Password1!"
    employee = client.post("/api/auth/register", json={
        "email": email, "password": password, "full_name": "New Staff",
    }).json()
    path = f"/api/admin/users/{employee['id']}"
    assert client.patch(path + "/store", json={"store_id": 2}).status_code == 403
    admin(client)
    assert client.patch(path + "/store", json={"store_id": 2}).status_code == 404
    assert client.patch(path + "/role", json={"role": "staff"}).json()["store_id"] is None
    login(client, email, password)
    assert client.get("/api/staff/orders").status_code == 403
    assert client.patch(path + "/store", json={"store_id": 1}).status_code == 403
    admin(client)
    assert client.patch(path + "/store", json={"store_id": 99999}).status_code == 404
    assert client.patch(path + "/store", json={"store_id": 2}).json()["store_id"] == 2
    users = client.get("/api/admin/users").json()
    assert next(u for u in users if u["id"] == employee["id"])["store_id"] == 2

    customer = login(client, "khach@orderly.vn", "Khach@123")
    other, local = order(client, 1), order(client, 2)
    other_code, code = other["code"], local["code"]
    thread = client.post(f"/api/chat/orders/{other_code}").json()["id"]
    chat = f"/api/chat/threads/{thread}"
    message = {"body": "Kiểm tra", "client_id": uuid4().hex}
    assert client.post(chat + "/messages", json=message).status_code == 201

    staff = login(client, email, password)
    assert staff["store_id"] == client.get("/api/auth/me").json()["store_id"] == 2
    tickets = client.get("/api/staff/orders").json()
    assert all(o["store_id"] == 2 for o in tickets)
    assert code in {o["code"] for o in tickets}
    assert client.get("/api/staff/orders?store_id=1").status_code == 403
    assert client.get(f"/api/orders/{other_code}").status_code == 404
    assert client.post(f"/api/staff/orders/{other_code}/status", json={"status": "preparing"}).status_code == 404
    assert client.post(f"/api/chat/orders/{other_code}").status_code == 404
    assert thread not in {t["id"] for t in client.get("/api/chat/threads").json()}
    assert client.get(chat).status_code == 404
    assert client.post(chat + "/messages", json=message).status_code == 404
    unread = client.get("/api/chat/unread").json()["count"]

    # Use the app's event loop because TestClient buffers streaming HTTP bodies.
    request = AsyncMock()
    request.is_disconnected.return_value = False
    request.headers = {"authorization": f"Bearer {client.cookies.get(COOKIE)}"}
    stream = _event_stream(request, user=staff).body_iterator

    async def next_event():
        async with asyncio.timeout(3):
            async for chunk in stream:
                if chunk.startswith("event:"):
                    return chunk

    try:
        assert client.portal.call(next_event).startswith("event: access")
        login(client, customer["email"], "Khach@123")
        assert client.post(chat + "/messages", json={**message, "client_id": uuid4().hex}).status_code == 201
        order(client, 1)
        visible = order(client, 2)
        event = client.portal.call(next_event)
        assert event.startswith("event: order.created") and visible["code"] in event
        login(client, email, password)
        assert client.get("/api/chat/unread").json()["count"] == unread
        assert client.post(f"/api/staff/orders/{code}/status", json={"status": "preparing"}).status_code == 200
        assert code in client.portal.call(next_event)
        admin(client)
        assert client.patch(path + "/store", json={"store_id": 1}).status_code == 200
        assert client.portal.call(next_event) is None
    finally:
        client.portal.call(stream.aclose)

    login(client, email, password)
    assert client.get(chat).status_code == 200
    assert client.get(f"/api/orders/{code}").status_code == 404
    assert client.get(f"/api/orders/{other_code}").status_code == 200
    admin(client)
    assert client.patch(path + "/store", json={"store_id": None}).json()["store_id"] is None
    assert client.patch(path + "/store", json={"store_id": 1}).status_code == 200
    assert client.patch(path + "/role", json={"role": "customer"}).json()["store_id"] is None
