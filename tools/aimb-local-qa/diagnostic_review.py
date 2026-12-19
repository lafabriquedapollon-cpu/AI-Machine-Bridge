"""Review-only AIMB local offline diagnostic; no remote or scheduled entry point."""
import contextlib
import ctypes
import datetime as dt
import hashlib
import importlib
import io
import json
import os
from pathlib import Path
import sqlite3
import stat
import subprocess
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


def workflow_host():
    return (sys.platform == "win32" and os.environ.get("GITHUB_ACTIONS") == "true"
            and os.environ.get("RUNNER_ENVIRONMENT") == "github-hosted")

BOOTSTRAP = ("import runpy,sys; "
             "runpy.run_path('tools/aimb-local-qa/diagnostic_review.py')"
             "['_fixed_worker'](sys.argv[1])")
# The only injected behavior is a fixed, disposable CI timeout fixture.
CI_DELAY = ("import time; "
            "print('{\"test_checkpoint_store\":8,\"test_transaction\":11}',flush=True); "
            "time.sleep(60)")
COUNTS = {"test_checkpoint_store": 8, "test_transaction": 11}
LOCAL_LIMIT_SECONDS = 300
CI_TIMEOUT_SECONDS = 3

def _fixed_worker(mode):
    script = Path(os.path.abspath(__file__))
    root = script.parents[2]
    out = root / "approved-report"
    safe_path(script, root)
    safe_path(out, root)
    if mode == "CI_CLEAN":
        if not workflow_host():
            raise ValueError("CI probe is not available here")
    elif mode == "LOCAL":
        if REVIEW_ONLY or root.name != LOCKED_ROOT_NAME or not standard_windows_token():
            raise ValueError("disabled or ineligible fixed worker")
        read_local_request(out, root)
    else:
        raise ValueError("unknown fixed worker mode")
    verify_fixture(root)
    print(json.dumps(run_fixed(root, out), separators=(",", ":")))

def ledger_update(db, key, operation, receipt=None):
    with contextlib.closing(sqlite3.connect(db, isolation_level=None, timeout=5)) as conn:
        conn.execute("""CREATE TABLE IF NOT EXISTS journal(
            request TEXT PRIMARY KEY, state TEXT NOT NULL CHECK(state IN ('ACTIVE','COMPLETE','HOLD')),
            receipt BLOB, CHECK((state='COMPLETE' AND receipt IS NOT NULL) OR
                         (state!='COMPLETE' AND receipt IS NULL)))""")
        conn.execute("BEGIN IMMEDIATE")
        row = conn.execute("SELECT state, receipt FROM journal WHERE request=?", (key,)).fetchone()
        if operation == "claim":
            if row is None:
                conn.execute("INSERT INTO journal VALUES (?, 'ACTIVE', NULL)", (key,))
                answer = ("START", None)
            else:
                answer = row
        elif operation == "hold" and row == ("ACTIVE", None):
            conn.execute("UPDATE journal SET state='HOLD' WHERE request=?", (key,))
            answer = ("HOLD", None)
        elif operation == "finish" and row == ("ACTIVE", None) and isinstance(receipt, bytes):
            conn.execute("UPDATE journal SET state='COMPLETE', receipt=? WHERE request=?", (receipt, key))
            answer = ("COMPLETE", receipt)
        else:
            raise ValueError("state transition refused")
        conn.commit()
        return answer

def _supervise(root, key, mode):
    # Internal fixed recipes only. No entry point accepts a command or a path.
    script = Path(os.path.abspath(__file__))
    out = root / "approved-report"
    if root != script.parents[2] or script != root.joinpath(*SCRIPT_COMPONENTS):
        raise ValueError("unexpected recipe root")
    safe_path(script, root)
    safe_path(out, root)
    if not out.is_dir():
        raise ValueError("approved report directory unavailable")
    if not isinstance(key, str) or str(uuid.UUID(key, version=4)) != key:
        raise ValueError("invalid request ID")
    if mode == "LOCAL":
        if REVIEW_ONLY or mask_invalid_local(root, out, key):
            raise ValueError("local candidate not admitted")
    elif mode not in ("CI_CLEAN", "CI_DELAY") or not workflow_host():
        raise ValueError("synthetic fixture is not available here")
    db = out / "diagnostic-ledger.sqlite3"
    target = out / ("AIMB-REPORT-" + key + ".json")
    for node in (db, target):
        if os.path.lexists(node):
            safe_path(node, root)
            item = node.lstat()
            if not stat.S_ISREG(item.st_mode) or item.st_nlink != 1:
                raise ValueError("invalid local diagnostic file")
    state, cached = ledger_update(db, key, "claim")
    if state == "COMPLETE":
        if not isinstance(cached, bytes) or len(cached) > 8192 or not target.is_file():
            return "HOLD", None, False
        if target.stat().st_size != len(cached) or target.read_bytes() != cached:
            return "HOLD", None, False
        return "CACHED", cached, False
    if state != "START":
        return state, cached, False
    if os.path.lexists(target):
        ledger_update(db, key, "hold")
        return "HOLD", None, False

    payload = [sys.executable, "-I", "-B", "-c", BOOTSTRAP, mode]
    if mode == "CI_DELAY":
        payload = [sys.executable, "-I", "-B", "-c", CI_DELAY]
    try:
        child = subprocess.Popen(payload, cwd=root, stdin=subprocess.DEVNULL,
                                 stdout=subprocess.PIPE, stderr=subprocess.PIPE, shell=False)
    except OSError:
        ledger_update(db, key, "hold")
        return "HOLD", None, False
    try:
        stdout, stderr = child.communicate(timeout=CI_TIMEOUT_SECONDS if mode == "CI_DELAY" else LOCAL_LIMIT_SECONDS)
    except subprocess.TimeoutExpired:
        try:
            child.kill()  # This exact child handle; no process names or external process controls.
            child.communicate(timeout=8)
        finally:
            ledger_update(db, key, "hold")
        return "HOLD", None, True
    try:
        result = json.loads(stdout) if len(stdout) <= 256 else None
        if child.returncode != 0 or stderr or not isinstance(result, dict):
            raise ValueError("fixture result refused")
        if set(result) != set(COUNTS) or any(type(v) is not int for v in result.values()) or result != COUNTS:
            raise ValueError("test counts refused")
        if mode == "LOCAL" and read_local_request(out, root) != key:
            raise ValueError("approval expired or changed")
        receipt = {"action": ACTION, "request_id": key, "fixture": REVISION, "attempt": 1,
                   "scope": "LOCAL_LAB" if mode == "LOCAL" else "HOSTED_WINDOWS_CI",
                   "created_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
                   "verdict": "PASS", "counts": result}
        data = json.dumps(receipt, separators=(",", ":")).encode("utf-8")
        with target.open("xb") as f:
            f.write(data)
            f.flush()
            os.fsync(f.fileno())
        ledger_update(db, key, "finish", data)
        return "COMPLETE", data, True
    except (ValueError, TypeError, OSError):
        ledger_update(db, key, "hold")
        return "HOLD", None, True

def mask_invalid_local(root, out, key):
    return (root.name != LOCKED_ROOT_NAME or not standard_windows_token()
            or read_local_request(out, root) != key)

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
        state, content, _ = _supervise(root, key, "LOCAL")
        if state not in ("COMPLETE", "CACHED") or content is None:
            print("HOLD: attempt is active or uncertain; do not retry.")
            return 2
        print(("CACHED" if state == "CACHED" else "PASS") + " AIMB-REPORT-" + key + ".json " + hashlib.sha256(content).hexdigest())
        return 0
    except (ValueError, TypeError, KeyError, OSError, RuntimeError, ImportError):
        print("HOLD: LAB preflight or completion could not be verified. Do not retry automatically.")
        return 2

if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
