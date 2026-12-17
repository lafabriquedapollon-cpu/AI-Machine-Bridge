import os, sys, tempfile, subprocess, unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
for d in ("j2a-native-review","j2a-checkpoint-review"):
    sys.path.insert(0,str(ROOT/d))
from transaction import Journal, Hold
from session_guard import SessionJournal
if os.name!="nt" or os.environ.get("GITHUB_ACTIONS")!="true" or os.environ.get("RUNNER_ENVIRONMENT")!="github-hosted":
    raise SystemExit("hosted Windows fixture only")
TX="fixture-session"
class CP:
    def __init__(self):
        self.state={"transaction":TX,"count":0,"tip":"0"*64};self.calls=0;self.fail=False
    def read(self):return dict(self.state)
    def advance(self,old,new):
        self.calls+=1
        if self.fail or old!=self.state:raise Hold("fixture CAS failed")
        self.state=dict(new)
class Tests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(prefix="aimb-session-")
        self.root=Path(self.temp.name);self.p=self.root/"fixture.jsonl";self.p.write_bytes(b"")
        self.cp=CP()
    def tearDown(self):self.temp.cleanup()
    def external(self,operation):
        code="import os,sys;from pathlib import Path;p=Path(sys.argv[1]);"+operation
        r=subprocess.run([sys.executable,"-c",code,str(self.p)],capture_output=True,timeout=8)
        self.assertNotEqual(r.returncode,0)
        self.assertIn(b"PermissionError",r.stderr)
    def test_native_sharing_and_exact_reopen(self):
        with SessionJournal(self.p,self.cp,TX) as j:
            j.add("FIXTURE_A")
            self.external("p.open('ab').write(b'x')")
            self.external("p.rename(p.with_suffix('.old'))")
            self.external("p.unlink()")
            self.external("q=p.with_suffix('.other');q.write_bytes(b'wrong');os.replace(q,p)")
            j.add("FIXTURE_B")
            self.assertEqual(j.value(),self.cp.read())
        self.assertEqual(len(Journal(self.p).records),2)
        with SessionJournal(self.p,self.cp,TX) as j:self.assertEqual(j.value(),self.cp.read())
    def test_existing_writer_blocks_acquisition(self):
        with self.p.open("r+b"):
            with self.assertRaises(Hold):SessionJournal(self.p,self.cp,TX)
        self.assertEqual(self.cp.calls,0)
    def test_disk_tamper_detected_before_CAS(self):
        with SessionJournal(self.p,self.cp,TX) as j:
            j.add("FIXTURE_A")
            # Deliberate fixture-only fault through owned handle, not an external bypass.
            j.handle.seek(0);j.handle.write(b"x");j.handle.flush()
            before=self.cp.calls
            with self.assertRaises(Hold):j.add("FIXTURE_B")
            with self.assertRaises(Hold):j.check()
            self.assertEqual(self.cp.calls,before)
            self.assertEqual(self.cp.state["count"],1)
    def test_failed_CAS_sticky_and_reopen_hold(self):
        with SessionJournal(self.p,self.cp,TX) as j:
            j.add("FIXTURE_A");self.cp.fail=True
            with self.assertRaises(Hold):j.add("FIXTURE_B")
            self.cp.fail=False
            with self.assertRaises(Hold):j.add("FIXTURE_C")
            self.assertEqual(self.cp.calls,2)
        self.assertEqual(len(Journal(self.p).records),2)
        self.assertEqual(self.cp.state["count"],1)
        with self.assertRaises(Hold):SessionJournal(self.p,self.cp,TX)
    def test_reserved_field_no_write(self):
        with SessionJournal(self.p,self.cp,TX) as j:
            with self.assertRaises(Hold):j.add("FIXTURE_A",seq=9)
            self.assertEqual(self.cp.calls,0)
        self.assertEqual(self.p.read_bytes(),b"")
if __name__=="__main__":unittest.main(verbosity=2)
