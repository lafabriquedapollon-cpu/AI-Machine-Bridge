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
