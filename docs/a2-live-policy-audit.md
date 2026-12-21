# A2 — Production Workspace policy audit

Status: read-only review of the Cloudflare Worker deployment and source on
2026-12-21. The Windows MCP connection is reauthenticated and live read-only
actions succeeded. No Workspace create job was prepared, confirmed, queued or
executed.

## Observed controls

- Workspace endpoints admit `list_workspace_files`, `read_workspace_text` and
  `create_workspace_text`. Requests/results are device and version bound, use
  a short timestamp window, HMAC authentication and one-time nonces.
- Read/list jobs are bound to the authenticated requester and device, expire,
  and are limited to eight jobs per requester per minute.
- Create preparation makes a five-minute draft with filename/content hash and
  a prepared audit entry. The client contract requires a separate confirmation
  bound to request id and hash. The Windows agent uses create-new semantics to
  refuse overwrites; content is capped at 4 KiB.
- Result validation checks the returned filename and hash against the stored
  row. The queue records prepared, submitted and completed audit events.

## Local atomicity fix

`src/workspace-commit-atomic.mjs` replaces the commit sequence with a D1 batch:
guarded draft-to-submitting update, submitted-audit insertion from that row,
and guarded transition to pending only when the matching audit exists. D1
batch transaction semantics make these changes atomic. The helper refuses
unless all three statements report exactly one changed row. The local Node
fixture passed 4/4 cases for success, failure, replay and hash mismatch.

This fix is local and has not been uploaded or deployed. It does not yet cover
the separate draft-preparation audit sequence.

## Deployment and qualification gap

The live deployment is split 95/5 between Worker versions 20
(`8ed03bb4-3b0a-4afa-a914-a872e00c1591`) and 21
(`5950b52b-1eba-403b-b2ae-c00e69875d2e`). The latest uploaded source is version
29, whose annotation explicitly says it was uploaded but not deployed. The
Cloudflare API exposes version metadata and the current/latest Worker content,
but did not provide module source for versions 20 and 21. Therefore the latest
source cannot safely serve as a verified replacement for both production
versions. No production Worker change was made.

Live validation covered ping, system information, task state, PC resources and
authorized-file listing. Both deployed Worker versions bind the same D1
database. A read-only aggregate found zero rows in `workspace_jobs`; no
production Workspace create has been recorded there. No create confirmation
was attempted, so the approval-to-file-write flow and its audit trail have not
been proven end to end.

Keep A2 open until the exact deployed source is recoverable or otherwise
verified, the atomic commit and preparation-audit behavior are reviewed,
deployment is staged safely, and a bounded approved create flow is proven with
its hash-bound confirmation and audit evidence.
