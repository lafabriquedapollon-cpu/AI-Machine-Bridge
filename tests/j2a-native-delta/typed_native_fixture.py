"""J2-A native binding delta. Disposable hosted Windows fixture only.
No real agent, R12 payload, remote command, installation or checkpoint changes.
Six Scheduler representations are inert fixture exports, not live Scheduler calls.
"""
import copy
import ctypes as C
import json
import os
import tempfile
from pathlib import Path
import windows_backend as w
import j2a_review_v2 as review

def require(ok, reason):
    if not ok:
        raise RuntimeError(reason)

# Read owner/group/DACL using the same open native handle as the content.
# No SACL request or privilege changes.
sid_to_string = w.declare(w.A, "ConvertSidToStringSidW",
                          [C.c_void_p, C.POINTER(C.c_void_p)], w.W.BOOL)
def sid_text(sid):
    ptr = C.c_void_p()
    w.check(sid_to_string(sid, C.byref(ptr)))
    try:
        return C.wstring_at(ptr.value)
    finally:
        w.localfree(ptr)

def metadata(h):
    sd, owner, group, dacl = (C.c_void_p() for _ in range(4))
    rc = w.getsec(h.h, 1, 7, C.byref(owner), C.byref(group),
                  C.byref(dacl), None, C.byref(sd))
    if rc:
        raise C.WinError(rc)
    text = C.c_void_p()
    try:
        w.check(w.convert(sd, 1, 4, C.byref(text), None))
        return {"attributes": h.attributes(), "access": C.wstring_at(text.value),
                "owner": sid_text(owner), "group": sid_text(group), "sacl": None}
    finally:
        if text.value:
            w.localfree(text)
        w.localfree(sd)

def capture(path, count=None, export=None):
    # All paths are generated internally within the disposable fixture.
    with w.Handle(w.plain_path(path)) as h:
        identity = h.identity()
        before = metadata(h)
        raw = h.read() if export is None else export
        if count is not None:
            require(len(raw) >= count, "short historical prefix")
            raw = raw[:count]
        require(h.identity() == identity and metadata(h) == before,
                "native identity or metadata drift")
        return {"size": len(raw), "sha256": review.sha(raw), **before}

def run():
    require(os.name == "nt" and os.environ.get("GITHUB_ACTIONS") == "true"
            and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and os.environ.get("RUNNER_OS") == "Windows", "hosted fixture only")
    with tempfile.TemporaryDirectory(prefix="aimb-j2a-binding-", dir=os.environ["RUNNER_TEMP"]) as temp:
        root = Path(temp)
        agent = root / "agent"
        external = root / "external"
        physical = root / "task-physical"
        exports = root / "task-exports"
        for d in (agent, external, physical, exports):
            d.mkdir()
        rows = []
        mapping = {"referenceSha256": "a"*64, "entries": []}
        binding = {"schema": "aimb-id-location-binding/v1", "referenceSha256": "a"*64,
                   "agentRoot": str(agent), "entries": []}
        for i, slot in enumerate(review.SLOTS):
            kind = "agent-file" if i < 33 else "external-dependency" if i == 33 else "task-xml"
            label = "shared.ps1" if i in (0,33) else slot
            body = ("baseline " + slot).encode("ascii")
            count = None
            export = None
            if kind == "agent-file":
                location = {"relativePath": label}
                path = agent / label
                if slot == "file-12":
                    body = b""
                if slot in review.PREFIX:
                    count = len(body)
            elif kind == "external-dependency":
                path = external / label
                location = {"absolutePath": str(path)}
            else:
                path = physical / label
                location = {"schedulerPath": "\\"+label, "taskFilePath": str(path)}
                export = exports / (label + ".xml")
                export.write_bytes(("<Task><Fixture>"+slot+"</Fixture></Task>").encode("utf-8"))
                # Deliberately different physical bytes: hash the export, not this file.
                body = ("physical "+slot).encode("utf-16le")
            path.write_bytes(body)
            rep = "scheduler-xml-utf8" if export is not None else "historical-prefix" if count is not None else "whole-file"
            expected = capture(path, count=count, export=export.read_bytes() if export else None)
            mapping["entries"].append({"id":slot, "kind":kind, "name":label, **expected})
            binding["entries"].append({"id":slot, "kind":kind, "location":location})
            rows.append((slot,kind,location,path,count,export,rep))
            if count is not None:
                with path.open("ab") as f:
                    f.write(b" fixture suffix")
        def observe():
            entries = []
            for slot,kind,location,path,count,export,rep in rows:
                # Physical object is resolved from the typed binding, not a flat basename.
                if kind == "agent-file":
                    resolved = agent / location["relativePath"]
                elif kind == "external-dependency":
                    resolved = Path(location["absolutePath"])
                else:
                    resolved = Path(location["taskFilePath"])
                    require(location["schedulerPath"] == "\\"+resolved.name, "fixture scheduler binding")
                require(resolved == path and root in resolved.parents, "fixture location mismatch")
                actual = capture(resolved,count=count,export=export.read_bytes() if export else None)
                entries.append({"id":slot,"kind":kind,"location":copy.deepcopy(location),
                                "representation":rep,**actual})
            return entries
        proof = {"schema":"J2A-V1-EVIDENCE-REVIEW-1","packageSha256":"d"*64,
                 "referenceSha256":"a"*64,"mappingSha256":"b"*64,"bindingSha256":"c"*64,
                 "entries":observe()}
        pins = {"reference":(1,"a"*64),"mapping":(1,"b"*64),"binding":(1,"c"*64)}
        result = review.compare(mapping,binding,proof,pins,"d"*64)
        require(result["slots"] == 40 and result["native_evidence_verified"] is False
                and result["physical_admission"] is False, "comparison scope")
        require(mapping["entries"][0]["sha256"] != mapping["entries"][33]["sha256"], "homonym fixture invalid")
        require(all(mapping["entries"][i]["sha256"] != review.sha(rows[i][3].read_bytes())
                    for i in range(34,40)), "export representation invalid")
        print("PASS typed native file handles 34/34; 3 historical prefixes; 6 inert export representations",flush=True)
        # A single regression: change a fixture prefix and require rejection.
        target = rows[8][3]
        with target.open("r+b") as f:
            f.write(b"X")
        proof["entries"] = observe()
        try:
            review.compare(mapping,binding,proof,pins,"d"*64)
        except ValueError:
            pass
        else:
            raise AssertionError("changed prefix accepted")
        print("PASS native changed prefix rejected",flush=True)
    print("J2A_TYPED_NATIVE_DELTA: PASS; lab only; no Scheduler live proof, no physical admission",flush=True)

if __name__ == "__main__":
    run()
