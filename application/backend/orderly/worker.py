"""Background worker: a separate process that serves no HTTP traffic.

Reads order events from a Redis stream with a consumer group (at-least-once delivery) and
- keeps the daily_sales table up to date for the admin dashboard,
- writes a receipt line to the log (stand-in for sending an email).
"""
import json
import logging
import os
import signal
import socket
import sys
import uuid
import time

import psycopg
import redis

from .cache import ORDER_STREAM
from .config import settings

logging.basicConfig(level=logging.INFO, format="%(message)s")
log = logging.getLogger("orderly.worker")
GROUP = "worker"
CONSUMER = os.environ.get("HOSTNAME", socket.gethostname())
# Own client: XREADGROUP blocks for 5 s, longer than the API client's 2 s socket timeout.
r = redis.Redis.from_url(settings.redis_url, decode_responses=True, socket_timeout=15)


def handle(c: psycopg.Connection, event: dict) -> None:
    order = event["order"]
    status = order["status"]
    if event["type"] == "order.created":
        log.info(json.dumps({"msg": "receipt", "order": order["code"], "total": order["total"]}))
    if status == "completed":
        # Serialize concurrent deliveries of this order through commit.
        c.execute("SELECT id FROM orders WHERE id = %s FOR UPDATE", (order["id"],))
        c.execute(
            "INSERT INTO daily_sales (day, store_id, orders, revenue)"
            " SELECT o.updated_at::date, o.store_id, 1, o.total FROM orders o"
            " WHERE o.id = %s AND NOT EXISTS (SELECT 1 FROM order_events e WHERE e.order_id = o.id AND e.status = 'counted')"
            " ON CONFLICT (day, store_id) DO UPDATE SET orders = daily_sales.orders + 1, revenue = daily_sales.revenue + EXCLUDED.revenue",
            (order["id"],),
        )
        c.execute(
            "INSERT INTO order_events (order_id, status) SELECT %s, 'counted'"
            " WHERE NOT EXISTS (SELECT 1 FROM order_events WHERE order_id = %s AND status = 'counted')",
            (order["id"], order["id"]),
        )


PROBE = f"worker:probe:{CONSUMER}"


def probe() -> None:
    # Only the worker in this container can answer this nonce.
    reply = f"{PROBE}:{uuid.uuid4().hex}"
    r.set(PROBE, reply, ex=20)
    if not r.blpop(reply, timeout=10):
        raise SystemExit("Worker did not acknowledge probe")
    group = next(g for g in r.xinfo_groups(ORDER_STREAM) if g["name"] == GROUP)
    pending = r.xpending(ORDER_STREAM, GROUP)["min"]
    queued = r.xrange(ORDER_STREAM, min="(" + group["last-delivered-id"], count=1)
    oldest = pending or (queued[0][0] if queued else None)
    age = max(0, int(time.time()) - int(oldest.split("-")[0]) // 1000) if oldest else 0
    print(json.dumps({"queue_age_seconds": age, "pending": group["pending"]}))
    if age > int(os.getenv("MAX_QUEUE_AGE", "120")):
        raise SystemExit("Order stream is stale")


def process(c, messages):
    for msg_id, fields in messages:
        # Trimmed Redis entries can still have a pending ID.
        if fields:
            with c.transaction():
                handle(c, json.loads(fields["event"]))
        r.xack(ORDER_STREAM, GROUP, msg_id)


def main() -> None:
    stopping = False

    def stop(*_):
        nonlocal stopping
        stopping = True

    signal.signal(signal.SIGTERM, stop)
    try:
        r.xgroup_create(ORDER_STREAM, GROUP, id="0", mkstream=True)
    except redis.ResponseError as e:
        if "BUSYGROUP" not in str(e):
            raise
    log.info(json.dumps({"msg": "worker started", "consumer": CONSUMER, "release": settings.app_version}))
    cursor = "0-0"
    with psycopg.connect(settings.database_url, autocommit=True, options='-c timezone=Asia/Ho_Chi_Minh') as c:
        while not stopping:
            try:
                # A replacement container has a new consumer name.
                cursor, messages, *_ = r.xautoclaim(ORDER_STREAM, GROUP, CONSUMER, 60000, cursor, count=20)
                process(c, messages)
                if stopping:
                    break
                for _, batch in r.xreadgroup(GROUP, CONSUMER, {ORDER_STREAM: ">"}, count=20, block=1000):
                    process(c, batch)
                if reply := r.getdel(PROBE):
                    if reply.startswith(PROBE + ":"):
                        c.execute("SELECT 1")
                        r.pipeline().rpush(reply, "ok").expire(reply, 20).execute()
            except redis.RedisError as e:
                log.warning(json.dumps({"msg": "worker retry", "error": type(e).__name__}))
                time.sleep(2)


if __name__ == "__main__":
    if sys.argv[1:] == ["probe"]:
        probe()
    else:
        main()
