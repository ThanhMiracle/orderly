from uuid import uuid4

from conftest import login
from orderly import db


def test_only_another_admin_can_delete_an_account(client):
    admin = login(client, "admin@orderly.vn", "Admin@123")
    path = f"/api/admin/users/{admin['id']}"
    assert client.delete(path).status_code == 403
    client.post("/api/auth/logout")
    assert client.delete(path).status_code == 401
    for email, password in (("staff@orderly.vn", "Staff@123"), ("khach@orderly.vn", "Khach@123")):
        login(client, email, password)
        assert client.delete(path).status_code == 403


def test_delete_customer_keeps_history_and_revokes_all_sessions(client):
    account = {"email": f"remove-{uuid4().hex}@example.com", "password": "Password1!",
               "full_name": "Test Deletion", "phone": "0901234567"}
    user = client.post("/api/auth/register", json=account).json()
    first = client.cookies["orderly_session"]
    login(client, account["email"], account["password"])
    second = client.cookies["orderly_session"]
    assert client.put("/api/me/favorites/1").status_code == 204
    thread_id = client.post("/api/chat/general", json={}).json()["id"]
    message = client.post(f"/api/chat/threads/{thread_id}/messages", json={
        "client_id": str(uuid4()), "body": "Cần hỗ trợ",
    }).json()
    ticket = client.post("/api/orders", json={"store_id": 1, "items": [{"item_id": 1, "quantity": 1}]}).json()
    path = f"/api/admin/users/{user['id']}"
    login(client, "admin@orderly.vn", "Admin@123")
    before = client.get("/api/admin/stats").json()["customers"]
    assert client.delete(path).status_code == 409
    assert client.get("/api/admin/users", params={"q": account["email"]}).json()[0]["id"] == user["id"]
    for status in ("preparing", "ready", "completed"):
        res = client.post(f"/api/staff/orders/{ticket['code']}/status", json={"status": status})
        assert res.status_code == 200
    login(client, account["email"], account["password"])
    assert client.post("/api/menu/items/1/reviews", json={"rating": 5, "comment": account["email"]}).status_code == 201
    login(client, "admin@orderly.vn", "Admin@123")

    assert client.delete(path).status_code == 204
    assert client.delete(path).status_code == 404
    assert client.get("/api/admin/users", params={"q": account["email"]}).json() == []
    assert client.patch(path + "/role", json={"role": "staff"}).status_code == 404
    assert client.get("/api/admin/stats").json()["customers"] == before - 1
    saved_order = client.get(f"/api/orders/{ticket['code']}").json()
    assert saved_order["status"] == "completed"
    assert saved_order["user_id"] is None and saved_order["account_deleted"] is True
    assert client.get(f"/api/chat/threads/{thread_id}").status_code == 404
    saved_message = db.fetch_one("SELECT sender_id, body FROM chat_messages WHERE id = %s", (message["id"],))
    assert saved_message == {"sender_id": None, "body": "Cần hỗ trợ"}
    reviews = client.get("/api/menu/items/1").json()["reviews"]
    review = next(review for review in reviews if review["comment"] == account["email"])
    assert review["full_name"] == "Người dùng đã xóa"
    assert client.post("/api/chat/general", json={"customer_id": user["id"]}).status_code == 404
    assert not db.fetch_one("SELECT 1 FROM favorites WHERE user_id = %s", (user["id"],))
    assert db.fetch_one("SELECT id FROM users WHERE id = %s", (user["id"],)) is None
    for token in (first, second):
        assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"}).status_code == 401
    assert client.post("/api/auth/login", json=account).status_code == 401
    fresh = client.post("/api/auth/register", json=account).json()
    assert fresh["id"] != user["id"] and fresh["points"] == 0
    assert client.get("/api/orders").json() == []
    assert client.get("/api/auth/me", headers={"Authorization": f"Bearer {first}"}).status_code == 401


def test_delete_assigned_employee(client):
    employee = client.post("/api/auth/register", json={
        "email": f"staff-{uuid4().hex}@example.com", "password": "Password1!", "full_name": "Barista",
    }).json()
    token = client.cookies["orderly_session"]
    login(client, "admin@orderly.vn", "Admin@123")
    path = f"/api/admin/users/{employee['id']}"
    assert client.patch(path + "/role", json={"role": "staff"}).status_code == 200
    assert client.patch(path + "/store", json={"store_id": 1}).status_code == 200
    assert client.delete(path).status_code == 204
    assert client.patch(path + "/store", json={"store_id": 2}).status_code == 404
    assert client.get("/api/staff/orders", headers={"Authorization": f"Bearer {token}"}).status_code == 401
    assert db.fetch_one("SELECT id FROM users WHERE id = %s", (employee["id"],)) is None
