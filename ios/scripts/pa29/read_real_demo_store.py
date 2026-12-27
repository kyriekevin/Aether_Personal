#!/usr/bin/env python3
"""Read-only inspection of the PA-29 real-PhotoKit demo store (never prints photo bytes)."""
import sqlite3, sys

if len(sys.argv) != 2:
    print("usage: read_real_demo_store.py <sqlite-path>")
    sys.exit(2)
path = sys.argv[1]
conn = sqlite3.connect(f"file:{path}?mode=ro", uri=True)
cur = conn.cursor()
print(f"store_path={path}")
def table_columns(name):
    return [row[1] for row in cur.execute(f"PRAGMA table_info({name})").fetchall()]
print("table_columns(photo_recommendations)=" + ",".join(table_columns("photo_recommendations")))
print("table_columns(photo_hidden_days)=" + ",".join(table_columns("photo_hidden_days")))
print("recommendations:")
for row in cur.execute("SELECT day, photo_local_identifier, reason_code, source FROM photo_recommendations ORDER BY day"):
    print("  " + " | ".join(str(v) for v in row))
print("recommendations_count=" + str(cur.execute("SELECT COUNT(*) FROM photo_recommendations").fetchone()[0]))
print("hidden_days:")
for row in cur.execute("SELECT day FROM photo_hidden_days ORDER BY day"):
    print("  " + str(row[0]))
print("hidden_days_count=" + str(cur.execute("SELECT COUNT(*) FROM photo_hidden_days").fetchone()[0]))
print("events_count=" + str(cur.execute("SELECT COUNT(*) FROM events").fetchone()[0]))
for row in cur.execute("SELECT raw_text FROM captures ORDER BY received_at_ms"):
    print("capture_text=" + str(row[0]))
conn.close()
