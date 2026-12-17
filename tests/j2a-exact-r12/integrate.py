"""Exact R12 bytes as data only, isolated Windows runner.
Never imports, parses as executable, starts or connects the private payload.
The checkpoint is LOCAL fixture-only; independent WAN evidence is separate.
"""
import base64, ctypes as C, hashlib, io, json, os, re, sys, tempfile, uuid, zipfile
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
for d in ("j2a-native-review","j2a-checkpoint-review","j2a-journal-session","j2a-sacl-audit","j2a-sacl-restore"):
    sys.path.insert(0,str(ROOT/d))
from transaction import Transaction, Hold, digest, require
from windows_backend import WindowsBackend, Handle, plain_path, normalize_task, NAMES
from review_guards import LocalLock
from session_guard import SessionJournal
from checkpoint_store import SQLiteCheckpoint
from qualify import audit_read, ps, get_sacl, w, ACCESS_SYSTEM_SECURITY
from verify_restore import set_fixture_audit, restore_preimage, manifest_value, snapshot

PIN="c9d6c60d3fa368bb421c99523425554e93aec131b1e8e9ea0b52ce6c26b39b05"
MANIFEST="d0222829087d619330ba4db95f7dad077417786c0fd88f5718bab06e721bd47d"
DEP="793aa34a4d82a78b4d66940941a32991e16cbca980fe22aa8c9a11abc75fcdbd"
SCRIPT=NAMES[0]
MODULES=NAMES[1:5]
def package():
    encoded=os.environ.pop("AIMB_J2A_R12_HANDOFF","")
    require(bool(encoded),"private package absent")
    raw=base64.b64decode(encoded,validate=True);del encoded
    require(len(raw)==18363 and digest(raw)==PIN,"private package pin")
    with zipfile.ZipFile(io.BytesIO(raw)) as z:
        names=z.namelist()
        require(len(names)==len(set(names))==9 and z.testzip() is None,"private ZIP CRC or inventory")
        require(all(not v.is_dir() and v.file_size<=65536 and not v.flag_bits&1 for v in z.infolist()),"ZIP bounds")
        sums={}
        for line in z.read("SHA256SUMS.txt").decode("ascii").splitlines():
            m=re.fullmatch(r"([0-9a-f]{64})  ([A-Za-z0-9_./-]+)",line)
            require(m is not None,"checksum format")
            h,n=m.groups();require(n not in sums and not n.startswith("/") and ".." not in n.split("/"),"checksum path")
            sums[n]=h
        require(len(sums)==8 and set(sums)==set(names)-{"SHA256SUMS.txt"},"checksum coverage")
        require(all(digest(z.read(n))==h for n,h in sums.items()),"checksum mismatch")
        require(digest(z.read("manifest.json"))==MANIFEST,"manifest pin")
        require({n for n in names if n.startswith("payload/")}=={"payload/"+n for n in NAMES[:5]},"payload scope")
        payload={n:z.read("payload/"+n) for n in NAMES[:5]}
        dep=z.read("baseline/project-read.ps1")
        require(len(dep)==3503 and digest(dep)==DEP,"dependency pin")
    del raw
    return payload,dep

class FullAuditHandle(Handle):
    """Existing native handle with read-only SACL access, privilege restored after opening."""
    def __init__(self,path,access=w.READ|w.READ_CONTROL,mode=w.OPEN_EXISTING,dir=False,share=0):
        with audit_read() as ok:
            require(ok,"existing audit privilege absent")
            super().__init__(path,access|ACCESS_SYSTEM_SECURITY,mode,dir,share)
    def audit(self):
        sd=C.c_void_p();text=C.c_void_p()
        with audit_read() as ok:
            require(ok,"audit read not available")
            rc=w.getsec(self.h,1,8,None,None,None,None,C.byref(sd))
            if rc:raise C.WinError(rc)
            try:
                present=w.W.BOOL();defaulted=w.W.BOOL();acl=C.c_void_p()
                w.check(get_sacl(sd,C.byref(present),C.byref(acl),C.byref(defaulted)))
                value=None
                if present.value and acl.value:
                    w.check(w.convert(sd,1,8,C.byref(text),None))
                    value=C.wstring_at(text.value)
                return {"observed":True,"present":bool(present.value),"null_acl":bool(present.value and not acl.value),"sddl":value}
            finally:
                if text.value:w.localfree(text)
                if sd.value:w.localfree(sd)
    def security(self):
        return json.dumps({"base":super().security(),"audit":self.audit()},sort_keys=True,separators=(",",":"))

def observe(path):
    with FullAuditHandle(plain_path(path)) as h:
        v={"id":h.identity(),"sha":digest(h.read()),"security":h.security(),"attrs":h.attributes()}
        require(h.identity()==v["id"] and h.security()==v["security"] and h.attributes()==v["attrs"],"native observation drift")
        return v
def comparable(v):return {k:x for k,x in v.items() if k!="id"}

def run():
    require(os.name=="nt" and os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted" and os.environ.get("RUNNER_OS")=="Windows","hosted Windows only")
    require(os.environ.get("GITHUB_REF")=="refs/heads/ci/poc-vm-first","fixture branch only")
    denied={"CLOUDFLARE_API_TOKEN","CLOUDFLARE_API_KEY","CLOUDFLARE_GLOBAL_API_KEY","CF_API_TOKEN","CF_API_KEY","CF_TOKEN","CLOUDFLARE_ACCESS_TOKEN"}
    require(not any(os.environ.get(k) for k in denied),"unexpected Cloudflare credential variable")
    payload,dep=package()
    print("EXACT_R12_PIN_PASS: five payloads and original dependency, archive verified; no execution",flush=True)
    with tempfile.TemporaryDirectory(prefix="aimb-exact-r12-",dir=os.environ["RUNNER_TEMP"]) as tmp:
        root=plain_path(Path(tmp));live=root/"live";live.mkdir();pre=root/"preimage";pre.mkdir()
        old=b"synthetic R2 baseline, not historical bytes"
        staged=live/"baseline.fixture";staged.write_bytes(old)
        set_fixture_audit(live,staged,"S:P(AU;SAFA;0x00000002;;;WD)")
        baseline_path=live/SCRIPT
        require(not baseline_path.exists(),"fixture collision")
        staged.rename(baseline_path)
        (live/"project-read.ps1").write_bytes(dep)
        (live/"config.json").write_bytes(b'{"fixture":true}')
        (live/"neighbor.fixture").write_bytes(b"untouched neighbor")
        baseline=observe(baseline_path)
        audit=json.loads(baseline["security"])["audit"]
        require(audit["present"] and not audit["null_acl"] and "(AU;" in audit["sddl"],"baseline audit ACE absent")
        backup=pre/"backup.fixture";backup.write_bytes(old)
        set_fixture_audit(pre,backup,audit["sddl"])
        require(comparable(observe(backup))==comparable(baseline),"backup not exact")
        restored=pre/"restore.fixture"
        restore_preimage(pre,backup,restored,manifest_value(snapshot(pre,backup)))
        require(comparable(observe(restored))==comparable(baseline),"restored preimage not exact")
        require(observe(baseline_path)==baseline and all(not (live/n).exists() for n in MODULES),"preimage altered source")
        print("EXACT_R12_PREIMAGE_PASS: nonempty SACL, full metadata and bytes; four absences",flush=True)

        name="AIMB-J2A-EXACT-FIXTURE-"+uuid.uuid4().hex
        registered=False
        base=f"$s=New-Object -ComObject Schedule.Service; $s.Connect(); $t=$s.GetFolder('\\').GetTask('{name}');"
        class FixtureBackend(WindowsBackend):
            def __init__(self):
                self.root=live;self.backup=backup
                self.root_handle=FullAuditHandle(live,dir=True,share=3)
                self.root_pin=(self.root_handle.identity(),self.root_handle.security(),self.root_handle.attributes())
            def root_identity(self):
                v=(self.root_handle.identity(),self.root_handle.security(),self.root_handle.attributes())
                require(v==self.root_pin,"fixture root metadata drift")
                return v[0]
            def observe(self,n):return observe(self.path(n))
            def open_existing(self,n,write=False):
                require(n==SCRIPT,"script scope")
                return FullAuditHandle(self.path(n),w.READ|w.READ_CONTROL|(w.WRITE if write else 0))
            def create(self,n):
                require(n in MODULES,"module scope")
                return FullAuditHandle(self.path(n),w.READ|w.WRITE|w.READ_CONTROL,w.CREATE_NEW)
            def verify_backup(self,expected):
                require(digest(expected)==baseline["sha"] and comparable(observe(backup))==comparable(baseline),"backup metadata or bytes drift")
            def protected_snapshot(self):
                return {n:observe(live/n) for n in ("project-read.ps1","config.json","neighbor.fixture")}
            def status(self):
                return json.loads(ps(base+"[pscustomobject]@{enabled=[bool]$t.Enabled;instances=$t.GetInstances(0).Count;xml=$t.Xml}|ConvertTo-Json -Compress"))
            def is_quiet(self):
                s=self.status();return not s["enabled"] and s["instances"]==0
            def disable_and_stop(self):
                ps(base+"$t.Enabled=$false;if($t.Enabled){throw 'disable failed'};if($t.GetInstances(0).Count -ne 0){throw 'unexpected fixture task execution'}")
                require(self.is_quiet(),"fixture not quiet")
            def restore_enabled(self,enabled):
                require(enabled and self.is_quiet(),"fixture not quiet")
                ps(base+"$t.Enabled=$true;if(-not $t.Enabled){throw 'enable failed'}")
        try:
            # No trigger and no start; action cannot reference the payload.
            ps(f"$a=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -NonInteractive -Command exit 0'; $p=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited; Register-ScheduledTask -TaskName '{name}' -Action $a -Principal $p | Out-Null")
            registered=True
            with FixtureBackend() as b:
                protected=b.protected_snapshot();task=b.task_definition()
                require(b.enabled() and b.status()["instances"]==0,"fixture task initial state")
                require(b.observe(SCRIPT)==baseline,"baseline drift")
                tx="exact-r12-fixture-"+uuid.uuid4().hex
                cp=SQLiteCheckpoint.provision_fixture(root/"checkpoint.sqlite",tx)
                journal=root/"journal.jsonl";journal.write_bytes(b"")
                lock=root/"journal.lock";lock.write_bytes(b"0")
                with LocalLock(lock),SessionJournal(journal,cp,tx) as j:
                    t=Transaction(b,j,old,payload,DEP);t.apply()
                    require(j.value()==cp.read() and len(j.records)==17,"apply journal mismatch")
                    applied=j.value()
                    require(b.is_quiet() and b.task_definition()==task,"task drift on apply")
                    require(b.observe(SCRIPT)["id"]==baseline["id"] and b.observe(SCRIPT)["security"]==baseline["security"],"source identity or audit drift")
                    require(all(b.observe(n)["sha"]==digest(payload[n]) for n in NAMES[:5]),"exact candidate byte mismatch")
                    require(b.protected_snapshot()==protected,"protected drift on apply")
                    print("EXACT_R12_APPLY_PASS: 5/5 bytes, same script identity and SACL, protected files unchanged, task disabled",flush=True)
                with LocalLock(lock),SessionJournal(journal,cp,tx) as j:
                    require(j.value()==applied,"reopen journal mismatch")
                    t=Transaction(b,j,old,payload,DEP);t.rollback();t.release_baseline()
                    require(j.value()==cp.read(),"rollback checkpoint mismatch")
                    require(len(j.events("CREATED"))==4 and len(j.events("DELETED"))==4 and len(j.events("BASELINE_RELEASED"))==1,"event coverage")
                    count=len(j.records)
                require(b.observe(SCRIPT)==baseline and all(b.absent(n) for n in MODULES),"rollback not exact")
                require(b.task_definition()==task and b.enabled() and b.status()["instances"]==0,"task state drift")
                require(b.protected_snapshot()==protected and comparable(observe(backup))==comparable(baseline),"protected or preimage drift")
                print(f"EXACT_R12_ROLLBACK_PASS: exact same source, four absences, SACL and dependency preserved, {count} durable local transitions",flush=True)
        finally:
            if registered:
                ps(f"Unregister-ScheduledTask -TaskName '{name}' -Confirm:$false")
                print("EXACT_R12_FIXTURE_TASK_CLEANUP_PASS",flush=True)
    print("EXACT_R12_FIXTURE_CLEANUP_PASS; local checkpoint only; no historical baseline, independent custody, payload execution or admission",flush=True)

if __name__=="__main__":
    try:run()
    except Hold as e:
        print("EXACT_R12_HOLD: "+str(e),flush=True);sys.exit(1)
    except Exception as e:
        print("EXACT_R12_HOLD_TYPE: "+type(e).__name__,flush=True);sys.exit(1)
