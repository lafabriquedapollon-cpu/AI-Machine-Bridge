# AI Machine Bridge — bounded autonomy roadmap

Status date: 2026-12-21

## Goal

Reach unattended execution for explicitly admitted, narrow tasks while keeping
the owner's data boundary, approval policy, and recovery control intact.
"Autonomy" means the bridge can monitor, retry, and complete those admitted
tasks without a person supervising every poll. It does not mean arbitrary
remote shell, general-purpose file access, administrator control, or self-updates.

## Baseline

- The published J1-D contract is read-only and limited to an owner-selected
  folder, with bounded text reads and no inbound Windows port.
- The command agent exposes system information only. The installed Files agent
  also polls a separate signed maintenance route for three read-only telemetry
  actions; the deployed Worker queue admission matches the local allowlist (see
  the A0 inventory).
- The latest offline Windows AppContainer workflow passed on commit
  `1b515787b4e6b5ca597f6cfefbc87429701e8ec5` (2026-12-19). This is synthetic CI
  evidence, not a live-agent or installation qualification.
- M3 recovery, lifecycle, and mutation documents describe fixtures and their
  limits. They do not qualify production installation, real Worker transport,
  or owner recovery.
- M1 v5 snapshots eleven source files, including the private workspace-read
  dependency and shared reliability module. Legacy v1-v4 snapshots remain
  verifiable. M2 now has an owner-local DPAPI runtime backup and same-machine
  restore proof; full Windows backup and isolated system recovery remain
  `NOT RUN`.
- PR #1 (`ci/windows-native`) remains draft. It is a CI workstream, not an
  autonomy release gate by itself.
- Local runtime work on 2026-12-21 changed the four scheduled bridge tasks to
  use a hidden WScript launcher; the active agent tasks were restarted. The
  maintained launcher, parameterized installer, owner controls, private
  `project-read.ps1` dependency and reliability module are covered by v5 source
  snapshot and restore fixtures. Local synthetic checks passed 5/5 for
  installer policy, 7/7 for owner controls, 23/23 for snapshot behavior,
  10/10 for isolated restoration, and 14/14 for reliability helpers. The public
  checkout omits private file/workspace sources and `project-read.ps1`.
- A private v2 candidate was assembled under the owner's LocalAppData with a
  protected ACL and seven SHA-256 entries. Its installer passed `-WhatIf` for
  all four tasks. The candidate omits trigger repetition duration, which makes
  the pattern indefinite. All four live schedules now repeat indefinitely;
  `Set-ScheduledTask -Trigger` updated schedules in place and preserved their
  actions. A protected XML rollback copy was made first. Three hidden agent
  processes were verified, one each for Commands, Files, and Workspace.
- The maintained start/stop controls were copied into the live owner-local
  agent directory after backing up the old copies and recording their hashes.
  Both controls passed `-WhatIf` against the live runtime without changing task
  state. The protected A1 candidate includes the eleven source files and
  operational inventory documents. Following the local M2 runtime recovery
  rehearsal, its source files were installed into the existing agent directory
  and verified against candidate hashes; the four limited tasks were restarted.

## Milestones

### A0 — Scope and live baseline

**Status: complete for the installed, bounded runtime baseline. Full-system
recovery and release admission remain later gates.**

- Keep the capability list versioned in
  [`a0-runtime-inventory.md`](a0-runtime-inventory.md); the deployed Worker
  allowlist and read-only maintenance queue were checked against it.
- Record installed script paths, versions, task actions/triggers, and the
  recovery owner without copying secrets or credentials into GitHub.
- Keep launch and stop behavior reproducible from maintained source. The
  launcher, installer and controls are snapshot-tested; live triggers repeat
  indefinitely and one hidden process per running agent was observed.

**Exit:** a versioned capability inventory agrees with installed tasks and the
deployed maintenance allowlist; the bridge launches quietly and stop/resume
commands are documented. Full backup and isolated recovery are tracked under
M2.

### A1 — Reliable read-only service

**Status: A1 freshness qualification passed at the 5% canary. Local
retry/backoff, structured events and bounded health freshness are implemented.
Seven canary `/health` samples over a little more than five
minutes were online, with ages of 0–121 seconds and no HTTP errors. A
controlled Presence-only interruption reported offline at age 443 seconds;
after restart, `/health` returned online and the MCP ping converged about 90
seconds later. The other three agents stayed running and `get_system_info`
succeeded after recovery. On 2026-12-23, v44 added its Cloudflare Worker version
UUID to `/health`; a 200-request sample returned v44 six times and the v39
static response 194 times, with no HTTP errors. Deployment `8e3f0982-c13b-4ea6-ae7a-14e3c4775b0b`
keeps v39 at 95% and v44 at 5%. Queue/D1 outage recovery remains under A3.**

- Preserve the J1-D folder and size/type bounds.
- Add bounded health and freshness evidence, structured failure categories,
  retry/backoff, and duplicate-instance protection without logging user content
  or credentials.
- Validate the tools against the live connector and the owner-visible client.
  The 2026-12-21 live check confirmed ping, system information, PC resources,
  and the authorized-file listing; the task report showed Presence Ready and
  the three polling agents Running at Limited run level.
- Each polling agent has bounded exponential retry delays and categorized
  structured events; logs rotate at 256 KiB and omit exception messages. The
  updated sources are installed into the existing owner-local runtime. Local
  failure-path tests cover network and local errors; the Presence-only offline
  and recovery transition was also observed live.
- See [`a1-reliability.md`](a1-reliability.md) for retry timing, event fields,
  canary evidence and observed cross-route convergence lag. Worker and D1
  outage recovery remain A3 gates.

**Exit:** stale/offline states are clear; repeated requests do not create
unbounded work; allowed reads and denied paths have repeatable evidence.

### A2 — Explicit, bounded workspace jobs

**Status: v39/v44 are active at 95/5. Draft preparation/audit is atomic, the
shared outstanding-job cap matches the agent cadence, and one hash-bound
create plus read-back completed with matching audit evidence. After Bridge
connector reauthentication on 2026-12-23, a current read-back and synthetic
missing-file refusal also completed, with the refusal confirmed in D1. Local
contract fixtures pass. Direct production checks refused wrong method, content
type and malformed JSON without inserting a nonce or Workspace job. One read
timed out to `pending` at the MCP wait boundary and completed in D1 40 seconds
after creation, before expiry. The active Worker source and D1 primary key
show signature-bound nonce deduplication returning `409 replay`, but a
duplicate signed request was not generated. Production concurrency/restart
qualification remains open; Worker logs are disabled, so Workspace requests
cannot be attributed to v44.**

- Admit only named operations over the configured workspace, with explicit
  user approval, signed jobs, replay protection, expiry, idempotency, bounded
  output, and durable status.
- Keep create-only or other least-power operations separate from file reads.
- Reject arbitrary paths, commands, scripts, overwrites, deletes, and privilege
  changes before dispatch.
- See [`a2-live-policy-audit.md`](a2-live-policy-audit.md) for exact source
  hashes, candidate versions, queue state and qualification gaps.

**Exit:** contract tests cover success, duplicate/replay, timeout, malformed
input, refusal, and recovery; live use is opt-in and auditable.

### A3 — Queue and transport resilience

**Status: commit and draft-preparation audits are failure-atomic, the
one-job global backpressure guard is active, and the Workspace read-result
contract now matches the installed agent. A production create and read-back
completed. After reconnecting Bridge on 2026-12-23, a controlled pair of
concurrent production list requests produced one `queue_full` refusal and one
completed job. A four-request burst produced three `queue_full` refusals and
one completed job. D1 confirmed exactly two accepted jobs across both tests,
both `done`. After v44 activation, a further two-request collision again
produced one `queue_full` refusal and one completed job (19 seconds from
creation). J1-H staging returned 30/30 isolated health checks with its D1 and
DO bindings present. Fairness across requesters, restart, D1-failure and
expiry-race qualification remain open.**

- Verify the production protocol matches the tested request/result contract.
- Cover queue fairness, concurrent jobs, worker restart, expiry, retry,
  acknowledgement, and bounded backpressure.
- Keep offline tests hermetic and pin their exact fixture revision.
- See [`a3-transport-audit.md`](a3-transport-audit.md) for observed transport
  checks and the remaining production queue evidence.

**Exit:** burst and restart cases finish or fail with a visible bounded status;
no job can be replayed into a second side effect.

### A4 — Owner-controlled recovery

**Status: local bridge-runtime recovery passed; full system recovery remains
unqualified.**

- Establish and verify an encrypted runtime backup of the actual agent
  installation and task definitions. This same-machine DPAPI backup is pinned
  and its restore copy was hash-verified without importing tasks.
- Full-system recovery still needs an off-device encrypted backup and isolated
  system restore rehearsal; those remain unqualified.
- Keep all backup material and credentials local; publish only non-sensitive
  pass/fail evidence.

**Exit:** local bridge-runtime rollback readiness is proven. Full-machine
disaster recovery remains open; Worker mutation, updater and automated
rollback remain unadmitted.

### A5 — Narrow maintenance actions (optional)

**Status: not admitted.**

- Specify exact operations and preconditions; independently pin candidate and
  manifest; use separately provisioned owner-signed authorization bound to one
  operation, expected state, and maintenance window.
- Require preflight, dry-run evidence, explicit owner approval, kill switch,
  complete audit, and a rehearsed recovery path.
- Never accept a remote command, arbitrary script/path, or broad admin token.

**Exit:** each maintenance action is independently reviewed and qualified in
an isolated VM. A failed gate keeps the capability disabled.

### A6 — Autonomy release gate

**Status: a staging availability/isolation baseline passed 30/30 read-only
health checks on 2026-12-23. Staging workload soak and release admission are
not started. A single bounded production create/read-back is evidence for that
narrow operation, not a soak or release qualification.**

- The J1-H staging Worker is independently deployed with its own D1 and
  Durable Object bindings. Its staging D1 currently has no Workspace jobs;
  Worker logs and traces are disabled. Thirty consecutive `/health` requests
  succeeded without HTTP errors (207–578 ms) and all reported
  `stage: j1h-isolated`, `production: false`, `d1: true` and `do_bound: true`.
  This establishes a reachable isolated staging baseline only; it did not
  submit a job, exercise authentication, test revocation or pause/resume, or
  run an outage soak. Monitoring must be configured before workload soak.

- Run a private staging soak with bounded workload, monitoring, rate limits,
  human-readable status, revocation, and owner-controlled pause/resume.
- Verify that capability policy is versioned, tests are required, and failures
  stop safely without silently broadening access.
- Publish a release card stating allowed actions, exclusions, evidence, and
  recovery limits.

**Exit:** every earlier gate is green, the owner approves the exact release,
and the system can operate unattended only inside the signed capability policy.

## First work item

The maintained hidden launcher, installer, owner controls, private workspace
read dependency and reliability module are included in the v5 source snapshot.
Synthetic fixtures cover hidden launch, waiting,
split private sources and isolated restoration. The parameterized installer
preserves each task's trigger pattern and repeats indefinitely. The capability
inventory records the four agents and the Files agent's separate three-action
read-only maintenance poll. The deployed Worker's admission matches that
allowlist; its 95/5 deployment split and disabled J2 V2 gate are recorded for
later release qualification.
All four live schedules repeat indefinitely; actions were preserved. Three
long-running agents each have one hidden PowerShell child under WScript. The
stop control now targets exact agent script paths to avoid orphan children.
Full-system recovery remains unqualified.

## Decision rule

Do not mark a milestone complete from a hash, synthetic test, draft PR, or
successful command alone. Record exactly what environment and artifact were
qualified. Keep remote maintenance and broad autonomy disabled until their
owner-local recovery and exact-operation approval gates are satisfied.
