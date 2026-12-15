"""Windows-only local backend for J2-A review. No elevation and no remote session.
Fixed root/task/file scope. Requires separately admitted J2-B operator proof.
NOT qualified on Windows yet. A disabled task stays disabled on any HOLD.
"""
import ctypes as C, ctypes.wintypes as W, hashlib, json, os, subprocess, time
from pathlib import Path
import xml.etree.ElementTree as ET
from transaction import Hold, require, digest

TASK='AI-Machine-Bridge-Workspace'
ROOT_NAME='AI_Machine_Bridge_Agent'
NAMES=('workspace-agent.ps1','AimbWorkspaceText.psm1','AimbWorkspaceRead.psm1','AimbWorkspaceDispatch.psm1','AimbWorkspaceCycle.psm1','project-read.ps1')
K=C.WinDLL('kernel32', use_last_error=True)
A=C.WinDLL('advapi32',use_last_error=True)
INVALID=C.c_void_p(-1).value
READ=0x80000000; WRITE=0x40000000; DELETE=0x10000; READ_CONTROL=0x20000
OPEN_EXISTING=3; CREATE_NEW=1; REPARSE=0x400; DIRECTORY=0x10
NOFOLLOW=0x00200000; BACKUP_SEMANTICS=0x02000000; WRITE_THROUGH=0x80000000
class INFO(C.Structure):
    _fields_=[('attrs',W.DWORD),('created',W.FILETIME),('accessed',W.FILETIME),('modified',W.FILETIME),('vol',W.DWORD),('size_hi',W.DWORD),('size_lo',W.DWORD),('links',W.DWORD),('idx_hi',W.DWORD),('idx_lo',W.DWORD)]
class DISPOSITION(C.Structure): _fields_=[('DeleteFile',C.c_ubyte)]
def declare(lib,name,args,restype):
    f=getattr(lib,name);f.argtypes=args;f.restype=restype;return f
create=declare(K,'CreateFileW',[W.LPCWSTR,W.DWORD,W.DWORD,C.c_void_p,W.DWORD,W.DWORD,W.HANDLE],W.HANDLE)
close=declare(K,'CloseHandle',[W.HANDLE],W.BOOL)
info=declare(K,'GetFileInformationByHandle',[W.HANDLE,C.POINTER(INFO)],W.BOOL)
seek=declare(K,'SetFilePointerEx',[W.HANDLE,C.c_longlong,C.POINTER(C.c_longlong),W.DWORD],W.BOOL)
read=declare(K,'ReadFile',[W.HANDLE,C.c_void_p,W.DWORD,C.POINTER(W.DWORD),C.c_void_p],W.BOOL)
write=declare(K,'WriteFile',[W.HANDLE,C.c_void_p,W.DWORD,C.POINTER(W.DWORD),C.c_void_p],W.BOOL)
truncate=declare(K,'SetEndOfFile',[W.HANDLE],W.BOOL)
flush=declare(K,'FlushFileBuffers',[W.HANDLE],W.BOOL)
setinfo=declare(K,'SetFileInformationByHandle',[W.HANDLE,C.c_int,C.c_void_p,W.DWORD],W.BOOL)
getsec=declare(A,'GetSecurityInfo',[W.HANDLE,W.DWORD,W.DWORD,C.c_void_p,C.c_void_p,C.c_void_p,C.c_void_p,C.POINTER(C.c_void_p)],W.DWORD)
convert=declare(A,'ConvertSecurityDescriptorToStringSecurityDescriptorW',[C.c_void_p,W.DWORD,W.DWORD,C.POINTER(C.c_void_p),C.POINTER(W.DWORD)],W.BOOL)
localfree=declare(K,'LocalFree',[C.c_void_p],C.c_void_p)

def check(ok):
    if not ok: raise C.WinError(C.get_last_error())

def plain_path(path):
    p=Path(path)
    require(p.is_absolute(),'absolute path required')
    for part in (p,*p.parents):
        try: st=part.lstat()
        except FileNotFoundError: continue
        require(not (st.st_file_attributes & REPARSE),'reparse point in path')
    return p

class Handle:
    def __init__(self,path,access=READ|READ_CONTROL,mode=OPEN_EXISTING,dir=False,share=0):
        self.h=create(str(path),access,share,None,mode,NOFOLLOW|(BACKUP_SEMANTICS if dir else 0)|(WRITE_THROUGH if access&WRITE else 0),None)
        if self.h==INVALID: raise C.WinError(C.get_last_error())
        try:
            i=self.stat(); require(not i.attrs&REPARSE and bool(i.attrs&DIRECTORY)==dir,'invalid native file type')
            if not dir: require(i.links==1,'hardlinked file refused')
        except BaseException: close(self.h);raise
    def __enter__(self):return self
    def __exit__(self,*_):
        if self.h is not None:
            h=self.h;self.h=None;check(close(h))
    def stat(self):
        i=INFO();check(info(self.h,C.byref(i)));return i
    def attributes(self):return self.stat().attrs
    def identity(self):
        i=self.stat();return f'{i.vol:08x}:{i.idx_hi:08x}{i.idx_lo:08x}'
    def security(self):
        sd=C.c_void_p(); s=C.c_void_p()
        # OWNER, GROUP, DACL only. SACL intentionally not requested.
        rc=getsec(self.h,1,7,None,None,None,None,C.byref(sd))
        if rc:raise C.WinError(rc)
        try:
            check(convert(sd,1,7,C.byref(s),None)); return C.wstring_at(s.value)
        finally:
            if s.value:localfree(s)
            localfree(sd)
    def read(self):
        i=self.stat(); size=(i.size_hi<<32)|i.size_lo; require(size<=8*1024*1024,'bounded file size exceeded')
        check(seek(self.h,0,None,0)); out=bytearray()
        while len(out)<size:
            n=min(65536,size-len(out)); b=C.create_string_buffer(n); got=W.DWORD()
            check(read(self.h,b,n,C.byref(got),None)); require(got.value>0,'short read');out+=b.raw[:got.value]
        return bytes(out)
    def write_exact(self,data):
        check(seek(self.h,0,None,0)); pos=0
        while pos<len(data):
            chunk=data[pos:pos+4096]; got=W.DWORD(); b=C.create_string_buffer(chunk)
            check(write(self.h,b,len(chunk),C.byref(got),None)); require(got.value==len(chunk),'short write');pos+=got.value
        check(truncate(self.h));check(flush(self.h))
    def mark_delete(self):
        v=DISPOSITION(1);check(setinfo(self.h,4,C.byref(v),C.sizeof(v)))

# Constant commands only; no user-supplied shell fragments. Local Windows PowerShell.
PS=Path(os.environ.get('SystemRoot',r'C:\Windows'))/'System32'/'WindowsPowerShell'/'v1.0'/'powershell.exe'
BASE=r"""$ErrorActionPreference='Stop'; $s=New-Object -ComObject Schedule.Service; $s.Connect(); $t=$s.GetFolder('\').GetTask('AI-Machine-Bridge-Workspace');"""
COMMANDS={
 'sid':"[Security.Principal.WindowsIdentity]::GetCurrent().User.Value",
 'status':BASE+"[pscustomobject]@{enabled=[bool]$t.Enabled;instances=$t.GetInstances(0).Count;xml=$t.Xml} | ConvertTo-Json -Compress",
 'disable':BASE+"$t.Enabled=$false; if($t.Enabled){throw 'disable failed'}; if($t.GetInstances(0).Count -gt 0){$t.Stop(0)}",
 'enable':BASE+"$t.Enabled=$true; if(-not $t.Enabled){throw 'enable failed'}",
 'processes':r"$ErrorActionPreference='Stop'; @(Get-CimInstance Win32_Process -Filter \"Name = 'powershell.exe' OR Name = 'pwsh.exe'\" | Where-Object {$_.ProcessId -ne $PID -and $_.CommandLine -like '*workspace-agent.ps1*'}).Count".replace('\\"','"'),
}
def ps(key):
    p=subprocess.run([str(PS),'-NoProfile','-NonInteractive','-Command',"[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);"+COMMANDS[key]],capture_output=True,encoding='utf-8',timeout=45,check=True)
    return p.stdout.strip()

def normalize_task(xml):
    root=ET.fromstring(xml); ns={'t':'http://schemas.microsoft.com/windows/2004/02/mit/task'}
    settings=root.find('t:Settings',ns); require(settings is not None,'missing task settings')
    en=settings.find('t:Enabled',ns)
    if en is not None:settings.remove(en)
    return digest(ET.tostring(root,encoding='utf-8'))

class WindowsBackend:
    def __init__(self,proof,backup):
        require(os.name=='nt','Windows only')
        self.root=plain_path(Path(os.environ['USERPROFILE'])/ROOT_NAME)
        require(str(self.root).casefold()==str(Path(proof['root'])).casefold(),'unexpected root')
        self.backup=plain_path(backup)
        require(self.root not in self.backup.parents and self.backup!=self.root,'backup inside agent')
        self.proof=proof
        require(ps('sid')==proof['sid'],'wrong Windows SID')
        self.root_handle=Handle(self.root,dir=True,share=3)
        try:
            require(self.root_identity()==proof['root_id'] and self.root_handle.security()==proof['root_security'] and self.root_handle.stat().attrs==proof['root_attrs'],'root identity or metadata mismatch')
            require(self.task_definition()==proof['task_definition_sha256'],'task definition pin mismatch')
            require(self.protected_snapshot()==proof['protected'],'protected pin mismatch')
        except BaseException:self.root_handle.__exit__();raise
    def __enter__(self):return self
    def __exit__(self,*a):self.root_handle.__exit__(*a)
    def path(self,n):
        require(n in NAMES,'name not admitted');return plain_path(self.root/n)
    def root_identity(self):return self.root_handle.identity()
    def observe(self,n):
        with Handle(self.path(n)) as h:return {'id':h.identity(),'sha':digest(h.read()),'security':h.security(),'attrs':h.stat().attrs}
    def absent(self,n):
        try:self.path(n).lstat();return False
        except FileNotFoundError:return True
    def open_existing(self,n,write=False):
        require(n=='workspace-agent.ps1','only script may be rewritten');return Handle(self.path(n),READ|READ_CONTROL|(WRITE if write else 0))
    def create(self,n):
        require(n in NAMES[1:5],'only admitted modules may be created');return Handle(self.path(n),READ|WRITE|READ_CONTROL,CREATE_NEW)
    def delete_exact(self,n,oid,pin):
        require(n in NAMES[1:5],'only admitted modules may be removed')
        with Handle(self.path(n),READ|DELETE|READ_CONTROL) as h:
            require(h.identity()==oid and digest(h.read())==pin,'module drift at delete');h.mark_delete()
    def verify_backup(self,old):
        with Handle(self.backup) as h:require(h.read()==old,'independent backup mismatch')
    def status(self):return json.loads(ps('status'))
    def task_definition(self):return normalize_task(self.status()['xml'])
    def enabled(self):return self.status()['enabled']
    def is_quiet(self):
        s=self.status();return not s['enabled'] and s['instances']==0 and ps('processes')=='0'
    def disable_and_stop(self):
        ps('disable')
        for _ in range(30):
            if self.is_quiet():return
            time.sleep(1)
        raise Hold('task did not quiesce')
    def restore_enabled(self,enabled):
        require(enabled and self.is_quiet(),'unsafe task release');ps('enable')
    def protected_snapshot(self):
        # Only the explicit, owner-pinned flat agent inventory; never enumerate outside it.
        out={}
        for n,expected in self.proof['protected'].items():
            require(Path(n).name==n and n not in NAMES[:5] and not n.endswith('.log'),'invalid protected name')
            with Handle(plain_path(self.root/n)) as h:
                out[n]={'id':h.identity(),'sha':digest(h.read()),'security':h.security(),'attrs':h.stat().attrs}
        require('project-read.ps1' in out and 'config.json' in out,'missing mandatory protected files')
        return out
