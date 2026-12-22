# M2 — Local recovery gate (draft, not admitted remotely)

## Scope
M1 v5 covers eleven source files, including the private workspace read
dependency, shared reliability module, hidden task launcher, parameterized
task installer and start/stop controls; legacy v1-v4 snapshots remain
verifiable.
M2's source rehearsal verifies the separately
recorded M1 manifest digest and makes a fresh copy in a trusted, isolated local
directory. It does not start or replace agents, modify tasks, change ACLs or
recover credentials. A hash is not an owner signature. The threat model requires
private trusted directories and no concurrent untrusted writers.

## Full recovery prerequisites (owner-local, not yet demonstrated)
1. Identify the actual installed agent directory, configuration and dependency
   locations and the four existing AIMB scheduled tasks locally. Do not infer
   completeness from the source snapshot API.
2. Establish a private, encrypted system backup with the owner's approved
   Windows backup/recovery mechanism. Include system/boot volumes as required,
   the actual agent installation, local configuration, task definitions,
   permissions and account/credential recovery prerequisites. Keep recovery
   material private; never export it to GitHub, chat or Workspace.
3. Record backup timestamp, scope, recovery-media availability and a locally
   retained verification report. Record the M1 manifest SHA-256 independently
   of the snapshot. Verify that the recovery environment can access the backup
   and that required recovery credentials are available to the owner.
4. Restore to an isolated disposable VM or equivalent isolated system copy,
   not the live ThinkPad. Keep its production network identity disconnected.
   Verify boot/recovery, file hashes, ACLs, task definitions and recovery of the
   configuration using only local checks; do not start duplicate production
   agents. Verify the M1 source rehearsal separately.
5. Obtain explicit approval for the exact candidate, expected current state,
   maintenance window and rollback plan. Any remote maintenance capability
   requires separate provisioned admission. No approval inferred from a chat
   message or a hash alone.
6. If backup/recovery proof is incomplete, do not install. If the new candidate
   fails its approved validation, use the owner-approved local recovery
   procedure. No automated live rollback is provided here.

## Local bridge-runtime recovery completed on this PC

The owner requested an on-device M2 path. A DPAPI CurrentUser encrypted
snapshot was made from the actual installed agent directory and five Bridge
scheduled task definitions (Presence, Commands, Files, Workspace and Admin
Bootstrap). It contains 34 agent-directory files and five exported task XML
files. The encrypted package is 151,558 bytes and its independently pinned
manifest SHA-256 is
`9b22335d650364b5771f854544bf2d814c8e6e1fb2b596758a593eafbccbcc26`.

An isolated sibling directory on the same PC was restored from that encrypted
snapshot. All 34 file hashes and five task XML hashes matched; the restore
directory has protected ACLs. No task XML was imported and no restored agent
was started. The A1 source update was then installed into the existing agent
directory and checked against the protected candidate hashes. `config.json`
and the Windows certificate store were not changed. All four owner-local
tasks were restarted after the update.

This proves same-machine, same-user runtime recovery and local source rollback
readiness. DPAPI CurrentUser does not survive loss of this Windows profile or
device. The private certificate key is not included; recovery after key loss
requires owner re-provisioning. Full Windows backup, off-device recovery, and
isolated VM/system restore remain NOT RUN. Do not describe this local runtime
proof as full-machine disaster recovery.

## Gate
Local bridge-runtime recovery and rollback rehearsal: PASS on 2026-12-21.
Full Windows backup: NOT RUN. Full isolated system recovery: NOT RUN. Remote
installation or Worker mutation: NOT ADMITTED. The M1 source rehearsal fixture
passed 10/10 on 2026-12-21; native CI evidence remains separate and must be
checked from its logs. The owner-local M1 v5 eleven-source snapshot and pinned
rehearsal of the A1 work copy also passed (manifest SHA-256
`9c61b2e639d6b8b5fda3cf44eb5b5f4f90b16d6fac258cd9724af27579c0527c`).

## Current on-device capacity check (2026-12-22)

The Windows resource action reports 7,940 MB total memory, 1,800 MB free, and
16.8 GB free on C:. A local read-only volume inventory found one 256 GB
physical SSD and no second volume. The hypervisor is present. Querying the
Windows Sandbox and Virtual Machine Platform feature states returned an
elevation requirement, so their installed state is unverified. This capacity
does not provide a separate target for a full system image and isolated restore
rehearsal. No image, VM or recovery media was created. The missing M2
prerequisite is available local storage with enough capacity for the system
backup and disposable restore environment, followed by verification that the
Windows recovery feature can use it.
