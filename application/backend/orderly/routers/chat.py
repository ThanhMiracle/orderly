from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Path, Query
from pydantic import BaseModel, Field, StringConstraints

from .. import db
from ..cache import publish_chat_event
from ..deps import current_user, staff_only
from .orders import get_order_for_user

router = APIRouter(prefix="/api/chat", tags=["chat"])

PAGE_SIZE = 50
MAX_ID = 2**63 - 1
ThreadId = Annotated[int, Path(gt=0, le=MAX_ID)]
THREAD_FIELDS = "t.id, t.customer_id, u.full_name AS customer_name, o.code AS order_code, o.store_id"
THREAD_TABLES = ("chat_threads t JOIN users u ON u.id = t.customer_id AND u.deleted_at IS NULL"
                 " LEFT JOIN orders o ON o.id = t.order_id")
# General support has no branch. Order conversations follow the order's store.
THREAD_ACCESS = """(t.customer_id = %(id)s OR %(role)s = 'admin'
    OR (%(role)s = 'staff' AND %(store_id)s::int IS NOT NULL
        AND (t.order_id IS NULL OR o.store_id = %(store_id)s)))"""
MESSAGE_FIELDS = "id, sender_id, sender_role, body, created_at"


class GeneralIn(BaseModel):
    customer_id: int | None = Field(default=None, gt=0, le=MAX_ID)


class MessageIn(BaseModel):
    client_id: UUID
    body: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=2000, pattern=r"^[^\x00]+$")]


class ReadPositionIn(BaseModel):
    message_id: int = Field(gt=0, le=MAX_ID)


def _get_thread(c, thread_id: int, user: dict, *, lock: bool = False) -> dict:
    sql = f"SELECT {THREAD_FIELDS} FROM {THREAD_TABLES} WHERE t.id = %(thread_id)s AND {THREAD_ACCESS}"
    if lock:
        sql += " FOR NO KEY UPDATE OF t"
    thread = c.execute(sql, {**user, "thread_id": thread_id}).fetchone()
    if thread is None:
        raise HTTPException(404, "Không tìm thấy cuộc trò chuyện")
    return thread


@router.get("/unread")
def unread_count(user: dict = Depends(current_user)):
    return db.fetch_one(
        f"SELECT count(*) AS count FROM {THREAD_TABLES}"
        " LEFT JOIN chat_read_positions p ON p.thread_id = t.id AND p.user_id = %(id)s"
        " JOIN chat_messages m ON m.thread_id = t.id AND m.id > coalesce(p.message_id, 0)"
        f" WHERE m.sender_id IS DISTINCT FROM %(id)s AND {THREAD_ACCESS}", user,
    )


@router.get("/threads")
def list_threads(user: dict = Depends(current_user)):
    return db.fetch_all(
        f"SELECT {THREAD_FIELDS}, latest.body AS preview, latest.created_at AS last_message_at"
        f" FROM {THREAD_TABLES}"
        " JOIN LATERAL (SELECT id, body, created_at FROM chat_messages WHERE thread_id = t.id ORDER BY id DESC LIMIT 1) latest ON true"
        f" WHERE {THREAD_ACCESS} ORDER BY latest.id DESC", user,
    )


@router.get("/customers", dependencies=[Depends(staff_only)])
def list_customers(q: str = Query(default="", max_length=120, pattern=r"^[^\x00]*$")):
    return db.fetch_all(
        "SELECT id, full_name FROM users WHERE role = 'customer' AND deleted_at IS NULL"
        " AND strpos(lower(full_name), lower(%s)) > 0"
        " ORDER BY full_name, id LIMIT 20",
        (q.strip(),),
    )


@router.post("/general")
def open_general_chat(body: GeneralIn, user: dict = Depends(current_user)):
    if user["role"] == "customer":
        if body.customer_id is not None and body.customer_id != user["id"]:
            raise HTTPException(403, "Bạn không có quyền mở cuộc trò chuyện này")
        customer_id = user["id"]
    else:
        staff_only(user)
        if body.customer_id is None:
            raise HTTPException(422, "Hãy chọn khách hàng")
        customer_id = body.customer_id

    with db.conn() as c:
        customer = c.execute(
            "SELECT id FROM users WHERE id = %s AND role = 'customer' AND deleted_at IS NULL FOR SHARE",
            (customer_id,),
        ).fetchone()
        if customer is None:
            raise HTTPException(404, "Không tìm thấy khách hàng")
        c.execute(
            "INSERT INTO chat_threads (customer_id) VALUES (%s)"
            " ON CONFLICT (customer_id) WHERE order_id IS NULL DO NOTHING",
            (customer_id,),
        )
        return c.execute("SELECT id FROM chat_threads WHERE customer_id = %s AND order_id IS NULL", (customer_id,)).fetchone()


@router.post("/orders/{code}")
def open_order_chat(code: str, user: dict = Depends(current_user)):
    order = get_order_for_user(code, user)
    if order["user_id"] is None:
        raise HTTPException(404, "Đơn khách không có cuộc trò chuyện")
    with db.conn() as c:
        if not c.execute(
            "SELECT id FROM users WHERE id = %s AND deleted_at IS NULL FOR SHARE", (order["user_id"],)
        ).fetchone():
            raise HTTPException(404, "Tài khoản đã bị xóa")
        c.execute(
            "INSERT INTO chat_threads (customer_id, order_id) VALUES (%s, %s) ON CONFLICT (order_id) DO NOTHING",
            (order["user_id"], order["id"]),
        )
        return c.execute("SELECT id FROM chat_threads WHERE order_id = %s", (order["id"],)).fetchone()


@router.get("/threads/{thread_id}")
def get_messages(
    thread_id: ThreadId,
    before: int | None = Query(default=None, gt=0, le=MAX_ID),
    after: int | None = Query(default=None, ge=0, le=MAX_ID),
    user: dict = Depends(current_user),
):
    if before is not None and after is not None:
        raise HTTPException(422, "Chỉ dùng một mốc tin nhắn")
    sql = (
        "SELECT m.id, m.sender_id, m.sender_role, m.body, m.created_at,"
        " coalesce(u.full_name, 'Người dùng đã xóa') AS sender_name"
        " FROM chat_messages m LEFT JOIN users u ON u.id = m.sender_id WHERE m.thread_id = %s"
    )
    params = [thread_id]
    if after is not None:
        sql += " AND m.id > %s ORDER BY m.id"
        params.append(after)
    else:
        if before is not None:
            sql += " AND m.id < %s"
            params.append(before)
        sql += " ORDER BY m.id DESC"
    with db.conn() as c:
        thread = _get_thread(c, thread_id, user)
        rows = c.execute(sql + " LIMIT %s", (*params, PAGE_SIZE + 1)).fetchall()
    messages = rows[:PAGE_SIZE]
    if after is None:
        messages.reverse()
    return {"thread": thread, "messages": messages, "has_more": len(rows) > PAGE_SIZE}


@router.post("/threads/{thread_id}/read", status_code=204)
def mark_thread_read(thread_id: ThreadId, body: ReadPositionIn, user: dict = Depends(current_user)):
    with db.conn() as c, c.transaction():
        _lock_chat_sender(c, user["id"])
        _get_thread(c, thread_id, user)
        message = c.execute(
            "SELECT id FROM chat_messages WHERE thread_id = %s AND id = %s", (thread_id, body.message_id),
        ).fetchone()
        if message is None:
            raise HTTPException(404, "Không tìm thấy tin nhắn")
        changed = c.execute(
            "INSERT INTO chat_read_positions (user_id, thread_id, message_id) VALUES (%s, %s, %s)"
            " ON CONFLICT (user_id, thread_id) DO UPDATE SET message_id = EXCLUDED.message_id"
            " WHERE chat_read_positions.message_id < EXCLUDED.message_id RETURNING message_id",
            (user["id"], thread_id, body.message_id),
        ).fetchone()
    if changed:
        publish_chat_event({"reader_id": user["id"]})


def _lock_chat_sender(c, user_id: int) -> None:
    # Acquire the user lock before touching chat rows that deletion may update.
    if not c.execute(
        "SELECT id FROM users WHERE id = %s AND deleted_at IS NULL FOR KEY SHARE", (user_id,),
    ).fetchone():
        raise HTTPException(401, "Tài khoản đã bị xóa")


@router.post("/threads/{thread_id}/messages", status_code=201)
def send_message(thread_id: ThreadId, body: MessageIn, user: dict = Depends(current_user)):
    with db.conn() as c, c.transaction():
        _lock_chat_sender(c, user["id"])
        # Serialize inserts within a thread so a newer cursor always includes earlier commits.
        thread = _get_thread(c, thread_id, user, lock=True)
        row = c.execute(
            "INSERT INTO chat_messages (thread_id, sender_id, sender_role, client_id, body)"
            " VALUES (%s,%s,%s,%s,%s) ON CONFLICT (thread_id, sender_id, client_id) DO NOTHING"
            f" RETURNING {MESSAGE_FIELDS}",
            (thread_id, user["id"], user["role"], body.client_id, body.body),
        ).fetchone()
        inserted = row is not None
        if not inserted:
            row = c.execute(
                f"SELECT {MESSAGE_FIELDS} FROM chat_messages WHERE thread_id = %s AND sender_id = %s AND client_id = %s",
                (thread_id, user["id"], body.client_id),
            ).fetchone()
            if row["body"] != body.body:
                raise HTTPException(409, "Mã tin nhắn đã được dùng")
    if inserted:
        publish_chat_event({"thread_id": thread_id, "customer_id": thread["customer_id"],
                            "sender_id": user["id"], "store_id": thread["store_id"]})
    return {**row, "sender_name": user["full_name"]}
