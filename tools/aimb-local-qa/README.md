# AIMB operator-local diagnostic — review only

**HOLD / NOT ADMITTED.** This package is disabled in source. With no argument it reports review only and touches nothing. Even `--run-once` returns HOLD (exit 2). Do not edit the disable switch, produce an admission manifest, or run this on the personal PC from this package. This is not an installer, a Bridge grant, a remote execution interface, or a scheduled task.

The review candidate is bound to the five fixture files from commit `8a17e1fc6f2a38bce607994d7333547b91cfccf4`. The manifest fingerprints UTF-8 source with normalized Windows CRLF; the exact 8+11 test IDs, no-skip gate, and anti-retry behavior come from the isolated workflow. This local draft is not the same executable as the hosted workflow; its Windows preflight and storage behavior still need lab qualification.

## Admission checklist (not an instruction to activate)

- Establish a distinct disposable or isolated Windows LAB with a standard, non-elevated account; the earlier PC check did not establish one. Verify that other accounts/processes cannot modify the lab program, fixture, ledger or report during use and that no active Bridge path is pointed at this LAB.
- Review and pin the candidate, interpreter and five file hashes. The proposed lab layout has a checkout root named `AIMB-ONE-SHOT-LAB` and a manually pre-approved, existing child folder `approved-report` for temporary test storage, the local admission record, the one-shot marker and the final report. No caller-selected paths; no service, scheduled task, ACL, admin or Bridge action changes; no network listener.
- Before any run approval, qualify the standard-account and approved-output checks on disposable Windows, and separately validate a **real five-minute process stop** for this short fixture. The draft suppresses late reports but does not implement a hard process watchdog; this is a STOP condition for personal PC admission.
- If later approved, allow exactly one local operator invocation with a UUID and short expiry bound to the action, pinned fixture, and the candidate SHA-256; nothing from a remote request. The marker is exclusive and never deleted by the runner. An interrupted/late/uncertain response stays HOLD; no retry or automatic reset. A repeated eligible lookup uses the existing report instead of rerunning the launcher. No claim of a cryptographic signature; fingerprints are integrity checks only.
- The owner may separately authorize copying the single sanitized named report into the existing Bridge read-only folder for reading and comparison. The candidate never writes there, grants access or calls the Bridge. Do not share anonymous credentials, personal paths or logs. Keep the marker and evidence in the LAB only; there is no active component to roll back.

Prior public synthetic proof (hosted Windows, not the PC): https://github.com/lafabriquedapollon-cpu/AI-Machine-Bridge/actions/runs/50483464699
