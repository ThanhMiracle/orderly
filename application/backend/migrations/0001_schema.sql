-- Orderly schema. Migrations are forward-only: never edit a file that already ran in an environment.
CREATE TABLE users (
    id            BIGSERIAL PRIMARY KEY,
    email         TEXT NOT NULL UNIQUE,
    password_hash TEXT NOT NULL,
    full_name     TEXT NOT NULL,
    phone         TEXT,
    role          TEXT NOT NULL DEFAULT 'customer' CHECK (role IN ('customer', 'staff', 'admin')),
    points        INT  NOT NULL DEFAULT 0,
    created_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE stores (
    id         SERIAL PRIMARY KEY,
    name       TEXT NOT NULL,
    address    TEXT NOT NULL,
    open_hours TEXT NOT NULL,
    is_active  BOOLEAN NOT NULL DEFAULT true
);

CREATE TABLE categories (
    id    SERIAL PRIMARY KEY,
    slug  TEXT NOT NULL UNIQUE,
    name  TEXT NOT NULL,
    sort  INT  NOT NULL DEFAULT 0
);

CREATE TABLE menu_items (
    id           SERIAL PRIMARY KEY,
    category_id  INT  NOT NULL REFERENCES categories(id),
    name         TEXT NOT NULL,
    description  TEXT NOT NULL DEFAULT '',
    price        INT  NOT NULL CHECK (price >= 0),
    image_url    TEXT,
    is_available BOOLEAN NOT NULL DEFAULT true,
    is_featured  BOOLEAN NOT NULL DEFAULT false,
    tags         TEXT[] NOT NULL DEFAULT '{}',
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at   TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX menu_items_category_idx ON menu_items (category_id);

CREATE TABLE promotions (
    code          TEXT PRIMARY KEY,
    description   TEXT NOT NULL,
    percent_off   INT  NOT NULL CHECK (percent_off BETWEEN 1 AND 100),
    max_discount  INT  NOT NULL DEFAULT 0,      -- 0 = no cap
    min_subtotal  INT  NOT NULL DEFAULT 0,
    first_order_only BOOLEAN NOT NULL DEFAULT false,
    is_active     BOOLEAN NOT NULL DEFAULT true,
    expires_at    TIMESTAMPTZ
);

CREATE TABLE orders (
    id          BIGSERIAL PRIMARY KEY,
    code        TEXT NOT NULL UNIQUE,
    user_id     BIGINT NOT NULL REFERENCES users(id),
    store_id    INT    NOT NULL REFERENCES stores(id),
    status      TEXT   NOT NULL DEFAULT 'pending'
                CHECK (status IN ('pending', 'preparing', 'ready', 'completed', 'cancelled')),
    subtotal    INT NOT NULL,
    discount    INT NOT NULL DEFAULT 0,
    total       INT NOT NULL,
    promo_code  TEXT REFERENCES promotions(code),
    note        TEXT NOT NULL DEFAULT '',
    points_earned INT NOT NULL DEFAULT 0,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX orders_user_idx ON orders (user_id, created_at DESC);
CREATE INDEX orders_status_idx ON orders (status) WHERE status IN ('pending', 'preparing', 'ready');
CREATE INDEX orders_created_idx ON orders (created_at);

CREATE TABLE order_items (
    id          BIGSERIAL PRIMARY KEY,
    order_id    BIGINT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    item_id     INT    NOT NULL REFERENCES menu_items(id),
    name        TEXT   NOT NULL,          -- copied so later menu edits do not rewrite history
    unit_price  INT    NOT NULL,
    quantity    INT    NOT NULL CHECK (quantity BETWEEN 1 AND 20),
    options     JSONB  NOT NULL DEFAULT '{}',
    line_total  INT    NOT NULL
);
CREATE INDEX order_items_order_idx ON order_items (order_id);

CREATE TABLE order_events (
    id         BIGSERIAL PRIMARY KEY,
    order_id   BIGINT NOT NULL REFERENCES orders(id) ON DELETE CASCADE,
    status     TEXT   NOT NULL,
    actor_id   BIGINT REFERENCES users(id),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX order_events_order_idx ON order_events (order_id);

CREATE TABLE reviews (
    id         BIGSERIAL PRIMARY KEY,
    item_id    INT    NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
    user_id    BIGINT NOT NULL REFERENCES users(id),
    rating     INT    NOT NULL CHECK (rating BETWEEN 1 AND 5),
    comment    TEXT   NOT NULL DEFAULT '',
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (item_id, user_id)
);

CREATE TABLE favorites (
    user_id    BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    item_id    INT    NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, item_id)
);

-- Filled by the worker from the Redis stream: one row per store per day.
CREATE TABLE daily_sales (
    day        DATE NOT NULL,
    store_id   INT  NOT NULL REFERENCES stores(id),
    orders     INT  NOT NULL DEFAULT 0,
    revenue    BIGINT NOT NULL DEFAULT 0,
    PRIMARY KEY (day, store_id)
);
