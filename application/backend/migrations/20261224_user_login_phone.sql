ALTER TABLE users
    ADD COLUMN login_phone TEXT
    CHECK (login_phone ~ '^[+][1-9][0-9]{7,14}$');

WITH cleaned AS (
    SELECT id, regexp_replace(phone, '[[:space:]().-]', '', 'g') AS number
    FROM users
    WHERE deleted_at IS NULL AND phone IS NOT NULL
), normalized AS (
    SELECT id, CASE
        WHEN number ~ '^0[35789][0-9]{8}$' THEN '+84' || substr(number, 2)
        WHEN number ~ '^[+][1-9][0-9]{7,14}$' THEN number
    END AS number
    FROM cleaned
), unshared AS (
    SELECT min(id) AS id, number
    FROM normalized
    WHERE number IS NOT NULL
    GROUP BY number
    HAVING count(*) = 1
)
UPDATE users
SET login_phone = unshared.number
FROM unshared
WHERE users.id = unshared.id;

CREATE UNIQUE INDEX users_login_phone_idx
    ON users (login_phone)
    WHERE deleted_at IS NULL AND login_phone IS NOT NULL;
