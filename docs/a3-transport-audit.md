# A3 - Worker transport source audit

Status: v39/v44 run at 95/5 with atomic preparation, one-job backpressure, a
read-result contract matching the installed Workspace agent and a bounded
health-presence canary. Production two- and four-request collisions confirmed
the cap; a new two-request collision after v44 activation again admitted one
read and refused one with `queue_full`. Staging J1-H returned 30/30 isolated
health checks with D1 and DO bindings present. Multi-requester fairness,
Worker/D1 restart, expiry-race and outage soak qualification remain open.

## Observed Workspace transport behavior

- Requests are bounded JSON and match the configured device and agent version.
- The Worker verifies signatures and inserts each nonce once; duplicate nonces
  are rejected.
- The agent polls once per minute. The Worker leases one oldest pending job,
  and accepts a result only for an unexpired lease.
- The Workspace table expires read jobs after 90 seconds and create drafts
  after 300 seconds. The shared admission cap is one unexpired draft, pending
  or leased job. The queue returns `queue_full` when occupied.
- The count query uses `idx_workspace_admission_status_expiry`; D1's query plan
  showed a covering-index search on status and expiry.

## Failure-atomic writes and result validation

Preparation batches draft insertion with its `prepared` audit. Commit batches
the guarded draft-to-pending transition with its `submitted` audit. The
one-job capacity check is part of each conditional insert, so it does not rely
on a separate count followed by a write.

The installed Windows reader returns five fields: `ok`, `filename`, `content`,
`size_bytes` and `file_sha256`. The previous Worker validator required four and
rejected this otherwise valid result. v39/v40 now validate all five fields.
The Node read-result fixture passed 8/8 valid and malformed contract cases,
including byte-count and content-hash mismatches.
The health contract fixture passed 10/10 policy checks. SQLite fixtures passed
11/11 admission, rollback, expiry and query-plan cases, including 24
simultaneous local producers racing for the one-job capacity.
The local PowerShell Workspace cycle fixture passed 24/24 envelope and
acknowledgement cases; it uses no network transport.

## Live qualification

The previous deployment `72fb8d58-d370-4c27-b0a9-3c649b68fdfe` was v39 at 95%
and v43 at 5%.
v43 preserves A1's presence module and adds read byte-count/SHA-256 checks; its
binding shape matches v39. Exact module SHA-256 values are recorded in
[`a2-live-policy-audit.md`](a2-live-policy-audit.md).

The approved proof create completed with matching prepared, submitted and
completed audits. The initial read returned `remote_request_rejected` because
of the four-versus-five-field bug. After deployment, a new read completed and
its returned file-content SHA-256 matched an independent local hash of the
expected 103-byte UTF-8 content. The public `/health` endpoint returned the
current bounded tool catalog, explicit create-only Workspace write policy and
`remote_shell:false`, without host-specific fields.

The v43 5% canary returned `agent_presence` with `status: online`, a last
heartbeat timestamp and a 420-second freshness window. Seven candidate
responses over a little more than five minutes showed ages from 0 to 121
seconds with no HTTP errors. A controlled Presence-only interruption produced
`offline` at age 443 seconds; after Presence restarted, `/health` returned
`online` and MCP ping converged about 90 seconds later. The summary omitted the
device ID and hostname. This does not qualify Worker/D1 restart or queue outage
recovery. Current v44 clones v43 and adds only the `/health` version UUID; the
live health response can identify v44, but Worker request logs remain disabled
and do not attribute Workspace jobs.

## Open resilience issues

- No multi-requester fairness test or burst larger than four has run against
  production. The available connector uses one authenticated requester.
- Worker restart, D1 failure, lease expiry race and a bounded outage soak have
  not been qualified in production.
- The first read failure and corrected retry demonstrate recovery from this
  validator mismatch, but do not qualify recovery from Worker/D1 outages.

On 2026-12-23, production `list_workspace_files` returned `pending` after the
MCP wait window, then reached D1 status `done` 40 seconds after creation and
before its 90-second expiry. A later status poll retrieved the completed
result. This is normal delayed-poll recovery for one read request; it does not
test an agent, Worker or D1 outage.

On 2026-12-23, two controlled live Workspace list collisions were run after
checking that D1 had zero unexpired jobs. In the two-request collision, one
request returned `queue_full` and one completed. In a four-request burst, one
request was admitted and completed while three returned `queue_full`. A
read-only D1 aggregate found two accepted `list_workspace_files` jobs in the
window, both in `done` state. No refused request created a job. This qualifies
the one-job admission cap and bounded backpressure for these two collision
sizes. Fairness across independent requesters, higher load, Worker/D1 restart
recovery and outage soak remain unqualified.

Keep A3 open until those production resilience cases have repeatable evidence.

After v44 entered the 5% split on 2026-12-23, a new two-request production
collision began from zero active jobs. One `list_workspace_files` call returned
`queue_full`; the admitted request first returned `pending`, then D1 recorded
it `done` 19 seconds after creation, before expiry. The denied request created
no D1 job. This repeats the bounded one-job admission result on the current
deployment, but does not attribute the request to v44 or test fairness across
requesters.

The isolated J1-H staging Worker passed 30 consecutive direct `/health`
checks on 2026-12-23 with zero errors. Responses all reported
`stage: j1h-isolated`, `production: false`, `d1: true`, and `do_bound: true`;
latency ranged from 201 to 621 ms. This rechecks staging reachability and
binding presence only. No staging jobs were admitted or run, and this is not
an outage, restart or workload-soak result.
