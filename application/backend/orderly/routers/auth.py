import os
import secrets

from fastapi import APIRouter, Depends, HTTPException, Request, Response
from psycopg.errors import UniqueViolation
from pydantic import AliasChoices, BaseModel, EmailStr, Field, SecretStr, TypeAdapter, ValidationError

from .. import db, recovery
from ..cache import hit_rate_limit, publish_access_change
from ..config import settings
from ..deps import COOKIE, _token, current_user
from ..phone import normalize_phone
from ..security import create_session, delete_session, hash_password, verify_password

router = APIRouter(prefix="/api/auth", tags=["auth"])
email_address = TypeAdapter(EmailStr)
dummy_password_hash = hash_password(secrets.token_urlsafe(32))


class RegisterIn(BaseModel):
    email: EmailStr
    password: str = Field(min_length=8, max_length=128)
    full_name: str = Field(min_length=2, max_length=80)
    phone: str | None = Field(default=None, max_length=20)


class LoginIn(BaseModel):
    identifier: str = Field(max_length=320, validation_alias=AliasChoices("identifier", "email", "phone"))
    password: SecretStr


class PhoneIn(BaseModel):
    phone: str = Field(max_length=32)


class ConfirmPhoneIn(PhoneIn):
    current_password: SecretStr


class CreateRecoveryCodeIn(BaseModel):
    current_password: SecretStr
    phone: str | None = Field(default=None, max_length=32)


class ResetPasswordIn(PhoneIn):
    code: SecretStr
    password: SecretStr


def _client_ip(request: Request) -> str:
    # nginx appends its peer. On AWS the ALB appends the client one position earlier.
    forwarded = request.headers.get("x-forwarded-for", "").split(",")
    behind_alb = os.getenv("APP_ENV") in {"dev", "staging", "production"}
    address = forwarded[-2] if behind_alb and len(forwarded) >= 2 else forwarded[-1]
    return address.strip() or (request.client.host if request.client else "unknown")


def _start_session(response: Response, user_id: int, session_version: int) -> None:
    token = create_session(user_id, session_version)
    response.set_cookie(
        COOKIE, token, max_age=settings.session_ttl_seconds, httponly=True,
        secure=settings.cookie_secure, samesite="lax", path="/",
    )


def _phone_number(value: str) -> str:
    if phone := normalize_phone(value):
        return phone
    raise HTTPException(400, "Số điện thoại không hợp lệ")


def _confirm_current_password(user_id: int, password: str) -> dict:
    account = db.fetch_one(
        "SELECT password_hash, login_phone FROM users WHERE id = %s AND deleted_at IS NULL",
        (user_id,),
    )
    if not account or len(password) > 128 or not verify_password(password, account["password_hash"]):
        raise HTTPException(400, "Mật khẩu hiện tại không đúng")
    return account


def _find_login(identifier: str) -> dict | None:
    if "@" in identifier:
        try:
            email = email_address.validate_python(identifier)
        except ValidationError:
            return None
        return db.fetch_one("SELECT * FROM users WHERE email = %s AND deleted_at IS NULL", (email.lower(),))
    if phone := normalize_phone(identifier):
        return db.fetch_one("SELECT * FROM users WHERE login_phone = %s AND deleted_at IS NULL", (phone,))
    return None


@router.post("/register", status_code=201)
def register(body: RegisterIn, response: Response):
    password_hash = hash_password(body.password)
    with db.conn() as conn:
        user = conn.execute(
            "INSERT INTO users (email, password_hash, full_name, phone) VALUES (%s,%s,%s,%s)"
            " ON CONFLICT (email) DO NOTHING"
            " RETURNING id, email, full_name, role, store_id, points, created_at, login_phone",
            (body.email.lower(), password_hash, body.full_name.strip(), body.phone),
        ).fetchone()
        if not user:
            raise HTTPException(409, "Email này đã có tài khoản")
        if phone := normalize_phone(body.phone or ""):
            try:
                with conn.transaction():
                    conn.execute("UPDATE users SET login_phone = %s WHERE id = %s", (phone, user["id"]))
            except UniqueViolation as exc:
                if exc.diag.constraint_name != "users_login_phone_idx":
                    raise
                # A contact number may be shared. Keep registration available with email.
            else:
                user["login_phone"] = phone
    _start_session(response, user["id"], 0)
    return user


@router.post("/login")
def login(body: LoginIn, request: Request, response: Response):
    if hit_rate_limit(f"rl:login:{_client_ip(request)}", settings.login_rate_limit_per_minute):
        raise HTTPException(429, "Bạn thử đăng nhập quá nhiều lần, chờ một phút rồi thử lại")
    row = _find_login(body.identifier.strip())
    password = body.password.get_secret_value()
    valid = len(password) <= 128 and verify_password(password, row["password_hash"] if row else dummy_password_hash)
    if not row or not valid:
        raise HTTPException(401, "Email, số điện thoại hoặc mật khẩu không đúng")
    _start_session(response, row["id"], row["session_version"])
    return {k: row[k] for k in ("id", "email", "full_name", "role", "store_id", "points", "created_at")}


@router.get("/login-phone")
def login_phone(response: Response, user: dict = Depends(current_user)):
    response.headers["Cache-Control"] = "no-store"
    row = db.fetch_one("SELECT login_phone FROM users WHERE id = %s AND deleted_at IS NULL", (user["id"],))
    if not row:
        raise HTTPException(401, "Bạn cần đăng nhập")
    return row


@router.put("/login-phone")
def set_login_phone(body: ConfirmPhoneIn, response: Response, user: dict = Depends(current_user)):
    if hit_rate_limit(f"rl:login-phone:{user['id']}", 5, fail_closed=True):
        raise HTTPException(429, "Bạn đã thử quá nhiều lần, hãy thử lại sau")
    phone = _phone_number(body.phone)
    account = _confirm_current_password(user["id"], body.current_password.get_secret_value())
    try:
        row = db.fetch_one(
            """UPDATE users SET login_phone = %s WHERE id = %s AND password_hash = %s
               AND deleted_at IS NULL RETURNING login_phone""",
            (phone, user["id"], account["password_hash"]),
        )
    except UniqueViolation as exc:
        if exc.diag.constraint_name != "users_login_phone_idx":
            raise
        raise HTTPException(409, "Số điện thoại này đã được dùng để đăng nhập") from None
    if not row:
        raise HTTPException(409, "Mật khẩu vừa thay đổi. Vui lòng đăng nhập lại.")
    response.headers["Cache-Control"] = "no-store"
    return row


@router.get("/recovery-code")
def recovery_status(response: Response, user: dict = Depends(current_user)):
    response.headers["Cache-Control"] = "no-store"
    account = db.fetch_one(
        """SELECT login_phone AS phone, recovery_code_digest IS NOT NULL AS has_code
           FROM users WHERE id = %s AND deleted_at IS NULL""",
        (user["id"],),
    )
    if not account:
        raise HTTPException(401, "Bạn cần đăng nhập")
    return account


@router.post("/recovery-code")
def create_recovery_code(body: CreateRecoveryCodeIn, response: Response, user: dict = Depends(current_user)):
    if hit_rate_limit(f"rl:create-recovery-code:{user['id']}", 5, fail_closed=True):
        raise HTTPException(429, "Bạn đã thử quá nhiều lần, hãy thử lại sau")
    account = _confirm_current_password(user["id"], body.current_password.get_secret_value())
    phone = account["login_phone"]
    if not phone:
        raise HTTPException(409, "Hãy lưu số điện thoại đăng nhập trước khi tạo mã khôi phục")
    if body.phone is not None and _phone_number(body.phone) != phone:
        raise HTTPException(400, "Hãy dùng số điện thoại đăng nhập hiện tại")
    code = recovery.replace_code(user["id"], phone, account["password_hash"])
    if not code:
        raise HTTPException(409, "Thông tin tài khoản vừa thay đổi. Vui lòng tải lại trang và thử lại.")
    response.headers["Cache-Control"] = "no-store"
    return {"code": code, "phone": phone}


@router.post("/reset-password", status_code=204)
def reset_password(body: ResetPasswordIn, request: Request, response: Response):
    if hit_rate_limit(f"rl:reset-password:{_client_ip(request)}", 10, fail_closed=True):
        raise HTTPException(429, "Bạn đã thử quá nhiều lần, hãy thử lại sau")
    password = body.password.get_secret_value()
    if not 8 <= len(password) <= 128:
        raise HTTPException(400, "Mật khẩu phải có từ 8 đến 128 ký tự")
    code = body.code.get_secret_value()
    user_id = recovery.reset_password(_phone_number(body.phone), code, password) if len(code) <= 64 else None
    if not user_id:
        raise HTTPException(400, "Số điện thoại hoặc mã khôi phục không đúng")
    publish_access_change(user_id)
    response.headers["Cache-Control"] = "no-store"
    response.delete_cookie(COOKIE, path="/")


@router.post("/logout", status_code=204)
def logout(request: Request, response: Response):
    if token := _token(request):
        delete_session(token)
    response.delete_cookie(COOKIE, path="/")


@router.get("/me")
def me(user: dict = Depends(current_user)):
    return user
