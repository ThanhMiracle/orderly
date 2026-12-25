from datetime import datetime

from fastapi import APIRouter, Depends, File, HTTPException, Query, UploadFile
from pydantic import BaseModel, ConfigDict, Field

from .. import db
from ..cache import publish_access_change
from ..deps import admin_only
from ..seed import SEED_LOCK_NAME, is_seed_email
from ..storage import ALLOWED, MAX_BYTES, save_image
from .menu import ITEM_COLS, invalidate_menu, set_availability
from .orders import ACTIVE

router = APIRouter(prefix="/api/admin", tags=["admin"], dependencies=[Depends(admin_only)])


class StoreAddress(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")
    address: str = Field(min_length=1, max_length=300, pattern=r"^[^\x00]+$")


class StoreIn(StoreAddress):
    name: str = Field(min_length=1, max_length=100, pattern=r"^[^\x00\r\n]+$")
    open_hours: str = Field(pattern=r"^([01]\d|2[0-3]):[0-5]\d - ([01]\d|2[0-3]):[0-5]\d$")


@router.post("/stores", status_code=201)
def create_store(body: StoreIn):
    row = db.fetch_one(
        """INSERT INTO stores (name, address, open_hours) VALUES (%s, %s, %s)
           ON CONFLICT (lower(btrim(name))) WHERE is_active DO NOTHING
           RETURNING id, name, address, open_hours""",
        (body.name, body.address, body.open_hours),
    )
    if not row:
        raise HTTPException(409, "Tên chi nhánh đã tồn tại")
    return row


@router.patch("/stores/{store_id}")
def update_store_address(store_id: int, body: StoreAddress):
    row = db.fetch_one(
        """UPDATE stores SET address = %s WHERE id = %s AND is_active
           RETURNING id, name, address, open_hours""",
        (body.address, store_id),
    )
    if not row:
        raise HTTPException(404, "Không tìm thấy chi nhánh")
    return row


@router.delete("/stores/{store_id}", status_code=204)
def delete_store(store_id: int):
    with db.conn() as c:
        # Checkout and staff assignment hold a shared lock on the same store.
        store = c.execute(
            "SELECT id FROM stores WHERE id = %s AND is_active FOR NO KEY UPDATE", (store_id,)
        ).fetchone()
        if not store:
            raise HTTPException(404, "Không tìm thấy chi nhánh")
        if c.execute(
            "SELECT 1 FROM orders WHERE store_id = %s AND status = ANY(%s) LIMIT 1",
            (store_id, list(ACTIVE)),
        ).fetchone():
            raise HTTPException(409, "Chi nhánh còn đơn đang xử lý. Hãy hoàn tất hoặc hủy các đơn trước khi xóa.")
        c.execute("UPDATE stores SET is_active = false WHERE id = %s", (store_id,))
        unassigned = c.execute(
            "UPDATE users SET store_id = NULL WHERE store_id = %s RETURNING id", (store_id,)
        ).fetchall()
    for user in unassigned:
        publish_access_change(user["id"])


class ItemIn(BaseModel):
    category_id: int
    name: str = Field(min_length=2, max_length=80)
    description: str = Field(default="", max_length=300)
    price: int = Field(ge=0, le=1_000_000)
    image_url: str | None = None
    is_available: bool = True
    is_featured: bool = False
    tags: list[str] = []


@router.get("/items")
def list_items():
    return db.fetch_all(f"SELECT {ITEM_COLS} FROM menu_items ORDER BY category_id, id")


@router.post("/items", status_code=201)
def create_item(body: ItemIn):
    row = db.fetch_one(
        f"INSERT INTO menu_items (category_id, name, description, price, image_url, is_available, is_featured, tags)"
        f" VALUES (%(category_id)s, %(name)s, %(description)s, %(price)s, %(image_url)s, %(is_available)s, %(is_featured)s, %(tags)s)"
        f" RETURNING {ITEM_COLS}", body.model_dump(),
    )
    invalidate_menu()  # cache-aside: the writer deletes the cached copy, the next reader rebuilds it
    return row


@router.put("/items/{item_id}")
def update_item(item_id: int, body: ItemIn):
    row = db.fetch_one(
        "UPDATE menu_items SET category_id=%(category_id)s, name=%(name)s, description=%(description)s, price=%(price)s,"
        " image_url=%(image_url)s, is_available=%(is_available)s, is_featured=%(is_featured)s, tags=%(tags)s, updated_at=now()"
        f" WHERE id=%(id)s RETURNING {ITEM_COLS}", {**body.model_dump(), "id": item_id},
    )
    if not row:
        raise HTTPException(404, "Không tìm thấy món")
    invalidate_menu()
    return row


router.add_api_route("/items/{item_id}/availability", set_availability, methods=["PATCH"])


@router.post("/uploads", status_code=201)
async def upload(file: UploadFile = File(...)):
    if file.content_type not in ALLOWED:
        raise HTTPException(415, "Chỉ nhận ảnh JPG, PNG, WEBP hoặc SVG")
    data = await file.read(MAX_BYTES + 1)
    if len(data) > MAX_BYTES:
        raise HTTPException(413, "Ảnh tối đa 2 MB")
    return {"url": save_image(data, file.content_type)}


@router.get("/categories")
def categories():
    return db.fetch_all("SELECT id, slug, name FROM categories ORDER BY sort, id")


class PromotionIn(BaseModel):
    code: str = Field(min_length=3, max_length=20, pattern=r"^[A-Za-z0-9]+$")
    description: str = Field(min_length=3, max_length=120)
    percent_off: int = Field(ge=1, le=100)
    max_discount: int = Field(default=0, ge=0)
    min_subtotal: int = Field(default=0, ge=0)
    first_order_only: bool = False
    is_active: bool = True
    expires_at: datetime | None = None


@router.get("/promotions")
def promotions():
    return db.fetch_all(
        "SELECT p.*, (SELECT count(*) FROM orders o WHERE o.promo_code = p.code)::int AS used FROM promotions p ORDER BY is_active DESC, code"
    )


@router.put("/promotions/{code}")
def upsert_promotion(code: str, body: PromotionIn):
    data = {**body.model_dump(), "code": code.upper()}
    return db.fetch_one(
        "INSERT INTO promotions (code, description, percent_off, max_discount, min_subtotal, first_order_only, is_active, expires_at)"
        " VALUES (%(code)s, %(description)s, %(percent_off)s, %(max_discount)s, %(min_subtotal)s, %(first_order_only)s, %(is_active)s, %(expires_at)s)"
        " ON CONFLICT (code) DO UPDATE SET description=EXCLUDED.description, percent_off=EXCLUDED.percent_off,"
        " max_discount=EXCLUDED.max_discount, min_subtotal=EXCLUDED.min_subtotal, first_order_only=EXCLUDED.first_order_only,"
        " is_active=EXCLUDED.is_active, expires_at=EXCLUDED.expires_at RETURNING *", data,
    )


@router.get("/stats")
def stats(days: int = 14):
    days = max(1, min(days, 90))
    # daily_sales is written by the worker, so the dashboard never scans the orders table.
    daily = db.fetch_all(
        "SELECT d::date AS day, coalesce(sum(s.orders), 0)::int AS orders, coalesce(sum(s.revenue), 0)::bigint AS revenue"
        " FROM generate_series(current_date - (%s - 1) * interval '1 day', current_date, interval '1 day') d"
        " LEFT JOIN daily_sales s ON s.day = d::date GROUP BY d ORDER BY d", (days,),
    )
    by_store = db.fetch_all(
        "SELECT st.name, coalesce(sum(s.orders), 0)::int AS orders, coalesce(sum(s.revenue), 0)::bigint AS revenue"
        " FROM stores st LEFT JOIN daily_sales s ON s.store_id = st.id AND s.day > current_date - %s"
        " GROUP BY st.id ORDER BY revenue DESC", (days,),
    )
    top = db.fetch_all(
        "SELECT oi.name, sum(oi.quantity)::int AS qty, sum(oi.line_total)::bigint AS revenue FROM order_items oi"
        " JOIN orders o ON o.id = oi.order_id WHERE o.status <> 'cancelled' AND o.created_at > now() - %s * interval '1 day'"
        " GROUP BY oi.name ORDER BY qty DESC LIMIT 5", (days,),
    )
    live = db.fetch_one(
        "SELECT count(*) FILTER (WHERE status = 'pending')::int AS pending, count(*) FILTER (WHERE status = 'preparing')::int AS preparing,"
        " count(*) FILTER (WHERE status = 'ready')::int AS ready FROM orders WHERE status IN ('pending','preparing','ready')"
    )
    customers = db.fetch_one(
        "SELECT count(*)::int AS n FROM users WHERE role = 'customer' AND deleted_at IS NULL"
    )["n"]
    total_orders = sum(d["orders"] for d in daily)
    total_revenue = sum(d["revenue"] for d in daily)
    return {
        "daily": daily, "by_store": by_store, "top_items": top, "live": live, "customers": customers,
        "total_orders": total_orders, "total_revenue": total_revenue,
        "avg_ticket": total_revenue // total_orders if total_orders else 0,
    }


@router.get("/users")
def users(q: str = Query(default="", max_length=254, pattern=r"^[^\x00]*$")):
    return db.fetch_all(
        """WITH matches AS (
               SELECT id, email, full_name, role, store_id, points, created_at FROM users
               WHERE deleted_at IS NULL AND strpos(lower(email || ' ' || full_name), lower(%s)) > 0
           )
           SELECT u.*, (SELECT count(*)::int FROM orders WHERE user_id = u.id) AS orders
           FROM matches u WHERE role = 'staff' OR id IN (SELECT id FROM matches ORDER BY created_at DESC LIMIT 200)
           ORDER BY (role = 'staff') DESC, created_at DESC""",
        (q.strip(),),
    )


def _lock_user_change(c, admin_id: int, user_id: int) -> dict:
    # Lock in ID order so two admins cannot simultaneously remove each other's access.
    rows = c.execute(
        """SELECT id, role, email FROM users WHERE id IN (%s, %s) AND deleted_at IS NULL
           ORDER BY id FOR UPDATE""", (admin_id, user_id),
    ).fetchall()
    accounts = {row["id"]: row for row in rows}
    if admin_id not in accounts or accounts[admin_id]["role"] != "admin":
        raise HTTPException(403, "Bạn không còn quyền quản lý")
    if user_id not in accounts:
        raise HTTPException(404, "Không tìm thấy người dùng")
    return accounts[user_id]


@router.delete("/users/{user_id}", status_code=204)
def delete_user(user_id: int, admin: dict = Depends(admin_only)):
    if user_id == admin["id"]:
        raise HTTPException(403, "Không thể xóa tài khoản của chính mình")
    with db.conn() as c:
        c.execute("SELECT pg_advisory_xact_lock_shared(hashtext(%s))", (SEED_LOCK_NAME,))
        user = _lock_user_change(c, admin["id"], user_id)
        if c.execute(
            "SELECT 1 FROM orders WHERE user_id = %s AND status = ANY(%s) LIMIT 1",
            (user_id, list(ACTIVE)),
        ).fetchone():
            raise HTTPException(409, "Hãy hoàn tất hoặc hủy các đơn đang xử lý của tài khoản này trước khi xóa.")
        if is_seed_email(user["email"]):
            c.execute(
                "INSERT INTO deleted_seed_accounts (email) VALUES (%s) ON CONFLICT DO NOTHING",
                (user["email"],),
            )
        c.execute(
            """UPDATE orders SET user_id = NULL, account_deleted = true,
                      guest_name = NULL, guest_phone = NULL, guest_token_hash = NULL
               WHERE user_id = %s""", (user_id,),
        )
        c.execute("DELETE FROM users WHERE id = %s", (user_id,))
    publish_access_change(user_id)


class RoleIn(BaseModel):
    role: str = Field(pattern="^(customer|staff|admin)$")


@router.patch("/users/{user_id}/role")
def set_role(user_id: int, body: RoleIn, admin: dict = Depends(admin_only)):
    if user_id == admin["id"]:
        raise HTTPException(403, "Không thể đổi vai trò của chính mình")
    with db.conn() as c:
        _lock_user_change(c, admin["id"], user_id)
        row = c.execute(
            """UPDATE users SET role = %s, store_id = CASE WHEN role = %s THEN store_id END
               WHERE id = %s RETURNING id, email, full_name, role, store_id""",
            (body.role, body.role, user_id),
        ).fetchone()
    publish_access_change(user_id)
    return row


class StoreAssignment(BaseModel):
    store_id: int | None = Field(gt=0, le=2**31 - 1)


@router.patch("/users/{user_id}/store")
def assign_store(user_id: int, body: StoreAssignment):
    with db.conn() as c:
        if body.store_id is not None and not c.execute(
            "SELECT id FROM stores WHERE id = %s AND is_active FOR SHARE", (body.store_id,)
        ).fetchone():
            raise HTTPException(404, "Không tìm thấy chi nhánh")
        row = c.execute(
            """UPDATE users SET store_id = %s WHERE id = %s AND role = 'staff' AND deleted_at IS NULL
               RETURNING id, email, full_name, role, store_id""",
            (body.store_id, user_id),
        ).fetchone()
        if not row:
            raise HTTPException(404, "Không tìm thấy nhân viên")
    publish_access_change(user_id)
    return row
