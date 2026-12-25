from fastapi import APIRouter, Depends, HTTPException, Response
from pydantic import BaseModel, Field

from .. import db
from ..cache import POPULAR_KEY, cached_json, invalidate, r
from ..config import settings
from ..deps import current_user, optional_user, staff_only

router = APIRouter(prefix="/api", tags=["menu"])

MENU_KEY = "cache:menu:v2"
LEGACY_CHECKOUT_CATEGORY = "staging-checkout"
ITEM_COLS = "id, category_id, name, description, price, image_url, is_available, is_featured, tags, updated_at"


def _load_menu() -> dict:
    categories = db.fetch_all(
        "SELECT id, slug, name FROM categories WHERE slug <> %s ORDER BY sort, id",
        (LEGACY_CHECKOUT_CATEGORY,),
    )
    items = db.fetch_all(
        """SELECT m.id, m.category_id, m.name, m.description, m.price, m.image_url, m.is_available,
                  m.is_featured, m.tags,
                  coalesce(round(avg(rv.rating)::numeric, 1), 0)::float AS rating,
                  count(rv.id)::int AS review_count
           FROM menu_items m JOIN categories c ON c.id = m.category_id
           LEFT JOIN reviews rv ON rv.item_id = m.id
           WHERE c.slug <> %s
           GROUP BY m.id ORDER BY m.category_id, m.id""",
        (LEGACY_CHECKOUT_CATEGORY,),
    )
    return {"categories": categories, "items": items}


def invalidate_menu() -> None:
    invalidate(MENU_KEY)


class AvailabilityIn(BaseModel):
    is_available: bool


@router.patch("/staff/items/{item_id}/availability", dependencies=[Depends(staff_only)])
def set_availability(item_id: int, body: AvailabilityIn):
    row = db.fetch_one(
        f"UPDATE menu_items SET is_available=%s, updated_at=now() WHERE id=%s RETURNING {ITEM_COLS}",
        (body.is_available, item_id),
    )
    if not row:
        raise HTTPException(404, "Không tìm thấy món")
    invalidate_menu()
    return row


@router.get("/menu")
def menu(response: Response):
    data, hit = cached_json(MENU_KEY, settings.menu_cache_ttl_seconds, _load_menu)
    response.headers["X-Cache"] = "HIT" if hit else "MISS"  # shows whether Redis answered
    return data


@router.get("/menu/popular")
def popular(limit: int = 6):
    try:
        if not r.exists(POPULAR_KEY):
            rows = db.fetch_all(
                "SELECT item_id, sum(quantity)::int AS qty FROM order_items oi JOIN orders o ON o.id = oi.order_id"
                " WHERE o.status <> 'cancelled' GROUP BY item_id"
            )
            if rows:
                r.zadd(POPULAR_KEY, {str(x["item_id"]): x["qty"] for x in rows})
        ranked = r.zrevrange(POPULAR_KEY, 0, limit - 1, withscores=True)
        ids = [int(i) for i, _ in ranked]
        sold = {int(i): int(s) for i, s in ranked}
    except Exception:
        rows = db.fetch_all("SELECT item_id, sum(quantity)::int AS qty FROM order_items GROUP BY item_id ORDER BY 2 DESC LIMIT %s", (limit,))
        ids = [x["item_id"] for x in rows]
        sold = {x["item_id"]: x["qty"] for x in rows}
    menu_items = {i["id"]: i for i in cached_json(MENU_KEY, settings.menu_cache_ttl_seconds, _load_menu)[0]["items"]}
    return [{**menu_items[i], "sold": sold[i]} for i in ids if i in menu_items]


@router.get("/menu/items/{item_id}")
def item_detail(item_id: int, user: dict | None = Depends(optional_user)):
    item = next((i for i in cached_json(MENU_KEY, settings.menu_cache_ttl_seconds, _load_menu)[0]["items"] if i["id"] == item_id), None)
    if not item:
        raise HTTPException(404, "Không tìm thấy món")
    reviews = db.fetch_all(
        "SELECT rv.id, rv.rating, rv.comment, rv.created_at, coalesce(u.full_name, 'Người dùng đã xóa') AS full_name"
        " FROM reviews rv LEFT JOIN users u ON u.id = rv.user_id"
        " WHERE rv.item_id = %s ORDER BY rv.created_at DESC LIMIT 20", (item_id,),
    )
    favorite = bool(user and db.fetch_one("SELECT 1 FROM favorites WHERE user_id=%s AND item_id=%s", (user["id"], item_id)))
    return {**item, "reviews": reviews, "favorite": favorite}


class ReviewIn(BaseModel):
    rating: int = Field(ge=1, le=5)
    comment: str = Field(default="", max_length=500)


@router.post("/menu/items/{item_id}/reviews", status_code=201)
def add_review(item_id: int, body: ReviewIn, user: dict = Depends(current_user)):
    bought = db.fetch_one(
        "SELECT 1 FROM order_items oi JOIN orders o ON o.id = oi.order_id"
        " WHERE o.user_id = %s AND oi.item_id = %s AND o.status = 'completed' LIMIT 1", (user["id"], item_id),
    )
    if not bought:
        raise HTTPException(403, "Bạn chỉ đánh giá được món đã nhận")
    row = db.fetch_one(
        "INSERT INTO reviews (item_id, user_id, rating, comment) VALUES (%s,%s,%s,%s)"
        " ON CONFLICT (item_id, user_id) DO UPDATE SET rating = EXCLUDED.rating, comment = EXCLUDED.comment, created_at = now()"
        " RETURNING id, rating, comment, created_at", (item_id, user["id"], body.rating, body.comment.strip()),
    )
    invalidate_menu()
    return row


@router.get("/stores")
def stores():
    return db.fetch_all("SELECT id, name, address, open_hours FROM stores WHERE is_active ORDER BY id")


@router.get("/me/favorites")
def favorites(user: dict = Depends(current_user)):
    return [x["item_id"] for x in db.fetch_all("SELECT item_id FROM favorites WHERE user_id=%s ORDER BY created_at DESC", (user["id"],))]


@router.put("/me/favorites/{item_id}", status_code=204)
def add_favorite(item_id: int, user: dict = Depends(current_user)):
    db.fetch_one("INSERT INTO favorites (user_id, item_id) VALUES (%s,%s) ON CONFLICT DO NOTHING RETURNING 1", (user["id"], item_id))


@router.delete("/me/favorites/{item_id}", status_code=204)
def remove_favorite(item_id: int, user: dict = Depends(current_user)):
    db.fetch_one("DELETE FROM favorites WHERE user_id=%s AND item_id=%s RETURNING 1", (user["id"], item_id))
