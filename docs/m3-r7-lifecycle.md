# M3-R7 VM lifecycle

Hosted Windows only. Install the previously qualified bounded certificate
variant into an isolated fixture directory over a benign synthetic baseline.
One temporary Interactive/Limited/IgnoreNew task, no triggers; explicit starts.
Baseline start, six-file installation with hash and metadata checks, three
signed loopback results from the scheduled agent, preflight all rollback hashes,
restore baseline bytes and metadata, remove only added fixture files, restart
baseline, remove temporary task and certificate. Recovery copy is synthetic
plaintext, independent of DPAPI; no real profile secret or recovery image.

This does not qualify installation of the unchanged private production agent,
real transport, profile-loss recovery of credentials, or POC3/4 admission.
No physical PC or production service contact.
