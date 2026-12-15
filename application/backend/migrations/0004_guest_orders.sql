ALTER TABLE orders
    ALTER COLUMN user_id DROP NOT NULL,
    ADD COLUMN guest_name TEXT,
    ADD COLUMN guest_phone TEXT,
    ADD COLUMN guest_token_hash TEXT,
    ADD CONSTRAINT orders_guest_checkout_check CHECK (
        user_id IS NOT NULL OR (
            guest_name IS NOT NULL AND guest_phone IS NOT NULL
            AND guest_token_hash IS NOT NULL AND points_earned = 0
        )
    );
