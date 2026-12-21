# A3 — Worker transport source audit

Status: read-only protocol inspection on 2026-12-21. It does not qualify
concurrency, Worker/D1 restart, or Workspace create execution.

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

## Open resilience issues

- Local `commitWorkspaceDraft` uses a three-statement D1 batch to make the
  commit transition and submitted audit failure-atomic. Its local fixture
  passed 4/4, but the helper is not deployed. Draft preparation still uses
  separate draft and audit writes.
- The per-requester limit is not a global queue-depth cap. Global backpressure
  behavior is unspecified and unqualified.
- Conditional leasing prevents a double claim in the reviewed source, but no
  concurrent producer, Worker restart, D1 failure, expiry race or soak case
  was exercised against production.
- The active deployment is 95% Worker version 20 and 5% version 21. The latest
  uploaded source is version 29 and is marked not deployed. Cloudflare's API
  response did not expose source modules for the two deployed versions, so
  exact source correspondence remains unknown.
- Live ping, system information, task status, PC resources and authorized file
  listing succeeded after reconnection. The Workspace create confirmation path
  was not exercised.
- Both deployed versions bind the same `ai-machine-bridge-j1c-commands` D1
  database. A read-only aggregate found zero rows in `workspace_jobs`, so no
  production Workspace create or audit trail is available as end-to-end proof.

Do not admit A3 until deployed source is pinned, commit and preparation audit
behavior are failure-atomic, global backpressure is specified, and restart,
concurrency, expiry and stale-job cases have repeatable evidence.
