"""SACL preimage and in-place rollback delta, disposable Windows fixture only.
Only audit metadata on three newly created inert files is set; no DACL, policy,
privilege assignment, actual agent, task, or deployment is modified.
"""
import ctypes as C
import hashlib
import json
import os
import sys
import tempfile
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"j2a-sacl-audit"))
from qualify import audit_read, sacl, get_sacl, w, ACCESS_SYSTEM_SECURITY
from transaction import Hold, require

SACL=8
PROTECTED_SACL=0x40000000
convert_from=w.declare(w.A,"ConvertStringSecurityDescriptorToSecurityDescriptorW",
    [w.W.LPCWSTR,w.W.DWORD,C.POINTER(C.c_void_p),C.POINTER(w.W.DWORD)],w.W.BOOL)
setsec=w.declare(w.A,"SetSecurityInfo",
    [w.W.HANDLE,w.W.DWORD,w.W.DWORD,C.c_void_p,C.c_void_p,C.c_void_p,C.c_void_p],w.W.DWORD)

def sha(data):return hashlib.sha256(data).hexdigest()
def guarded_path(root,path):
    require(path.parent==root and path.name in ("baseline.fixture","backup.fixture","restore.fixture","neighbor.fixture"),"fixture scope")
    return w.plain_path(path)
def snapshot(root,path):
    path=guarded_path(root,path)
    with w.Handle(path) as h:
        oid=h.identity()
        data=h.read()
        sec=h.security()
        attrs=h.attributes()
        require(h.identity()==oid,"identity drift")
    a=sacl(path,oid)
    require(a["observed"],"SACL unavailable")
    return {"id":oid,"sha256":sha(data),"size":len(data),"security":sec,"attrs":attrs,"audit":a}
def set_fixture_audit(root,path,sddl):
    path=guarded_path(root,path)
    require(path.name!="neighbor.fixture","neighbor is immutable")
    require(sddl.startswith("S:P") and "(AU;" in sddl,"only protected audit fixture")
    sd=C.c_void_p()
    try:
        w.check(convert_from(sddl,1,C.byref(sd),None))
        present=w.W.BOOL();defaulted=w.W.BOOL();acl=C.c_void_p()
        w.check(get_sacl(sd,C.byref(present),C.byref(acl),C.byref(defaulted)))
        require(present.value and acl.value,"nonempty SACL required")
        with audit_read() as ok:
            require(ok,"audit privilege not assigned")
            with w.Handle(path,access=w.READ_CONTROL|ACCESS_SYSTEM_SECURITY) as h:
                oid=h.identity();base=h.security()
                rc=setsec(h.h,1,SACL|PROTECTED_SACL,None,None,None,acl)
                if rc:raise C.WinError(rc)
                require(h.identity()==oid and h.security()==base,"non-audit metadata changed")
    finally:
        if sd.value:w.localfree(sd)

def manifest_value(s):return {k:v for k,v in s.items() if k!="id"}
def verify(root,path,expected):
    require(manifest_value(snapshot(root,path))==expected,"preimage metadata or content mismatch")
def restore_preimage(root,backup,dest,expected):
    # Validate the complete preimage before exclusive creation. No replacement or repair.
    verify(root,backup,expected)
    with w.Handle(guarded_path(root,backup)) as h:
        raw=h.read()
        require(sha(raw)==expected["sha256"] and len(raw)==expected["size"],"backup drift")
    with w.Handle(guarded_path(root,dest),access=w.READ|w.WRITE|w.READ_CONTROL,mode=w.CREATE_NEW) as h:
        h.write_exact(raw)
    set_fixture_audit(root,dest,expected["audit"]["sddl"])
    verify(root,dest,expected)
def run():
    require(os.name=="nt" and os.environ.get("GITHUB_ACTIONS")=="true" and os.environ.get("RUNNER_ENVIRONMENT")=="github-hosted","hosted Windows only")
    with tempfile.TemporaryDirectory(prefix="aimb-sacl-restore-",dir=os.environ["RUNNER_TEMP"]) as temp:
        root=Path(temp)
        base=root/"baseline.fixture";backup=root/"backup.fixture";restored=root/"restore.fixture";neighbor=root/"neighbor.fixture"
        old=b"inert preimage baseline";new=b"inert changed baseline"
        base.write_bytes(old);backup.write_bytes(old);neighbor.write_bytes(b"untouched neighbor")
        # Audit successful and failed write access only; does not grant or deny access.
        fixture_sddl="S:P(AU;SAFA;0x00000002;;;WD)"
        set_fixture_audit(root,base,fixture_sddl)
        before=snapshot(root,base);neighbor_before=snapshot(root,neighbor)
        require(before["audit"]["present"] and not before["audit"]["null_acl"] and "(AU;" in before["audit"]["sddl"],"no real audit ACE")
        expected=manifest_value(before)
        set_fixture_audit(root,backup,expected["audit"]["sddl"])
        verify(root,backup,expected)
        # Content corruption rejected before creation.
        backup.write_bytes(b"bad")
        try:restore_preimage(root,backup,restored,expected)
        except Hold:pass
        else:raise AssertionError("corrupt backup accepted")
        require(not restored.exists() and snapshot(root,base)==before,"corrupt backup changed state")
        backup.write_bytes(old);verify(root,backup,expected)
        restore_preimage(root,backup,restored,expected)
        require(snapshot(root,base)==before,"preimage restore touched baseline")
        print("SACL_PREIMAGE_PASS: nonempty audit ACE restored in separate file before source mutation",flush=True)
        saved=snapshot(root,restored)
        try:restore_preimage(root,backup,restored,expected)
        except OSError as e:require(getattr(e,"winerror",None) in (80,183),"unexpected collision error")
        else:raise AssertionError("collision accepted")
        require(snapshot(root,restored)==saved,"collision changed file")
        # Native in-place write and rollback; never change source audit metadata during rollback.
        with w.Handle(base,access=w.READ|w.WRITE|w.READ_CONTROL) as h:
            require(h.identity()==before["id"] and h.read()==old,"baseline drift")
            h.write_exact(new);require(h.read()==new,"apply mismatch")
        applied=snapshot(root,base)
        require(applied["id"]==before["id"] and applied["security"]==before["security"] and applied["audit"]==before["audit"],"apply audit drift")
        with w.Handle(base,access=w.READ|w.WRITE|w.READ_CONTROL) as h:
            require(h.identity()==before["id"] and h.read()==new,"rollback drift")
            h.write_exact(old)
        require(snapshot(root,base)==before,"exact in-place rollback mismatch")
        require(snapshot(root,neighbor)==neighbor_before,"neighbor drift")
        print("SACL_ROLLBACK_PASS: same identity, bytes, owner/group/DACL, attributes and nonempty SACL exact; neighbor unchanged",flush=True)
        print("SACL_NEGATIVE_PASS: corrupt preimage and collision refused",flush=True)
    print("J2A_SACL_RESTORE_FIXTURE_PASS; no production or administrative admission",flush=True)
if __name__=="__main__":run()
