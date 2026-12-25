"""Integration tests for the deployment seed, using a separate PostgreSQL schema."""
from types import SimpleNamespace
from uuid import uuid4

import psycopg
import pytest
from psycopg.conninfo import make_conninfo

from orderly import migrate, seed
from orderly.config import settings
from orderly.security import hash_password, verify_password


@pytest.fixture
def seed_db(monkeypatch, request, tmp_path):
    schema = "seed_test_" + uuid4().hex
    dsn = make_conninfo(settings.database_url, options=f"-c search_path={schema}")
    scoped = SimpleNamespace(database_url=dsn)
    monkeypatch.setattr(migrate, "settings", scoped)
    monkeypatch.setattr(seed, "settings", scoped)
    monkeypatch.setenv("SEED_DEMO_DATA", "false")
    monkeypatch.setenv("ADMIN_PASSWORD_VERSION", "1")
    monkeypatch.delenv("SEED_SECRET_ID", raising=False)
    with psycopg.connect(settings.database_url, autocommit=True) as control:
        control.execute(f"CREATE SCHEMA {schema}")
        try:
            if getattr(request, "param", None) == "before_user_purge":
                for migration in migrate.MIGRATIONS.glob("*.sql"):
                    if migration.name < "20261221_user_deletion_purge.sql":
                        (tmp_path / migration.name).write_text(migration.read_text())
                with monkeypatch.context() as previous_release:
                    previous_release.setattr(migrate, "MIGRATIONS", tmp_path)
                    migrate.main()
            else:
                migrate.main()
            with psycopg.connect(dsn, autocommit=True) as db:
                yield db
        finally:
            control.execute(f"DROP SCHEMA {schema} CASCADE")


def snapshot(db):
    tables = ("users", "stores", "categories", "menu_items", "promotions",
              "reviews", "orders", "order_items", "order_events", "daily_sales")
    counts = {table: db.execute(f"SELECT count(*) FROM {table}").fetchone()[0] for table in tables}
    counts["sales"] = db.execute("SELECT sum(revenue) FROM daily_sales").fetchone()[0]
    counts["points"] = db.execute("SELECT sum(points) FROM users").fetchone()[0]
    return counts


@pytest.mark.parametrize("stage", ["dev", "staging"])
def test_full_seed_on_partial_menu_and_redeploy(seed_db, monkeypatch, stage):
    db = seed_db
    monkeypatch.setenv("APP_ENV", stage)
    secret_roles = ("admin",) if stage == "dev" else ("admin", "staff", "customer")
    passwords = {role: uuid4().hex for role in secret_roles}
    monkeypatch.setattr(seed, "initial_passwords", lambda _: passwords)
    category = db.execute(
        "INSERT INTO categories (slug, name, sort) VALUES ('ca-phe', 'Cà phê', 1) RETURNING id"
    ).fetchone()[0]
    db.execute(
        """INSERT INTO menu_items (category_id, name, price, description, image_url, is_featured, tags)
           VALUES (%s, %s, 31000, '', '/custom.svg', false, '{}')""",
        (category, seed.ITEMS[0][2]),
    )
    seed.main()
    before = snapshot(db)
    assert before["users"] == 9
    assert before["stores"] == 3
    assert before["categories"] == 4
    assert before["menu_items"] == 15
    assert before["promotions"] == 3
    assert all(n > 0 for n in before.values())
    assert db.execute("SELECT price FROM menu_items WHERE image_url = '/custom.svg'").fetchone() == (31000,)
    for email, local_password, _, role in seed.USERS:
        actual, digest = db.execute("SELECT role, password_hash FROM users WHERE email = %s", (email,)).fetchone()
        expected = local_password if stage == "dev" and role != "admin" else passwords[role]
        assert actual == role and verify_password(expected, digest)
    monkeypatch.setattr(seed, "initial_passwords", lambda _: pytest.fail("existing accounts need no passwords"))
    seed.main()
    assert snapshot(db) == before


def test_dev_reseeds_existing_demo_passwords_without_reading_secrets(seed_db, monkeypatch):
    monkeypatch.setenv("APP_ENV", "dev")
    monkeypatch.setattr(seed, "initial_passwords", lambda _: {"admin": uuid4().hex})
    seed.main()
    old_passwords = {role: uuid4().hex for role in ("staff", "customer")}
    for email, _, _, role in seed.USERS:
        if role in old_passwords:
            seed_db.execute("UPDATE users SET password_hash = %s WHERE email = %s",
                            (hash_password(old_passwords[role]), email))

    def accounts():
        rows = seed_db.execute("SELECT email, id, role, password_hash FROM users").fetchall()
        return {email: (user_id, role, digest) for email, user_id, role, digest in rows}

    before = accounts()
    data_before = snapshot(seed_db)
    monkeypatch.setattr(seed, "initial_passwords", lambda _: pytest.fail("existing dev demos need no secret"))
    seed.main()

    after = accounts()
    for email, local_password, _, role in seed.USERS:
        if role in ("staff", "customer"):
            assert after[email][:2] == before[email][:2]
            assert verify_password(local_password, after[email][2])
            assert not verify_password(old_passwords[role], after[email][2])
        else:
            assert after[email] == before[email]

    assert snapshot(seed_db) == data_before
    seed.main()
    assert accounts() == after


def test_production_only_adds_admin(seed_db, monkeypatch):
    db = seed_db
    monkeypatch.setenv("APP_ENV", "production")
    with pytest.raises(SystemExit, match="SEED_SECRET_ID"):
        seed.main()
    password = uuid4().hex
    monkeypatch.setattr(seed, "initial_passwords", lambda _: {"admin": password})
    monkeypatch.setattr(seed, "seed_demo", lambda *_: pytest.fail("unexpected demo seed"))
    seed.main()
    email, role, digest = db.execute("SELECT email, role, password_hash FROM users").fetchone()
    assert (email, role) == ("admin@orderly.vn", "admin")
    assert verify_password(password, digest)
    totals = snapshot(db)
    assert totals.pop("users") == 1
    assert not any(totals.values())
    db.execute("INSERT INTO users (email, password_hash, full_name) VALUES ('client@example.org','old','Client')")
    before = db.execute("SELECT * FROM users ORDER BY id").fetchall()
    monkeypatch.setattr(seed, "initial_passwords", lambda _: pytest.fail("must preserve password"))
    seed.main()
    assert db.execute("SELECT * FROM users ORDER BY id").fetchall() == before


@pytest.mark.parametrize("stage", ["dev", "staging", "production"])
def test_admin_password_changes_once_per_explicit_version(seed_db, monkeypatch, stage):
    monkeypatch.setenv("APP_ENV", stage)
    passwords = {key: uuid4().hex for key in ("admin", "staff", "customer")}
    monkeypatch.setattr(seed, "initial_passwords", lambda _: passwords)

    def credentials():
        return dict(seed_db.execute("SELECT email, password_hash FROM users").fetchall())

    seed.main()
    old = credentials()
    passwords["admin"] = uuid4().hex
    seed.main()
    assert credentials() == old
    monkeypatch.setenv("ADMIN_PASSWORD_VERSION", "2")
    seed.main()
    updated = credentials()
    assert verify_password(passwords["admin"], updated[seed.ADMIN_EMAIL])
    assert updated == {**old, seed.ADMIN_EMAIL: updated[seed.ADMIN_EMAIL]}
    seed.main()
    assert credentials() == updated
    monkeypatch.setenv("ADMIN_PASSWORD_VERSION", "1")
    seed.main()
    assert credentials() == updated


def test_demo_secret_cannot_override_admin(monkeypatch):
    import boto3
    import load_secrets

    password = uuid4().hex
    secrets = {
        "admin-secret": {"admin": password, "version": 2},
        "demo-secret": {role: uuid4().hex for role in ("admin", "staff", "customer")},
    }
    monkeypatch.setattr(boto3, "client", lambda _: None)
    monkeypatch.setattr(load_secrets, "read_secret", lambda _, key, label: dict(secrets[key]))
    monkeypatch.setenv("SEED_SECRET_ID", "admin-secret")
    monkeypatch.setenv("DEMO_SECRET_ID", "demo-secret")
    monkeypatch.setenv("ADMIN_PASSWORD_VERSION", "1")
    with pytest.raises(SystemExit, match="version mismatch"):
        seed.initial_passwords("staging")
    monkeypatch.setenv("ADMIN_PASSWORD_VERSION", "2")
    assert seed.initial_passwords("staging")["admin"] == password

    def read_admin_only(_, key, label):
        assert key == "admin-secret"
        return dict(secrets[key])

    monkeypatch.setattr(load_secrets, "read_secret", read_admin_only)
    for stage in ("dev", "production"):
        assert seed.initial_passwords(stage) == secrets["admin-secret"]


def test_seed_never_elevates_an_existing_customer(seed_db, monkeypatch):
    monkeypatch.setenv("APP_ENV", "production")
    monkeypatch.setenv("ADMIN_PASSWORD_VERSION", "2")
    seed_db.execute("INSERT INTO users (email, password_hash, full_name) VALUES (%s,'old','User')",
                    (seed.ADMIN_EMAIL,))
    with pytest.raises(SystemExit, match="conflict"):
        seed.main()
    assert seed_db.execute("SELECT role, password_hash FROM users").fetchall() == [("customer", "old")]


def test_reject_unknown_stage_and_production_demo_override(monkeypatch):
    monkeypatch.delenv("APP_ENV", raising=False)
    with pytest.raises(SystemExit, match="APP_ENV"):
        seed.main()
    monkeypatch.setenv("APP_ENV", "prod")
    with pytest.raises(SystemExit, match="APP_ENV"):
        seed.main()
    monkeypatch.setenv("APP_ENV", "production")
    monkeypatch.setenv("SEED_DEMO_DATA", "true")
    with pytest.raises(SystemExit, match="forbidden"):
        seed.main()


def test_config_rejects_another_environments_seed_secret(monkeypatch):
    from load_secrets import apply_config

    monkeypatch.setenv("AWS_DEFAULT_REGION", "ap-southeast-1")
    monkeypatch.setenv("APP_ENV", "staging")
    monkeypatch.setenv("SEED_DEMO_DATA", "false")
    config = dict(AWS_DEFAULT_REGION="ap-southeast-1", APP_SECRET_ID="database",
                  MEDIA_BUCKET="images", REDIS_URL="redis://localhost:6379",
                  COOKIE_SECURE="true", SEED_DEMO_DATA="false",
                  SEED_ENVIRONMENT="dev", SEED_SECRET_ID="dev-accounts")
    with pytest.raises(SystemExit, match="APP_ENV"):
        apply_config(config)


def test_reseed_preserves_store_address_and_staff_assignment(seed_db, monkeypatch):
    monkeypatch.setenv("APP_ENV", "local")
    seed.main()
    first, second, _ = seed_db.execute("SELECT id FROM stores ORDER BY id").fetchall()
    staff = "SELECT store_id FROM users WHERE email = 'staff@orderly.vn'"
    assert seed_db.execute(staff).fetchone() == first
    seed_db.execute("UPDATE stores SET address = 'Địa chỉ mới' WHERE id = %s", first)
    seed_db.execute("INSERT INTO stores (name, address, open_hours) VALUES ('Orderly Q5', 'Q5', '07:00 - 22:00')")
    stores = seed_db.execute("SELECT * FROM stores ORDER BY id").fetchall()
    for assignment in (second, (None,)):
        seed_db.execute("UPDATE users SET store_id = %s WHERE role = 'staff'", assignment)
        seed.main()
        assert seed_db.execute(staff).fetchone() == assignment
        assert seed_db.execute("SELECT * FROM stores ORDER BY id").fetchall() == stores


def test_seed_skips_deleted_demo_users(seed_db, monkeypatch):
    monkeypatch.setenv("APP_ENV", "dev")
    monkeypatch.setattr(seed, "initial_passwords", lambda _: {"admin": uuid4().hex})
    seed.main()
    seed_db.execute("UPDATE users SET deleted_at = now(), password_hash = '' WHERE role <> 'admin'")
    before = snapshot(seed_db)
    seed.main()
    assert snapshot(seed_db) == before
    assert seed_db.execute("SELECT role FROM users WHERE deleted_at IS NULL").fetchall() == [("admin",)]
    assert not seed_db.execute("SELECT 1 FROM users WHERE deleted_at IS NOT NULL AND password_hash <> ''").fetchall()


@pytest.mark.parametrize("seed_db", ["before_user_purge"], indirect=True)
def test_upgrade_purges_soft_deleted_accounts_and_allows_email_reuse(seed_db, monkeypatch):
    monkeypatch.setenv("APP_ENV", "dev")
    monkeypatch.setattr(seed, "initial_passwords", lambda _: {"admin": uuid4().hex})
    old_fixture = seed_db.execute(
        "INSERT INTO users (email, password_hash, full_name, deleted_at)"
        " VALUES ('khach@orderly.vn', '', 'Người dùng đã xóa', now()) RETURNING id"
    ).fetchone()[0]
    old_customer = seed_db.execute(
        "INSERT INTO users (email, password_hash, full_name, deleted_at)"
        " VALUES ('deleted:42', '', 'Người dùng đã xóa', now()) RETURNING id"
    ).fetchone()[0]
    store_id = seed_db.execute(
        "INSERT INTO stores (name, address, open_hours) VALUES ('Orderly Test', 'Q1', '07:00 - 22:00') RETURNING id"
    ).fetchone()[0]
    seed_db.execute(
        "INSERT INTO orders (code, user_id, store_id, subtotal, total, points_earned, status)"
        " VALUES ('ODOLD', %s, %s, 50000, 50000, 5, 'completed')", (old_fixture, store_id),
    )
    migrate.main()

    assert seed_db.execute("SELECT id FROM users WHERE id IN (%s, %s)", (old_fixture, old_customer)).fetchall() == []
    assert seed_db.execute("SELECT email FROM deleted_seed_accounts").fetchall() == [("khach@orderly.vn",)]
    assert seed_db.execute(
        "SELECT user_id, account_deleted, total, points_earned FROM orders WHERE code = 'ODOLD'"
    ).fetchone() == (None, True, 50000, 5)
    seed.main()
    assert seed_db.execute("SELECT 1 FROM users WHERE email = 'khach@orderly.vn'").fetchone() is None

    fresh = seed_db.execute(
        "INSERT INTO users (email, full_name, password_hash) VALUES ('khach@orderly.vn', 'Khách mới', 'new-hash')"
        " RETURNING id",
    ).fetchone()[0]
    seed.main()
    assert seed_db.execute("SELECT id, password_hash, points FROM users WHERE email = 'khach@orderly.vn'").fetchone() == (
        fresh, "new-hash", 0,
    )


def test_seed_skips_closed_demo_branches(seed_db, monkeypatch):
    monkeypatch.setenv("APP_ENV", "local")
    with seed_db.cursor() as cursor:
        cursor.executemany(
            "INSERT INTO stores (name, address, open_hours, is_active) VALUES (%s, %s, %s, false)",
            seed.STORES,
        )

    seed.main()
    seed.main()

    assert seed_db.execute("SELECT COUNT(*) FROM stores").fetchone() == (len(seed.STORES),)
    assert seed_db.execute("SELECT COUNT(*) FROM stores WHERE is_active").fetchone() == (0,)
    assert seed_db.execute("SELECT store_id FROM users WHERE role = 'staff'").fetchone() == (None,)
    assert seed_db.execute("SELECT COUNT(*) FROM orders").fetchone() == (0,)
