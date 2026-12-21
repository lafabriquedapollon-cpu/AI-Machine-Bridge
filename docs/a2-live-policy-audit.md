# A2 — Production Workspace policy audit

Status: read-only source review of the deployed `ai-machine-bridge-j0d` Worker
on 2026-12-21. No Workspace job was prepared, confirmed, queued or executed.
The AI Machine Bridge app connection requires reauthentication, so this is not
an end-to-end live client qualification.

The reviewed Worker content response was 125,049 bytes with SHA-256
`b8660768b9d56c17c114c7412e6a01d5a6559b17a69bec87c4036c9ee70f3197`.

## Observed controls

- The Windows endpoint accepts only `list_workspace_files`,
  `read_workspace_text` and `create_workspace_text`. Requests/results must
  match the device and agent version, use a timestamp within 90 seconds, carry
  a valid HMAC, and use a fresh nonce. Results are schema-checked and a leased
  job can transition to `done` only once before expiry.
- Read/list jobs are bound to the authenticated requester and device, expire
  after 90 seconds, and are limited to eight jobs per requester per minute.
- A create request first becomes a five-minute `draft` with a filename/content
  hash and an audit row. The tool result says confirmation is required and
  `executed=false`. A separate commit must present the same requester, request
  id and hash while the row is still an unexpired draft. Only then is it queued.
- The result validator checks the returned filename and hash against the
  stored row and caps content at 4 KiB. The Windows agent uses `CreateNew` to
  refuse overwrites. The result is recorded with prepared/submitted/completed
  audit events.

The state transition and its audit insert are separate D1 calls in both draft
preparation and commit. If the commit status update succeeds and the audit
insert fails, the job can be pending for the agent while the caller sees an
error and the submitted audit event is absent. This is a concrete A2/A3
reliability gap; queue admission and audit must be made atomic before claiming
durable approval evidence.

## Qualification gap

These controls match the local allowlist and create-only behavior at source
level. The app connection's `UNAUTHORIZED` response prevented tool catalogue,
request status and client-confirmation verification. The current Worker
deployment also has a 95/5 version split; the five-percent J2 V2 gate is
disabled, and this review did not compare source code for each deployed
version independently. Keep A2 end-to-end admission open until those checks
are completed after reauthentication and exact-version review.
