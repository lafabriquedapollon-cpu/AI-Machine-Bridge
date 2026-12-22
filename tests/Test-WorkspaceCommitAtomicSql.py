"""In-memory SQLite check for the exact D1 commit statement shape."""
import sqlite3


UPDATE_SQL = """
UPDATE workspace_jobs SET status='pending'
WHERE id=? AND device_id=? AND requester_sub=?
AND action='create_workspace_text' AND status='draft'
AND expires_at>? AND content_sha256=?
"""

AUDIT_SQL = """
INSERT INTO workspace_audit(job_id,actor_sub,action,event_at,filename,content_sha256)
SELECT id,requester_sub,'submitted',?,filename,content_sha256
FROM workspace_jobs WHERE id=? AND device_id=? AND requester_sub=?
AND action='create_workspace_text' AND status='pending'
AND expires_at>? AND content_sha256=?
AND NOT EXISTS (SELECT 1 FROM workspace_audit a
WHERE a.job_id=workspace_jobs.id AND a.actor_sub=workspace_jobs.requester_sub
AND a.action='submitted' AND a.content_sha256=workspace_jobs.content_sha256)
"""

REQUEST = ("job-1", "device-1", "owner-1", "note.txt", "a" * 64, 1000)


def database(status="draft", with_audit=False):
    db = sqlite3.connect(":memory:")
    db.executescript("""
    CREATE TABLE workspace_jobs (
      id TEXT PRIMARY KEY, device_id TEXT NOT NULL, requester_sub TEXT NOT NULL,
      action TEXT NOT NULL CHECK(action IN ('list_workspace_files','read_workspace_text','create_workspace_text')),
      filename TEXT, content_text TEXT, content_sha256 TEXT,
      status TEXT NOT NULL CHECK(status IN ('draft','pending','leased','done','cancelled','expired')),
      created_at INTEGER NOT NULL, expires_at INTEGER NOT NULL,
      CHECK(expires_at > created_at AND expires_at - created_at <= 600),
      CHECK((action='create_workspace_text' AND filename IS NOT NULL AND content_text IS NOT NULL
             AND length(content_text)<=4096 AND length(content_sha256)=64))
    );
    CREATE TABLE workspace_audit (
      id INTEGER PRIMARY KEY, job_id TEXT NOT NULL, actor_sub TEXT,
      action TEXT NOT NULL, event_at INTEGER NOT NULL, filename TEXT,
      content_sha256 TEXT
    );
    """)
    db.execute("INSERT INTO workspace_jobs VALUES (?,?,?,?,?,?,?,?,?,?)", (
        REQUEST[0], REQUEST[1], REQUEST[2], "create_workspace_text", REQUEST[3],
        "hello", REQUEST[4], status, 900, 1500,
    ))
    if with_audit:
        db.execute("INSERT INTO workspace_audit(job_id,actor_sub,action,event_at,filename,content_sha256) VALUES (?,?,?, ?,?,?)",
                   (REQUEST[0], REQUEST[2], "submitted", 999, REQUEST[3], REQUEST[4]))
    db.commit()
    return db


def commit(db, digest=REQUEST[4], now=REQUEST[5]):
    with db:
        transition = db.execute(UPDATE_SQL, (REQUEST[0], REQUEST[1], REQUEST[2], now, digest))
        audit = db.execute(AUDIT_SQL, (now, REQUEST[0], REQUEST[1], REQUEST[2], now, digest))
    return transition.rowcount, audit.rowcount


def check(condition, label):
    if not condition:
        raise AssertionError(label)
    print(f"PASS: {label}")


db = database()
check(commit(db) == (1, 1), "valid draft becomes pending with one audit row")
check(db.execute("SELECT status FROM workspace_jobs").fetchone()[0] == "pending", "pending status is accepted by the live schema constraint")
check(db.execute("SELECT COUNT(*) FROM workspace_audit").fetchone()[0] == 1, "submitted audit is present")

db = database()
db.execute("CREATE TRIGGER reject_audit BEFORE INSERT ON workspace_audit BEGIN SELECT RAISE(ABORT, 'audit failure'); END")
try:
    commit(db)
    raise AssertionError("audit trigger should reject the transaction")
except sqlite3.IntegrityError:
    pass
check(db.execute("SELECT status FROM workspace_jobs").fetchone()[0] == "draft", "audit failure rolls the pending transition back")
check(db.execute("SELECT COUNT(*) FROM workspace_audit").fetchone()[0] == 0, "audit failure leaves no audit row")

db = database(status="pending", with_audit=True)
check(commit(db) == (0, 0), "replay changes neither state nor audit")
check(db.execute("SELECT COUNT(*) FROM workspace_audit").fetchone()[0] == 1, "replay does not duplicate submitted audit")

db = database()
check(commit(db, digest="b" * 64) == (0, 0), "hash mismatch changes neither state nor audit")
check(db.execute("SELECT status FROM workspace_jobs").fetchone()[0] == "draft", "hash mismatch leaves the draft intact")

db = database()
check(commit(db, now=1500) == (0, 0), "expired draft cannot be committed")
check(db.execute("SELECT status FROM workspace_jobs").fetchone()[0] == "draft", "expired draft remains unchanged")
check(db.execute("SELECT COUNT(*) FROM workspace_audit").fetchone()[0] == 0, "expired draft creates no submitted audit")

print("5/5 PASS: SQLite transaction and deployed Workspace schema constraints")
