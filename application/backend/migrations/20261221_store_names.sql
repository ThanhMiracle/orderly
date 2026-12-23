-- Retire the old checkout fixture once, before admins can create their own stores.
UPDATE stores SET is_active = false
WHERE is_active AND name = 'Cửa hàng kiểm thử' AND address = 'Staging';

-- The barista filter identifies active stores by name. Addresses can change.
CREATE UNIQUE INDEX stores_active_name ON stores (lower(btrim(name))) WHERE is_active;
