-- Remember deleted demo accounts across deploys while releasing their email addresses.
CREATE TABLE deleted_seed_accounts (
    email TEXT PRIMARY KEY
);

ALTER TABLE orders
    ADD COLUMN account_deleted BOOLEAN NOT NULL DEFAULT false,
    DROP CONSTRAINT orders_guest_checkout_check,
    ADD CONSTRAINT orders_guest_checkout_check CHECK (
        (account_deleted AND user_id IS NULL AND guest_name IS NULL
         AND guest_phone IS NULL AND guest_token_hash IS NULL)
        OR (
            NOT account_deleted
            AND (user_id IS NOT NULL OR (
                guest_name IS NOT NULL AND guest_phone IS NOT NULL
                AND guest_token_hash IS NOT NULL AND points_earned = 0
            ))
        )
    );

ALTER TABLE order_events
    DROP CONSTRAINT order_events_actor_id_fkey,
    ADD CONSTRAINT order_events_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES users(id) ON DELETE SET NULL;

ALTER TABLE reviews
    ALTER COLUMN user_id DROP NOT NULL,
    DROP CONSTRAINT reviews_user_id_fkey,
    ADD CONSTRAINT reviews_user_id_fkey FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE SET NULL;

ALTER TABLE chat_threads
    ALTER COLUMN customer_id DROP NOT NULL,
    DROP CONSTRAINT chat_threads_customer_id_fkey,
    ADD CONSTRAINT chat_threads_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES users(id) ON DELETE SET NULL;

ALTER TABLE chat_messages
    ALTER COLUMN sender_id DROP NOT NULL,
    DROP CONSTRAINT chat_messages_sender_id_fkey,
    ADD CONSTRAINT chat_messages_sender_id_fkey FOREIGN KEY (sender_id) REFERENCES users(id) ON DELETE SET NULL;

-- The previous deletion code retained only seed addresses on deleted rows.
INSERT INTO deleted_seed_accounts (email)
SELECT email FROM users WHERE deleted_at IS NOT NULL AND email NOT LIKE 'deleted:%';

UPDATE orders
SET user_id = NULL, account_deleted = true, guest_name = NULL, guest_phone = NULL, guest_token_hash = NULL
WHERE user_id IN (SELECT id FROM users WHERE deleted_at IS NOT NULL);

DELETE FROM users WHERE deleted_at IS NOT NULL;
