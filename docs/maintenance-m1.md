# Maintenance M1 — source snapshot (owner-local, not admitted remotely)

New v5 snapshots include eleven named source files, including the private
`project-read.ps1` dependency and shared retry/telemetry module, plus the hidden
task launcher, parameterized installer and start/stop controls. Legacy v1-v4
snapshots remain verifiable. This module does not create a complete
machine/agent backup, capture configuration, secrets, ACLs, task definitions or
runtime state. It requires locally selected fixed-drive directories, trusted private
ACLs and quiescent source. `SourceDirectory` holds maintained files; pass
`PrivateAgentDirectory` for local file/workspace agent sources when those files
are absent from the checkout. The digest detects accidental changes; it is not a signature
or an independent trust anchor. Never publish the produced backup.

No remote entry point, updater, rollback, service control, elevation or shell is added.
The native CI uses only synthetic fixtures. Before any real installation: verify the
complete private backup and recovery procedure locally, independently pin the candidate
and manifest, obtain the separately provisioned owner-signed authorization for the
exact operation, and keep admission disabled until that process is approved and tested.
A chat message is not a provisioned signature. No arbitrary script or path from a remote
request may be accepted. If no approved maintenance capability exists, use owner-local
maintenance only. An untrusted concurrent filesystem writer is outside this module's
threat model; no hostile-race claim is made.
