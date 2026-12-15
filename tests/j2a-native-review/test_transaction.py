import copy, tempfile, unittest
from pathlib import Path
from transaction import Journal, Transaction, Hold, digest, prefix_state
SCRIPT='workspace-agent.ps1'; MODULES=('AimbWorkspaceText.psm1','AimbWorkspaceRead.psm1','AimbWorkspaceDispatch.psm1','AimbWorkspaceCycle.psm1')
OLD=b'baseline-original'; DEP=b'unchanged'; PAYLOAD={SCRIPT:b'candidate-script-long',**{n:('candidate-'+n).encode() for n in MODULES}}
class FH:
    def __init__(self,b,n):self.b=b;self.n=n
    def __enter__(self):return self
    def __exit__(self,*a):pass
    def identity(self):return self.b.files[self.n]['id']
    def security(self):return 'fixed'
    def attributes(self):return 32
    def read(self):return self.b.files[self.n]['bytes']
    def write_exact(self,data):
        if self.b.interrupt==self.n:
            before=self.read(); self.b.files[self.n]['bytes']=data[:4]+before[4:]; raise RuntimeError('controlled interruption')
        self.b.files[self.n]['bytes']=data
class Fake:
    def __init__(self):
        self.files={SCRIPT:{'id':'base','bytes':OLD},'project-read.ps1':{'id':'dep','bytes':DEP}}; self.on=True; self.running=True;self.interrupt=None;self.ops=[];self.pin='task';self.protected={'dep':'unchanged'}
    def observe(self,n):return {'id':self.files[n]['id'],'sha':digest(self.files[n]['bytes']),'security':'fixed','attrs':32}
    def absent(self,n):return n not in self.files
    def root_identity(self):return 'root'
    def task_definition(self):return self.pin
    def protected_snapshot(self):return self.protected.copy()
    def verify_backup(self,old):
        if old!=OLD:raise Hold('backup')
    def enabled(self):return self.on
    def is_quiet(self):return not self.on and not self.running
    def disable_and_stop(self):self.on=False;self.running=False;self.ops.append('disable')
    def restore_enabled(self,on):self.on=on;self.ops.append('enable')
    def create(self,n):self.files[n]={'id':n,'bytes':b''};self.ops.append('create:'+n);return FH(self,n)
    def open_existing(self,n,write=False):return FH(self,n)
    def delete_exact(self,n,oid,pin):
        if self.observe(n)['id']!=oid or self.observe(n)['sha']!=pin:raise Hold('drift')
        del self.files[n];self.ops.append('delete:'+n)
class Tests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup);self.p=Path(self.tmp.name)/'journal';self.b=Fake();self.j=Journal(self.p,True);self.t=self.reopen()
    def reopen(self):return Transaction(self.b,Journal(self.p),OLD,PAYLOAD,digest(DEP))
    def test_complete(self):
        self.t.apply();self.assertFalse(self.b.on);self.assertEqual(self.b.files[SCRIPT]['bytes'],PAYLOAD[SCRIPT]);self.reopen().rollback();self.reopen().release_baseline();self.assertTrue(self.b.on);self.assertEqual(self.b.files[SCRIPT]['bytes'],OLD)
    def test_collision_before_disable(self):
        self.b.files[MODULES[0]]={'id':'other','bytes':b'x'}
        with self.assertRaises(Hold):self.t.apply()
        self.assertEqual(self.b.ops,[])
    def test_partial_module(self):
        self.b.interrupt=MODULES[1]
        with self.assertRaises(RuntimeError):self.t.apply()
        self.b.interrupt=None;self.reopen().rollback();self.assertEqual(set(self.b.files),{SCRIPT,'project-read.ps1'})
    def test_partial_script(self):
        self.b.interrupt=SCRIPT
        with self.assertRaises(RuntimeError):self.t.apply()
        self.b.interrupt=None;self.reopen().rollback();self.assertEqual(self.b.files[SCRIPT]['bytes'],OLD)
    def test_unknown_script(self):
        self.t.apply();self.b.files[SCRIPT]['bytes']=b'unknown';before=copy.deepcopy(self.b.files)
        with self.assertRaises(Hold):self.reopen().rollback()
        self.assertEqual(self.b.files,before);self.assertFalse(self.b.on)
    def test_unattributed_creation_gap(self):
        self.t.prepare(); self.b.disable_and_stop(); self.t.j.add('CREATE_INTENT',name=MODULES[0]);self.b.create(MODULES[0]);before=copy.deepcopy(self.b.files)
        with self.assertRaises(Hold):self.reopen().rollback()
        self.assertEqual(self.b.files,before)
    def test_identity_drift(self):
        self.t.apply();self.b.files[MODULES[0]]['id']='other';before=copy.deepcopy(self.b.files)
        with self.assertRaises(Hold):self.reopen().rollback()
        self.assertEqual(self.b.files,before)
    def test_task_drift(self):
        self.t.apply();self.b.pin='changed';before=copy.deepcopy(self.b.files)
        with self.assertRaises(Hold):self.reopen().rollback()
        self.assertEqual(self.b.files,before)
    def test_torn_journal(self):
        self.t.prepare()
        with self.p.open('ab') as f:f.write(b'{')
        with self.assertRaises(Hold):self.reopen()
    def test_prefix_model(self):
        self.assertTrue(prefix_state(b'newbaseline'[0:3]+OLD[3:],OLD,b'newbaseline'))
        self.assertFalse(prefix_state(b'random',OLD,b'newbaseline'))
    def test_replay_apply(self):
        self.t.apply();before=copy.deepcopy(self.b.files)
        with self.assertRaises(Hold):self.reopen().apply()
        self.assertEqual(self.b.files,before)
if __name__=='__main__':unittest.main()
