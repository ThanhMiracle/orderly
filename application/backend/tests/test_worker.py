import json
import os
import subprocess
import sys
import time
import uuid

import psycopg


def test_restart_reclaims_events_and_counts_once():
    from orderly import worker
    from orderly.config import settings

    stream = worker.ORDER_STREAM
    r = worker.r
    if not r.exists(stream) or not any(g["name"] == worker.GROUP for g in r.xinfo_groups(stream)):
        r.xgroup_create(stream, worker.GROUP, id="$", mkstream=True)
    with psycopg.connect(settings.database_url, autocommit=True) as c:
        order_id = c.execute("SELECT id FROM orders WHERE status='completed' ORDER BY id LIMIT 1").fetchone()[0]
        event = json.dumps({"type": "order.updated", "order": {"id": order_id, "status": "completed"}})
        ids = [r.xadd(stream, {"event": event}) for _ in range(2)]
        r.xreadgroup(worker.GROUP, "dead", {stream: ">"})
        r.xclaim(stream, worker.GROUP, "dead", 0, ids, idle=61000)
        before = c.execute("SELECT sum(orders) FROM daily_sales").fetchone()[0]
        env = dict(os.environ, HOSTNAME=uuid.uuid4().hex)
        proc = subprocess.Popen([sys.executable, "-m", "orderly.worker"], env=env)
        try:
            subprocess.run([sys.executable, "-m", "orderly.worker", "probe"], env=env, check=True, timeout=20)
            for _ in range(50):
                if not r.xpending(stream, worker.GROUP)["pending"]:
                    break
                time.sleep(.1)
            assert r.xpending(stream, worker.GROUP)["pending"] == 0
            assert c.execute("SELECT sum(orders) FROM daily_sales").fetchone()[0] == before + 1
        finally:
            proc.terminate()
            assert proc.wait(timeout=10) == 0
