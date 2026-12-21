from fastapi import APIRouter, Depends, HTTPException, Request, Response
from pydantic import BaseModel, EmailStr, Field

from .. import db
from ..cache import hit_rate_limit
from ..config import settings
from ..deps import COOKIE, _token, current_user
from ..security import create_session, delete_session, hash_password, verify_password

router = APIRouter(prefix="/api/auth", tags=["auth"])


class RegisterIn(BaseModel):
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)
    full_name: str = Field(min_length=2, max_length=80)
    phone: str | None = Field(default=None, max_length=20)


class LoginIn(BaseModel):
    email: EmailStr
    password: str


def _client_ip(request: Request) -> str:
    # Behind proxies the real client is the first X-Forwarded-For entry.
    fwd = request.headers.get("x-forwarded-for")
    return fwd.split(",")[0].strip() if fwd else (request.client.host if request.client else "unknown")


def _start_session(response: Response, user_id: int) -> str:
    token = create_session(user_id)
    response.set_cookie(
        COOKIE, token, max_age=settings.session_ttl_seconds, httponly=True,
        secure=settings.cookie_secure, samesite="lax", path="/",
    )
    return token


@router.post("/register", status_code=201)
def register(body: RegisterIn, response: Response):
    if db.fetch_one("SELECT 1 FROM users WHERE email = %s", (body.email.lower(),)):
        raise HTTPException(409, "Email này đã có tài khoản")
    user = db.fetch_one(
        "INSERT INTO users (email, password_hash, full_name, phone) VALUES (%s,%s,%s,%s)"
        " RETURNING id, email, full_name, role, store_id, points, created_at",
        (body.email.lower(), hash_password(body.password), body.full_name.strip(), body.phone),
    )
    _start_session(response, user["id"])
    return user


@router.post("/login")
def login(body: LoginIn, request: Request, response: Response):
    if hit_rate_limit(f"rl:login:{_client_ip(request)}", settings.login_rate_limit_per_minute):
        raise HTTPException(429, "Bạn thử đăng nhập quá nhiều lần, chờ một phút rồi thử lại")
    row = db.fetch_one("SELECT * FROM users WHERE email = %s AND deleted_at IS NULL", (body.email.lower(),))
    if not row or not verify_password(body.password, row["password_hash"]):
        raise HTTPException(401, "Email hoặc mật khẩu không đúng")
    _start_session(response, row["id"])
    return {k: row[k] for k in ("id", "email", "full_name", "role", "store_id", "points", "created_at")}


@router.post("/logout", status_code=204)
def logout(request: Request, response: Response):
    if token := _token(request):
        delete_session(token)
    response.delete_cookie(COOKIE, path="/")


@router.get("/me")
def me(user: dict = Depends(current_user)):
    return user
