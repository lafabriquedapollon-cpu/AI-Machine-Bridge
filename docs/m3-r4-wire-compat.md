# M3-R4: legacy Workspace result compatibility

A read-only review of the existing server source showed that successful
Workspace reads accept exactly four fields: ok, filename, content and size_bytes.
The R2.1 local snapshot adds file_sha256; directly forwarding that local object
violates this legacy response shape. The cycle now projects a successful read
onto the four allowed wire fields. The local snapshot and dispatcher stay
unchanged and retain their raw byte hash. List, create and error envelopes
remain unchanged; native tests check their exact field sets.

This is a client-side compatibility fix, not a change in remote permissions,
signing, routing, Worker configuration or admission. No production server code,
endpoint, identity or credential is included here. No production deployment.
Server source review is not live qualification of every deployed version.
The expired diagnostic challenge is not evidence of this specific fault.

Gate: native Windows CI, then a separate authorized isolated VM test with the
actual Workspace signed transport and an isolated server/identity. The private
release package must be rebuilt and repinned after qualification. No physical
installation or approval inferred from this commit.
