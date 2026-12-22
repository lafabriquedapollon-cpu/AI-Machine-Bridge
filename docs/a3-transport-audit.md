# A3 - Worker transport source audit

Status: v39/v40 run at 95/5 with atomic preparation, one-job backpressure, a
read-result contract matching the installed Workspace agent and a corrected
public health capability inventory. One bounded create and read-back
completed. Production concurrency, restart, expiry-race and soak qualification
remain open.

## Observed Workspace transport behavior

- Requests are bounded JSON and match the configured device and agent version.
- The Worker verifies signatures and inserts each nonce once; duplicate nonces
  are rejected.
- The agent polls once per minute. The Worker leases one oldest pending job,
  and accepts a result only for an unexpired lease.
- The Workspace table expires read jobs after 90 seconds and create drafts
  after 300 seconds. The shared admission cap is one unexpired draft, pending
  or leased job. The queue returns `queue_full` when occupied.
- The count query uses `idx_workspace_admission_status_expiry`; D1's query plan
  showed a covering-index search on status and expiry.

## Failure-atomic writes and result validation

Preparation batches draft insertion with its `prepared` audit. Commit batches
the guarded draft-to-pending transition with its `submitted` audit. The
one-job capacity check is part of each conditional insert, so it does not rely
on a separate count followed by a write.

The installed Windows reader returns five fields: `ok`, `filename`, `content`,
`size_bytes` and `file_sha256`. The previous Worker validator required four and
rejected this otherwise valid result. v39/v40 now validate all five fields.
The Node read-result fixture passed 6/6 valid and malformed contract cases.
The health contract fixture passed 10/10 policy checks. SQLite fixtures passed
11/11 admission, rollback, expiry and query-plan cases, including 24
simultaneous local producers racing for the one-job capacity.

## Live qualification

Deployment `14f4e94d-53bb-4a23-8153-e6c85f9bfede` is v39 at 95% and v40 at 5%.
They derive from v37/v38 and differ only in `worker.js`; bindings and other
modules were preserved. Exact module SHA-256 values are recorded in
[`a2-live-policy-audit.md`](a2-live-policy-audit.md).

The approved proof create completed with matching prepared, submitted and
completed audits. The initial read returned `remote_request_rejected` because
of the four-versus-five-field bug. After deployment, a new read completed and
its returned file-content SHA-256 matched an independent local hash of the
expected 103-byte UTF-8 content. The public `/health` endpoint returned the
current bounded tool catalog, explicit create-only Workspace write policy and
`remote_shell:false`, without host-specific fields.

## Open resilience issues

- No concurrent producer or queue saturation test has run against production.
- Worker restart, D1 failure, lease expiry race, fairness and a bounded soak
  have not been qualified in production.
- The first read failure and corrected retry demonstrate recovery from this
  validator mismatch, but do not qualify recovery from Worker/D1 outages.

Keep A3 open until those production resilience cases have repeatable evidence.
