import copy
import hashlib
import json
import tempfile
import unittest
from pathlib import Path
import j2a_review_v2 as v

def sample():
    ref, mh, bh, pack = ("a"*64, "b"*64, "c"*64, "d"*64)
    pins = {"reference": (1, ref), "mapping": (1, mh), "binding": (1, bh)}
    m = {"referenceSha256": ref, "entries": []}
    b = {"schema": "aimb-id-location-binding/v1", "referenceSha256": ref, "agentRoot": "synthetic", "entries": []}
    p = {"schema": "J2A-V1-EVIDENCE-REVIEW-1", "packageSha256": pack, "referenceSha256": ref,
         "mappingSha256": mh, "bindingSha256": bh, "entries": []}
    for i, slot in enumerate(v.SLOTS):
        kind = "agent-file" if i < 33 else "external-dependency" if i == 33 else "task-xml"
        name = "same.txt" if i in (0, 33) else slot + ".txt"
        loc = {"relativePath": name} if i < 33 else {"absolutePath": "synthetic/" + name} if i == 33 else {"schedulerPath": slot, "taskFilePath": "synthetic/" + slot}
        md = {"size": 1, "sha256": "e"*64, "attributes": 32, "access": "fixture", "owner": "S-1-5-18", "group": "S-1-5-18", "sacl": None}
        m["entries"].append(dict(md, id=slot, kind=kind, name=name))
        b["entries"].append(dict(id=slot, kind=kind, location=loc))
        rep = "scheduler-xml-utf8" if i > 33 else "historical-prefix" if slot in v.PREFIX else "whole-file"
        p["entries"].append(dict(md, id=slot, kind=kind, location=copy.deepcopy(loc), representation=rep))
    return m,b,p,pins,pack

class Review(unittest.TestCase):
    def test_valid_and_interclass_homonym(self):
        r = v.compare(*sample())
        self.assertEqual((r["slots"], r["immutable_files"], r["scheduler_exports"], r["journal_prefixes"]), (40,31,6,3))
        self.assertTrue(all(r[k] is False for k in ("native_evidence_verified","physical_admission","checkpoint_independence_verified","sacl_observed","preimage_restore_verified","freshness_verified")))
    def test_refusals(self):
        changes = [
            ("missing", lambda m,b,p: p["entries"].pop()),
            ("duplicate", lambda m,b,p: p["entries"][1].update(id="file-01")),
            ("order", lambda m,b,p: p["entries"].reverse()),
            ("kind", lambda m,b,p: p["entries"][33].update(kind="agent-file")),
            ("location", lambda m,b,p: p["entries"][34]["location"].update(schedulerPath="other")),
            ("prefix", lambda m,b,p: p["entries"][8].update(representation="whole-file")),
            ("hash", lambda m,b,p: p["entries"][0].update(sha256="0"*64)),
            ("size", lambda m,b,p: p["entries"][0].update(size=2)),
            ("owner", lambda m,b,p: p["entries"][0].update(owner="S-1-5-19")),
            ("sacl", lambda m,b,p: p["entries"][0].update(sacl="invented")),
            ("binding", lambda m,b,p: p.update(bindingSha256="0"*64)),
            ("package", lambda m,b,p: p.update(packageSha256="0"*64)),
            ("manifest", lambda m,b,p: m.update(referenceSha256="0"*64)),
            ("bool_size", lambda m,b,p: p["entries"][0].update(size=True)),
            ("duplicate_label", lambda m,b,p: m["entries"][1].update(name="SAME.TXT")),
            ("extra", lambda m,b,p: p["entries"][0].update(extra=True)),
        ]
        for label, mutate in changes:
            with self.subTest(label=label):
                m,b,p,pins,pack = sample()
                mutate(m,b,p)
                with self.assertRaises(ValueError):
                    v.compare(m,b,p,pins,pack)
    def test_duplicate_json_and_nonfinite(self):
        for raw in (b'{"x":1,"x":2}', b'{"x":NaN}'):
            with self.assertRaises(ValueError):
                v.decode(raw)
    def test_exact_bytes_and_missing(self):
        with tempfile.TemporaryDirectory() as d:
            f=Path(d)/"fixture.json"
            raw=b'{}'
            f.write_bytes(raw)
            pin=(len(raw),hashlib.sha256(raw).hexdigest())
            self.assertEqual(v.load_exact(f,pin),raw)
            f.write_bytes(b'[]')
            with self.assertRaises(ValueError):
                v.load_exact(f,pin)
            with self.assertRaises(OSError):
                v.load_exact(Path(d)/"absent",pin)

if __name__ == "__main__":
    unittest.main(verbosity=2)
