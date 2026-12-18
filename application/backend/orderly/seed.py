"""Seed the demo data or just the staging stores and menu.

Run after migrate. The full demo seed skips databases that already have menu items.
"""
import argparse
import json
import os
import pathlib
import random
import secrets
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

import psycopg
from psycopg.rows import dict_row

from .config import settings
from .security import hash_password
from .storage import ensure_bucket, put

IMAGES = pathlib.Path(__file__).resolve().parent.parent / "seed_images"

STORES = [
    ("Orderly Nguyễn Huệ", "42 Nguyễn Huệ, Quận 1, TP.HCM", "06:30 - 22:00"),
    ("Orderly Thảo Điền", "18 Xuân Thủy, Thảo Điền, TP. Thủ Đức", "07:00 - 22:30"),
    ("Orderly Phú Nhuận", "201 Phan Xích Long, Phú Nhuận, TP.HCM", "06:30 - 21:30"),
]

CATEGORIES = [("ca-phe", "Cà phê", 1), ("tra", "Trà", 2), ("da-xay", "Đá xay", 3), ("banh", "Bánh", 4)]

# slug, category, name, price, description, featured, tags
ITEMS = [
    ("ca-phe-sua-da", "ca-phe", "Cà phê sữa đá", 29000, "Robusta Buôn Ma Thuột pha phin, sữa đặc, đá viên.", True, ["Bán chạy"]),
    ("bac-xiu", "ca-phe", "Bạc xỉu", 32000, "Nhiều sữa, ít cà phê, lớp bọt sữa mịn.", False, []),
    ("cold-brew-cam", "ca-phe", "Cold brew cam", 45000, "Ủ lạnh 18 giờ, thêm lát cam vàng tươi.", True, ["Mới"]),
    ("americano", "ca-phe", "Americano", 35000, "Espresso Arabica Cầu Đất, thêm nước nóng hoặc đá.", False, []),
    ("latte-muoi", "ca-phe", "Latte kem muối", 49000, "Espresso, sữa tươi, lớp kem muối béo mặn.", True, ["Mới"]),
    ("tra-dao", "tra", "Trà đào cam sả", 39000, "Trà đen, đào miếng, cam tươi và sả đập dập.", True, ["Bán chạy"]),
    ("tra-sen", "tra", "Trà sen vàng", 42000, "Trà ô long ướp sen, hạt sen bùi, kem sữa.", False, []),
    ("tra-vai", "tra", "Trà vải hoa hồng", 42000, "Trà xanh nhài, vải thiều, hương hoa hồng.", False, []),
    ("tra-sua-o-long", "tra", "Trà sữa ô long", 45000, "Ô long rang, sữa tươi, trân châu đường đen.", False, ["Bán chạy"]),
    ("matcha-latte", "da-xay", "Matcha đá xay", 49000, "Matcha Uji, sữa tươi, đá xay mịn, kem tươi.", True, []),
    ("socola-da-xay", "da-xay", "Sô-cô-la đá xay", 49000, "Cacao Bến Tre, sữa, đá xay, sốt sô-cô-la.", False, []),
    ("xoai-da-xay", "da-xay", "Xoài chanh dây đá xay", 52000, "Xoài cát Hòa Lộc, chanh dây, sữa chua.", False, ["Mới"]),
    ("croissant", "banh", "Croissant bơ", 35000, "Bơ Pháp, nướng mỗi sáng, giòn nhiều lớp.", False, []),
    ("tiramisu", "banh", "Tiramisu", 45000, "Mascarpone, cà phê espresso, cacao rắc mặt.", True, []),
    ("banh-mi-que", "banh", "Bánh mì que pa-tê", 25000, "Pa-tê gan nhà làm, tương ớt Hải Phòng.", False, []),
]

PROMOTIONS = [
    ("CHAOBAN", "Giảm 20% cho đơn đầu tiên, tối đa 20.000đ", 20, 20000, 0, True),
    ("DONLON", "Giảm 10% cho đơn từ 150.000đ", 10, 0, 150000, False),
    ("HAPPYHOUR", "Giảm 15% mọi đơn, tối đa 30.000đ", 15, 30000, 0, False),
]

USERS = [
    ("admin@orderly.vn", "Admin@123", "Nguyễn Thu Hà", "admin"),
    ("staff@orderly.vn", "Staff@123", "Lê Minh Khôi", "staff"),
    ("khach@orderly.vn", "Khach@123", "Trần Lan Anh", "customer"),
]

COMMENTS = [
    (5, "Ngon, đậm vị, sẽ quay lại."), (5, "Giao nhanh, đóng gói cẩn thận."), (4, "Ổn, hơi ngọt một chút."),
    (5, "Món yêu thích mỗi sáng."), (4, "Vị cân bằng, giá hợp lý."), (3, "Được, nhưng đá hơi nhiều."),
]


def insert_menu_item(c, category_id, item):
    slug, _, name, price, description, featured, tags = item
    image_url = put(f"items/{slug}.svg", (IMAGES / f"{slug}.svg").read_bytes(), "image/svg+xml")
    return c.execute(
        """INSERT INTO menu_items (category_id, name, description, price, image_url, is_featured, tags)
           VALUES (%s,%s,%s,%s,%s,%s,%s) RETURNING id, name, price""",
        (category_id, name, description, price, image_url, featured, tags),
    ).fetchone()


def seed_staging_menu(*, replace_fixtures_only=False) -> None:
    if os.getenv("APP_ENV") != "staging":
        raise SystemExit("Staging menu seed is available only on staging.")

    from .cache import invalidate
    from .routers.menu import LEGACY_CHECKOUT_CATEGORY, invalidate_menu

    with psycopg.connect(settings.database_url, row_factory=dict_row) as c:
        c.execute("SELECT pg_advisory_xact_lock(hashtext('orderly:staging-checkout-seed'))")
        fixture_items = c.execute(
            """UPDATE menu_items SET is_available = false, updated_at = now()
               WHERE is_available AND category_id = (SELECT id FROM categories WHERE slug = %s)""",
            (LEGACY_CHECKOUT_CATEGORY,),
        ).rowcount
        fixture_stores = c.execute(
            """UPDATE stores SET is_active = false
               WHERE is_active AND name = 'Cửa hàng kiểm thử' AND address = 'Staging'""",
        ).rowcount
        if replace_fixtures_only and not (fixture_items or fixture_stores):
            return

        for store in STORES:
            c.execute(
                """INSERT INTO stores (name, address, open_hours) SELECT %s, %s, %s
                   WHERE NOT EXISTS (SELECT 1 FROM stores WHERE name = %s AND address = %s)""",
                (*store, *store[:2]),
            )
        c.cursor().executemany(
            "INSERT INTO categories (slug, name, sort) VALUES (%s, %s, %s) ON CONFLICT (slug) DO NOTHING",
            CATEGORIES,
        )
        category_ids = {row["slug"]: row["id"] for row in c.execute("SELECT id, slug FROM categories")}
        ensure_bucket()
        for item in ITEMS:
            category_id = category_ids[item[1]]
            if not c.execute(
                "SELECT 1 FROM menu_items WHERE category_id = %s AND name = %s LIMIT 1",
                (category_id, item[2]),
            ).fetchone():
                insert_menu_item(c, category_id, item)
    invalidate_menu()
    # Instances still on the previous release read this key during a rolling deploy.
    invalidate("cache:menu:v1")
    print("seed: staging stores and menu ready")


def main() -> None:
    if os.getenv("APP_ENV") == "production":
        raise SystemExit("Demo seed is forbidden in production.")
    rnd = random.Random(42)
    with psycopg.connect(settings.database_url, row_factory=dict_row, options='-c timezone=Asia/Ho_Chi_Minh') as c:
        if c.execute("SELECT count(*) AS n FROM menu_items").fetchone()["n"]:
            print("seed: data already present, skipping")
            return

        store_ids = [c.execute("INSERT INTO stores (name, address, open_hours) VALUES (%s,%s,%s) RETURNING id", s).fetchone()["id"] for s in STORES]
        cat_ids = {slug: c.execute("INSERT INTO categories (slug, name, sort) VALUES (%s,%s,%s) RETURNING id", (slug, name, sort)).fetchone()["id"] for slug, name, sort in CATEGORIES}
        # Sample photos go to the media bucket like any uploaded image, so every menu image
        # is served the same way, from /media/*.
        ensure_bucket()
        items = [insert_menu_item(c, cat_ids[item[1]], item) for item in ITEMS]
        for p in PROMOTIONS:
            c.execute("INSERT INTO promotions (code, description, percent_off, max_discount, min_subtotal, first_order_only) VALUES (%s,%s,%s,%s,%s,%s)", p)
        # Keep existing accounts intact and only give new demo customers fake history.
        user_ids = {}
        for email, pw, name, role in USERS:
            user = c.execute(
                "INSERT INTO users (email, password_hash, full_name, role, phone) VALUES (%s,%s,%s,%s,%s)"
                " ON CONFLICT (email) DO NOTHING RETURNING id",
                (email, hash_password(pw), name, role, "0901234567"),
            ).fetchone()
            if user is None:
                print(f"seed: skipping existing account {email}")
                continue
            user_ids[role] = user["id"]

        # Extra customers so reviews and history look real.
        customers = [user_ids["customer"]] if "customer" in user_ids else []
        for i, n in enumerate(["Hoàng Nam", "Thu Trang", "Quốc Bảo", "Mai Chi", "Đức Huy", "Ngọc Hân"]):
            user = c.execute(
                "INSERT INTO users (email, password_hash, full_name) VALUES (%s,%s,%s)"
                " ON CONFLICT (email) DO NOTHING RETURNING id",
                (f"demo{i + 1}@orderly.vn", hash_password(secrets.token_hex(8)), n),
            ).fetchone()
            if user is None:
                # Keep enough distinct customers to sample reviews for every item.
                user = c.execute(
                    "INSERT INTO users (email, password_hash, full_name) VALUES (%s,%s,%s) RETURNING id",
                    (f"demo-{secrets.token_hex(12)}@example.invalid", hash_password(secrets.token_hex(16)), n),
                ).fetchone()
            customers.append(user["id"])

        for item in items:
            for uid in rnd.sample(customers, rnd.randint(2, 5)):
                rating, comment = rnd.choice(COMMENTS)
                c.execute("INSERT INTO reviews (item_id, user_id, rating, comment, created_at) VALUES (%s,%s,%s,%s, now() - %s * interval '1 hour')",
                          (item["id"], uid, rating, comment, rnd.randint(1, 300)))

        # Two weeks of completed orders for the dashboard.
        now = datetime.now(ZoneInfo('Asia/Ho_Chi_Minh'))
        weights = [9, 4, 6, 3, 5, 8, 3, 3, 6, 5, 2, 2, 3, 4, 2]
        for day in range(14, 0, -1):
            for _ in range(rnd.randint(8, 18)):
                at = (now - timedelta(days=day)).replace(hour=rnd.randint(7, 20), minute=rnd.randint(0, 59))
                picks = rnd.choices(items, weights=weights, k=rnd.randint(1, 3))
                lines = [(it, rnd.randint(1, 2)) for it in picks]
                subtotal = sum(it["price"] * q for it, q in lines)
                store = rnd.choice(store_ids)
                order = c.execute(
                    "INSERT INTO orders (code, user_id, store_id, status, subtotal, total, points_earned, created_at, updated_at)"
                    " VALUES (%s,%s,%s,'completed',%s,%s,%s,%s,%s) RETURNING id",
                    (f"OD{secrets.token_hex(3).upper()}", rnd.choice(customers), store, subtotal, subtotal, subtotal // 10000, at, at),
                ).fetchone()
                for it, q in lines:
                    c.execute("INSERT INTO order_items (order_id, item_id, name, unit_price, quantity, options, line_total) VALUES (%s,%s,%s,%s,%s,%s,%s)",
                              (order["id"], it["id"], it["name"], it["price"], q, json.dumps({"size": "M", "sugar": "100%", "ice": "100%"}), it["price"] * q))
                c.execute("INSERT INTO order_events (order_id, status, created_at) VALUES (%s,'pending',%s),(%s,'completed',%s)",
                          (order["id"], at, order["id"], at + timedelta(minutes=12)))
                c.execute(
                    "INSERT INTO daily_sales (day, store_id, orders, revenue) VALUES (%s,%s,1,%s)"
                    " ON CONFLICT (day, store_id) DO UPDATE SET orders = daily_sales.orders + 1, revenue = daily_sales.revenue + EXCLUDED.revenue",
                    (at.date(), store, subtotal),
                )
        c.execute("UPDATE users u SET points = coalesce((SELECT sum(points_earned) FROM orders o WHERE o.user_id = u.id), 0)")
    print("seed: done")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--staging-menu", "--checkout-only", action="store_true", help="Seed the staging stores and menu")
    mode.add_argument("--replace-staging-fixtures", action="store_true", help="Replace old staging fixtures when present")
    args = parser.parse_args()
    if args.staging_menu or args.replace_staging_fixtures:
        seed_staging_menu(replace_fixtures_only=args.replace_staging_fixtures)
    else:
        main()
