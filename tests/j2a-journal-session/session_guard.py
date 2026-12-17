"""Windows journal session candidate. Only the qualification fixture uses it.
Directory custody, remote administrative custody and target admission remain external.
"""
import ctypes
from ctypes import wintypes
import msvcrt
import os
import stat
from pathlib import Path
from transaction import Journal, Hold, require, canon, digest
from review_guards import GuardedJournal

def identity(s):
    require(stat.S_ISREG(s.st_mode) and s.st_nlink==1 and not (getattr(s,"st_file_attributes",0)&0x400),"invalid journal file")
    require(s.st_ino!=0,"missing native file identity")
    return s.st_dev,s.st_ino

def open_guarded(path):
    k=ctypes.WinDLL("kernel32",use_last_error=True)
    create=k.CreateFileW
    create.argtypes=[wintypes.LPCWSTR,wintypes.DWORD,wintypes.DWORD,ctypes.c_void_p,wintypes.DWORD,wintypes.DWORD,wintypes.HANDLE]
    create.restype=wintypes.HANDLE
    close=k.CloseHandle
    close.argtypes=[wintypes.HANDLE];close.restype=wintypes.BOOL
    # Read/write handle, share READ only, existing file, never follow final reparse.
    h=create(str(path),0xC0000000,1,None,3,0x00200000,None)
    if h==ctypes.c_void_p(-1).value:
        raise Hold("exclusive write/delete sharing denied") from ctypes.WinError(ctypes.get_last_error())
    try:
        fd=msvcrt.open_osfhandle(h,os.O_RDWR|os.O_BINARY)
    except BaseException:
        close(h);raise
    try:return os.fdopen(fd,"r+b",buffering=0)
    except BaseException:os.close(fd);raise

class SessionJournal(GuardedJournal):
    """Retain a single write handle; compare exact canonical bytes before and after CAS.
    No automatic recovery, repair, truncation or checkpoint initialization.
    """
    def __init__(self,path,checkpoint,transaction_id):
        self.cp=checkpoint;self.tx=transaction_id;self.failed=False;self.handle=None
        self.path=Path(path)
        try:
            before=identity(self.path.lstat())
            # Existing exact journal parser; any race before acquisition is checked below.
            Journal.__init__(self,self.path,create=False)
            self.handle=open_guarded(self.path)
            self.file_id=identity(os.fstat(self.handle.fileno()))
            require(self.file_id==before,"journal replaced during acquisition")
            self.check()
        except Exception as exc:
            self.close()
            if isinstance(exc,Hold):raise
            raise Hold("journal acquisition failed") from exc

    def _expected(self):
        return b"".join(canon({"body":body,"hash":digest(canon(body))})+b"\n" for body in self.records)

    def _disk_check(self):
        require(self.handle is not None and not self.handle.closed,"session closed")
        require(identity(self.path.lstat())==self.file_id,"journal path changed")
        require(identity(os.fstat(self.handle.fileno()))==self.file_id,"journal handle changed")
        expected=self._expected()
        require(os.fstat(self.handle.fileno()).st_size==len(expected),"journal size changed")
        self.handle.seek(0)
        require(self.handle.read(len(expected)+1)==expected,"journal bytes changed")

    def check(self):
        require(not self.failed,"session already HOLD")
        try:
            self._disk_check()
            require(self.cp.read()==self.value(),"independent checkpoint mismatch: HOLD")
            self._disk_check()
        except Exception as exc:
            self.failed=True
            if isinstance(exc,Hold):raise
            raise Hold("session verification failed") from exc

    def add(self,event,**details):
        self.check()
        try:
            old=self.value()
            require(not set(details).intersection({"seq","prev","event"}),"reserved journal field")
            body={"seq":len(self.records),"prev":self.tip,"event":event,**details}
            h=digest(canon(body));data=canon({"body":body,"hash":h})+b"\n"
            self.handle.seek(0,os.SEEK_END)
            require(self.handle.write(data)==len(data),"short journal write")
            self.handle.flush();os.fsync(self.handle.fileno())
            self.records.append(body);self.tip=h
            self._disk_check()
            self.cp.advance(old,self.value())
            self.check()
        except Exception as exc:
            self.failed=True
            if isinstance(exc,Hold):raise
            raise Hold("append/CAS ambiguous; no retry") from exc

    def close(self):
        if self.handle is not None:self.handle.close();self.handle=None
        self.failed=True

    def __enter__(self):return self
    def __exit__(self,*args):self.close()
