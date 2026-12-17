# J2-A — VM qualification admission dossier (2026-12-17)
Status: FIXTURE EVIDENCE GREEN / J2-A HOLD / GATE A HOLD.
This dossier is evidence inventory only; no permission, execution, deployment or admission grant.

## Pinned evidence
| Evidence | Commit | GitHub Actions run | Scope |
| --- | --- | --- | --- |
| GuardedJournal WAN | bab2d202f1e2fa30dede90de0b7410e78b51756a | 50062463327 | Synthetic authenticated checkpoint, native HOLD, stale journal rejection |
| Session integrity | e7e8c9d04080fd58f25796f7961c2a44902ffb73 | 50067010727 | Five native handle/guard tests, local checkpoint fixture |
| Integrated native WAN | 28f6810eb0916d58a8106f0fdae48a69a7baf4fd | 50068503950 | Native Scheduler fixture, apply and rollback, thirty remote checkpoint transitions |
| Live typed bindings | ed87f018eb80f1391a992ee391f432584427a19b | 50074076589 | 40/40 synthetic identities including six live Scheduler exports |
| Audit read | 6cda680e2ce285a27390952cf10e6d68411d0eb7 | 50076351450 | 41/41 synthetic SACL observations, existing process privilege restored |

## Custody review
- The pinned WAN workflow gives the hosted runner a GitHub job token with Contents read, Issues write and Metadata read, confirmed by the job log. Checkout does not persist credentials. The script generates an ephemeral Ed25519 client key and an ephemeral transport key in memory. No Cloudflare administrative credential is explicitly provisioned by this workflow.
- The checkpoint service accepts only authenticated read and monotonic CAS. Its temporary fixture identity was removed and the qualification service parked after the run.
- This supports the designed isolation of the fixture client, not exhaustive proof of absence of administrative credentials in an operational environment. Account token inventory was not available to the reviewer. A super-administrator remains able to administer or restore the database. Do not claim administrator-resistant rollback protection.
- Required remaining evidence: an explicitly admitted target VM identity and scoped credential inventory/attestation, confirming that the client process has no management/SQL/restore/deployment authority over the checkpoint; independent custodian confirmation and a defined failure/recovery boundary. No secret values are to be collected or published.

## Admission checklist
- [x] Synthetic native transaction, durable remote checkpoint, session integrity and rollback evidence.
- [x] Synthetic typed native observations and SACL reads.
- [ ] Integrate the exact admitted package with live binding/preimage/freshness checks, including preservation of nonempty audit metadata on restoration; fixture results alone do not certify this.
- [ ] Demonstrate operational custody separation and owner admission of J2-A on an isolated VM.
- [ ] Gate A: officially available and admitted test capability for the exact VM scope, with existing security controls intact.
- [ ] Gates B–E: separate exact owner approvals, remote modification and restoration, reversible removal and restoration, independent readback, neighbor invariant, stale/replay/ambiguous-state rejection.
- [ ] Gate F: pinned release, complete recovery and separate target admission.

The existing command admission specification remains authoritative. Preview remains disabled. No substitute command path, privilege grant, live-device access or production installation is authorized by this document. Physical ThinkPad delivery is strictly after VM POC certification and distinct owner approval.
