CREATE TABLE chat_threads (
    id          BIGSERIAL PRIMARY KEY,
    customer_id BIGINT NOT NULL REFERENCES users(id),
    order_id    BIGINT UNIQUE REFERENCES orders(id) ON DELETE CASCADE
);

CREATE UNIQUE INDEX chat_threads_general_idx ON chat_threads (customer_id) WHERE order_id IS NULL;
CREATE INDEX chat_threads_customer_idx ON chat_threads (customer_id);

CREATE TABLE chat_messages (
    id          BIGSERIAL PRIMARY KEY,
    thread_id   BIGINT NOT NULL REFERENCES chat_threads(id) ON DELETE CASCADE,
    sender_id   BIGINT NOT NULL REFERENCES users(id),
    sender_role TEXT NOT NULL CHECK (sender_role IN ('customer', 'staff', 'admin')),
    client_id   UUID NOT NULL,
    body        TEXT NOT NULL CHECK (char_length(body) BETWEEN 1 AND 2000),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
    UNIQUE (thread_id, sender_id, client_id)
);

CREATE INDEX chat_messages_thread_idx ON chat_messages (thread_id, id DESC);
