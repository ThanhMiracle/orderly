"""PostgreSQL access through a small connection pool (one pool per process)."""
from contextlib import contextmanager

from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

from .config import settings

# max_size x number of API instances must stay below the database's max_connections.
pool = ConnectionPool(
    settings.database_url,
    min_size=1,
    max_size=10,
    # Business days are Vietnam days: "today" in the dashboard means today in Asia/Ho_Chi_Minh.
    kwargs={"row_factory": dict_row, "connect_timeout": 3, "options": "-c timezone=Asia/Ho_Chi_Minh"},
    open=False,
)


@contextmanager
def conn():
    with pool.connection() as c:
        yield c


def fetch_all(sql: str, params=None) -> list[dict]:
    with conn() as c:
        return c.execute(sql, params).fetchall()


def fetch_one(sql: str, params=None) -> dict | None:
    with conn() as c:
        return c.execute(sql, params).fetchone()
