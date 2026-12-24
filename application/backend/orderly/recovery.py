"""Offline, single-use account recovery codes."""
import hashlib
import re
import secrets

from . import db
from .security import hash_password


def _digest(code: str) -> str:
    return hashlib.sha256(code.encode("ascii")).hexdigest()


def replace_code(user_id: int, phone: str, current_hash: str) -> str | None:
    code = secrets.token_hex(16).upper()
    updated = db.fetch_one(
        """UPDATE users SET recovery_phone = login_phone, recovery_code_digest = %s
           WHERE id = %s AND login_phone = %s AND password_hash = %s AND deleted_at IS NULL RETURNING id""",
        (_digest(code), user_id, phone, current_hash),
    )
    if updated:
        return "-".join(code[i:i + 4] for i in range(0, len(code), 4))
    return None


def reset_password(phone: str, recovery_code: str, password: str) -> int | None:
    code = re.sub(r"[\s-]", "", recovery_code)
    if not re.fullmatch(r"[0-9a-fA-F]{32}", code):
        return None
    with db.conn() as conn:
        user = conn.execute(
            """SELECT id FROM users
               WHERE recovery_code_digest = %s AND recovery_phone = %s AND recovery_phone = login_phone
                 AND deleted_at IS NULL
               FOR UPDATE""",
            (_digest(code.upper()), phone),
        ).fetchone()
        if not user:
            return None
        conn.execute(
            """UPDATE users SET password_hash = %s, recovery_code_digest = NULL,
                      session_version = session_version + 1 WHERE id = %s""",
            (hash_password(password), user["id"]),
        )
        return user["id"]
