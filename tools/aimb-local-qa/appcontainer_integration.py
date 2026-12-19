"""Hosted AppContainer Python diagnostic integration fixture; never targets a PC."""
import ctypes
from ctypes import wintypes
import datetime as dt
import json
import os
from pathlib import Path
import runpy
import sqlite3
import stat
import sys
import time
import uuid

ROOT = Path(__file__).resolve().parent
OUT = ROOT / "approved-report"
STAMP = OUT / "nested-boundary.ok"
FINAL = OUT / "synthetic-proof.txt"
HOLD = OUT / "synthetic-hold.txt"
TEXT = "APPCONTAINER PYTHON PASS: token=standard; boundary=2/2; suite=19/19; replay=cached; timeout=HOLD; timeout replay=HOLD"

def verify_boundary():
    if sys.platform != "win32" or sys.version_info[:3] != (3, 12, 10):
        raise RuntimeError("pinned embedded Windows Python required")
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    a = ctypes.WinDLL("advapi32", use_last_error=True)
    k.GetCurrentProcess.restype = wintypes.HANDLE
    k.CloseHandle.argtypes = (wintypes.HANDLE,)
    a.OpenProcessToken.argtypes = (wintypes.HANDLE, wintypes.DWORD, ctypes.POINTER(wintypes.HANDLE))
    a.GetTokenInformation.argtypes = (wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD))
    token = wintypes.HANDLE()
    if not a.OpenProcessToken(k.GetCurrentProcess(), 8, ctypes.byref(token)):
        raise RuntimeError("token query refused")
    try:
        for field, expected in ((29, 1), (20, 0)):
            result = wintypes.DWORD()
            needed = wintypes.DWORD()
            if not a.GetTokenInformation(token, field, ctypes.byref(result), ctypes.sizeof(result), ctypes.byref(needed)):
                raise RuntimeError("required token field unavailable")
            if result.value != expected:
                raise RuntimeError("wrong AppContainer token state")
    finally:
        k.CloseHandle(token)
    if (ROOT/"allowed-fixture.txt").read_text(encoding="utf-8") != "AIMB CI LAB ONLY":
        raise RuntimeError("authorized synthetic proof differs")
    try:
        (ROOT.parent/"outside-fixture.txt").read_bytes()
    except PermissionError:
        return
    raise RuntimeError("outside synthetic read was not denied")

def attest_nested():
    verify_boundary()
    with STAMP.open("x", encoding="ascii") as f:
        f.write("verified")

def require(ok):
    if not ok:
        raise RuntimeError("integration assertion refused")

def main():
    stage = "startup boundary"
    file_check = None
    try:
        verify_boundary()
        stage = "SQLite memory connection"
        sqlite3.connect(":memory:").close()
        stage = "candidate import and compile"
        review = runpy.run_path(str(ROOT/"tools"/"aimb-local-qa"/"diagnostic_review.py"))
        stage = "candidate manifest schema"
        require(review["REVIEW_ONLY"] is True)
        fixture_names = {ROOT / rel: "fixture " + str(i) for i, rel in enumerate(review["FIXTURE_SHA256"], 1)}
        stage = "exact fixture verification"
        original = {"lstat": Path.lstat, "stat": Path.stat, "read_bytes": Path.read_bytes}
        def labelled(call, original_call):
            def checked(path, *args, **kwargs):
                nonlocal file_check
                try:
                    return original_call(path, *args, **kwargs)
                except OSError:
                    if path in fixture_names:
                        where = fixture_names[path]
                    elif path == ROOT:
                        where = "LAB root"
                    elif path == ROOT.parent:
                        where = "LAB parent"
                    elif path in ROOT.parents:
                        where = "LAB outer ancestor"
                    elif ROOT in path.parents:
                        where = "inside LAB"
                    else:
                        where = "unrecognised path class"
                    file_check = call + " " + where
                    raise
            return checked
        try:
            for call, implementation in original.items():
                setattr(Path, call, labelled(call, implementation))
            require(review["verify_fixture"](ROOT) is None)
        finally:
            for call, implementation in original.items():
                setattr(Path, call, implementation)
        stage = "nested fixed diagnostic"
        supervisor = review["_supervise"]
        state = supervisor.__globals__
        state["BOOTSTRAP"] = (
            "import runpy; "
            "runpy.run_path('appcontainer_integration.py')['attest_nested'](); "
            + state["BOOTSTRAP"]
        )
        key = str(uuid.uuid4())
        outcome, receipt, started = supervisor(ROOT, key, "CI_CLEAN")
        if outcome != "COMPLETE":
            stage += " (nested boundary " + ("proved" if STAMP.is_file() else "not proved") + ")"
        require(outcome == "COMPLETE" and isinstance(receipt, bytes) and started and STAMP.is_file())
        data = json.loads(receipt)
        age = (dt.datetime.now(dt.timezone.utc)-dt.datetime.fromisoformat(data["created_utc"])).total_seconds()
        require(0 <= age < 30 and data["attempt"] == 1 and data["request_id"] == key)
        require(data["action"] == review["ACTION"] and data["fixture"] == review["REVISION"])
        require(data["verdict"] == "PASS" and data["counts"] == {"test_checkpoint_store":8,"test_transaction":11})
        require((OUT/("AIMB-REPORT-"+key+".json")).read_bytes() == receipt)
        stage = "cached replay"
        require(supervisor(ROOT, key, "CI_CLEAN") == ("CACHED", receipt, False))
        stage = "bounded delayed child"
        timed = str(uuid.uuid4())
        t = time.monotonic()
        require(supervisor(ROOT, timed, "CI_DELAY") == ("HOLD", None, True))
        require(2.9 <= time.monotonic()-t < 12 and not (OUT/("AIMB-REPORT-"+timed+".json")).exists())
        stage = "held replay"
        require(supervisor(ROOT, timed, "CI_DELAY") == ("HOLD", None, False))
        with FINAL.open("x",encoding="ascii") as f:
            f.write(TEXT)
        return 0
    except Exception as error:
        # Stage and error class only: no personal data, inherited environment, path, or raw traceback.
        with HOLD.open("x",encoding="ascii") as f:
            native = getattr(error, "winerror", None)
            detail = (" " + file_check) if file_check else ""
            number = (" Win32=" + str(native)) if isinstance(native, int) and 0 <= native <= 65535 else ""
            f.write(stage + detail + ": " + type(error).__name__ + number)
        return 20

if __name__ == "__main__":
    sys.exit(main())
