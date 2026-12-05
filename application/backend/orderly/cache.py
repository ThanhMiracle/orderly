"""Redis: sessions, cache-aside for the menu, rate limiting, live order events, popularity ranking."""
import json
from typing import Any, Callable

import redis
import redis.asyncio as aioredis

from .config import settings

r = redis.Redis.from_url(settings.redis_url, decode_responses=True, socket_timeout=2)
ar = aioredis.Redis.from_url(settings.redis_url, decode_responses=True)

ORDER_CHANNEL = "orders:events"      # pub/sub: every API task forwards these to its SSE clients
ORDER_STREAM = "orders:stream"       # stream: the worker consumes these (at-least-once)
CHAT_CHANNEL = "chat:events"
POPULAR_KEY = "rank:popular_items"   # sorted set: item_id -> quantity sold


def cached_json(key: str, ttl: int, loader: Callable[[], Any]) -> tuple[Any, bool]:
    """Cache-aside. Returns (value, hit). If Redis is down, fall back to the loader instead of failing."""
    try:
        raw = r.get(key)
        if raw is not None:
            return json.loads(raw), True
    except redis.RedisError:
        return loader(), False
    value = loader()
    try:
        r.set(key, json.dumps(value, default=str), ex=ttl)
    except redis.RedisError:
        pass
    return value, False


def invalidate(*keys: str) -> None:
    try:
        r.delete(*keys)
    except redis.RedisError:
        pass


def hit_rate_limit(key: str, limit: int, window_seconds: int = 60) -> bool:
    """Fixed-window counter. True when the caller is over the limit."""
    try:
        pipe = r.pipeline()
        pipe.incr(key)
        pipe.expire(key, window_seconds, nx=True)
        count, _ = pipe.execute()
        return count > limit
    except redis.RedisError:
        return False  # fail open: a Redis outage should not lock everyone out


def publish_order_event(event: dict) -> None:
    payload = json.dumps(event, default=str)
    try:
        pipe = r.pipeline()
        pipe.publish(ORDER_CHANNEL, payload)
        pipe.xadd(ORDER_STREAM, {"event": payload}, maxlen=10000, approximate=True)
        pipe.execute()
    except redis.RedisError:
        pass


def publish_chat_event(*, thread_id: int, customer_id: int, sender_id: int) -> None:
    try:
        r.publish(CHAT_CHANNEL, json.dumps({"thread_id": thread_id, "customer_id": customer_id, "sender_id": sender_id}))
    except redis.RedisError:
        pass  # Chat clients also catch up from PostgreSQL.
