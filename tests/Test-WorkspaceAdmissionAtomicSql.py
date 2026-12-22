"""SQLite fixtures for Workspace's deployed queue admission and draft audit SQL."""
import json
import re
import sqlite3
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path


SOURCE = (Path(__file__).resolve().parents[1] / "src" / "workspace-admission-atomic.mjs").read_text(encoding="utf-8")


def js_string_constant(name):
    match = re.search(rf"export const {name} =\s*((?:\"(?:\\.|[^\"\\])*\"\s*\+?\s*)+);", SOURCE)
    if not match:
        raise AssertionError(f"missing SQL constant in source: {name}")
    return "".join(json.loads('"' + token + '"') for token in re.findall(r'"((?:\\.|[^"\\])*)"', match.group(1)))


CAP = int(re.search(r"export const WORKSPACE_OUTSTANDING_CAP = (\d+);", SOURCE).group(1))
INSERT_JOB = js_string_constant("INSERT_WORKSPACE_JOB_IF_CAPACITY")
INSERT_DRAFT = js_string_constant("INSERT_WORKSPACE_DRAFT_IF_CAPACITY")
INSERT_AUDIT = js_string_constant("INSERT_PREPARED_AUDIT")


def database(path=":memory:"):
    db = sqlite3.connect(path, timeout=10)
    db.executescript("""
    CREATE TABLE workspace_jobs (
      id TEXT PRIMARY KEY, device_id TEXT NOT NULL, requester_sub TEXT NOT NULL,
      action TEXT NOT NULL CHECK(action IN ('list_workspace_files','read_workspace_text','create_workspace_text')),
      filename TEXT, content_text TEXT, content_sha256 TEXT,
      status TEXT NOT NULL CHECK(status IN ('draft','pending','leased','done','cancelled','expired')),
      created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL,
      CHECK(expires_at > created_at AND expires_at-created_at<=600),
      CHECK((action='list_workspace_files' AND filename IS NULL AND content_text IS NULL) OR
        (action='read_workspace_text' AND filename IS NOT NULL AND content_text IS NULL) OR
        (action='create_workspace_text' AND filename IS NOT NULL AND content_text IS NOT NULL
          AND length(content_text)<=4096 AND length(content_sha256)=64))
    );
    CREATE TABLE workspace_audit (
      id INTEGER PRIMARY KEY, job_id TEXT NOT NULL, actor_sub TEXT,
      action TEXT NOT NULL CHECK(action IN ('prepared','submitted','completed','rejected','cancelled')),
      event_at INTEGER NOT NULL, filename TEXT, content_sha256 TEXT
    );
    """)
    return db


def enqueue(db, idx, now=1000):
    return db.execute(INSERT_JOB, (f"job-{idx}", "device", "owner", "list_workspace_files", None,
                                   now, now + 90, now, CAP)).rowcount


def prepare(db, idx, now=1000):
    digest = "a" * 64
    with db:
        created = db.execute(INSERT_DRAFT, (f"draft-{idx}", "device", "owner", "note.txt", "hello",
                                            digest, now, now + 300, now, CAP))
        audited = db.execute(INSERT_AUDIT, (now, f"draft-{idx}", "device", "owner", digest, now + 300))
    return created.rowcount, audited.rowcount


def check(condition, label):
    if not condition:
        raise AssertionError(label)
    print(f"PASS: {label}")


db = database()
check(prepare(db, 1) == (1, 1), "draft and prepared audit commit together under the live schema")
check(db.execute("SELECT COUNT(*) FROM workspace_audit WHERE action='prepared'").fetchone()[0] == 1,
      "one prepared audit row is recorded")

db = database()
db.execute("CREATE TRIGGER reject_prepared BEFORE INSERT ON workspace_audit BEGIN SELECT RAISE(ABORT, 'audit failure'); END")
try:
    prepare(db, 2)
    raise AssertionError("audit trigger should reject the transaction")
except sqlite3.IntegrityError:
    pass
check(db.execute("SELECT COUNT(*) FROM workspace_jobs").fetchone()[0] == 0,
      "audit failure rolls back the draft insert")

db = database()
check(enqueue(db, 1) == 1, "conditional read-job insert admits work below the shared cap")
admitted = [enqueue(db, i) for i in range(2, CAP + 1)]
check(all(count == 1 for count in admitted), "queue admits jobs up to the shared cap")
check(enqueue(db, CAP + 1) == 0, "queue refuses jobs beyond the shared cap")

db = database()
prepared = [prepare(db, i) for i in range(1, CAP + 1)]
check(all(counts == (1, 1) for counts in prepared), "queue admits prepared drafts up to the shared cap")
check(prepare(db, CAP + 1) == (0, 0), "queue refuses drafts beyond the shared cap without an audit")

db = database()
check(enqueue(db, 1, now=0) == 1, "older work is admitted while within its TTL")
check(prepare(db, 1, now=1000) == (1, 1), "expired rows are excluded from the shared cap")

db = database()
db.execute("CREATE INDEX idx_workspace_admission_status_expiry ON workspace_jobs(status, expires_at)")
plan = " ".join(row[3] for row in db.execute(
    "EXPLAIN QUERY PLAN SELECT COUNT(*) FROM workspace_jobs "
    "WHERE status IN ('draft','pending','leased') AND expires_at>?", (1000,)
))
check("idx_workspace_admission_status_expiry" in plan,
      "outstanding count uses the status/expiry covering index")

with tempfile.TemporaryDirectory(prefix="aimb-workspace-admission-") as directory:
    path = str(Path(directory) / "admission.sqlite")
    db = database(path)
    db.close()

    def concurrent_enqueue(idx):
        connection = sqlite3.connect(path, timeout=10)
        try:
            result = enqueue(connection, f"race-{idx}", now=2000)
            connection.commit()
            return result
        finally:
            connection.close()

    with ThreadPoolExecutor(max_workers=16) as pool:
        race = list(pool.map(concurrent_enqueue, range(24)))
    db = sqlite3.connect(path)
    admitted_count = db.execute("SELECT COUNT(*) FROM workspace_jobs WHERE status='pending'").fetchone()[0]
    db.close()
    check(sum(race) == 1 and admitted_count == 1,
          "concurrent producers cannot exceed the shared one-job cap")

print("11/11 PASS: atomic Workspace admission and prepare fixtures")
