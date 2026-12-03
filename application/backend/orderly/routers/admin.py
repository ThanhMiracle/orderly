from datetime import datetime

from fastapi import APIRouter, Depends, File, HTTPException, UploadFile
from pydantic import BaseModel, Field

from .. import db
from ..deps import admin_only
from ..storage import ALLOWED, MAX_BYTES, save_image
from .menu import invalidate_menu

router = APIRouter(prefix="/api/admin", tags=["admin"], dependencies=[Depends(admin_only)])


class ItemIn(BaseModel):
    category_id: int
    name: str = Field(min_length=2, max_length=80)
    description: str = Field(default="", max_length=300)
    price: int = Field(ge=0, le=1_000_000)
    image_url: str | None = None
    is_available: bool = True
    is_featured: bool = False
    tags: list[str] = []


ITEM_COLS = "id, category_id, name, description, price, image_url, is_available, is_featured, tags, updated_at"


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


class AvailabilityIn(BaseModel):
    is_available: bool


@router.patch("/items/{item_id}/availability")
def set_availability(item_id: int, body: AvailabilityIn):
    row = db.fetch_one(f"UPDATE menu_items SET is_available=%s, updated_at=now() WHERE id=%s RETURNING {ITEM_COLS}", (body.is_available, item_id))
    if not row:
        raise HTTPException(404, "Không tìm thấy món")
    invalidate_menu()
    return row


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
    customers = db.fetch_one("SELECT count(*)::int AS n FROM users WHERE role = 'customer'")["n"]
    total_orders = sum(d["orders"] for d in daily)
    total_revenue = sum(d["revenue"] for d in daily)
    return {
        "daily": daily, "by_store": by_store, "top_items": top, "live": live, "customers": customers,
        "total_orders": total_orders, "total_revenue": total_revenue,
        "avg_ticket": total_revenue // total_orders if total_orders else 0,
    }


@router.get("/users")
def users():
    return db.fetch_all(
        "SELECT u.id, u.email, u.full_name, u.role, u.points, u.created_at, count(o.id)::int AS orders"
        " FROM users u LEFT JOIN orders o ON o.user_id = u.id GROUP BY u.id ORDER BY u.created_at DESC LIMIT 200"
    )


class RoleIn(BaseModel):
    role: str = Field(pattern="^(customer|staff|admin)$")


@router.patch("/users/{user_id}/role")
def set_role(user_id: int, body: RoleIn):
    row = db.fetch_one("UPDATE users SET role=%s WHERE id=%s RETURNING id, email, full_name, role", (body.role, user_id))
    if not row:
        raise HTTPException(404, "Không tìm thấy người dùng")
    return row
