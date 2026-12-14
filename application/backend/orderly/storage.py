"""Image storage. Every menu image, seeded or uploaded, lives in the media bucket under media/
and is served to browsers at /media/*. The database only keeps the URL path.

STORAGE=s3     any S3-compatible store (LocalStack locally via S3_ENDPOINT_URL).
STORAGE=local  plain folder, used by the tests so they need no S3.
"""
import os
import uuid

from .config import settings

ALLOWED = {"image/jpeg": ".jpg", "image/png": ".png", "image/webp": ".webp", "image/svg+xml": ".svg"}
MAX_BYTES = 2 * 1024 * 1024
_client = None


def _s3():
    global _client
    if _client is None:
        import boto3  # imported lazily so the folder mode needs no S3 setup

        _client = boto3.client(
            "s3",
            endpoint_url=settings.s3_endpoint_url,
            region_name=os.environ.get("S3_REGION"),
            aws_access_key_id=os.environ.get("S3_ACCESS_KEY_ID"),
            aws_secret_access_key=os.environ.get("S3_SECRET_ACCESS_KEY"),
        )
    return _client


def ensure_bucket() -> None:
    """Local only (S3_ENDPOINT_URL set): create the bucket on first run."""
    if settings.storage == "s3" and settings.s3_endpoint_url:
        try:
            _s3().head_bucket(Bucket=settings.media_bucket)
        except Exception:  # noqa: BLE001
            _s3().create_bucket(Bucket=settings.media_bucket, CreateBucketConfiguration={"LocationConstraint": _s3().meta.region_name})


def get_item_image(filename: str, *, head: bool = False):
    client = _s3()
    operation = client.head_object if head else client.get_object
    return operation(Bucket=settings.media_bucket, Key=f"media/items/{filename}")


def put(key: str, data: bytes, content_type: str) -> str:
    """Store bytes at media/<key> and return the public URL path (/media/<key>)."""
    if settings.storage == "s3":
        _s3().put_object(
            Bucket=settings.media_bucket, Key=f"media/{key}", Body=data, ContentType=content_type,
            CacheControl="public, max-age=31536000, immutable",
        )
    else:
        path = os.path.join(settings.media_dir, key)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "wb") as f:
            f.write(data)
    return f"{settings.media_base_url}/{key}"


def save_image(data: bytes, content_type: str) -> str:
    # A new random name per upload: the file never changes, so it can be cached forever.
    return put(f"items/{uuid.uuid4().hex}{ALLOWED[content_type]}", data, content_type)
