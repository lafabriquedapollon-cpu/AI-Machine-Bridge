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

## Atomicity and backpressure

`src/workspace-commit-atomic.mjs` models the D1 batch that transitions a draft
and inserts its submitted audit. `src/workspace-admission-atomic.mjs` records
the production admission SQL: conditional inserts enforce the one-job cap, and
preparation batches the draft with its prepared audit. Migration
`0001_workspace_admission_index.sql` adds the status/expiry index; production
`EXPLAIN QUERY PLAN` confirmed that the count uses it.

The preparation SQL fixture passed 11/11, including audit-trigger rollback,
capacity and expiry behavior and index use. The commit Node and SQLite fixtures
passed 4/4 each.

## Exact active Worker versions

The current deployment `0ff6c625-ad5f-456c-a36f-643f484c9939` sends 95% to
v39 `7560be17-c0e7-4bb9-87f6-4da48cc964da` and 5% to v42
`488d682a-5363-43f7-bfa1-6fbd945693be`. v42 adds bounded live heartbeat
freshness to `/health`; it retains the v39 binding shape, D1/KV resource IDs
and non-secret values. The secret binding remains inherited. The former v40
minority version is not in the current deployment.

- v39 `worker.js` SHA-256:
  `85f97a93d1830b49fcf4502bb53e71ef30bf71218ef270cb7b62d2d79fda1153`
- v40 `worker.js` SHA-256:
  `044dfd19179200351091573445c8374542e6e5461dcd7ffcf076602c301e587c`
- v42 `worker.js` SHA-256:
  `0528ce191795426232824e3cecb47ac3145f2185928244bd058643cdcca27306`
- v42 `health-presence.mjs` SHA-256:
  `cd6da35c68c09f04b90d4ad82d9f536a664db5c7e11a9fb2b29c996c797d44fd`

v39/v40 accepted the five-field signed read result returned by the installed
Windows agent and corrected the public `/health` capability inventory. v42
adds an allowlisted presence summary sourced from the existing KV heartbeat:
status, last heartbeat time, age and a 420-second freshness window. KV failure
and invalid/future timestamps return `unknown`; stale heartbeat returns
`offline`. It omits device ID, hostname and credentials.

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

A2 still needs wider replay, timeout, malformed-input, refusal and recovery
qualification before it can be closed.
