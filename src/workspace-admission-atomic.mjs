// Workspace queue admission primitives mirrored in the private Worker.
// The conditional INSERT is one SQLite write, so concurrent callers cannot
// pass a separate count check and exceed the shared outstanding-job cap.
export const WORKSPACE_OUTSTANDING_CAP = 32;

export const INSERT_WORKSPACE_JOB_IF_CAPACITY =
  "INSERT INTO workspace_jobs(id,device_id,requester_sub,action,filename,status,created_at,expires_at) " +
  "SELECT ?,?,?,?,?,'pending',?,? " +
  "WHERE (SELECT COUNT(*) FROM workspace_jobs " +
  "WHERE status IN ('draft','pending','leased') AND expires_at>?)<?";

export const INSERT_WORKSPACE_DRAFT_IF_CAPACITY =
  "INSERT INTO workspace_jobs(id,device_id,requester_sub,action,filename,content_text,content_sha256,status,created_at,expires_at) " +
  "SELECT ?,?,?, 'create_workspace_text',?,?,?,'draft',?,? " +
  "WHERE (SELECT COUNT(*) FROM workspace_jobs " +
  "WHERE status IN ('draft','pending','leased') AND expires_at>?)<?";

export const INSERT_PREPARED_AUDIT =
  "INSERT INTO workspace_audit(job_id,actor_sub,action,event_at,filename,content_sha256) " +
  "SELECT id,requester_sub,'prepared',?,filename,content_sha256 FROM workspace_jobs " +
  "WHERE id=? AND device_id=? AND requester_sub=? AND action='create_workspace_text' " +
  "AND status='draft' AND content_sha256=? AND expires_at=? " +
  "AND NOT EXISTS (SELECT 1 FROM workspace_audit a WHERE a.job_id=workspace_jobs.id " +
  "AND a.actor_sub=workspace_jobs.requester_sub AND a.action='prepared' " +
  "AND a.content_sha256=workspace_jobs.content_sha256)";

export async function enqueueWorkspaceJob(db, { id, deviceId, actor, action, filename, now, expiresAt }) {
  if (!db?.prepare || !id || !deviceId || !actor || !action || !Number.isInteger(now) ||
      !Number.isInteger(expiresAt) || expiresAt <= now) throw new Error("INVALID_WORKSPACE_JOB");
  const result = await db.prepare(INSERT_WORKSPACE_JOB_IF_CAPACITY)
    .bind(id, deviceId, actor, action, filename ?? null, now, expiresAt, now, WORKSPACE_OUTSTANDING_CAP)
    .run();
  return result?.meta?.changes === 1
    ? { ok: true, status: "pending" }
    : { ok: false, status: "queue_full" };
}

export async function prepareWorkspaceDraft(db, { id, deviceId, actor, filename, content, sha256, now, expiresAt }) {
  if (!db?.prepare || typeof db.batch !== "function" || !id || !deviceId || !actor || !filename ||
      typeof content !== "string" || !/^[a-f0-9]{64}$/.test(sha256) || !Number.isInteger(now) ||
      !Number.isInteger(expiresAt) || expiresAt <= now) throw new Error("INVALID_WORKSPACE_DRAFT");
  const insert = db.prepare(INSERT_WORKSPACE_DRAFT_IF_CAPACITY)
    .bind(id, deviceId, actor, filename, content, sha256, now, expiresAt, now, WORKSPACE_OUTSTANDING_CAP);
  const audit = db.prepare(INSERT_PREPARED_AUDIT)
    .bind(now, id, deviceId, actor, sha256, expiresAt);
  const results = await db.batch([insert, audit]);
  if (!Array.isArray(results) || results.length !== 2) throw new Error("D1_BATCH_FAILED");
  if (results[0]?.meta?.changes === 0 && results[1]?.meta?.changes === 0) {
    return { ok: false, status: "queue_full" };
  }
  if (results.some((result) => result?.meta?.changes !== 1)) throw new Error("WORKSPACE_PREPARE_INVARIANT_FAILED");
  return { ok: true, status: "draft" };
}
