# M3-R6 private VM gate

This job is skipped when repository visibility is public. Do not commit the
private candidate while the repository is public.

After actual private visibility has been verified, provide the pinned private
candidate ZIP at private-ci/AIMB-R2.1-M3-R9-VM-CANDIDATE.zip.
Never include production configuration, credentials or user data.
The ZIP is independently pinned, and each of five extracted sources is pinned.
Only the original signing function, original trace function and reviewed
Workspace block are evaluated in a bounded loop against an independent local
test peer; original agent startup, projects route and production target are
not executed. Test keys and files are ephemeral.

This gate tests exact candidate transport code and module integration. It
does not certify the full agent startup, actual Worker, scheduled-task
installation/rollback, POC3/4 remote mutation admission, or physical target.
A skipped job is not a pass. No new permission or deployment is part of it.

Full startup is a distinct gate: R9 is an overlay, not a standalone install.
The existing agent unconditionally dot-sources project-read.ps1, which is
not in R9. Obtain and pin the approved dependency from the baseline before
any full startup. Never substitute a dummy and claim exact qualification.
The project enable flag and production routing remain unchanged.
