# M3-R3 — VM FIRST diagnostic

Run only on ephemeral GitHub-hosted Windows runners, not a physical machine.
The temporary scheduler fixture uses the current test identity, Limited,
Interactive, IgnoreNew, a fixed sleep action and no recurring trigger; it
checks single-instance behavior, records the HRESULT and LastTaskResult,
then removes its own unique task. It does not inspect production task logs.
An exact 0x800710E0 reproduction is separate from a successful CI exit.

The DPAPI fixture uses only synthetic bytes, tests current-user cross-process
recovery and wrong-entropy rejection. It cannot establish the cause of the
physical profile failure, or certify recovery after loss of that profile.

Transport: the public R2.1 reviewed block sends Post-Signed poll and result
and checks the ACK. J10's diagnostic challenge is a different API surface.
No proof of binding the J10 responder to Workspace is available in this
repository; do not count J10 expiry as a demonstrated R2.1 signature failure.
Native CI mocks the transport. A separate authorized VM peer and isolated
test identity/credentials are needed for real signed Workspace E2E.

No production agent, private config, secrets, deploy, remote control or
physical-machine action is part of these fixtures. The gate remains HOLD
until an isolated full VM installation/recovery and actual transport qualify.
