ALTER TABLE users ADD COLUMN store_id INTEGER REFERENCES stores(id),
    ADD CONSTRAINT only_staff_has_store CHECK (role = 'staff' OR store_id IS NULL);

-- Upgrade the existing demo barista once. Other employees wait for admin assignment.
UPDATE users SET store_id = (
    SELECT id FROM stores WHERE is_active AND name = 'Orderly Nguyễn Huệ'
)
WHERE role = 'staff' AND email = 'staff@orderly.vn' AND full_name = 'Lê Minh Khôi';
