# A3 — Worker transport source audit

Status: read-only protocol inspection on 2026-12-21, with exact modules
retrieved for both deployed versions and patched v31/v32 deployed at the
existing 95/5 split. This does not qualify production Workspace execution,
concurrency, Worker/D1 restart, or a soak.

## Observed Workspace transport behavior

- Requests are bounded JSON and match the configured device and agent version.
- The timestamp must be within the accepted window. The Worker verifies the
  RSA HMAC signature and inserts each nonce once; duplicate nonces are
  rejected.
- One oldest pending job is selected per poll. A conditional D1 update moves
  it from pending to leased only while it remains pending and unexpired.
- Results must match the action allowlist and stored filename/hash/size
  constraints. A conditional update accepts results only for an unexpired
  leased job, then acknowledges it once.
- Read jobs expire and are capped at eight per requester per minute. The client
  returns a bounded pending response with a request id when a result is not
  ready in its initial wait.

## Verified atomic commit candidates

The live D1 schema constrains Workspace job states to `draft`, `pending`,
`leased`, `done`, `cancelled` and `expired`. Candidate code therefore uses the
existing draft-to-pending transition in a D1 batch with the submitted-audit
insert. A `NOT EXISTS` guard prevents a replay from adding a duplicate audit.
Node and in-memory SQLite fixtures passed 4/4 each, including transaction
rollback when audit insertion fails.

Cloudflare version-specific module retrieval confirmed the exact sources for
v20 and v21. Version v31 is derived byte-for-byte from v20 except for
`worker.js`; v32 is derived the same way from v21. All other modules and
source-version bindings were preserved. The active deployment is v31 at 95%
and v32 at 5%. The production D1 queue has zero Workspace job rows, so there is
no live create path to inspect or use as end-to-end evidence.

## Open resilience issues

- Draft preparation still writes the draft and its prepared audit in separate
  D1 calls. It needs the same failure-atomic review before A2 is complete.
- The per-requester limit is not a global queue-depth cap. Global backpressure
  behavior is unspecified and unqualified.
- No concurrent producer, Worker restart, D1 failure, expiry race or soak case
  was exercised against production. Post-deploy read-only task and file-list
  calls and a retried PC-resource request completed; the first resource request
  expired.
- The Workspace create confirmation path has not been exercised with a
  confirmed write. One hash-bound proof draft is prepared and awaiting explicit
  commit confirmation; no file has been written. The active versions have
  passed source, schema and bounded read-only checks.

Do not admit A3 until preparation and commit audit transitions are
failure-atomic, global backpressure is specified, and restart, concurrency,
expiry and stale-job cases have repeatable evidence.
