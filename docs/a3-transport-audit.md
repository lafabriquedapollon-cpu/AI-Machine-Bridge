# A3 - Worker transport source audit

Status: v31/v32 source was reviewed. v35/v36 now run at the same 95/5 split
with atomic preparation and global admission control. Post-deployment
read-only presence, system information and Workspace listing succeeded. This
does not qualify Workspace create execution, concurrency, restart or soak.

## Observed Workspace transport behavior

- Requests are bounded JSON and match the configured device and agent version.
- The Worker verifies the RSA signature and inserts each nonce once; duplicate
  nonces are rejected.
- One oldest pending job is selected per poll. A conditional D1 update moves
  it from pending to leased only while it remains pending and unexpired.
- Results must match the action allowlist and stored filename/hash/size
  constraints. A conditional update accepts results only for an unexpired
  leased job, then acknowledges it once.
- Read jobs expire and are capped at eight per requester per minute. A
  conditional insert also caps unexpired Workspace drafts, pending and leased
  jobs at one across requesters, matching the agent's 60-second polling cadence
  and the 90-second job TTL. Full admission returns `queue_full`.

## Verified atomic commit, preparation and admission

The live D1 schema constrains Workspace states to `draft`, `pending`, `leased`,
`done`, `cancelled` and `expired`. Commit uses a guarded draft-to-pending
transition batched with the submitted-audit insert. Preparation batches the
hash-bound draft insert with its prepared-audit insert. If the audit insert
fails, D1 rolls back the job insert. A `NOT EXISTS` guard prevents duplicate
submitted audit events on commit replay.

Node and in-memory SQLite fixtures passed 4/4 each for commit. The preparation
SQL fixture passed 10/10 cases, including audit-trigger rollback, the one-job
shared ceiling, expired-row exclusion and query-plan use of
the covering status/expiry index. The same index was applied to production D1
and verified by `EXPLAIN QUERY PLAN`.

Cloudflare version-specific retrieval confirmed v35/v36 differ from their
respective v33/v34 bases only in `worker.js`, changing the capacity from 32 to
one outstanding job. All other modules and bindings were preserved. Deployment
`79e05233-0927-408b-b622-af92be4c4670` is v35 at 95% and v36 at 5%. A
post-deployment Workspace listing completed, but no live create has been
committed.

## Open resilience issues

- Production stress testing has not exercised concurrent admission at the
  one-job cap.
- Fairness and observed saturation behavior remain unqualified.
- No concurrent producer, Worker restart, D1 failure, expiry race or soak case
  was exercised against production.
- The Workspace create confirmation path has not been exercised with a
  confirmed write. Two previous hash-bound proof drafts expired without writing
  a file.

Preparation and commit audit transitions are failure-atomic, and global
backpressure is specified and locally tested. Keep A3 open until production
restart, concurrency, expiry and stale-job cases have repeatable evidence.
