# M3-R8: wire body size compatibility

The reviewed server source enforces a 14,000-byte UTF-8 JSON body limit.
The local text read limit is 8,192 raw bytes. JSON escaping can turn a
valid local read into a request beyond the server's cap. The previous
cycle had no serialized-body check.

Keep the raw file limit and four-field success result unchanged. For a
successful Workspace read only, serialize the proposed result envelope
with the same depth/compression as the signing code and count UTF-8
bytes. If over 14,000, return the existing two-field too_large refusal
with the original job correlation. No truncation, no changed file,
no additional action, no server modification. Verify ordinary maximum
size and escaped maximum size with Windows native serialization.

The private release archive and its separate exact-candidate gate still
refer to the earlier pinned candidate. Regenerate that package only after
CI passes. The VM variant fixture pin is advanced to the reviewed module.
