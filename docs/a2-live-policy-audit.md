# A2 — Production Workspace policy audit

Status: read-only review of the Cloudflare Worker deployment and source on
2026-12-21. The Windows MCP connection is reauthenticated and live read-only
actions succeeded. No Workspace create job was prepared, confirmed, queued or
executed.

## Observed controls

- Workspace endpoints admit `list_workspace_files`, `read_workspace_text` and
  `create_workspace_text`. Requests and results are device and version bound,
  use a short timestamp window, HMAC authentication and one-time nonces.
- Read/list jobs are bound to the authenticated requester and device, expire,
  and are limited to eight jobs per requester per minute.
- Create preparation makes a five-minute draft with filename/content hash and
  a prepared audit entry. The client contract requires a separate confirmation
  bound to request id and hash. The Windows agent uses create-new semantics to
  refuse overwrites; content is capped at 4 KiB.
- Result validation checks the returned filename and hash against the stored
  row. The queue records prepared, submitted and completed audit events.
- The live `workspace_jobs` schema permits only `draft`, `pending`, `leased`,
  `done`, `cancelled` and `expired`. It has no `submitting` state.

## Atomic commit candidate

`src/workspace-commit-atomic.mjs` uses a D1 batch with two statements: a
guarded draft-to-pending update and a matching submitted-audit insertion. The
insert refuses an existing submitted event for the same job, actor and hash,
so replay cannot duplicate it. D1 batch transactions roll the status update
back if audit insertion fails. The helper uses states admitted by the live
table constraint.

The Node fixture passed 4/4 cases. An in-memory SQLite fixture using the
observed status constraint passed 4/4 success, rollback, replay and hash
mismatch scenarios. This covers the commit transition; draft preparation still
writes its draft and prepared audit in separate calls.

## Exact source and candidate versions

The active deployment sends 95% of traffic to Worker v20
(`8ed03bb4-3b0a-4afa-a914-a872e00c1591`) and 5% to v21
(`5950b52b-1eba-403b-b2ae-c00e69875d2e`). Their exact modules were retrieved
separately through Cloudflare's version-specific API. Two patched versions
were deployed without changing their traffic percentages:

- v31 `d887c1bd-eb2c-4d77-9f2c-fb916c0d7fa7`, derived from v20; `worker.js`
  SHA-256 `1db0dbff96ef664041d97038b569d9ddb77177563bbcc3d64f9d9b0af6a64533`.
- v32 `43ae3efb-5dc5-48bf-80a1-fedee08494e3`, derived from v21; `worker.js`
  SHA-256 `42b879b950acf00f1b8bd867c44262adf57055d0d92b458f990eae6c03eb7535`.

For each version, every non-`worker.js` module matched its source version
byte for byte. All bindings, including `DEV_OWNER_APPROVAL`, were inherited
from that exact source version. The active traffic split is now 95% v31 and 5%
v32. An earlier non-deployed v30 candidate used a schema-disallowed state; it
was deleted after the live constraint check exposed the mistake.

## Live qualification gap

Both deployed versions bind the same `ai-machine-bridge-j1c-commands` D1
database. Before the proof attempt, a read-only aggregate found zero rows in
`workspace_jobs`, so no production Workspace create or audit trail existed as
end-to-end proof. Post-deployment ping, system information, task status,
authorized-file listing and a retried resource request succeeded; one earlier
resource request expired. A hash-bound proof draft now exists in `draft` state
with a `prepared` audit only. No file has been written. The separate commit
confirmation is still pending, so a confirmed production write remains
unproven.

Keep A2 open until draft-preparation audit behavior is addressed and one
bounded create proves hash-bound confirmation and audit evidence. The atomic
commit fix is active at the existing 95/5 traffic split.
