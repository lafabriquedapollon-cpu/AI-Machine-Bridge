import os, stat
from pathlib import Path
from transaction import Journal, Hold, require
def regular(p):
    s=p.lstat(); require(stat.S_ISREG(s.st_mode) and s.st_nlink==1 and not (getattr(s,'st_file_attributes',0)&0x400),'nonregular/reparse/hardlink')

class LocalLock:
    """OS advisory lock, permanent lock inode; never unlink. Directory custody external."""
    def __init__(self,path): self.path=Path(path); self.f=None
    def __enter__(self):
        regular(self.path)
        self.f=self.path.open('r+b',buffering=0)
        try:
            require(os.fstat(self.f.fileno()).st_size==1,'invalid lock file')
            if os.name=='nt':
                import msvcrt
                msvcrt.locking(self.f.fileno(),msvcrt.LK_NBLCK,1)
            else:
                import fcntl
                fcntl.flock(self.f,fcntl.LOCK_EX|fcntl.LOCK_NB)
            return self
        except (OSError,Hold) as e:
            self.f.close();self.f=None;raise Hold('exclusive lock unavailable') from e
    def __exit__(self,*args):
        if self.f is not None:self.f.close();self.f=None

class GuardedJournal(Journal):
    """Checkpoint must be independently supplied/custodied; no local fallback.
    A mismatch (including crash between append and checkpoint) stops all further actions.
    Provider must implement authenticated, durable, monotonic compare-and-set externally.
    This class does not provide that service or claim its independence.
    """
    def __init__(self,path,checkpoint,transaction_id,create=False):
        self.cp=checkpoint;self.tx=transaction_id
        super().__init__(path,create=create)
        self.check()
    def value(self):return {'transaction':self.tx,'count':len(self.records),'tip':self.tip}
    def check(self):
        require(self.cp.read()==self.value(),'independent checkpoint mismatch: HOLD')
    def add(self,event,**details):
        self.check();old=self.value();super().add(event,**details)
        self.cp.advance(old,self.value());self.check()

