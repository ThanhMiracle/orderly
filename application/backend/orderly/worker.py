"""Background worker: a separate process that serves no HTTP traffic.

Reads order events from a Redis stream with a consumer group (at-least-once delivery) and
- keeps the daily_sales table up to date for the admin dashboard,
- writes a receipt line to the log (stand-in for sending an email).
"""
import json
import logging
import os
import socket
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
        # Idempotent on redelivery: order_events has the completed row only once, and we key on it.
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


def main() -> None:
    try:
        r.xgroup_create(ORDER_STREAM, GROUP, id="0", mkstream=True)
    except redis.ResponseError as e:
        if "BUSYGROUP" not in str(e):
            raise
    log.info(json.dumps({"msg": "worker started", "consumer": CONSUMER}))
    with psycopg.connect(settings.database_url, autocommit=True, options='-c timezone=Asia/Ho_Chi_Minh') as c:
        while True:
            try:
                # First re-read anything this consumer took but did not ack (crash recovery), then new events.
                for start in ("0", ">"):
                    batches = r.xreadgroup(GROUP, CONSUMER, {ORDER_STREAM: start}, count=20, block=5000 if start == ">" else None)
                    for _, messages in batches or []:
                        for msg_id, fields in messages:
                            with c.transaction():
                                handle(c, json.loads(fields["event"]))
                            r.xack(ORDER_STREAM, GROUP, msg_id)
            except (redis.RedisError, psycopg.OperationalError) as e:
                log.warning(json.dumps({"msg": "worker retry", "error": str(e)}))
                time.sleep(2)


if __name__ == "__main__":
    main()
