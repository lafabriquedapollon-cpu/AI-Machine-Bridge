# A3 — Worker transport source audit

Status: read-only protocol inspection on 2026-12-21. It does not qualify a
concurrent soak, Worker/D1 restart, or owner-visible client execution.

The current Worker content response was 125,049 bytes with SHA-256
`b8660768b9d56c17c114c7412e6a01d5a6559b17a69bec87c4036c9ee70f3197`.

## Observed Workspace transport behavior

- Agent requests must be JSON under 14,000 bytes, match the configured device
  and version `0.5.0`, and use the expected poll/result shape.
- The timestamp must be within 90 seconds. The Worker verifies the RSA HMAC
  signature and inserts the nonce once; duplicate nonces are rejected.
- One oldest pending job is selected per poll. A conditional D1 update moves
  it from pending to leased only if it remains pending and unexpired.
- Results must match the action allowlist and the stored filename/hash/size
  constraints. A conditional update accepts a result only for an unexpired
  leased job, then acknowledges it once.
- Read jobs expire after 90 seconds and are capped at eight per requester per
  minute. The client waits about 13 seconds before returning `pending` with a
  request id; status lookup is bound to requester and device.

## Open resilience issues

- `workspacePrepare` writes a draft then an audit row in separate D1 calls;
  `workspaceCommit` changes the draft to pending then writes its audit row in
  a separate call. Commit and audit are not failure-atomic. A failed audit
  insert after the status update can leave an executable pending job without
  the expected submission event.
- The 8/minute limit is per requester. This audit found no global queue-depth
  cap or bounded-backpressure evidence.
- Conditional leasing prevents a double claim, but no concurrent producer,
  Worker restart, D1 failure, expiry race, or soak case was exercised against
  production. Existing local tests use synthetic queues and files.
- Cloudflare reports a 95/5 version split; only the five-percent version's J2
  V2 gate is explicitly disabled in the deployment annotation. The source for
  each deployed version was not independently compared.
- The AI Machine Bridge app still returns `UNAUTHORIZED` after the user
  reconnected, so client-level polling, freshness and request status remain
  unverified in this session.

Do not admit A3 until the audit transition is atomic, bounded global queue
behavior is specified, exact deployed versions are compared, and restart,
concurrency and stale-job cases have repeatable evidence.
