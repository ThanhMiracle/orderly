"""All configuration comes from environment variables (12-factor), so the same image runs everywhere."""
import json
import os
from dataclasses import dataclass, field
from urllib.parse import quote


def _database_url() -> str:
    if url := os.environ.get("DATABASE_URL"):
        return url
    # Either DATABASE_URL, or DB_HOST/DB_PORT/DB_NAME plus DB_SECRET (JSON with username/password).
    secret = json.loads(os.environ.get("DB_SECRET", "{}"))
    user = quote(secret.get("username", os.environ.get("DB_USER", "orderly")), safe="")
    password = quote(secret.get("password", os.environ.get("DB_PASSWORD", "")), safe="")
    host = os.environ.get("DB_HOST", "localhost")
    port = os.environ.get("DB_PORT", "5432")
    name = os.environ.get("DB_NAME", "orderly")
    sslmode = os.environ.get("DB_SSLMODE", "require")
    return f"postgresql://{user}:{password}@{host}:{port}/{name}?sslmode={sslmode}"


def _csv(name: str) -> list[str]:
    return [v.strip() for v in os.environ.get(name, "").split(",") if v.strip()]


@dataclass(frozen=True)
class Settings:
    database_url: str = field(default_factory=_database_url)
    redis_url: str = field(default_factory=lambda: os.environ.get("REDIS_URL", "redis://localhost:6379/0"))
    allowed_origins: list[str] = field(default_factory=lambda: _csv("ALLOWED_ORIGINS"))
    cookie_secure: bool = field(default_factory=lambda: os.environ.get("COOKIE_SECURE", "true") == "true")
    session_ttl_seconds: int = field(default_factory=lambda: int(os.environ.get("SESSION_TTL_SECONDS", str(7 * 86400))))
    menu_cache_ttl_seconds: int = field(default_factory=lambda: int(os.environ.get("MENU_CACHE_TTL_SECONDS", "300")))
    login_rate_limit_per_minute: int = field(default_factory=lambda: int(os.environ.get("LOGIN_RATE_LIMIT", "10")))
    # s3: files go to MEDIA_BUCKET under media/ and are served at /media/*.
    # local: a plain folder, used by the tests.
    storage: str = field(default_factory=lambda: os.environ.get("STORAGE", "local"))
    media_dir: str = field(default_factory=lambda: os.environ.get("MEDIA_DIR", "/tmp/orderly-media"))
    media_bucket: str = field(default_factory=lambda: os.environ.get("MEDIA_BUCKET", ""))
    media_base_url: str = field(default_factory=lambda: os.environ.get("MEDIA_BASE_URL", "/media"))
    # Only set locally (LocalStack). Otherwise boto3 uses its normal endpoint and credential chain.
    s3_endpoint_url: str | None = field(default_factory=lambda: os.environ.get("S3_ENDPOINT_URL") or None)
    app_version: str = field(default_factory=lambda: os.environ.get("APP_VERSION", "dev"))


settings = Settings()
