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
  also conditionally admits only 32 outstanding Workspace drafts, pending or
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
the shared 32-job cap, refusal of job 33 and exclusion of expired rows.

## Exact active Worker versions

The current active deployment is `541bcfbe-00a4-4f29-94dd-ad1b936bc934`:
95% to v33 `138a7050-3b22-4591-a8cc-2435b8b31411`, 5% to v34
`bac130ba-b966-4272-be5c-3c9f53324d20`. Both derive from the exact deployed
v31/v32 sources. Only `worker.js` changed; every other module and binding was
retained. Bindings, including the secret binding, were inherited from each
exact base version.

- v33 `worker.js` SHA-256:
  `216ac17477b25eacb8b63be6f16c6e5a6815df5abfc72aa2b8c8d92022c1a9b7`
- v34 `worker.js` SHA-256:
  `98506ea817a4cc23af36ea719d900682b4f15c5ccf3a0039f04ff415cb931ab3`

The previous v31/v32 deployment remains available as rollback.

## Live qualification gap

The Workspace read-only listing completed after deployment. Two previous
owner-confirmation proof attempts expired without writing a file; their draft
rows and prepared audit records remain historical and do not prove execution.
The exact filename, content and SHA-256 still require owner confirmation before
the create-only commit tool can be called.

Keep A2 open until one bounded create proves hash-bound confirmation and audit
evidence. Preparation and commit audit fixes and the global queue cap are
active at the existing 95/5 traffic split.
