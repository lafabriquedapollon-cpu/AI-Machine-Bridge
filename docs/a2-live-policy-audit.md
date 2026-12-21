# A2 - Production Workspace policy audit

Status: Cloudflare Worker and D1 source review on 2026-12-21. Post-deployment
ping, system information and Workspace listing succeeded. No Workspace create
was confirmed or executed.

## Observed controls

- Workspace endpoints admit `list_workspace_files`, `read_workspace_text` and
  `create_workspace_text`. Requests and results are device and version bound,
  use a short timestamp window, RSA signature authentication and one-time
  nonces.
- Read/list jobs are bound to the authenticated requester and device, expire,
  and are limited to eight jobs per requester per minute. The active Worker
  also conditionally admits only one outstanding Workspace draft, pending or
  leased jobs across all requesters.
- Create preparation makes a five-minute draft with filename/content hash and
  a prepared audit entry. The client contract requires separate confirmation
  bound to request id and hash. The Windows agent uses create-new semantics to
  refuse overwrites; content is capped at 4 KiB.
- Result validation checks the returned filename and hash against the stored
  row. The queue records prepared, submitted and completed audit events.
- The live `workspace_jobs` schema permits only `draft`, `pending`, `leased`,
  `done`, `cancelled` and `expired`.

## Atomic commit and preparation

`src/workspace-commit-atomic.mjs` uses a D1 batch with two statements: a
guarded draft-to-pending update and a matching submitted-audit insertion. A
`NOT EXISTS` guard prevents replay from adding a duplicate audit. Node and
in-memory SQLite fixtures passed 4/4 each, including rollback if audit
insertion fails.

`src/workspace-admission-atomic.mjs` records the admission SQL used in the
Worker. Draft insertion and its prepared audit share one D1 batch. Read-job
and draft admission use one conditional `INSERT ... SELECT` whose count covers
only unexpired drafts, pending jobs and leased jobs. A full queue returns
`queue_full`. Migration `0001_workspace_admission_index.sql` adds a composite
status/expiry index for the admission count; production `EXPLAIN QUERY PLAN`
confirmed the covering index is used. SQLite fixtures passed 10/10 cases, covering audit-trigger rollback,
the shared one-job cap and exclusion of expired rows.

## Exact active Worker versions

The current active deployment is `79e05233-0927-408b-b622-af92be4c4670`:
95% to v35 `91d71036-48ea-4006-9747-e403a5134d7d`, 5% to v36
`1a6c577b-ecb6-4ee3-b41e-51329b75fdde`. Both derive from exact deployed
v33/v34 sources. Only `worker.js` changed; every other module and binding was
retained. Bindings, including the secret binding, were inherited from each
exact base version.

- v35 `worker.js` SHA-256:
  `113462753563c1f54ea4d508441ea372296f140c1f8655988abef313dd8b43ce`
- v36 `worker.js` SHA-256:
  `8d0edd99f1c399b7f9c2f3121426f1c29a75320f24922e63c639525d3178e48f`

The previous v33/v34 deployment remains available as rollback.

## Live qualification gap

The Workspace read-only listing completed after deployment. Two previous
owner-confirmation proof attempts expired without writing a file; their draft
rows and prepared audit records remain historical and do not prove execution.
The exact filename, content and SHA-256 still require owner confirmation before
the create-only commit tool can be called.

Keep A2 open until one bounded create proves hash-bound confirmation and audit
evidence. Preparation and commit audit fixes and the global queue cap are
active at the existing 95/5 traffic split.
