// Atomic draft submission for the private AIMB Worker.
// D1 batch runs these statements in one SQLite transaction.
export async function commitWorkspaceDraft(db, deviceId, actor, requestId, contentSha256, now) {
  if (!db || typeof db.prepare !== "function" || typeof db.batch !== "function") {
    throw new Error("D1_REQUIRED");
  }

  const transition = db.prepare(
    "UPDATE workspace_jobs SET status='pending' " +
      "WHERE id=? AND device_id=? AND requester_sub=? " +
      "AND action='create_workspace_text' AND status='draft' " +
      "AND expires_at>? AND content_sha256=?",
  ).bind(requestId, deviceId, actor, now, contentSha256);

  const audit = db.prepare(
    "INSERT INTO workspace_audit(job_id,actor_sub,action,event_at,filename,content_sha256) " +
      "SELECT id,requester_sub,'submitted',?,filename,content_sha256 " +
      "FROM workspace_jobs WHERE id=? AND device_id=? AND requester_sub=? " +
      "AND action='create_workspace_text' AND status='pending' " +
      "AND expires_at>? AND content_sha256=? " +
      "AND NOT EXISTS (SELECT 1 FROM workspace_audit a " +
      "WHERE a.job_id=workspace_jobs.id AND a.actor_sub=workspace_jobs.requester_sub " +
      "AND a.action='submitted' AND a.content_sha256=workspace_jobs.content_sha256)",
  ).bind(now, requestId, deviceId, actor, now, contentSha256);

  const results = await db.batch([transition, audit]);
  if (!Array.isArray(results) || results.length !== 2 ||
      results.some((result) => result?.meta?.changes !== 1)) {
    return { ok: false, status: "expired_already_submitted_or_hash_mismatch" };
  }
  return { ok: true, status: "pending" };
}
