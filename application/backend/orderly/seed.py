"""Fill missing demo data on dev and staging. Bootstrap only the admin in production."""
import argparse
import json
import os
import pathlib
import random
import secrets
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

import psycopg
from psycopg.rows import dict_row

from .config import settings
from .security import hash_password, verify_password
from .storage import ensure_bucket, put

IMAGES = pathlib.Path(__file__).resolve().parent.parent / "seed_images"
SEED_LOCK_NAME = "orderly:staging-checkout-seed"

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

# Dev also uses the local staff and customer passwords. Its admin uses a separate secret.
ADMIN_EMAIL = "admin@orderly.vn"
USERS = [
    (ADMIN_EMAIL, "Admin@123", "Nguyễn Thu Hà", "admin"),
    ("staff@orderly.vn", "Staff@123", "Lê Minh Khôi", "staff"),
    ("khach@orderly.vn", "Khach@123", "Trần Lan Anh", "customer"),
]
COMMENTS = [
    (5, "Ngon, đậm vị, sẽ quay lại."), (5, "Giao nhanh, đóng gói cẩn thận."), (4, "Ổn, hơi ngọt một chút."),
    (5, "Món yêu thích mỗi sáng."), (4, "Vị cân bằng, giá hợp lý."), (3, "Được, nhưng đá hơi nhiều."),
]
EXTRA_CUSTOMERS = ["Hoàng Nam", "Thu Trang", "Quốc Bảo", "Mai Chi", "Đức Huy", "Ngọc Hân"]


def is_seed_email(email: str) -> bool:
    if os.getenv("APP_ENV") == "production":
        return email == ADMIN_EMAIL
    return email in {row[0] for row in USERS} or email in {
        f"demo{i}@orderly.vn" for i in range(1, len(EXTRA_CUSTOMERS) + 1)
    }


def admin_password_version():
    raw = os.getenv("ADMIN_PASSWORD_VERSION", "1")
    if not raw.isascii() or not raw.isdigit() or len(raw) > 10 or not 1 <= int(raw) <= 2147483647:
        raise SystemExit("Invalid ADMIN_PASSWORD_VERSION.")
    return int(raw)


def initial_passwords(stage):
    secret_id = os.getenv("SEED_SECRET_ID")
    if stage == "local":
        return {role: pw for _, pw, _, role in USERS}
    if not secret_id:
        raise SystemExit("Missing SEED_SECRET_ID. Apply Terraform for this environment before deploying.")

    import boto3
    from load_secrets import read_secret

    client = boto3.client("secretsmanager")
    passwords = read_secret(client, secret_id, "seed accounts")
    if passwords.get("version", 1) != admin_password_version():
        raise SystemExit("Admin password version mismatch. Deploy with the current application config.")
    # Older pinned configurations stored all three passwords in one secret.
    if stage == "staging" and (demo_id := os.getenv("DEMO_SECRET_ID")):
        demo = read_secret(client, demo_id, "demo accounts")
        for role in ("staff", "customer"):
            passwords[role] = demo.get(role)
    roles = ("admin", "staff", "customer") if stage == "staging" else ("admin",)
    for role in roles:
        password = passwords.get(role)
        if not isinstance(password, str) or not 16 <= len(password) <= 128:
            raise SystemExit(f"Invalid initial password for {role}.")
    if len({passwords[role] for role in roles}) != len(roles):
        raise SystemExit("Seed passwords must be distinct.")
    return passwords


def seed_accounts(c, stage, deleted_emails):
    passwords = None
    customers = []
    new_staff_id = None
    version = 1 if stage == "local" else admin_password_version()
    for email, local_password, name, role in USERS:
        if email in deleted_emails:
            continue
        if stage == "production" and role != "admin":
            continue
        demo_password = local_password if stage == "dev" and role in ("staff", "customer") else None
        user = c.execute(
            """SELECT id, role, full_name, password_hash, admin_password_version, deleted_at
               FROM users WHERE email = %s FOR UPDATE""",
            (email,),
        ).fetchone()
        if user and user["deleted_at"] is not None:
            continue
        if user is None:
            password = demo_password
            if password is None:
                if passwords is None:
                    passwords = initial_passwords(stage)
                password = passwords[role]
            user = c.execute(
                """INSERT INTO users (email, password_hash, full_name, role, phone, admin_password_version)
                   VALUES (%s,%s,%s,%s,%s,%s) ON CONFLICT (email) DO NOTHING
                   RETURNING id, role, full_name, password_hash, admin_password_version""",
                (email, hash_password(password), name, role,
                 "" if stage == "production" else "0901234567", version if role == "admin" else 1),
            ).fetchone()
            if user and role == "staff":
                new_staff_id = user["id"]
        if not user or user["role"] != role:
            raise SystemExit(f"Seed account conflict for {email}. Check its role before retrying.")
        if role == "admin" and version > user["admin_password_version"]:
            if passwords is None:
                passwords = initial_passwords(stage)
            c.execute(
                """UPDATE users SET password_hash = %s, admin_password_version = %s,
                          recovery_code_digest = NULL, session_version = session_version + 1 WHERE id = %s""",
                (hash_password(passwords["admin"]), version, user["id"]),
            )
        elif (demo_password and user["full_name"] == name
              and not verify_password(demo_password, user["password_hash"])):
            c.execute("""UPDATE users SET password_hash = %s, recovery_code_digest = NULL,
                                session_version = session_version + 1 WHERE id = %s""",
                      (hash_password(demo_password), user["id"]))
        if role == "customer" and user["full_name"] == name:
            customers.append(user["id"])
    return customers, new_staff_id


def insert_menu_item(c, category_id, item):
    slug, _, name, price, description, featured, tags = item
    image_url = put(f"items/{slug}.svg", (IMAGES / f"{slug}.svg").read_bytes(), "image/svg+xml")
    return c.execute(
        """INSERT INTO menu_items (category_id, name, description, price, image_url, is_featured, tags)
           VALUES (%s,%s,%s,%s,%s,%s,%s) RETURNING id, name, price""",
        (category_id, name, description, price, image_url, featured, tags),
    ).fetchone()

def seed_stores(c):
    # Match by name even if the store was moved or closed by an admin.
    store_ids = []
    for store in STORES:
        row = c.execute(
            """SELECT id, is_active FROM stores WHERE lower(btrim(name)) = lower(%s)
               ORDER BY is_active DESC, id LIMIT 1 FOR SHARE""",
            (store[0],),
        ).fetchone()
        if not row:
            row = c.execute(
                "INSERT INTO stores (name, address, open_hours) VALUES (%s,%s,%s) RETURNING id, is_active", store
            ).fetchone()
        if row["is_active"]:
            store_ids.append(row["id"])
    return store_ids


def seed_catalog(c):
    from .routers.menu import LEGACY_CHECKOUT_CATEGORY

    # Leave references from previous checkout orders intact.
    c.execute(
        """UPDATE menu_items SET is_available = false, updated_at = now()
           WHERE is_available AND category_id = (SELECT id FROM categories WHERE slug = %s)""",
        (LEGACY_CHECKOUT_CATEGORY,),
    )

    c.cursor().executemany(
        "INSERT INTO categories (slug, name, sort) VALUES (%s,%s,%s) ON CONFLICT (slug) DO NOTHING",
        CATEGORIES,
    )
    categories = {row["slug"]: row["id"] for row in c.execute("SELECT id, slug FROM categories")}
    ensure_bucket()
    items = []
    for item in ITEMS:
        category_id = categories[item[1]]
        row = c.execute(
            "SELECT id, name, price FROM menu_items WHERE category_id = %s AND name = %s ORDER BY id LIMIT 1",
            (category_id, item[2]),
        ).fetchone()
        items.append(row or insert_menu_item(c, category_id, item))
    c.cursor().executemany(
        """INSERT INTO promotions (code, description, percent_off, max_discount, min_subtotal, first_order_only)
           VALUES (%s,%s,%s,%s,%s,%s) ON CONFLICT (code) DO NOTHING""",
        PROMOTIONS,
    )
    return items


def seed_demo(c, stage, customers, new_staff_id, store_ids, deleted_emails):
    items = seed_catalog(c)
    if new_staff_id is not None and store_ids:
        c.execute("UPDATE users SET store_id = %s WHERE id = %s", (store_ids[0], new_staff_id))
    extra_ids = []
    for i, name in enumerate(EXTRA_CUSTOMERS, start=1):
        email = f"demo{i}@orderly.vn"
        if email in deleted_emails:
            continue
        user = c.execute(
            "SELECT id, role, full_name, deleted_at FROM users WHERE email = %s FOR UPDATE", (email,)
        ).fetchone()
        if user and user["deleted_at"] is not None:
            continue
        if not user:
            user = c.execute(
                """INSERT INTO users (email, password_hash, full_name) VALUES (%s,%s,%s)
                   ON CONFLICT (email) DO NOTHING RETURNING id, role, full_name""",
                (email, hash_password(secrets.token_urlsafe(24)), name),
            ).fetchone()
        if user and user["role"] == "customer" and user["full_name"] == name:
            extra_ids.append(user["id"])
    customers.extend(extra_ids)
    if not customers:
        return  # All demo customers may have been deleted by an admin.

    rnd = random.Random(42)
    for item in items:
        for uid in rnd.sample(customers, min(len(customers), rnd.randint(2, 5))):
            rating, comment = rnd.choice(COMMENTS)
            c.execute(
                """INSERT INTO reviews (item_id, user_id, rating, comment, created_at)
                   VALUES (%s,%s,%s,%s, now() - %s * interval '1 hour') ON CONFLICT DO NOTHING""",
                (item["id"], uid, rating, comment, rnd.randint(1, 300)),
            )

    # Older dev seeds created completed orders without a note for demo1..demo6.
    # The advisory lock and the transaction make the history batch atomic.
    note = f"Dữ liệu mẫu {stage}"
    if c.execute(
        """SELECT 1 FROM orders WHERE status = 'completed' AND
           (((user_id = ANY(%s) OR account_deleted) AND note = %s)
            OR (user_id = ANY(%s) AND coalesce(note, '') = ''))
           LIMIT 1""", (customers, note, extra_ids)
    ).fetchone():
        return
    if store_ids:
        seed_order_history(c, rnd, customers, store_ids, items, note)


def seed_order_history(c, rnd, customers, store_ids, items, note):
    now = datetime.now(ZoneInfo('Asia/Ho_Chi_Minh'))
    weights = [9, 4, 6, 3, 5, 8, 3, 3, 6, 5, 2, 2, 3, 4, 2]
    for day in range(14, 0, -1):
        for _ in range(rnd.randint(8, 18)):
            at = (now - timedelta(days=day)).replace(hour=rnd.randint(7, 20), minute=rnd.randint(0, 59))
            picks = rnd.choices(items, weights=weights, k=rnd.randint(1, 3))
            lines = [(it, rnd.randint(1, 2)) for it in picks]
            subtotal = sum(it["price"] * q for it, q in lines)
            store = rnd.choice(store_ids)
            uid = rnd.choice(customers)
            order = c.execute(
                "INSERT INTO orders (code, user_id, store_id, status, subtotal, total, points_earned, created_at, updated_at, note)"
                " VALUES (%s,%s,%s,'completed',%s,%s,%s,%s,%s,%s) RETURNING id",
                (f"OD{secrets.token_hex(3).upper()}", uid, store, subtotal, subtotal, subtotal // 10000, at, at, note),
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
            c.execute("UPDATE users SET points = points + %s WHERE id = %s", (subtotal // 10000, uid))


def main() -> None:
    stage = os.getenv("APP_ENV")
    if stage == "local":
        if any(os.getenv(k) for k in ("APP_CONFIG_SECRET_ID", "APP_SECRET_ID", "SEED_SECRET_ID", "DEMO_SECRET_ID")):
            raise SystemExit("Local demo credentials are forbidden with AWS secrets.")
    elif stage not in ("dev", "staging", "production"):
        raise SystemExit("Expected APP_ENV=local, dev, staging or production.")
    if stage == "production" and os.getenv("SEED_DEMO_DATA", "false") != "false":
        raise SystemExit("Demo seed is forbidden in production.")

    with psycopg.connect(settings.database_url, row_factory=dict_row) as c:
        c.execute("SET LOCAL TIME ZONE 'Asia/Ho_Chi_Minh'")
        # Reuse the previous staging lock during upgrades. Locks are scoped to the database.
        c.execute("SELECT pg_advisory_xact_lock(hashtext(%s))", (SEED_LOCK_NAME,))
        deleted_emails = {row["email"] for row in c.execute("SELECT email FROM deleted_seed_accounts")}
        store_ids = seed_stores(c) if stage != "production" else []
        customers, new_staff_id = seed_accounts(c, stage, deleted_emails)
        if stage != "production":
            seed_demo(c, stage, customers, new_staff_id, store_ids, deleted_emails)

    if stage != "production":
        from .cache import invalidate
        from .routers.menu import invalidate_menu
        invalidate_menu()
        invalidate("cache:menu:v1")
    print("seed: admin ready" if stage == "production" else "seed: done")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    # Existing EC2 seed-only scripts can still invoke the old staging flags.
    parser.add_argument("--staging-menu", "--checkout-only", "--replace-staging-fixtures",
                        action="store_true", help=argparse.SUPPRESS)
    if parser.parse_args().staging_menu and os.getenv("APP_ENV") != "staging":
        parser.error("Staging seed requires APP_ENV=staging.")
    main()
