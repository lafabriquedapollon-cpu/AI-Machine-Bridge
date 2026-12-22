# A1 — Poll retry and operational events

Status: implemented and installed in the owner-local agent directory. The
public `/health` response now lists the bounded capabilities and explicit
create-only Workspace policy without host-specific data. Failure retry paths
have synthetic coverage; live freshness and a production outage soak remain
unqualified.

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
credential details. It remains static and does not report live agent freshness.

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
No production outage was induced. The health contract fixture passed 10/10
policy checks. The public health inventory is now current, but live freshness
and outage recovery remain unqualified.
