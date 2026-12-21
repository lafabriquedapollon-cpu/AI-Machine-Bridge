# A1 — Poll retry and operational events

Status: implemented in maintained source and protected owner-local work copy;
not installed into the live agents. Live read-only connector checks now work,
including current state for all four tasks.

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
`get_system_info` action completed, and `get_pc_resources` plus
`list_authorized_files` completed through their job-status records. A
`get_bridge_tasks` completed and reported Presence Ready and Commands, Files,
and Workspace Running, all at Limited run level. The resource result reported
2.4 GB free on C:, which does not satisfy the M2 separate-backup prerequisite.
This confirms read-only reachability and a point-in-time task state; it does
not prove continuous uptime or installed A1 retry behavior.

## Evidence

The reliability helper fixture passed 14/14 checks against public agents and a
protected private-source work copy. The helper and four agent scripts parse
locally. The complete local suite passed on 2026-12-21; the symbolic-link
fixture was skipped because Windows Developer Mode or elevation was unavailable.
The protected A1 v4 candidate contains eleven source files and eight operating
documents; all 19 file hashes were verified under a protected local ACL.
Installer `-WhatIf` succeeded for all four tasks. The candidate was not
installed, and no live agent was stopped or restarted. An eleven-source
snapshot and isolated source restore rehearsal also passed against the
protected work copy; this does not qualify full-system backup or live
installation. The health summary needs a reviewed Worker change after the M2
recovery and installation gates are satisfied.
