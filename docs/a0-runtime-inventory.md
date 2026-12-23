# A0 — Installed runtime and capability inventory

Status: local source and Task Scheduler reviewed 2026-12-21. This is an
owner-local inventory; credentials, service endpoints and private agent source
are not reproduced here.

## Primary scheduled agents

| Task | Agent | Trigger | Capability boundary |
| --- | --- | --- | --- |
| `AI-Machine-Bridge-Commands` | `command-agent.ps1` | Logon and every minute | `get_system_info`: host and Windows version/build only. No shell dispatch. |
| `AI-Machine-Bridge-Files` | `file-agent.ps1` | Logon and every minute | Lists at most 25 eligible files and reads one flat UTF-8 text file up to 8 KiB in the configured folder. Rejects other names/types, hidden/system/reparse files and paths outside that root. |
| `AI-Machine-Bridge-Workspace` | `workspace-agent.ps1` | Logon and every minute | Lists/reads eligible workspace text and narrowly reads the `bridge-agent` project. Creates one new text file up to 4 KiB after a content hash check; `CreateNew` refuses overwrite. No delete or arbitrary command action. |
| `AI-Machine-Bridge-Presence` | `heartbeat.ps1` | Every three minutes; no logon trigger | Sends outbound presence status only. |

All four tasks run as the interactive `lenovo` account at limited run level,
use `wscript.exe` and `run-hidden-agent.vbs`, and set `MultipleInstances` to
`IgnoreNew`. Their repeat duration is now indefinite. The three polling agents
were observed Running with one hidden PowerShell child each; Presence was
Ready at the inventory check.

## Additional read-only maintenance poll

The installed Files agent also polls a separate signed maintenance route once
per loop (60 seconds). Its code allowlist is exactly:

- `get_pc_resources`: host, OS, processor count, memory and C: capacity;
- `get_bridge_tasks`: state and run level of the four primary tasks;
- `inspect_windows_service`: name, display name and state for a service name
  matching a bounded identifier pattern.

These handlers only read local state. The deployed `ai-machine-bridge-j0d`
Worker source was inspected read-only on 2026-12-21. Its three-action allowlist
matches the local handlers. The maintenance queue binds jobs to the configured
device, expires them after 90 seconds, caps creation at eight per minute,
accepts only HMAC-signed agent polls/results, rejects reused nonces, leases a
job once, and validates the result shape for each action. The captured
125,049-byte Worker content response had SHA-256
`b8660768b9d56c17c114c7412e6a01d5a6559b17a69bec87c4036c9ee70f3197`.

The maintenance tool path does not require a separate owner-signed grant for
each read-only request. It still has no service start/stop, task mutation,
elevation, shell or arbitrary-path action. The current Worker deployment sends
95% to v39 and 5% to v44, the v43 code plus a non-sensitive `/health`
`worker_version` field. The v44 candidate retains the J2 V2 source gate but
has no `DEV_TASKS_V2_ENABLE` binding, so V2 remains disabled. Keep signed grant
and per-action admission behavior tracked under later release gates.

## Owner controls and separate privileged task

- `start-agent.ps1` checks task paths and `IgnoreNew`, refuses duplicate or
  orphan agent processes, then enables/starts only the four named tasks.
- `stop-agent.ps1` disables those tasks, stops their wrappers, then terminates
  only PowerShell processes whose `-File` path exactly matches one of the four
  scripts inside the supplied `AgentRoot`. It supports `-WhatIf`.
- The maintained controls are installed in the owner-local agent directory;
  `-WhatIf` was checked against the live task set. The prior two control files
  and their SHA-256 values are retained in a protected LocalAppData transition
  folder for local rollback.
- `uninstall-agent.ps1` is destructive: it unregisters the four tasks and
  removes the current-user signing certificate referenced by local config. It
  does not remove Cloudflare resources. It was not run.
- `AI-Machine-Bridge-Admin-Bootstrap` is separate from the four agents. It is
  an enabled, limited-scope `admin-probe.ps1` task at `Highest` run level with
  a future one-time trigger. The script only records whether its identity is
  an administrator and writes a status JSON under Program Files; it declares
  zero remote commands. It is not part of the bridge polling inventory.

## A0 disposition

- The local allowlist and deployed Worker admission code match. Start/stop
  `-WhatIf` checks against the live tasks found one target child for each
  running agent and no target child for Presence. No live stop/restart was run.
- Full-system backup and isolated recovery remain M2 gates; this source
  inventory is not a machine backup.
