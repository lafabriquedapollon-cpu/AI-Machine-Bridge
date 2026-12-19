"""Review-only AIMB local offline diagnostic; no remote or scheduled entry point."""
import ctypes
import datetime as dt
import hashlib
import importlib
import io
import json
import os
from pathlib import Path
import stat
import sys
import tempfile
import unittest
import uuid

REVIEW_ONLY = True
REVISION = "8a17e1fc6f2a38bce607994d7333547b91cfccf4"
ACTION = "AIMB_OFFLINE_WINDOWS_19"
LOCKED_ROOT_NAME = "AIMB-ONE-SHOT-LAB"
SCRIPT_COMPONENTS = ("tools", "aimb-local-qa", "diagnostic_review.py")
FIXTURE_SHA256 = {
    "tests/j2a-checkpoint-review/test_checkpoint_store.py": "6cfb80469f9da84c0d52897ab4d9a456dc83a83fc6a3d98acbfbe682b495e905",
    "tests/j2a-checkpoint-review/review_guards.py": "8f6c677c70ecfd2c96ebd642681725b04caea364ba1bc7f3c63f9618b963488a",
    "tests/j2a-checkpoint-review/checkpoint_store.py": "c90360589f1c33b2edf569c78f19e8bccfdf8e231a571e8128bc6f615d961afb",
    "tests/j2a-native-review/test_transaction.py": "f607eb74028088d4e3340eb1182500e0e5187af8e4eb1e56c075cb3d0f074782",
    "tests/j2a-native-review/transaction.py": "824325a3ede3eb975ba9fe9bb9a7b19e99978c718666c543f2afdb4d294a0ad2",
}
expected_ids = {
    "test_checkpoint_store": (
        "test_checkpoint_store.CheckpointTests.test_deleted_db",
        "test_checkpoint_store.CheckpointTests.test_lock",
        "test_checkpoint_store.CheckpointTests.test_no_reset",
        "test_checkpoint_store.CheckpointTests.test_nonmonotone",
        "test_checkpoint_store.CheckpointTests.test_reopen_disk",
        "test_checkpoint_store.CheckpointTests.test_stale_cas",
        "test_checkpoint_store.CheckpointTests.test_truncation",
        "test_checkpoint_store.CheckpointTests.test_wrong_transaction",
    ),
    "test_transaction": (
        "test_transaction.Tests.test_collision_before_disable",
        "test_transaction.Tests.test_complete",
        "test_transaction.Tests.test_identity_drift",
        "test_transaction.Tests.test_partial_module",
        "test_transaction.Tests.test_partial_script",
        "test_transaction.Tests.test_prefix_model",
        "test_transaction.Tests.test_replay_apply",
        "test_transaction.Tests.test_task_drift",
        "test_transaction.Tests.test_torn_journal",
        "test_transaction.Tests.test_unattributed_creation_gap",
        "test_transaction.Tests.test_unknown_script",
    ),
}

def safe_path(path, root):
    if path != root and root not in path.parents:
        raise ValueError("path outside LAB")
    for node in (path, *path.parents):
        attrs = node.lstat()
        if stat.S_ISLNK(attrs.st_mode) or getattr(attrs, "st_file_attributes", 0) & 1024:
            raise ValueError("linked path refused")

def verify_fixture(root):
    for rel, expected in FIXTURE_SHA256.items():
        f = root / rel
        safe_path(f, root)
        if not stat.S_ISREG(f.stat().st_mode):
            raise ValueError("not a regular fixture")
        if f.stat().st_size > 128 * 1024:
            raise ValueError("oversized fixture")
        digest = hashlib.sha256(f.read_bytes().replace(b"\r\n", b"\n")).hexdigest()
        if digest != expected:
            raise ValueError("fixture fingerprint mismatch")

def standard_windows_token():
    # A normal token only: deny elevated and split administrator tokens.
    if sys.platform != "win32":
        return False
    from ctypes import wintypes
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    a = ctypes.WinDLL("advapi32", use_last_error=True)
    k.GetCurrentProcess.restype = wintypes.HANDLE
    k.CloseHandle.argtypes = (wintypes.HANDLE,)
    a.OpenProcessToken.argtypes = (wintypes.HANDLE, wintypes.DWORD, ctypes.POINTER(wintypes.HANDLE))
    a.GetTokenInformation.argtypes = (wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD, ctypes.POINTER(wintypes.DWORD))
    token = wintypes.HANDLE()
    if not a.OpenProcessToken(k.GetCurrentProcess(), 8, ctypes.byref(token)):
        return False
    try:
        for field, expected in ((18, 1), (20, 0)):  # TokenElevationTypeDefault, not elevated
            value = wintypes.DWORD()
            size = wintypes.DWORD()
            if not a.GetTokenInformation(token, field, ctypes.byref(value), ctypes.sizeof(value), ctypes.byref(size)):
                return False
            if value.value != expected:
                return False
        return ctypes.windll.shell32.IsUserAnAdmin() == 0
    finally:
        k.CloseHandle(token)

def read_local_request(out, root):
    manifest = out / "approved-local-request.json"
    safe_path(manifest, root)
    if not stat.S_ISREG(manifest.stat().st_mode) or manifest.stat().st_size > 1024:
        raise ValueError("invalid local approval manifest")
    r = json.loads(manifest.read_text(encoding="utf-8"))
    if not isinstance(r, dict) or set(r) != {"action", "fixture", "candidate_sha256", "id", "expires_utc"}:
        raise ValueError("approval manifest has wrong fields")
    if (r["action"] != ACTION or r["fixture"] != REVISION or
            r["candidate_sha256"] != hashlib.sha256(Path(__file__).read_bytes()).hexdigest()):
        raise ValueError("approval not bound to this candidate")
    if not isinstance(r["id"], str) or str(uuid.UUID(r["id"], version=4)) != r["id"]:
        raise ValueError("invalid request ID")
    expires = dt.datetime.fromisoformat(r["expires_utc"])
    if expires.utcoffset() != dt.timedelta(0) or not 0 < (expires-dt.datetime.now(dt.timezone.utc)).total_seconds() <= 900:
        raise ValueError("approval window invalid")
    return r["id"]

def test_ids(suite):
    for t in suite:
        if isinstance(t, unittest.TestSuite):
            yield from test_ids(t)
        else:
            yield t.id()

def run_fixed(root, out):
    checkpoint = root / "tests" / "j2a-checkpoint-review"
    native = root / "tests" / "j2a-native-review"
    sys.path[:0] = [str(checkpoint), str(native)]
    tempfile.tempdir = str(out)
    counts = {}
    initial = Path.cwd()
    for folder, name in ((checkpoint, "test_checkpoint_store"), (native, "test_transaction")):
        os.chdir(folder)
        try:
            module = importlib.import_module(name)
            if Path(module.__file__) != folder / (name + ".py"):
                raise ValueError("wrong test module")
            loader = unittest.TestLoader()
            suite = loader.loadTestsFromModule(module)
            if loader.errors or tuple(sorted(test_ids(suite))) != expected_ids[name]:
                raise ValueError("wrong test inventory")
            res = unittest.TextTestRunner(stream=io.StringIO(), verbosity=0).run(suite)
            if not res.wasSuccessful() or res.skipped or res.expectedFailures or res.unexpectedSuccesses or res.testsRun != len(expected_ids[name]):
                raise RuntimeError("fixed tests did not fully pass")
            counts[name] = res.testsRun
        finally:
            os.chdir(initial)
    return counts

def main(args):
    if not args:
        print("REVIEW ONLY: no test, no file written.")
        return 0
    if args != ["--run-once"]:
        print("HOLD: only the fixed local inspection is available.")
        return 2
    if REVIEW_ONLY:
        print("HOLD: this reviewed candidate is disabled.")
        return 2
    if not sys.flags.isolated or not sys.dont_write_bytecode or not standard_windows_token():
        print("HOLD: requires isolated Python and a standard Windows account.")
        return 2
    script = Path(os.path.abspath(__file__))
    root = script.parents[2]
    out = root / "approved-report"
    try:
        if root.name != LOCKED_ROOT_NAME or script != root.joinpath(*SCRIPT_COMPONENTS):
            raise ValueError("LAB directory mismatch")
        safe_path(script, root)
        safe_path(out, root)
        if not out.is_dir():
            raise ValueError("approved report directory missing")
        verify_fixture(root)
        key = read_local_request(out, root)
        # Exclusive marker stays visible if interrupted. No automatic retry.
        marker = out / ("AIMB-STARTED-" + key)
        output = out / ("AIMB-REPORT-" + key + ".json")
        if marker.exists() or output.exists():
            print("HOLD: existing attempt or report; inspect it without rerunning.")
            return 2
        with marker.open("x", encoding="utf-8", newline="\n") as f:
            f.write("STARTED\n")
        counts = run_fixed(root, out)
        if marker.stat().st_mtime + 300 < dt.datetime.now().timestamp():
            raise ValueError("late result withheld")
        receipt = {"action": ACTION, "request_id": key, "fixture": REVISION, "attempt": 1,
                   "created_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
                   "verdict": "PASS", "counts": counts}
        content = json.dumps(receipt, separators=(",", ":")).encode("utf-8")
        fd = output.open("xb")
        with fd:
            fd.write(content)
            fd.flush()
            os.fsync(fd.fileno())
        print("PASS " + output.name + " " + hashlib.sha256(content).hexdigest())
        return 0
    except (ValueError, TypeError, KeyError, OSError, RuntimeError, ImportError):
        print("HOLD: LAB preflight or completion could not be verified. Do not retry automatically.")
        return 2

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
