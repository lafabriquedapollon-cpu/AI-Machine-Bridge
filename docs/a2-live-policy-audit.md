# A2 - Production Workspace policy audit

Status: one hash-bound Workspace create and a later read-back completed on
2026-12-22. The confirmation used the exact prepared filename, content and
request hash. This proves that narrow create/read path; the wider production
contract suite remains incomplete.

## Observed controls

- Workspace endpoints admit `list_workspace_files`, `read_workspace_text` and
  `create_workspace_text`. Requests and results are device and version bound,
  signed and protected by one-time nonces.
- Read/list requests are limited to eight per requester per minute. The active
  Worker admits only one unexpired Workspace draft, pending or leased job at a
  time. This matches the installed agent's 60-second poll interval and the
  90-second read-job TTL.
- Create drafts bind filename, content and hash for five minutes. The agent
  uses create-new semantics and refuses overwrites; content is capped at 4 KiB.
- D1 records `prepared`, `submitted` and `completed` events. The live job schema
  permits `draft`, `pending`, `leased`, `done`, `cancelled` and `expired`.
- The current production D1 schema declares `agent_nonces.nonce` as the
  primary key. This enforces unique nonce storage, but by itself does not prove
  live signature verification or duplicate-request refusal; replay remains an
  open qualification case.

## Atomicity and backpressure

`src/workspace-commit-atomic.mjs` models the D1 batch that transitions a draft
and inserts its submitted audit. `src/workspace-admission-atomic.mjs` records
the production admission SQL: conditional inserts enforce the one-job cap, and
preparation batches the draft with its prepared audit. Migration
`0001_workspace_admission_index.sql` adds the status/expiry index; production
`EXPLAIN QUERY PLAN` confirmed that the count uses it.

The preparation SQL fixture passed 11/11, including audit-trigger rollback,
capacity and expiry behavior and index use. The commit Node and SQLite fixtures
passed 5/5 each, including a draft at its exact expiry boundary.

## Exact Worker versions

The previous deployment `72fb8d58-d370-4c27-b0a9-3c649b68fdfe` sent 95% to
v39 `7560be17-c0e7-4bb9-87f6-4da48cc964da` and 5% to v43
`01f0a69c-1ac0-47c0-acc3-63311a8bf7bc`. v43 carries v42's bounded live
heartbeat freshness in `/health` and verifies Workspace read byte count and
SHA-256. It retains the v39 binding shape, D1/KV resource IDs
and non-secret values. The secret binding remains inherited. The former v40
and v42 versions are not in the current deployment.

- v39 `worker.js` SHA-256:
  `85f97a93d1830b49fcf4502bb53e71ef30bf71218ef270cb7b62d2d79fda1153`
- v40 `worker.js` SHA-256:
  `044dfd19179200351091573445c8374542e6e5461dcd7ffcf076602c301e587c`
- v42 `worker.js` SHA-256:
  `0528ce191795426232824e3cecb47ac3145f2185928244bd058643cdcca27306`
- v43 `worker.js` SHA-256:
  `640365a14e0533a22685d03db6ddb023a38935e68a220eaa27ae6120e8f22f8c`
- v42 `health-presence.mjs` SHA-256:
  `cd6da35c68c09f04b90d4ad82d9f536a664db5c7e11a9fb2b29c996c797d44fd`

v39/v40 accepted the five-field signed read result returned by the installed
Windows agent and corrected the public `/health` capability inventory. v42
added an allowlisted presence summary sourced from the existing KV heartbeat:
status, last heartbeat time, age and a 420-second freshness window. KV failure
and invalid/future timestamps return `unknown`; stale heartbeat returns
`offline`. It omits device ID, hostname and credentials.

v43 also rejects a read result unless `size_bytes` exactly matches the UTF-8
content length and `file_sha256` matches a SHA-256 recomputed by the Worker.
The local contract fixture passed 8/8, including byte-count and content-hash
mismatch cases.

## Bounded production proof

The owner-approved file `AIMB_AUTONOMY_PROOF_20261221.txt` was created at
103 UTF-8 bytes. Its request hash, over filename, newline and content, is
`07b3a3929ec284830a5768a67b66233d245b88187cf39ef95ec17d7f12c6736a`.
D1 recorded `prepared`, `submitted` and `completed` with that same hash and the
agent returned `created: true`.

The first read attempt exposed a contract mismatch: the agent returned a
`file_sha256` field that the Worker rejected. v37/v38 corrected the validator.
A subsequent read completed and returned the exact content, size 103 and
file-content SHA-256
`77f3f04f44031a2d15d1745e814a1c7d475da11b02e9370c29fc5e08ec2865cb`.
An independent local UTF-8 SHA-256 calculation matched both the file-content
hash and the separately bound request hash.

A read-only proof-file readback also completed after v43 entered the 5% split,
with the same 103-byte size and file hash. Worker logs are disabled, so this
request cannot be attributed to v39 or v43; it does not prove that v43 handled
the result. Keep A2 open for version-attributed malformed/refusal, replay,
timeout and recovery evidence.

A2 still needs wider replay, timeout, malformed-input, refusal and recovery
qualification before it can be closed.

## Current-state recheck (2026-12-23)

The Cloudflare API independently returned deployment
`72fb8d58-d370-4c27-b0a9-3c649b68fdfe` with v39 at 95% and v43 at 5%.
Read-only D1 inspection found no rows currently retained in `workspace_jobs`.
`workspace_audit` retains three `prepared` events, one `submitted` event and
one `completed` event. This confirms the bounded write path left no currently
active job; it does not add replay, refusal, timeout, recovery or load evidence.

The live Bridge connector returned `UNAUTHORIZED` for both ping and scheduled
task inspection during this recheck. No new live Windows or Workspace action
was run. Resume version-attributed A2/A3 checks after connector
reauthentication.

## Live connector recovery and refusal check (2026-12-23)

After the Bridge connector was reauthenticated, `ping` returned the Windows
agent online in `presence_only` mode with `remote_commands: false`.
`get_system_info` completed. `get_bridge_tasks` completed with Presence Ready
and Commands, Files and Workspace Running, all at Limited run level. The
bounded Workspace listing and PC resource read also completed; the resource
result showed 8 processors, 1,308 MB free RAM and 16.4 GB free on C:.

The previously approved proof file was read again and returned the exact
103-byte content and SHA-256
`77f3f04f44031a2d15d1745e814a1c7d475da11b02e9370c29fc5e08ec2865cb`.
A read for the synthetic nonexistent filename
`AIMB_A2_MISSING_PROBE_20261223_3F6A92C1.txt` completed with `not_found`.
Read-only D1 inspection confirmed that exact request as
`read_workspace_text`, `done`, with result error `not_found`.
The D1 row for the proof-file read-back is also `done`, with `result_ok: 1`,
size 103 and the same file-content SHA-256 returned by the live tool.

At the time of these checks, the deployment was v39/v43 at 95/5 and Worker
request logs were disabled, so neither Workspace request could be attributed
to v43. This added live bounded-read and refusal evidence, but did not close
A2: replay, malformed input, timeout and recovery behavior remain open.

Cloudflare exposes a version URL for v43, but its exact-version `/health`
request returned HTTP 421 `invalid_host` from the Worker's host guard. No
allowlist or deployment change was made. A2 therefore still needs request-level
evidence to attribute Workspace jobs.

## Current deployment update (2026-12-23)

Deployment `8e3f0982-c13b-4ea6-ae7a-14e3c4775b0b` now sends 95% to v39 and 5%
to v44 `6c643ee1-8434-4621-9220-8471c26fbeab`. v44 clones v43's eight modules,
retains its seven bindings through strict inheritance and adds the
`CF_VERSION_METADATA` binding. `/health` returned the exact v44 UUID in two
100-request samples (one and five responses) with no HTTP errors. Cloudflare's
percentage deployment API accepts only one or two versions, so v43 remains
available for rollback but is no longer in the active split. Health identity
does not identify which Worker version processed a Workspace job; request
logs remain disabled and A2/A3 request attribution is still open.

## Malformed-input and delayed-result checks (2026-12-23)

Three read-only requests were sent directly to the production
`/agent/workspace/poll` endpoint: a GET, a POST with `text/plain`, and a POST
with malformed JSON plus correctly shaped but fake auth headers. They were
refused as `405 method_not_allowed`, `415 unsupported_media_type`, and
`400 bad_json`. D1 then showed zero rows for the synthetic nonce and zero
active Workspace jobs. The malformed JSON parser runs before signature
verification; this proves the refusal path but not authenticated malformed
agent behavior.

The active v44 Worker source was inspected: it validates the agent signature,
then executes `INSERT OR IGNORE INTO agent_nonces(nonce,seen_at)` and returns
`409 replay` if the insert changes no row. Production D1 confirms
`agent_nonces.nonce` is the primary key. A duplicate **signed** agent request
was not sent: the connected Bridge tools do not expose the agent's signing
envelope, and Worker request logs are disabled. Thus the live implementation
and storage constraint are verified, but signed replay refusal remains a
qualification gap.

One production Workspace read, `list_workspace_files` with request ID
`ddcc3fa3-915c-4c58-a7dd-21694771ca16`, returned `pending` after the MCP wait
window. D1 showed it transition from `pending` to `done` with a complete result
40 seconds after creation, before its 90-second expiry. A later status poll
retrieved the completed read result. This confirms client timeout-to-pending
and normal agent-poll completion for one read; it does not simulate an agent,
Worker or D1 outage.

Local A2 fixtures were rerun: read-result contract 8/8, commit transaction
5/5, commit SQL replay/expiry checks 5/5, and admission SQL 11/11. Signed
nonce replay and outage recovery remain open.
