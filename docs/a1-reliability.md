# A1 — Poll retry and operational events

Status: A1 freshness qualification passed at a 5% Worker canary; retry/backoff
and structured events are installed in the owner-local agent directory. A new
health-presence contract is tested locally. A little more than five minutes of
canonical `/health` sampling returned seven candidate responses, all online,
with age 0–121 seconds and no HTTP errors. A controlled Presence-only
interruption then crossed the freshness threshold: the canary and bridge ping
reported offline at 443 seconds. Presence was re-enabled and started; `/health`
returned online with a fresh heartbeat, and the ping converged to online about
90 seconds later. The other three agents stayed enabled and running.

## Retry policy

- Commands retries start at 15 seconds, double per consecutive communication
  failure and cap at 300 seconds. A complete successful poll resets the count.
- Files and Workspace retry cycles start at 60 seconds and double to a
  300-second cap. The file and maintenance channels keep independent counters;
  Workspace and optional project channels do the same.
- Presence remains a one-shot heartbeat. Failures are logged before the
  scheduled task exits; Task Scheduler's three-minute trigger provides the next
  retry opportunity.

## Event policy

The shared `agent-reliability.psm1` module emits one JSON object per line with
UTC timestamp, agent name, event, bounded failure category, consecutive failure
count and retry delay. It never records exception text, job payloads or file
contents. Active logs rotate at 256 KiB to one `.previous` file.

Categories include network timeout/unavailable, remote authentication/rate
limit/server/request rejection, local access denial/not found, invalid data and
unknown failure. The public `/health` response was checked directly after
deployment `14f4e94d-53bb-4a23-8153-e6c85f9bfede`. It now reports the bounded
presence, authorized-file, maintenance and Workspace tool names; states that
Workspace writes require exact hash-bound confirmation; and reports no host or
credential details. The A1 deployment `0ff6c625-ad5f-456c-a36f-643f484c9939`
kept v39 at 95% and sent 5% to v42. Current A2 deployment
`72fb8d58-d370-4c27-b0a9-3c649b68fdfe` keeps v39 at 95% and sends 5% to v43,
which carries the same health response. The v42/v43 health response adds only
`agent_presence.status`, `last_heartbeat_at`, `heartbeat_age_seconds` and
`freshness_window_seconds`; the new fields contain no device identifier or
hostname. The sampled responses reported `online` with a 420-second freshness
window; age ranged from 0 to 121 seconds and reset after new heartbeats. During
the controlled Presence-only interruption, age 443 seconds mapped to
`offline`. After restart, `/health` read the new timestamp before the bridge
ping did; the ping caught up about 90 seconds later. The observed cross-route
lag is recorded as a convergence risk, without assuming its cause. A KV error
or invalid/future timestamp maps to `unknown`; stale records map to `offline`.

The live MCP check on 2026-12-21 returned the Windows agent online in
`presence_only` mode with remote commands disabled. The approved
`get_system_info` action and `list_authorized_files` completed. A
`get_bridge_tasks` completed and reported Presence Ready and Commands, Files,
and Workspace Running, all at Limited run level. Before Worker deployment,
`get_pc_resources` completed with 8 logical processors, 1,785 MiB free RAM and
4.9 GB free on C:. After deployment, one resource request expired and a retry
completed with 1,233 MiB free RAM and the same disk space. This is insufficient
for a full system backup. These results confirm bounded
read-only reachability and a point-in-time task state; they do not prove
continuous uptime, live retry after a production outage, or end-to-end
Workspace create approval.

On 2026-12-23, a direct read-only `/health` sample against the configured
Worker host returned 40 responses: 2 included the presence freshness fields
and both reported `online` at ages 49 and 69 seconds; 38 returned the v39
static shape. There were no HTTP errors. The Cloudflare deployment API
independently confirmed v39/v43 at 95/5. The installed Presence log also
recorded a successful heartbeat at 09:30 UTC. The Bridge MCP connector itself
required reauthentication during this check, so these observations do not
replace a fresh signed-tool call or add outage-recovery evidence.

## Evidence

The reliability helper fixture passed 14/14 checks against public agents and a
protected private-source work copy. The helper and four agent scripts parse
locally. The complete local suite passed on 2026-12-21, including the new
4/4 encrypted local recovery fixture; the symbolic-link fixture was skipped
because Windows Developer Mode or elevation was unavailable. The protected A1
v4 candidate contained eleven source files and eight operating documents; all
19 file hashes were verified under a protected local ACL. Installer `-WhatIf`
succeeded for all four task definitions. The A1 scripts were installed into
the existing agent directory after the M2 encrypted snapshot and restore
rehearsal. Installed hashes matched the candidate, `config.json` was preserved,
and the four limited tasks were restarted. Live ping and `get_system_info`
passed afterward. A follow-up task-state request reported the three polling
agents Running and Presence Ready; the file list and resource retry completed.
The health policy fixture passed 10/10 and the heartbeat freshness fixture
passed 12/12. A five-minute canary observation returned seven online samples,
age 0–121 seconds and zero HTTP errors. A controlled Presence-only interruption
produced offline at age 443 seconds and online after restart. No Commands,
Files or Workspace task was stopped. The temporary task change was reversed;
all four tasks are enabled, limited-run-level, and in their expected Ready or
Running state. A post-recovery `get_system_info` action also completed.

## Worker version identity canary (2026-12-23)

Worker v44 adds `worker_version` to `/health`, sourced from Cloudflare's
`CF_VERSION_METADATA.id` binding. The field is the runtime UUID of the Worker
version serving that request and exposes no binding values, device identifier,
or hostname. The candidate reused all eight v43 modules, preserved the seven
existing bindings through strict inheritance (including the secret without
reading or resending it), and added only `CF_VERSION_METADATA`.

Deployment `8e3f0982-c13b-4ea6-ae7a-14e3c4775b0b` routes 95% to v39 and 5% to
v44. The v43 version remains available for rollback; Cloudflare permits only
one or two versions per percentage deployment, so it cannot remain in the
active split alongside both v39 and v44. Two consecutive 100-request samples
against the production `/health` endpoint had zero HTTP errors. The first
returned v44's exact UUID once; the second returned it five times. The other
194 responses had the v39 static shape. The sampled v44 identifier was
`6c643ee1-8434-4621-9220-8471c26fbeab`, matching the uploaded version ID.
This proves runtime attribution for the health response and the 5% canary
configuration; it does not attribute Workspace jobs, since Worker logs remain
disabled.
