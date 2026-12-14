"""Orderly API entrypoint."""
import json
import logging
import os
import time
import uuid
from contextlib import asynccontextmanager, closing

from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles

from . import db
from .cache import r
from .config import settings
from .routers import admin, auth, chat, menu, orders

logging.basicConfig(level=logging.INFO, format="%(message)s")
log = logging.getLogger("orderly")


@asynccontextmanager
async def lifespan(_: FastAPI):
    db.pool.open(wait=False)
    yield
    db.pool.close()


app = FastAPI(title="Orderly API", version=settings.app_version, lifespan=lifespan, docs_url="/api/docs", openapi_url="/api/openapi.json")

if settings.allowed_origins:
    # Only needed when the site and the API are served from different domains.
    app.add_middleware(
        CORSMiddleware, allow_origins=settings.allowed_origins, allow_credentials=True,
        allow_methods=["GET", "POST", "PUT", "PATCH", "DELETE"], allow_headers=["Content-Type", "Authorization"],
    )


@app.middleware("http")
async def access_log(request: Request, call_next):
    # One JSON line per request: CloudWatch Logs Insights can filter and aggregate these directly.
    request_id = request.headers.get("x-amz-cf-id") or request.headers.get("x-request-id") or uuid.uuid4().hex
    start = time.perf_counter()
    try:
        response = await call_next(request)
    except Exception:
        log.exception(json.dumps({"level": "error", "path": request.url.path, "request_id": request_id}))
        response = JSONResponse({"detail": "Lỗi máy chủ, vui lòng thử lại"}, status_code=500)
    if request.url.path != "/health":
        log.info(json.dumps({
            "level": "info", "method": request.method, "path": request.url.path, "status": response.status_code,
            "ms": round((time.perf_counter() - start) * 1000, 1), "request_id": request_id,
        }))
    response.headers["X-Request-Id"] = request_id
    return response


@app.get("/health")
def health():
    # Liveness check: no DB or Redis calls, so a short database outage does not make
    # a health checker restart every API instance at once. /api/ready checks dependencies.
    return {"status": "ok", "version": settings.app_version}


@app.get("/api/ready")
def ready():
    checks = {}
    try:
        db.fetch_one("SELECT 1")
        checks["database"] = "ok"
    except Exception as e:  # noqa: BLE001
        checks["database"] = f"error: {e.__class__.__name__}"
    try:
        r.ping()
        checks["redis"] = "ok"
    except Exception as e:  # noqa: BLE001
        checks["redis"] = f"error: {e.__class__.__name__}"
    ok = all(v == "ok" for v in checks.values())
    return JSONResponse({"status": "ok" if ok else "degraded", "checks": checks, "version": settings.app_version}, status_code=200 if ok else 503)


app.include_router(auth.router)
app.include_router(menu.router)
app.include_router(orders.router)
app.include_router(admin.router)
app.include_router(chat.router)

if settings.storage == "local":
    # Folder mode (tests, or running the API without LocalStack): serve the files directly.
    os.makedirs(settings.media_dir, exist_ok=True)
    app.mount("/media", StaticFiles(directory=settings.media_dir), name="media")
elif settings.storage == "s3" and not settings.s3_endpoint_url:
    from botocore.exceptions import ClientError

    from .storage import ALLOWED, get_item_image

    @app.api_route("/media/items/{filename}", methods=["GET", "HEAD"], include_in_schema=False)
    def item_image(filename: str, request: Request):
        head = request.method == "HEAD"
        try:
            item = get_item_image(filename, head=head)
        except ClientError as exc:
            if exc.response["Error"]["Code"] in {"404", "NoSuchKey", "NotFound", "403", "AccessDenied"}:
                raise HTTPException(404, "Image not found") from exc
            raise

        content_type = item.get("ContentType")
        headers = {
            "Content-Length": str(item["ContentLength"]),
            "Content-Type": content_type if content_type in ALLOWED else "application/octet-stream",
            "Content-Security-Policy": "sandbox; default-src 'none'; style-src 'unsafe-inline'",
            "X-Content-Type-Options": "nosniff",
        }
        if cache_control := item.get("CacheControl"):
            headers["Cache-Control"] = cache_control
        if head:
            return Response(headers=headers)

        def chunks():
            with closing(item["Body"]) as body:
                yield from body.iter_chunks(64 * 1024)

        return StreamingResponse(chunks(), headers=headers)
