"""Apply SQL files in app/migrations once each, in order.

Run once (`docker compose run --rm migrate`) before the new
version starts. The advisory lock makes it safe if two copies start at the same time.
"""
import pathlib

import psycopg

from .config import settings

MIGRATIONS = pathlib.Path(__file__).resolve().parent.parent / "migrations"
LOCK_ID = 72_0001


def main() -> None:
    with psycopg.connect(settings.database_url, autocommit=True) as c:
        c.execute("SELECT pg_advisory_lock(%s)", (LOCK_ID,))
        try:
            c.execute(
                "CREATE TABLE IF NOT EXISTS schema_migrations ("
                " version TEXT PRIMARY KEY, applied_at TIMESTAMPTZ NOT NULL DEFAULT now())"
            )
            done = {row[0] for row in c.execute("SELECT version FROM schema_migrations")}
            for path in sorted(MIGRATIONS.glob("*.sql")):
                if path.name in done:
                    continue
                with c.transaction():
                    c.execute(path.read_text())
                    c.execute("INSERT INTO schema_migrations (version) VALUES (%s)", (path.name,))
                print(f"applied {path.name}")
            print("migrations up to date")
        finally:
            c.execute("SELECT pg_advisory_unlock(%s)", (LOCK_ID,))


if __name__ == "__main__":
    main()
