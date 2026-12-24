ALTER TABLE users
    ADD COLUMN recovery_phone TEXT,
    ADD COLUMN recovery_code_digest TEXT,
    ADD COLUMN session_version INTEGER NOT NULL DEFAULT 0,
    ADD CONSTRAINT users_recovery_code_requires_phone
        CHECK (recovery_code_digest IS NULL OR recovery_phone IS NOT NULL);

CREATE UNIQUE INDEX users_recovery_code_digest_idx
    ON users (recovery_code_digest)
    WHERE recovery_code_digest IS NOT NULL;
