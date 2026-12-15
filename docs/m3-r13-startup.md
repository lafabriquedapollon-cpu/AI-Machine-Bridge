# M3-R13: isolated full-source startup gate

Owner-provisioned GitHub Actions secret AIMB_R12_VM_PAYLOAD contains the
base64 of the pinned R12 ZIP (24,484 ASCII bytes). No production identity,
credentials, configuration, or endpoint overrides are supplied by the owner.
No package bytes are committed, logged or uploaded as an artifact.
This is a separate confidential transfer path requiring explicit owner
provisioning; the original private gate remains unchanged.

Trusted branch push or same-repository PR #1 from ci/windows-native only,
read-only checkout and no pull_request_target. Forks are excluded.
Absent secret is HOLD, not a successful qualification. The workflow parses
its harness before checking the secret. Once present, decode into a unique
runner temp file, remove the environment value before child processes,
verify the ZIP SHA and all six source hashes, parse each original source,
replace exactly two network literals with loopback targets, bound the loop
to three cycles and shorten its sleep, then parse again. No project flag.
The original startup, config loading, CurrentUser certificate lookup,
dependency dot-source, legacy functions, signed Workspace cycle and trace
are retained. The independent peer checks three real signed results.
The synthetic profile, temporary certificate and archive are cleaned up.
The untouched production script is never executed.

This proves full-source startup under isolated test substitutions only,
not real Worker transport, full package installation/rollback, account-loss
recovery, or POC3/4 remote admission. Remove the secret after qualification.
