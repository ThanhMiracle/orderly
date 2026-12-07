from uuid import uuid4

from conftest import login


def send(client, thread_id, body, client_id=None):
    return client.post(f"/api/chat/threads/{thread_id}/messages", json={"body": body, "client_id": client_id or uuid4().hex})


def test_general_and_order_chats_with_all_roles(client):
    customer = login(client, "khach@orderly.vn", "Khach@123")
    order = client.post("/api/orders", json={"store_id": 1, "items": [{"item_id": 1, "quantity": 1}]})
    assert order.status_code == 201
    code = order.json()["code"]
    general = client.post("/api/chat/general", json={}).json()["id"]
    order_chat = client.post(f"/api/chat/orders/{code}").json()["id"]
    assert general != order_chat

    client_id = uuid4().hex
    first = send(client, general, "  Xin chào\nQuán mở tới mấy giờ?  ", client_id)
    assert first.status_code == 201
    assert first.json()["body"] == "Xin chào\nQuán mở tới mấy giờ?"
    assert send(client, general, first.json()["body"], client_id).json() == first.json()
    assert send(client, general, "Different message", client_id).status_code == 409
    assert send(client, general, "  ").status_code == 422
    assert send(client, general, "\x00").status_code == 422
    assert send(client, general, "a" * 2001).status_code == 422
    assert send(client, order_chat, "Xin làm ít đá").status_code == 201

    login(client, "staff@orderly.vn", "Staff@123")
    assert customer["id"] in {row["id"] for row in client.get("/api/chat/customers").json()}
    assert client.post("/api/chat/general", json={"customer_id": customer["id"]}).json()["id"] == general
    assert client.post(f"/api/chat/orders/{code}").json()["id"] == order_chat
    assert send(client, order_chat, "Đã rõ").json()["sender_role"] == "staff"

    login(client, "admin@orderly.vn", "Admin@123")
    assert send(client, general, "Quán đóng lúc 22 giờ").json()["sender_role"] == "admin"

    login(client, "khach@orderly.vn", "Khach@123")
    inbox = {thread["id"]: thread for thread in client.get("/api/chat/threads").json()}
    assert inbox[general]["order_code"] is None
    assert inbox[order_chat]["order_code"] == code
    history = client.get(f"/api/chat/threads/{general}").json()["messages"]
    assert [msg["sender_role"] for msg in history] == ["customer", "admin"]
    assert client.get(f"/api/chat/threads/{general}?after={first.json()['id']}").json()["messages"] == history[1:]

    email = f"other-{uuid4().hex}@example.com"
    created = client.post("/api/auth/register", json={"email": email, "password": "Password1!", "full_name": "Other Customer"})
    assert created.status_code == 201
    assert client.get("/api/chat/threads").json() == []
    assert client.get("/api/chat/customers").status_code == 403
    assert client.get(f"/api/chat/threads/{general}").status_code == 404
    assert send(client, order_chat, "Not my order").status_code == 404
    assert client.post(f"/api/chat/orders/{code}").status_code == 404
    assert client.post("/api/chat/general", json={"customer_id": customer["id"]}).status_code == 403
    client.post("/api/auth/logout")
    assert client.get("/api/chat/threads").status_code == 401


def test_chat_history_paginates_without_losing_messages(client):
    email = f"history-{uuid4().hex}@example.com"
    created = client.post("/api/auth/register", json={"email": email, "password": "Password1!", "full_name": "Chat History"})
    assert created.status_code == 201
    thread_id = client.post("/api/chat/general", json={}).json()["id"]
    path = f"/api/chat/threads/{thread_id}"
    ids = [send(client, thread_id, str(number)).json()["id"] for number in range(52)]

    recent = client.get(path).json()
    assert recent["has_more"]
    assert [message["id"] for message in recent["messages"]] == ids[2:]
    older = client.get(f"{path}?before={ids[2]}").json()
    assert not older["has_more"]
    assert [message["id"] for message in older["messages"]] == ids[:2]
    catchup = client.get(f"{path}?after=0").json()
    assert catchup["has_more"]
    assert [message["id"] for message in catchup["messages"]] == ids[:50]
    remaining = client.get(f"{path}?after={ids[49]}").json()
    assert not remaining["has_more"]
    assert [message["id"] for message in remaining["messages"]] == ids[50:]


def test_unread_messages_are_counted_per_conversation_and_reader(client):
    email = f"unread-{uuid4().hex}@example.com"
    password = "Password1!"
    customer = client.post("/api/auth/register", json={"email": email, "password": password, "full_name": "Chat Reader"})
    assert customer.status_code == 201
    general = client.post("/api/chat/general", json={}).json()["id"]
    order = client.post("/api/orders", json={"store_id": 1, "items": [{"item_id": 1, "quantity": 1}]}).json()
    order_chat = client.post(f"/api/chat/orders/{order['code']}").json()["id"]
    assert send(client, general, "Tin của khách").status_code == 201
    assert client.get("/api/chat/unread").json()["count"] == 0

    login(client, "staff@orderly.vn", "Staff@123")
    first = send(client, general, "Trả lời đầu tiên").json()["id"]
    second = send(client, general, "Trả lời tiếp theo").json()["id"]
    order_message = send(client, order_chat, "Tin về đơn").json()["id"]

    login(client, email, password)
    read_general = f"/api/chat/threads/{general}/read"
    assert client.get("/api/chat/unread").json()["count"] == 3
    assert client.post(read_general, json={"message_id": order_message}).status_code == 404
    assert client.post(read_general, json={"message_id": first}).status_code == 204
    assert client.get("/api/chat/unread").json()["count"] == 2
    assert client.post(read_general, json={"message_id": second}).status_code == 204
    assert client.post(read_general, json={"message_id": first}).status_code == 204
    assert client.get("/api/chat/unread").json()["count"] == 1
    assert client.post(f"/api/chat/threads/{order_chat}/read", json={"message_id": order_message}).status_code == 204
    assert client.get("/api/chat/unread").json()["count"] == 0

    login(client, "khach@orderly.vn", "Khach@123")
    assert client.post(read_general, json={"message_id": second}).status_code == 404
