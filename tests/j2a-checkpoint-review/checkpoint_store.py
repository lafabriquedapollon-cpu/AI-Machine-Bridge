"""Durable checkpoint store for review; no deployment, network or live agent access.
Separate custody is an operational prerequisite, not established by SQLite.
"""
import os, re, sqlite3, stat
from pathlib import Path
from transaction import Hold, require
HEX=re.compile(r'[0-9a-f]{64}\Z')

def valid(v):
    return isinstance(v,dict) and set(v)=={'transaction','count','tip'} and isinstance(v['transaction'],str) and 0<len(v['transaction'])<=128 and type(v['count']) is int and 0<=v['count']<2**63-1 and isinstance(v['tip'],str) and bool(HEX.fullmatch(v['tip'])) and (v['count']!=0 or v['tip']=='0'*64)

class SQLiteCheckpoint:
    """One checkpoint per transaction; FULL synchronous CAS; explicit provisioning.
    No implicit recreation or reset. External owner custody and anti-rollback protection
    of the entire database are NOT supplied by this local implementation.
    """
    def __init__(self,path,tx):
        self.path=Path(path); self.tx=tx
        require(isinstance(tx,str) and 0<len(tx)<=128,'invalid transaction')
        self._regular()
    def _regular(self):
        try:
            s=self.path.lstat()
            require(stat.S_ISREG(s.st_mode) and s.st_nlink==1 and not (getattr(s,'st_file_attributes',0)&0x400),'invalid checkpoint object')
        except OSError as e:raise Hold('checkpoint missing') from e
    @classmethod
    def provision_fixture(cls,path,tx):
        """Offline fixture only. Never call during recovery or physical installation."""
        path=Path(path)
        require(isinstance(tx,str) and 0<len(tx)<=128,'invalid transaction')
        with path.open('xb'):pass
        try:
            from contextlib import closing
            with closing(sqlite3.connect(path)) as db, db:
                db.execute('PRAGMA synchronous=FULL')
                db.execute('CREATE TABLE tip (tx TEXT PRIMARY KEY, n INTEGER NOT NULL, h TEXT NOT NULL)')
                db.execute('INSERT INTO tip VALUES (?,0,?)',(tx,'0'*64))
        except sqlite3.Error as e:raise Hold('checkpoint provisioning failed') from e
        return cls(path,tx)
    def connect(self):
        self._regular()
        db=sqlite3.connect(self.path.resolve().as_uri()+'?mode=rw',uri=True,timeout=0.2,isolation_level=None)
        try:
            db.execute('PRAGMA synchronous=FULL')
            require(db.execute('PRAGMA journal_mode').fetchone()[0]=='delete','unexpected journal mode')
            return db
        except BaseException:
            db.close();raise
    def _read(self,db):
        rows=db.execute('SELECT tx,n,h FROM tip').fetchall()
        require(len(rows)==1,'checkpoint inventory mismatch')
        tx,n,h=rows[0];v={'transaction':tx,'count':n,'tip':h}
        require(tx==self.tx and valid(v),'invalid checkpoint state')
        return v
    def read(self):
        from contextlib import closing
        try:
            with closing(self.connect()) as db:return self._read(db)
        except sqlite3.Error as e:raise Hold('checkpoint unavailable') from e
    def advance(self,old,new):
        from contextlib import closing
        require(valid(old) and valid(new) and old['transaction']==new['transaction']==self.tx and new['count']==old['count']+1 and new['tip']!=old['tip'],'invalid checkpoint transition')
        try:
            with closing(self.connect()) as db:
                db.execute('BEGIN IMMEDIATE')
                require(self._read(db)==old,'checkpoint CAS conflict')
                cur=db.execute('UPDATE tip SET n=?,h=? WHERE tx=? AND n=? AND h=?',(new['count'],new['tip'],self.tx,old['count'],old['tip']))
                require(cur.rowcount==1,'checkpoint CAS conflict')
                db.execute('COMMIT')
                require(self._read(db)==new,'checkpoint readback mismatch')
        except sqlite3.Error as e:raise Hold('checkpoint write unavailable') from e
