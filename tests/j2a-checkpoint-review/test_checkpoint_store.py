import tempfile,unittest
from pathlib import Path
from transaction import Hold
from review_guards import GuardedJournal,LocalLock
from checkpoint_store import SQLiteCheckpoint
class CheckpointTests(unittest.TestCase):
    def setUp(self):
        self.t=tempfile.TemporaryDirectory();self.addCleanup(self.t.cleanup);self.p=Path(self.t.name);self.db=self.p/'checkpoint.db';self.cp=SQLiteCheckpoint.provision_fixture(self.db,'fixture')
    def journal(self,create=False):return GuardedJournal(self.p/'journal',self.cp,'fixture',create)
    def test_reopen_disk(self):
        self.journal(True).add('PREPARED');self.cp=SQLiteCheckpoint(self.db,'fixture');self.assertEqual(self.journal().value(),self.cp.read())
    def test_stale_cas(self):
        old=self.cp.read();self.journal(True).add('PREPARED');self.assertRaises(Hold,self.cp.advance,old,{'transaction':'fixture','count':1,'tip':'a'*64})
    def test_no_reset(self):
        self.assertRaises(FileExistsError,SQLiteCheckpoint.provision_fixture,self.db,'fixture')
    def test_deleted_db(self):
        self.journal(True).add('PREPARED');self.db.unlink();self.assertRaises(Hold,self.journal)
    def test_truncation(self):
        self.journal(True).add('PREPARED');(self.p/'journal').write_bytes(b'');self.assertRaises(Hold,self.journal)
    def test_wrong_transaction(self):self.assertRaises(Hold,SQLiteCheckpoint(self.db,'other').read)
    def test_nonmonotone(self):
        old=self.cp.read();self.assertRaises(Hold,self.cp.advance,old,old)
    def test_lock(self):
        p=self.p/"lock";p.write_bytes(b"0")
        with LocalLock(p):
            with self.assertRaises(Hold):
                with LocalLock(p):pass
        with LocalLock(p):pass
if __name__=='__main__':unittest.main()
