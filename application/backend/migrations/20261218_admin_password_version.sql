-- Version 1 preserves the password of any account created before this migration.
ALTER TABLE users ADD COLUMN IF NOT EXISTS admin_password_version INTEGER NOT NULL DEFAULT 1;
