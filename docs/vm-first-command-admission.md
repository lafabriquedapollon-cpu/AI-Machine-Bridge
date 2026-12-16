# VM-FIRST — Command admission and acceptance contract

Status: SPECIFICATION ONLY / HOLD_CAPABILITY. Not an executable transport, grant, deployment approval or release candidate.

## Boundaries
- Preserve the existing production cycle and dispatch allowlist: list, read, exclusive create. The disabled Preview remains disabled.
- This document does not authorize a new route, a new mutation tool, an alternate transport, a real device operation or reuse of an expired mandate.
- Windows lab evidence is not proof of production admission. A dedicated and explicitly admitted test identity/environment is required before any operational qualification.
- No shell, arbitrary paths, privilege escalation, arbitrary file execution or permanent deletion is part of this POC.

## Evidence already acquired
| Run | Scope | Result |
| --- | --- | --- |
| 49839130963 | Native transaction and local durable checkpoint | PASS |
| 49863246312 | Local CRUD, exact restore and invariant neighbor | PASS |
| 49875529393 | Signed loopback evidence | PASS |
| 49892379321 | Local workerd and read-only MCP evidence | PASS |
| 49893249791 | Local D1 persistence across controlled restarts | PASS |

The existing local mutation module validates signed local intent and before/after state. It is not an admitted remote dispatcher. No new tests are needed to repeat the above evidence.

## Acceptance gates (all mandatory)
| Gate | Required evidence | Current status |
| --- | --- | --- |
| A | Officially available and admitted test capability; exact isolated VM identity and scope; no conflicting disabled state | HOLD |
| B | Distinct owner approvals for exact change and restoration, bound to the permitted fixture and current state; expired or mismatched approvals fail closed | NOT RUN |
| C | POC3: authorized fixture modified, independently reread, restored to original digest; neighboring file unchanged | NOT RUN remotely |
| D | POC4: authorized fixture reversibly removed, absence verified, exact restoration; neighboring file unchanged | NOT RUN remotely |
| E | Out-of-scope, stale-state and replay refusals; ambiguous acknowledgment stops execution pending reconciliation; no unauthorized change | NOT RUN end-to-end |
| F | Release provenance, rollback and independent recovery evidence; target admission separately recorded | HOLD |

## Decision
Do not implement or activate a substitute command route while gate A is unresolved. Any further operational work must start from an admitted mechanism and current, scoped owner authorization. The existing local tests and read-only evidence transport remain available. Physical delivery is a separate, conditional gate; the release must not be installed based solely on lab CI.

## Scope of this document
No source runtime change, no test execution, no infrastructure change, and no new capability. This specification preserves the existing security boundaries.
