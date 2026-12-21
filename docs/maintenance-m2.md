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

## Gate
Full backup: NOT RUN. Full isolated recovery: NOT RUN. R2.1 installation:
NOT ADMITTED. Local source rehearsal fixture: 10/10 PASS on 2026-12-21;
native CI evidence remains separate and must be checked from its logs. An
owner-local v5 eleven-source snapshot and pinned isolated rehearsal of the A1
work copy also passed on 2026-12-21 (manifest SHA-256
`9c61b2e639d6b8b5fda3cf44eb5b5f4f90b16d6fac258cd9724af27579c0527c`). Its
scope remains source files only.
