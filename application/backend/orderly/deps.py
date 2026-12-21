"""FastAPI dependencies: who is calling, and are they allowed."""
from fastapi import Depends, HTTPException, Request

from . import db
from .security import session_user_id

COOKIE = "orderly_session"


def _token(request: Request) -> str | None:
    auth = request.headers.get("authorization", "")
    if auth.lower().startswith("bearer "):
        return auth[7:]
    return request.cookies.get(COOKIE)


def optional_user(request: Request) -> dict | None:
    token = _token(request)
    if not token:
        return None
    user_id = session_user_id(token)
    if not user_id:
        return None
    return db.fetch_one(
        "SELECT id, email, full_name, role, store_id, points, created_at FROM users"
        " WHERE id = %s AND deleted_at IS NULL", (user_id,)
    )


def current_user(user: dict | None = Depends(optional_user)) -> dict:
    if not user:
        raise HTTPException(401, "Bạn cần đăng nhập")
    return user


def require_role(*roles: str):
    def check(user: dict = Depends(current_user)) -> dict:
        if user["role"] not in roles:
            raise HTTPException(403, "Bạn không có quyền làm việc này")
        return user
    return check


def staff_only(user: dict = Depends(current_user)) -> dict:
    if user["role"] not in ("staff", "admin"):
        raise HTTPException(403, "Bạn không có quyền làm việc này")
    if user["role"] == "staff" and user["store_id"] is None:
        raise HTTPException(403, "Bạn chưa được phân công chi nhánh")
    return user


admin_only = require_role("admin")
