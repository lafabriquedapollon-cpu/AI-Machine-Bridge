# M3-R17 lifecycle qualification

This gate carries the R17 Workspace-only candidate through a disposable
Windows installation fixture. A temporary Limited/Interactive task runs a
synthetic baseline, installs the four candidate sources plus test config,
checks the installed hashes and baseline ACL/task definition, performs three
signed loopback Workspace jobs, then restores the exact baseline and starts it
again. The temporary task, CurrentUser signing key/certificate, and fixture
tree are cleaned up.

The workflow uses a hosted Windows runner. The scheduled task is created only
inside the uniquely named temporary fixture, without production task names or
paths. The candidate endpoint is rewritten to localhost by the already pinned
R17 stage.

This qualifies only the tested R17 bytes and this synthetic install/rollback
path. It does not install the owner’s agent, contact the production Worker,
test staging/Auth0, establish crash-safe rollback, recover an owner certificate,
or qualify POC3/4 admission.

## Hosted verification — 2026-12-25

The Windows 2025 lifecycle workflow passed on commit
`f12d12dbae7bdba9cf7f1f70e4652db37a2ea871`:
[run 51823341645](https://github.com/lafabriquedapollon-cpu/AI-Machine-Bridge/actions/runs/51823341645).
It reported baseline pass, 5/5 candidate files installed, 3/3 signed ACKs
under the temporary task, exact baseline rollback, baseline restart, task
cleanup, and temporary certificate/private-key cleanup.
