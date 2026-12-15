# M3-R10: recovery and full startup prerequisites

R9 is a five-source overlay. The original startup requires the baseline
project-read.ps1 even when the project flag is absent. This dependency must
be obtained from the approved baseline and pinned. No dummy replacement,
activation of project routes or production endpoint contact is admitted.

Recovery design: AES-256-GCM authenticated byte envelope, a fresh 96-bit
nonce per seal, a separate randomly generated 32-byte recovery key, no DPAPI.
The module is deliberately byte-only; the caller must supply an authorized,
bounded backup. The recovery key must be safeguarded separately by the owner.
No key escrow or production backup operation is implemented or authorized.

The hosted Windows test uses only synthetic bytes, ephemeral keys and a
second process with an alternate home path. This is a real independent
process decryption test, not a true different-account or lost-profile test.
Non-exportable device signing keys are outside the envelope design:
loss of those keys requires the approved re-enrollment procedure.
Node is already used by the VM fixtures; adding this module to a production
Windows installer would be a separate dependency decision.

Exact startup, approved dependency, private transfer, recovery workflow for
real configuration, and POC3/4 admissions remain separate gates.
