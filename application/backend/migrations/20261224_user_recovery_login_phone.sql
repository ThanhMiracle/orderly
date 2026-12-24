UPDATE users
SET recovery_phone = NULL, recovery_code_digest = NULL
WHERE recovery_phone IS NOT NULL AND recovery_phone IS DISTINCT FROM login_phone;

ALTER TABLE users
    DROP CONSTRAINT users_recovery_code_requires_phone,
    ADD CONSTRAINT users_recovery_code_matches_login_phone
        CHECK (
            recovery_code_digest IS NULL
            OR (login_phone IS NOT NULL AND recovery_phone IS NOT DISTINCT FROM login_phone)
        );

CREATE FUNCTION revoke_recovery_code_on_phone_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    NEW.recovery_phone := NULL;
    NEW.recovery_code_digest := NULL;
    RETURN NEW;
END;
$$;

CREATE TRIGGER users_revoke_recovery_code_on_phone_change
BEFORE UPDATE OF login_phone ON users
FOR EACH ROW
WHEN (OLD.login_phone IS DISTINCT FROM NEW.login_phone)
EXECUTE FUNCTION revoke_recovery_code_on_phone_change();
