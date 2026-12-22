# AI Machine Bridge

Status reviewed: 2026-12-22. This public repository contains maintained
Windows controls and synthetic fixtures. Private agent sources and production
credentials are kept owner-local.

## Current capability boundaries

| Channel | Available actions | Bounds |
| --- | --- | --- |
| Presence | `ping`, `list_devices` | Reads agent presence only. |
| Commands | `get_system_info` | Hostname and Windows version/build; no shell dispatch. |
| Files | `list_authorized_files`, `read_authorized_text` | One owner-selected flat folder; up to 25 names and 8 KiB per UTF-8 text file. No subfolders, links, hidden/system files or arbitrary paths. |
| Workspace | `list_workspace_files`, `read_workspace_text`, `create_workspace_text` | Flat workspace text files. Create is limited to 4 KiB and requires a separate confirmation bound to the draft hash; existing files cannot be overwritten. Project reads use a separate private allowlist. |
| Maintenance telemetry | `get_pc_resources`, `get_bridge_tasks`, `inspect_windows_service` | Read-only host, task and named service state. No start/stop, task mutation, elevation, shell or arbitrary paths. |

Windows agents run as the interactive user at limited privilege, make outbound
HTTPS requests, and use Task Scheduler `IgnoreNew` to prevent parallel
instances. The hidden WScript launcher waits for each PowerShell child. There
is no inbound Windows port or general remote command interface.

Files placed in the read-only folder are sent through the Worker, D1 and the
connected client. Only put there content that may leave the PC.

## Operational status

The deployed Worker source was reviewed read-only. Its Workspace and
maintenance queues enforce device binding, expiry, per-requester limits,
signatures, nonce replay rejection and result validation. Workspace drafts and
audit entries use an atomic D1 batch; unexpired Workspace jobs have a shared
one-job cap matching the agent's poll cadence. The current Worker deployment
sends 95% of traffic to v39 and 5% to the A2 read-integrity candidate v43.
Live
checks on 2026-12-21 confirmed presence, system information, all four task states, PC
resources and the authorized-file listing. On 2026-12-22, a hash-bound
Workspace create and read-back completed with the expected file hashes. The
resource result showed 4.9 GB free on C:, which is insufficient for a full
system backup.
The 5% A1 candidate returned `online` in seven samples over a little more than
five minutes, with heartbeat age between 0 and 121 seconds and no HTTP errors.
In a controlled Presence-only interruption, it returned `offline` at age 443
seconds. After re-enabling and starting Presence, `/health` returned online;
the MCP ping converged about 90 seconds later. The other three agents remained
running, and the approved `get_system_info` read succeeded after recovery.

The public `/health` response reports the bounded Workspace create policy and
maintenance telemetry catalog without PC-specific data. The v43 canary adds a
bounded `agent_presence` status, last heartbeat timestamp, age and seven-minute
freshness window; KV read failure returns `unknown`. The 95% v39 response is
still static while the canary is evaluated. See
[`docs/a0-runtime-inventory.md`](docs/a0-runtime-inventory.md),
[`docs/a1-reliability.md`](docs/a1-reliability.md), and
[`docs/a2-live-policy-audit.md`](docs/a2-live-policy-audit.md) for the dated
evidence and qualification gaps.

The A1 retry/backoff and structured-event changes are installed in the
owner-local agent directory after a DPAPI-encrypted runtime backup and isolated
same-PC restore rehearsal. Atomic Workspace versions v39 and v40 were derived
from exact active v37 and v38 sources. Version v43 retains health freshness
and adds Workspace read byte-count and SHA-256 verification; v39 remains at
95%.
Their D1-batch logic passed local Node and SQLite checks; post-deployment ping,
system-info and Workspace-list checks completed. The hash-bound Workspace
proof file was created and read back successfully after the user approved its
exact filename, content and hash. Full
encrypted Windows backup, isolated system recovery and a production outage
soak remain unqualified. Broad remote maintenance remains unadmitted.

## Owner controls

From PowerShell, use the installed owner-local controls:

```powershell
& "$env:USERPROFILE\AI_Machine_Bridge_Agent\stop-agent.ps1"
& "$env:USERPROFILE\AI_Machine_Bridge_Agent\start-agent.ps1"
```

The stop control disables only the four named tasks and terminates only
PowerShell processes whose script path matches the supplied agent directory.
Review `-WhatIf` output first. Stopping a WScript task alone can leave its
PowerShell child running.

## Local verification

The PowerShell fixtures use synthetic files and keys. They do not qualify live
Worker transport, user approval, agent installation or full-system recovery.
The full local suite is under `tests/`; it includes source snapshot and restore,
task control, Workspace dispatch/mutation/cycle and synthetic trace cases.
Windows symbolic-link coverage is skipped when the test account lacks
Developer Mode or elevation.
