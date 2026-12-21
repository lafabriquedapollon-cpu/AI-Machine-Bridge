# A1 — Poll retry and operational events

Status: implemented, installed into the existing owner-local agent directory,
and passed initial live read-only checks. Failure retry paths have synthetic
coverage; a production outage soak remains unqualified.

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
unknown failure. The public `/health` response was checked directly: it reports
J1-D actions only (`get_system_info`, `list_authorized_files`,
`read_authorized_text`) and `write_allowed=false`, while the deployed MCP
catalog/source also exposes the bounded Workspace create flow and three
maintenance telemetry tools. It also omits agent freshness. Treat this health
payload as stale/incomplete for the deployed capability set.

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
No production outage was induced.
The `/health` summary still needs a reviewed Worker change before broad release
qualification.
