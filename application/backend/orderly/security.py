"""Password hashing (scrypt from the standard library) and opaque session tokens kept in Redis."""
import hashlib
import hmac
import os
import secrets

from .cache import r
from .config import settings

_N, _R, _P = 2**14, 8, 1


def hash_password(password: str) -> str:
    salt = os.urandom(16)
    digest = hashlib.scrypt(password.encode(), salt=salt, n=_N, r=_R, p=_P)
    return f"scrypt${salt.hex()}${digest.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        _, salt_hex, digest_hex = stored.split("$")
    except ValueError:
        return False
    digest = hashlib.scrypt(password.encode(), salt=bytes.fromhex(salt_hex), n=_N, r=_R, p=_P)
    return hmac.compare_digest(digest.hex(), digest_hex)


# Sessions live in Redis, not in the process memory, so any API instance can serve any request
# and a logout takes effect everywhere at once.
def create_session(user_id: int, version: int) -> str:
    token = secrets.token_urlsafe(32)
    if version:
        with r.pipeline() as pipe:
            pipe.set(f"session:{token}", user_id, ex=settings.session_ttl_seconds)
            pipe.set(f"session-version:{token}", version, ex=settings.session_ttl_seconds)
            pipe.execute()
    else:
        r.set(f"session:{token}", user_id, ex=settings.session_ttl_seconds)
    return token


def read_session(token: str) -> tuple[int, int] | None:
    user_id, version = r.mget(f"session:{token}", f"session-version:{token}")
    return (int(user_id), int(version or 0)) if user_id else None


def delete_session(token: str) -> None:
    r.delete(f"session:{token}", f"session-version:{token}")
