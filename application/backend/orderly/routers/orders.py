import hashlib
import json
import re
import secrets
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from fastapi.responses import StreamingResponse
from pydantic import BaseModel, Field
from starlette.concurrency import run_in_threadpool

from .. import db
from ..cache import ACCESS_CHANNEL, CHAT_CHANNEL, ORDER_CHANNEL, POPULAR_KEY, ar, publish_order_event, r
from ..config import settings
from ..deps import current_user, optional_user, staff_only

router = APIRouter(prefix="/api", tags=["orders"])

SIZE_EXTRA = {"S": -5000, "M": 0, "L": 8000}
ACTIVE = ("pending", "preparing", "ready")
# Allowed status changes. Anything else is a 409.
TRANSITIONS = {
    "pending": {"preparing", "cancelled"},
    "preparing": {"ready", "cancelled"},
    "ready": {"completed"},
}


class LineOptions(BaseModel):
    size: Literal["S", "M", "L"] = "M"
    sugar: Literal["0%", "30%", "50%", "70%", "100%"] = "100%"
    ice: Literal["0%", "50%", "100%"] = "100%"


class LineIn(BaseModel):
    item_id: int
    quantity: int = Field(ge=1, le=20)
    options: LineOptions = LineOptions()


class OrderIn(BaseModel):
    store_id: int
    items: list[LineIn] = Field(min_length=1, max_length=30)
    promo_code: str | None = None
    note: str = Field(default="", max_length=300)
    guest_name: str | None = Field(default=None, max_length=80)
    guest_phone: str | None = Field(default=None, max_length=25)


class PromoIn(BaseModel):
    code: str
    subtotal: int = Field(ge=0)


def _promotion(code: str, subtotal: int, user_id: int) -> tuple[dict, int]:
    promo = db.fetch_one(
        "SELECT * FROM promotions WHERE code = %s AND is_active AND (expires_at IS NULL OR expires_at > now())",
        (code.strip().upper(),),
    )
    if not promo:
        raise HTTPException(400, "Mã giảm giá không tồn tại hoặc đã hết hạn")
    if subtotal < promo["min_subtotal"]:
        raise HTTPException(400, f"Mã này áp dụng cho đơn từ {promo['min_subtotal']:,}đ".replace(",", "."))
    if promo["first_order_only"] and db.fetch_one("SELECT 1 FROM orders WHERE user_id = %s AND status <> 'cancelled' LIMIT 1", (user_id,)):
        raise HTTPException(400, "Mã này chỉ dùng cho đơn đầu tiên")
    discount = subtotal * promo["percent_off"] // 100
    if promo["max_discount"]:
        discount = min(discount, promo["max_discount"])
    return promo, discount


@router.post("/promotions/validate")
def validate_promo(body: PromoIn, user: dict = Depends(current_user)):
    promo, discount = _promotion(body.code, body.subtotal, user["id"])
    return {"code": promo["code"], "description": promo["description"], "discount": discount}


def _order_view(order: dict) -> dict:
    items = db.fetch_all("SELECT item_id, name, unit_price, quantity, options, line_total FROM order_items WHERE order_id = %s ORDER BY id", (order["id"],))
    events = db.fetch_all("SELECT status, created_at FROM order_events WHERE order_id = %s AND status <> 'counted' ORDER BY id", (order["id"],))
    store = db.fetch_one("SELECT id, name, address FROM stores WHERE id = %s", (order["store_id"],))
    return {**order, "items": items, "events": events, "store": store}


ORDER_COLS = (
    "o.id, o.code, o.user_id, o.store_id, o.status, o.subtotal, o.discount, o.total, "
    "o.promo_code, o.note, o.points_earned, o.created_at, o.updated_at, o.guest_name, o.guest_phone, o.account_deleted"
)


def _guest_cookie(code: str) -> str:
    return f"orderly_guest_{code}"


def _guest_contact(body: OrderIn) -> tuple[str, str]:
    name = (body.guest_name or "").strip()
    if not name or "\0" in name:
        raise HTTPException(422, "Vui lòng nhập họ tên")
    phone = (body.guest_phone or "").strip()
    digits = re.sub(r"[^0-9]", "", phone)
    if not re.fullmatch(r"\+?[0-9 ().-]+", phone) or not 7 <= len(digits) <= 15:
        raise HTTPException(422, "Vui lòng nhập số điện thoại hợp lệ")
    return name, f"+{digits}" if phone.startswith("+") else digits


@router.post("/orders", status_code=201)
def create_order(body: OrderIn, response: Response, user: dict | None = Depends(optional_user)):
    user_id = user["id"] if user else None
    guest_name, guest_phone, guest_token, guest_token_hash = None, None, None, None
    if user_id is None:
        guest_name, guest_phone = _guest_contact(body)
        guest_token = secrets.token_urlsafe(32)
        guest_token_hash = hashlib.sha256(guest_token.encode()).hexdigest()
    ids = list({line.item_id for line in body.items})
    menu = {m["id"]: m for m in db.fetch_all("SELECT id, name, price, is_available FROM menu_items WHERE id = ANY(%s)", (ids,))}
    lines = []
    for line in body.items:
        item = menu.get(line.item_id)
        if not item or not item["is_available"]:
            raise HTTPException(400, f"Món #{line.item_id} hiện không bán")
        unit = max(item["price"] + SIZE_EXTRA[line.options.size], 0)
        lines.append((item, line, unit, unit * line.quantity))
    subtotal = sum(x[3] for x in lines)
    promo_code, discount = None, 0
    if body.promo_code:
        if user_id is None:
            raise HTTPException(401, "Đăng nhập để dùng mã giảm giá")
        promo, discount = _promotion(body.promo_code, subtotal, user_id)
        promo_code = promo["code"]
    total = subtotal - discount
    points = total // 10000 if user_id is not None else 0

    # One transaction: the order, its lines, the first event and the points move together or not at all.
    with db.conn() as c, c.transaction():
        if not c.execute(
            "SELECT id FROM stores WHERE id = %s AND is_active FOR SHARE", (body.store_id,)
        ).fetchone():
            raise HTTPException(400, "Chi nhánh này hiện không nhận đơn")
        # Serialize checkout with account deletion, including orders earning zero points.
        if user_id is not None and not c.execute(
            "SELECT id FROM users WHERE id = %s AND deleted_at IS NULL FOR NO KEY UPDATE", (user_id,)
        ).fetchone():
            raise HTTPException(401, "Tài khoản đã bị xóa")
        order = c.execute(
            "INSERT INTO orders (code, user_id, store_id, subtotal, discount, total, promo_code, note, points_earned,"
            " guest_name, guest_phone, guest_token_hash)"
            f" VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s) RETURNING {ORDER_COLS.replace('o.', '')}",
            (f"OD{secrets.token_hex(3).upper()}", user_id, body.store_id, subtotal, discount, total, promo_code,
             body.note.strip(), points, guest_name, guest_phone, guest_token_hash),
        ).fetchone()
        for item, line, unit, line_total in lines:
            c.execute(
                "INSERT INTO order_items (order_id, item_id, name, unit_price, quantity, options, line_total) VALUES (%s,%s,%s,%s,%s,%s,%s)",
                (order["id"], item["id"], item["name"], unit, line.quantity, json.dumps(line.options.model_dump()), line_total),
            )
        c.execute("INSERT INTO order_events (order_id, status, actor_id) VALUES (%s,'pending',%s)", (order["id"], user_id))
        if points:
            c.execute("UPDATE users SET points = points + %s WHERE id = %s", (points, user_id))

    try:
        pipe = r.pipeline()
        for item, line, _, _ in lines:
            pipe.zincrby(POPULAR_KEY, line.quantity, str(item["id"]))
        pipe.execute()
    except Exception:
        pass
    view = _order_view(order)
    publish_order_event({"type": "order.created", "order": view})
    if guest_token:
        response.set_cookie(
            _guest_cookie(order["code"]), guest_token, max_age=settings.session_ttl_seconds,
            httponly=True, secure=settings.cookie_secure, samesite="lax", path="/api/orders",
        )
    return view


@router.get("/orders")
def my_orders(user: dict = Depends(current_user)):
    rows = db.fetch_all(f"SELECT {ORDER_COLS} FROM orders o WHERE o.user_id = %s ORDER BY o.created_at DESC LIMIT 50", (user["id"],))
    return [_order_view(o) for o in rows]


def _get_order(code: str) -> dict:
    order = db.fetch_one(f"SELECT {ORDER_COLS} FROM orders o WHERE o.code = %s", (code.upper(),))
    if not order:
        raise HTTPException(404, "Không tìm thấy đơn")
    return order


def _can_manage(user: dict, store_id: int) -> bool:
    return user["role"] == "admin" or (
        user["role"] == "staff" and user["store_id"] is not None and user["store_id"] == store_id
    )


def get_order_for_user(code: str, user: dict) -> dict:
    order = _get_order(code)
    if order["user_id"] != user["id"] and not _can_manage(user, order["store_id"]):
        raise HTTPException(404, "Không tìm thấy đơn")
    return order


def _owns_order(order: dict, request: Request, user: dict | None) -> bool:
    if order["account_deleted"]:
        return False
    if order["user_id"] is not None:
        return user is not None and order["user_id"] == user["id"]
    token = request.cookies.get(_guest_cookie(order["code"]))
    return bool(token and db.fetch_one(
        "SELECT 1 FROM orders WHERE id = %s AND guest_token_hash = %s",
        (order["id"], hashlib.sha256(token.encode()).hexdigest()),
    ))


@router.get("/orders/{code}")
def order_detail(code: str, request: Request, response: Response, user: dict | None = Depends(optional_user)):
    order = _get_order(code)
    if not (user and _can_manage(user, order["store_id"])) and not _owns_order(order, request, user):
        raise HTTPException(404, "Không tìm thấy đơn")
    response.headers["Cache-Control"] = "private, no-store"
    return _order_view(order)


def change_status(order: dict, new_status: str, actor_id: int | None) -> dict:
    if new_status not in TRANSITIONS.get(order["status"], set()):
        raise HTTPException(409, f"Không thể chuyển đơn từ '{order['status']}' sang '{new_status}'")
    with db.conn() as c, c.transaction():
        # The WHERE on the old status stops two baristas from moving the same order at once.
        updated = c.execute(
            f"UPDATE orders o SET status = %s, updated_at = now() WHERE o.id = %s AND o.status = %s RETURNING {ORDER_COLS}",
            (new_status, order["id"], order["status"]),
        ).fetchone()
        if not updated:
            raise HTTPException(409, "Đơn vừa được người khác cập nhật, tải lại để xem trạng thái mới")
        c.execute("INSERT INTO order_events (order_id, status, actor_id) VALUES (%s,%s,%s)", (order["id"], new_status, actor_id))
        if new_status == "cancelled" and order["points_earned"]:
            c.execute("UPDATE users SET points = greatest(points - %s, 0) WHERE id = %s", (order["points_earned"], order["user_id"]))
    view = _order_view(updated)
    publish_order_event({"type": "order.updated", "order": view})
    return view


@router.post("/orders/{code}/cancel")
def cancel_my_order(code: str, request: Request, user: dict | None = Depends(optional_user)):
    order = _get_order(code)
    if not _owns_order(order, request, user):
        raise HTTPException(404, "Không tìm thấy đơn")
    if order["status"] != "pending":
        raise HTTPException(409, "Quán đã bắt đầu pha, không hủy được nữa")
    return change_status(order, "cancelled", user["id"] if user else None)


class StatusIn(BaseModel):
    status: Literal["preparing", "ready", "completed", "cancelled"]


@router.get("/staff/orders")
def staff_orders(store_id: int | None = None, user: dict = Depends(staff_only)):
    if user["role"] == "staff":
        if store_id is not None and store_id != user["store_id"]:
            raise HTTPException(403, "Bạn không phụ trách chi nhánh này")
        store_id = user["store_id"]
    sql = (
        f"SELECT {ORDER_COLS}, coalesce(o.guest_name, u.full_name) AS customer_name "
        "FROM orders o LEFT JOIN users u ON u.id = o.user_id WHERE o.status = ANY(%s)"
    )
    params: list = [list(ACTIVE)]
    if store_id:
        sql += " AND o.store_id = %s"
        params.append(store_id)
    rows = db.fetch_all(sql + " ORDER BY o.created_at", params)
    return [_order_view(o) for o in rows]


@router.post("/staff/orders/{code}/status")
def staff_set_status(code: str, body: StatusIn, user: dict = Depends(staff_only)):
    order = _get_order(code)
    if not _can_manage(user, order["store_id"]):
        raise HTTPException(404, "Không tìm thấy đơn")
    return change_status(order, body.status, user["id"])


@router.get("/orders/{code}/events")
def guest_order_events(code: str, request: Request):
    order = _get_order(code)
    if not _owns_order(order, request, None):
        raise HTTPException(404, "Không tìm thấy đơn")
    return _event_stream(request, guest_order_id=order["id"])


@router.get("/events")
async def events(request: Request, user: dict = Depends(current_user)):
    return _event_stream(request, user=user)


def _event_stream(request: Request, *, user: dict | None = None, guest_order_id: int | None = None):
    """Server-Sent Events. Every API task subscribes to the same Redis channel, so a change made
    through task A reaches a browser connected to task B."""
    channels = (ORDER_CHANNEL, CHAT_CHANNEL, ACCESS_CHANNEL) if user else (ORDER_CHANNEL,)

    async def access_change() -> str | None:
        if not user:
            return None
        current = await run_in_threadpool(optional_user, request)
        if not current:
            return "session.ended"
        if (current["role"], current["store_id"]) != (user["role"], user["store_id"]):
            return "access.changed"
        return None

    async def stream():
        pubsub = ar.pubsub()
        try:
            await pubsub.subscribe(*channels)
            yield "retry: 3000\n\n"
            if user is None:
                # Let the guest fetch any changes missed before this subscription was ready.
                yield "event: ready\ndata: {}\n\n"
            else:
                access = {"role": user["role"], "store_id": user["store_id"]}
                yield f"event: access\ndata: {json.dumps(access)}\n\n"
            while not await request.is_disconnected():
                msg = await pubsub.get_message(ignore_subscribe_messages=True, timeout=15)
                if msg is None or msg["channel"] == ACCESS_CHANNEL:
                    if msg is not None and int(msg["data"]) != user["id"]:
                        continue
                    change = await access_change()
                    if change == "session.ended":
                        yield "event: session.ended\ndata: {}\n\n"
                    if msg is not None or change is not None:
                        return  # EventSource reconnects with the new assignment.
                    # Comment line every 15 s keeps proxies from closing an idle connection.
                    yield ": ping\n\n"
                    continue
                event = json.loads(msg["data"])
                if user is None:
                    order = event["order"]
                    if order["id"] != guest_order_id or order["user_id"] is not None:
                        continue
                    yield f"event: {event['type']}\ndata: {msg['data']}\n\n"
                    if order["status"] not in ACTIVE:
                        return
                    continue
                event_data = msg["data"]
                if msg["channel"] == CHAT_CHANNEL:
                    if "reader_id" in event:
                        if event["reader_id"] != user["id"]:
                            continue
                        event_type, event_data = "chat.read", "{}"
                    else:
                        assigned = (user["role"] == "staff" and user["store_id"] is not None
                                    and "store_id" in event and event["store_id"] in (None, user["store_id"]))
                        if event["customer_id"] != user["id"] and user["role"] != "admin" and not assigned:
                            continue
                        event_type = "chat.changed"
                else:
                    order = event["order"]
                    if order["user_id"] != user["id"] and not _can_manage(user, order["store_id"]):
                        continue
                    event_type = event["type"]
                # Recheck only eligible deliveries in case a reassignment notice was missed.
                change = await access_change()
                if change == "session.ended":
                    yield "event: session.ended\ndata: {}\n\n"
                if change is not None:
                    return
                yield f"event: {event_type}\ndata: {event_data}\n\n"
        finally:
            await pubsub.aclose()

    return StreamingResponse(stream(), media_type="text/event-stream", headers={"Cache-Control": "private, no-store", "X-Accel-Buffering": "no"})
