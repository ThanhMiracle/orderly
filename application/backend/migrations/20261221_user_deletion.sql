-- Keep the user ID for orders, reviews and chat history.
ALTER TABLE users ADD COLUMN deleted_at TIMESTAMPTZ;
