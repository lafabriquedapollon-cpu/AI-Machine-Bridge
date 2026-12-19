"""Hosted-only differential probe. No ACL write and no change to the fixed test oracle."""
import ctypes
from ctypes import wintypes
import os
from pathlib import Path
import sys
import tempfile

ROOT = Path(os.path.abspath(__file__)).parent
OUT = ROOT / "approved-report"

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

def summary(error):
    number = getattr(error,"errno",None)
    native = getattr(error,"winerror",None)
    return " errno=" + (str(number) if isinstance(number,int) else "NA") + " winerror=" + (str(native) if isinstance(native,int) else "NA")

def main():
    if os.environ.get("GITHUB_ACTIONS")!="true" or os.environ.get("RUNNER_ENVIRONMENT")!="github-hosted":
        return 2
    verify_boundary()
    expected=b"aimb-offline-scratch-fixture"
    a=OUT/"direct-probe.txt"
    with a.open("xb") as f:
        f.write(expected)
    if a.read_bytes()!=expected:
        return 2
    a.unlink()
    tracker=tempfile.TemporaryDirectory(prefix="synthetic-child-",dir=OUT)
    sub=Path(tracker.name)
    with (OUT/"temporary-child-name.txt").open("x",encoding="ascii") as f:
        f.write(sub.name)
    try:
        child=(sub/"nested-probe.txt").open("xb")
    except PermissionError as error:
        write="DENIED"+summary(error)
    else:
        with child:
            child.write(expected)
        if (sub/"nested-probe.txt").read_bytes()!=expected:
            return 2
        write="ALLOWED"
    try:
        tracker.cleanup()
    except PermissionError as error:
        clean="DENIED"+summary(error)
    else:
        clean="ALLOWED"
    with (OUT/"scratch-comparison.txt").open("x",encoding="ascii") as f:
        f.write("Synthetic sibling read denied; token standard AppContainer\n")
        f.write("Direct LAB create read remove PASS\n")
        f.write("TemporaryDirectory created\n")
        f.write("TemporaryDirectory child file create "+write+"\n")
        f.write("TemporaryDirectory own cleanup "+clean+"\n")
    return 0

if __name__=="__main__":
    sys.exit(main())
