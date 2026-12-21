"""SQLite fixtures for Workspace's deployed queue admission and draft audit SQL."""
import sqlite3


CAP = 32
INSERT_JOB = """
INSERT INTO workspace_jobs(id,device_id,requester_sub,action,filename,status,created_at,expires_at)
SELECT ?,?,?,?,?,'pending',?,?
WHERE (SELECT COUNT(*) FROM workspace_jobs
WHERE status IN ('draft','pending','leased') AND expires_at>?)<?
"""
INSERT_DRAFT = """
INSERT INTO workspace_jobs(id,device_id,requester_sub,action,filename,content_text,content_sha256,status,created_at,expires_at)
SELECT ?,?,?, 'create_workspace_text',?,?,?,'draft',?,?
WHERE (SELECT COUNT(*) FROM workspace_jobs
WHERE status IN ('draft','pending','leased') AND expires_at>?)<?
"""
INSERT_AUDIT = """
INSERT INTO workspace_audit(job_id,actor_sub,action,event_at,filename,content_sha256)
SELECT id,requester_sub,'prepared',?,filename,content_sha256 FROM workspace_jobs
WHERE id=? AND device_id=? AND requester_sub=? AND action='create_workspace_text'
AND status='draft' AND content_sha256=? AND expires_at=?
AND NOT EXISTS (SELECT 1 FROM workspace_audit a WHERE a.job_id=workspace_jobs.id
AND a.actor_sub=workspace_jobs.requester_sub AND a.action='prepared'
AND a.content_sha256=workspace_jobs.content_sha256)
"""


def database():
    db = sqlite3.connect(":memory:")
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
check(enqueue(db, CAP + 1) == 0, "queue refuses the 33rd outstanding job")

db = database()
prepared = [prepare(db, i) for i in range(1, CAP + 1)]
check(all(counts == (1, 1) for counts in prepared), "queue admits prepared drafts up to the shared cap")
check(prepare(db, CAP + 1) == (0, 0), "queue refuses a draft beyond the shared cap without an audit")

db = database()
check(enqueue(db, 1, now=0) == 1, "older work is admitted while within its TTL")
check(prepare(db, 1, now=1000) == (1, 1), "expired rows are excluded from the shared cap")

print("9/9 PASS: atomic Workspace admission and prepare fixtures")
