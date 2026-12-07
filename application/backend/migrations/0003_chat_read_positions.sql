CREATE TABLE chat_read_positions (
    user_id    BIGINT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    thread_id  BIGINT NOT NULL REFERENCES chat_threads(id) ON DELETE CASCADE,
    message_id BIGINT NOT NULL CHECK (message_id > 0),
    PRIMARY KEY (user_id, thread_id)
);

-- Start the new badge with messages received after this upgrade.
INSERT INTO chat_read_positions (user_id, thread_id, message_id)
SELECT u.id, t.id, latest.message_id
FROM (
    SELECT thread_id, max(id) AS message_id FROM chat_messages GROUP BY thread_id
) latest
JOIN chat_threads t ON t.id = latest.thread_id
JOIN users u ON u.id = t.customer_id OR u.role IN ('staff', 'admin');
