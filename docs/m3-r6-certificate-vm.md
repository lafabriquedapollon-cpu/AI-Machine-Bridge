# M3-R6 certificate-backed Workspace VM qualification

This public-safe VM variant is derived from the pinned private R2.1 candidate.
It retains its config/CurrentUser certificate lookup, original workspace signing
statements, transport serialization, HTTP invocation, trace function and the
previously pinned reviewed Workspace block. It uses the exact three release
modules, verified against independent SHA256 pins at staging.

Deliberate differences: temporary fixture roots and device identity; only
loopback Workspace poll/result routes; projects unavailable; three iterations
instead of a perpetual loop; no dormant legacy functions or production startup.
A native non-exportable ephemeral certificate is created in CurrentUser\My,
its public cert is used by the independent peer, and the specific certificate
and temporary directory are removed afterward. No private key or production
configuration is published or transferred.

This extends the prior signed HTTP fixture to native certificate lookup and
the candidate's original workspace signing path. It does not start the exact
unmodified private agent or qualify deployment, production transport, full
installation/rollback, or POC3/4 admission.
