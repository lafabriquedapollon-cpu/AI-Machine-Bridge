# M3-R17: Workspace candidate recovery

R12 remains on HOLD: the owner-provisioned ZIP could not be decoded, and its
original `workspace-agent.ps1` and `AimbWorkspaceText.psm1` bytes are not
available in the verified cleartext source copies. The AI Machine Bridge
connector also requires reauthentication in the current session.

R17 is a newly authored, separately pinned Workspace-only candidate. It uses
the checked-in `AimbWorkspaceRead`, `AimbWorkspaceDispatch`, and
`AimbWorkspaceCycle` modules. The agent signs calls to the existing Workspace
poll/result route and supports only `list_workspace_files`,
`read_workspace_text`, and `create_workspace_text`. It has no project endpoint,
project flag, shell action, command dispatcher, or elevation path.

`Build-Candidate.ps1` creates a temporary ZIP from four checked-in source
files and includes a manifest with their SHA-256 values. `Stage-Candidate.ps1`
checks the exact archive membership and each source hash before writing into a
fresh temporary agent folder. It then changes the one HTTPS URL to a loopback
fixture and bounds the loop to three cycles. No source archive or fixture data
is uploaded as an artifact.

The Windows loopback fixture creates a short-lived non-exportable
CurrentUser certificate, uses a synthetic workspace under the OS temp folder,
and verifies three signed poll/result/ACK cycles for list, read, and create.
Its `finally` path removes the certificate and temporary tree.

This validates candidate startup and the existing Workspace contract in an
isolated fixture. It does not restore R12, connect to the production Worker,
change the installed agent, enable project access, or qualify task lifecycle,
deployment, real-device recovery, or account-loss recovery. The workflow runs
on a push to `codex/bridge-autonomy-roadmap` or by manual dispatch and requires
no private payload secret.

## Local verification — 2026-12-25

`node tests/m3-r17/signed-loopback.mjs` passed on Windows with PowerShell 5.1:
four source hashes and parses passed; the staged copy had one loopback URL and
three bounded cycles; all three signed Workspace jobs received ACKs; the
synthetic file contents matched; and the temporary certificate cleanup passed.
The ephemeral ZIP SHA-256 was
`da9969cd09d11cc31dd78bdc3cdec1eb4e2096cf0bffbb2e7fe85e1dfae992d5`. The ZIP
and fixture tree were removed after the run.
