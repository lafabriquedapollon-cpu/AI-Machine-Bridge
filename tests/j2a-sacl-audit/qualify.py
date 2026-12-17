"""J2-A audit-read delta on a disposable hosted Windows fixture only."""
import ctypes as C
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import uuid
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"j2a-native-review"))
import windows_backend as w

def require(ok,why):
    if not ok: raise AssertionError(why)
def sha(b):return hashlib.sha256(b).hexdigest()
ACCESS_SYSTEM_SECURITY=0x01000000
SACL_SECURITY_INFORMATION=8
get_sacl=w.declare(w.A,"GetSecurityDescriptorSacl",[C.c_void_p,C.POINTER(w.W.BOOL),C.POINTER(C.c_void_p),C.POINTER(w.W.BOOL)],w.W.BOOL)

# Only activate an audit privilege already present in this disposable process token.
# Never assign a privilege, modify a policy/ACL, impersonate, or start an elevated process.
from contextlib import contextmanager
class LUID(C.Structure):
    _fields_=[("LowPart",w.W.DWORD),("HighPart",w.W.LONG)]
class LUID_ATTR(C.Structure):
    _fields_=[("Luid",LUID),("Attributes",w.W.DWORD)]
class TOKEN_PRIVILEGES_ONE(C.Structure):
    _fields_=[("PrivilegeCount",w.W.DWORD),("Privileges",LUID_ATTR*1)]
current_process=w.declare(w.K,"GetCurrentProcess",[],w.W.HANDLE)
open_token=w.declare(w.A,"OpenProcessToken",[w.W.HANDLE,w.W.DWORD,C.POINTER(w.W.HANDLE)],w.W.BOOL)
lookup=w.declare(w.A,"LookupPrivilegeValueW",[w.W.LPCWSTR,w.W.LPCWSTR,C.POINTER(LUID)],w.W.BOOL)
adjust=w.declare(w.A,"AdjustTokenPrivileges",[w.W.HANDLE,w.W.BOOL,C.POINTER(TOKEN_PRIVILEGES_ONE),w.W.DWORD,C.c_void_p,C.c_void_p],w.W.BOOL)
get_token=w.declare(w.A,"GetTokenInformation",[w.W.HANDLE,C.c_int,C.c_void_p,w.W.DWORD,C.POINTER(w.W.DWORD)],w.W.BOOL)
def flags(token,luid):
    size=w.W.DWORD()
    get_token(token,3,None,0,C.byref(size))
    require(0<size.value<=65536,"token metadata size")
    buf=C.create_string_buffer(size.value)
    w.check(get_token(token,3,buf,size.value,C.byref(size)))
    count=w.W.DWORD.from_buffer_copy(buf.raw[:4]).value
    offset=TOKEN_PRIVILEGES_ONE.Privileges.offset
    require(offset+count*C.sizeof(LUID_ATTR)<=len(buf),"token metadata bounds")
    for i in range(count):
        x=LUID_ATTR.from_buffer_copy(buf,offset+i*C.sizeof(LUID_ATTR))
        if (x.Luid.LowPart,x.Luid.HighPart)==(luid.LowPart,luid.HighPart):return x.Attributes
    return None
def set_flags(token,luid,value):
    state=TOKEN_PRIVILEGES_ONE()
    state.PrivilegeCount=1
    state.Privileges[0].Luid=luid
    state.Privileges[0].Attributes=value
    C.set_last_error(0)
    w.check(adjust(token,False,C.byref(state),0,None,None))
    require(C.get_last_error()==0,"existing privilege not assigned or adjustment failed")
@contextmanager
def audit_read():
    token=w.W.HANDLE()
    w.check(open_token(current_process(),0x20|0x8,C.byref(token)))
    try:
        luid=LUID()
        w.check(lookup(None,"SeSecurityPrivilege",C.byref(luid)))
        before=flags(token,luid)
        if before is None:
            yield False
            return
        if before&2:
            yield True
            return
        try:
            set_flags(token,luid,2)
            require(flags(token,luid)&2,"audit privilege not active")
            yield True
        finally:
            # Restore the prior enable state even if observation fails.
            set_flags(token,luid,before&2)
            require(flags(token,luid)==before,"audit token restoration mismatch")
    finally:
        w.check(w.close(token))

def read_sacl(path,expected_id,is_dir=False):
    try:
        with w.Handle(w.plain_path(path),access=w.READ_CONTROL|ACCESS_SYSTEM_SECURITY,dir=is_dir,share=3) as h:
            require(h.identity()==expected_id,"SACL handle identity mismatch")
            sd=C.c_void_p()
            rc=w.getsec(h.h,1,SACL_SECURITY_INFORMATION,None,None,None,None,C.byref(sd))
            if rc:raise C.WinError(rc)
            text=C.c_void_p()
            try:
                present=w.W.BOOL();defaulted=w.W.BOOL();acl=C.c_void_p()
                w.check(get_sacl(sd,C.byref(present),C.byref(acl),C.byref(defaulted)))
                if present.value and acl.value:
                    w.check(w.convert(sd,1,SACL_SECURITY_INFORMATION,C.byref(text),None))
                    value=C.wstring_at(text.value)
                else:value=None
                require(h.identity()==expected_id,"SACL identity drift")
                return {"observed":True,"present":bool(present.value),"null_acl":bool(present.value and not acl.value),"sddl":value}
            finally:
                if text.value:w.localfree(text)
                if sd.value:w.localfree(sd)
    except OSError as e:
        if getattr(e,"winerror",None) in (5,1314):
            return {"observed":False,"reason":"ACCESS_DENIED_OR_PRIVILEGE_NOT_HELD"}
        raise

def sacl(path,expected_id,is_dir=False):
    with audit_read() as available:
        if not available:return {"observed":False,"reason":"AUDIT_PRIVILEGE_NOT_ASSIGNED"}
        return read_sacl(path,expected_id,is_dir)

def capture(path,export=None,prefix=None,is_dir=False):
    with w.Handle(w.plain_path(path),dir=is_dir,share=3) as h:
        oid=h.identity();sec=h.security();attrs=h.attributes()
        if is_dir:data=None
        else:
            data=h.read() if export is None else export
            if prefix is not None:
                require(len(data)>=prefix,"prefix shortened")
                data=data[:prefix]
        require(h.identity()==oid and h.security()==sec and h.attributes()==attrs,"metadata changed during read")
        item={"id":oid,"security":sec,"attrs":attrs}
        if data is not None:item.update(size=len(data),sha256=sha(data))
    item["sacl"]=sacl(path,oid,is_dir)
    return item

def ps(code):
    return subprocess.run([str(w.PS),"-NoProfile","-NonInteractive","-Command",
        "$ErrorActionPreference='Stop'; [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);"+code],
        capture_output=True,encoding="utf-8",timeout=50,check=True).stdout.strip()

def run():
    require(os.name=="nt" and os.environ.get("GITHUB_ACTIONS")=="true"
            and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted"
            and os.environ.get("RUNNER_OS")=="Windows","hosted fixture only")
    with tempfile.TemporaryDirectory(prefix="aimb-binding-live-",dir=os.environ["RUNNER_TEMP"]) as tmp:
        root=Path(tmp);agent=root/"agent";agent.mkdir();external=root/"external";external.mkdir()
        files=[]
        for i in range(1,34):
            p=agent/("shared.ps1" if i==1 else "file-%02d.fixture"%i)
            b=("inert-file-%02d"%i).encode("ascii")
            p.write_bytes(b)
            n=len(b) if i in (9,13,31) else None
            files.append(("file-%02d"%i,p,n))
            if n is not None:
                with p.open("ab") as f:f.write(b" fixture suffix")
        p=external/"shared.ps1";p.write_bytes(b"inert external dependency")
        files.append(("dependency-01",p,None))
        tasks=[]
        try:
            for i in range(1,7):
                name="AIMB-J2A-BIND-FIXTURE-"+uuid.uuid4().hex
                # No trigger, no Start-ScheduledTask, no elevation or existing task mutation.
                ps(f"$a=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -NonInteractive -Command exit 0'; $p=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited; Register-ScheduledTask -TaskName '{name}' -Action $a -Principal $p | Out-Null")
                tasks.append(("task-%02d"%i,name))
            def observe():
                out={}
                for slot,p,n in files:
                    out[slot]=capture(p,prefix=n)
                for slot,name in tasks:
                    # Export from real Task Scheduler COM, not from a prebuilt XML file.
                    code=f"$s=New-Object -ComObject Schedule.Service; $s.Connect(); $t=$s.GetFolder('\\').GetTask('{name}'); [pscustomobject]@{{path=$t.Path;xml=$t.Xml;instances=$t.GetInstances(0).Count}} | ConvertTo-Json -Compress"
                    task=json.loads(ps(code))
                    require(task["path"]=="\\"+name and task["instances"]==0,"task identity or execution drift")
                    physical=Path(os.environ["SystemRoot"])/"System32"/"Tasks"/name
                    require(physical.name==name and physical.parent.name=="Tasks","physical scope mismatch")
                    out[slot]=capture(physical,export=task["xml"].encode("utf-8"))
                    out[slot]["scheduler_path"]=task["path"]
                    out[slot]["representation"]="scheduler-xml-utf8"
                return out,capture(agent,is_dir=True)
            first,r1=observe();second,r2=observe()
            require(len(first)==40 and len({v["id"] for v in first.values()})==40,"binding coverage")
            require(first==second and r1==r2,"binding freshness mismatch")
            require(first["file-01"]["sha256"]!=first["dependency-01"]["sha256"],"homonym conflated")
            require(all(first["task-%02d"%i]["representation"]=="scheduler-xml-utf8" for i in range(1,7)),"task coverage")
            require(all(first["file-%02d"%i]["size"]==len(("inert-file-%02d"%i).encode("ascii")) for i in (9,13,31)),"prefix mismatch")
            # A single live drift challenge, then restore the fixture before cleanup.
            p=files[0][1];old=p.read_bytes();p.write_bytes(b"changed fixture")
            try:
                changed=capture(p)
                require(changed["sha256"]!=first["file-01"]["sha256"],"live drift not detected")
            finally:p.write_bytes(old)
            observed=sum(x["sacl"]["observed"] for x in [*first.values(),r1])
            print("J2A_LIVE_BINDING_FIXTURE PASS 40/40, including 6/6 live Scheduler XML and physical identities; repeat observation stable; drift detected",flush=True)
            print(f"J2A_SACL_AUDIT_DELTA observed={observed}/41; existing process privilege only, restored after each read; historical SACL and target admission not certified",flush=True)
            require(observed==41,"J2A_SACL_HOLD: incomplete audit observation; do not grant privileges")
        finally:
            for _,name in reversed(tasks):
                require(name.startswith("AIMB-J2A-BIND-FIXTURE-"),"cleanup scope")
                ps(f"Unregister-ScheduledTask -TaskName '{name}' -Confirm:$false")
            print("J2A_FIXTURE_TASK_CLEANUP complete",flush=True)
if __name__=="__main__":run()
