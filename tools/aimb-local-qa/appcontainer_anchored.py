"""Separate CI-only proof of a handle-bound fixed diagnostic, never an installed action."""
import contextlib, ctypes
from ctypes import wintypes
import hashlib, io, msvcrt, os, re, sys, tempfile, types, unittest
from pathlib import Path

ROOT = Path(os.path.abspath(__file__)).parent
OUT = ROOT / "approved-report"
DIRS = (".", "tests", "tests/j2a-checkpoint-review", "tests/j2a-native-review")
MODULES = {
    "transaction": "tests/j2a-native-review/transaction.py",
    "checkpoint_store": "tests/j2a-checkpoint-review/checkpoint_store.py",
    "review_guards": "tests/j2a-checkpoint-review/review_guards.py",
    "test_checkpoint_store": "tests/j2a-checkpoint-review/test_checkpoint_store.py",
    "test_transaction": "tests/j2a-native-review/test_transaction.py",
}
PASS = "APPCONTAINER ANCHORED PYTHON PASS: standard token; root and files matched; 19/19 fixed tests"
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

class FILE_ID_INFO(ctypes.Structure):
    _fields_ = [("volume", ctypes.c_uint64), ("identifier", ctypes.c_ubyte * 16)]

class FILE_ATTRIBUTE_TAG_INFO(ctypes.Structure):
    _fields_ = [("attributes", wintypes.DWORD), ("tag", wintypes.DWORD)]

def native_functions():
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.CreateFileW.argtypes = (wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p,
                             wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE)
    k.CreateFileW.restype = wintypes.HANDLE
    k.CloseHandle.argtypes = (wintypes.HANDLE,)
    k.GetFileInformationByHandleEx.argtypes = (wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD)
    return k

def held(k, stack, relative, is_directory):
    allowed = set(DIRS) | set(FIXTURE_SHA256) | {"anchor-identities.tsv"}
    if relative not in allowed:
        raise RuntimeError("only predeclared object names")
    path = ROOT if relative == "." else ROOT / relative
    h = k.CreateFileW(str(path), 0x80000000, 1, None, 3, 0x02200000, None)
    if h in (None, ctypes.c_void_p(-1).value):
        raise ctypes.WinError(ctypes.get_last_error())
    attrs = FILE_ATTRIBUTE_TAG_INFO()
    identity = FILE_ID_INFO()
    try:
        if not k.GetFileInformationByHandleEx(h, 9, ctypes.byref(attrs), ctypes.sizeof(attrs)):
            raise ctypes.WinError(ctypes.get_last_error())
        if attrs.attributes & 1024 or bool(attrs.attributes & 16) != is_directory:
            raise RuntimeError("point important de réanalyse ou type inattendu")
        if not k.GetFileInformationByHandleEx(h, 18, ctypes.byref(identity), ctypes.sizeof(identity)):
            raise ctypes.WinError(ctypes.get_last_error())
        proof = f"{identity.volume:016x}:{bytes(identity.identifier).hex()}"
        if is_directory:
            stack.callback(k.CloseHandle, h)
            return proof, None
        fd = msvcrt.open_osfhandle(h, os.O_RDONLY | os.O_BINARY)
    except BaseException:
        k.CloseHandle(h)
        raise
    # Ownership is transferred to the fd; validation and bytes refer to this exact open file.
    read = stack.enter_context(os.fdopen(fd, "rb"))
    return proof, read

class PhaseResult(unittest.TextTestResult):
    """Same unittest result, plus a tiny allowlisted traceback classification."""
    phases = {"_callSetUp": "setup", "_callTestMethod": "body",
              "_callTearDown": "teardown", "_callCleanup": "cleanup"}
    known = {
        ("test_checkpoint_store.py", "setUp"): "fixture setup",
        ("checkpoint_store.py", "provision_fixture"): "database provision",
        ("checkpoint_store.py", "connect"): "database connect",
        ("checkpoint_store.py", "_regular"): "database verify",
        ("review_guards.py", "__init__"): "journal setup",
        ("tempfile.py", "mkdtemp"): "temporary directory create",
        ("tempfile.py", "cleanup"): "temporary directory cleanup",
        ("tempfile.py", "_rmtree"): "temporary tree cleanup",
        ("tempfile.py", "_resetperms"): "temporary cleanup access reset",
        ("tempfile.py", "_dont_follow_symlinks"): "temporary cleanup safe chmod",
        ("shutil.py", "rmtree"): "tree remove",
        ("shutil.py", "_rmtree_unsafe"): "tree remove",
        ("shutil.py", "_rmtree_safe_fd"): "tree remove",
        ("pathlib.py", "open"): "file open",
        ("pathlib.py", "lstat"): "file metadata",
        ("pathlib.py", "resolve"): "path resolve",
    }

    def __init__(self, *args, **kwargs):
        super().__init__(*args, **kwargs)
        self.safe_errors = []

    def observe(self, info):
        exception, error, trace = info
        safe_name = exception.__name__
        if re.fullmatch(r"[A-Za-z][A-Za-z0-9]{0,31}", safe_name) is None:
            safe_name = "OtherError"
        phase = "unknown"
        frames = []
        while trace is not None:
            code = trace.tb_frame.f_code
            base = Path(code.co_filename).name
            if base == "case.py" and code.co_name in self.phases:
                phase = self.phases[code.co_name]
            label = self.known.get((base, code.co_name))
            if label:
                frames.append(label + " line=" + str(trace.tb_lineno))
            trace = trace.tb_next
        e = " ".join(key + "=" + str(value) for key in ("errno", "winerror")
                     if isinstance((value := getattr(error, key, None)), int) and 0 <= value <=65535)
        self.safe_errors.append((phase, safe_name + " " + e + " " + " ".join(frames[-2:])))

    def addError(self, test, info):
        self.observe(info)
        super().addError(test, info)

    def addFailure(self, test, info):
        self.observe(info)
        super().addFailure(test, info)

def main():
    stage = "AppContainer standard token"
    try:
        verify_boundary()
        if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
            raise RuntimeError("hosted CI fixture only")
        stage = "LAB attestation"
        k = native_functions()
        with contextlib.ExitStack() as stack:
            _, anchor = held(k, stack, "anchor-identities.tsv", False)
            block = anchor.read(4097)
            if len(block)>4096:
                raise RuntimeError("oversized root attestation")
            rows = [line.split("\t") for line in block.decode("ascii").splitlines()]
            if any(len(row)!=2 or re.fullmatch("[0-9a-f]{16}:[0-9a-f]{32}",row[1]) is None for row in rows):
                raise RuntimeError("invalid attestation")
            expected = dict(rows)
            if len(rows)!=len(expected) or set(expected)!=(set(DIRS)|set(FIXTURE_SHA256)):
                raise RuntimeError("wrong attested objects")
            for i, relative in enumerate(DIRS, 1):
                stage = "LAB directory identity " + str(i)
                proof, _ = held(k, stack, relative, True)
                if proof!=expected[relative]:
                    raise RuntimeError("LAB directory identity mismatch")
            frozen = {}
            for i, (relative, digest) in enumerate(FIXTURE_SHA256.items(), 1):
                stage = "exact fixture handle and hash " + str(i)
                proof, file = held(k, stack, relative, False)
                if proof!=expected[relative]:
                    raise RuntimeError("fixture object identity mismatch")
                raw=file.read((128*1024)+1)
                if len(raw)>128*1024 or hashlib.sha256(raw.replace(b"\r\n",b"\n")).hexdigest()!=digest:
                    raise RuntimeError("fixture fingerprint mismatch")
                frozen[relative]=raw
            stage = "load exact bytes from matching held objects"
            for name, relative in MODULES.items():
                module=types.ModuleType(name)
                module.__file__=str(ROOT/relative)
                sys.modules[name]=module
                exec(compile(frozen[relative],module.__file__,"exec"),module.__dict__)
            tempfile.tempdir=str(OUT)
            for name in ("test_checkpoint_store","test_transaction"):
                stage = "exact fixed suite " + ("checkpoint" if name=="test_checkpoint_store" else "transaction")
                loader=unittest.TestLoader()
                suite=loader.loadTestsFromModule(sys.modules[name])
                ids=tuple(sorted(t.id() for group in suite for t in group))
                suite_label = "checkpoint" if name == "test_checkpoint_store" else "transaction"
                stage = (suite_label + " inventory expected=" + str(len(expected_ids[name])) +
                         " loaded=" + str(len(ids)) + " loader errors=" + str(len(loader.errors)))
                if loader.errors or ids!=expected_ids[name]:
                    raise RuntimeError("unexpected inventory")
                result=unittest.TextTestRunner(stream=io.StringIO(),verbosity=0,resultclass=PhaseResult).run(suite)
                if not result.wasSuccessful() or result.testsRun!=len(ids) or result.skipped or result.expectedFailures or result.unexpectedSuccesses:
                    cases = result.errors + result.failures + result.expectedFailures
                    exception = "unclassified"
                    win32 = ""
                    if cases:
                        trace = cases[0][1]
                        names = re.findall(r"(?m)^([A-Za-z][A-Za-z0-9_.]{0,63}):", trace)
                        if names:
                            short = names[-1].split(".")[-1]
                            if re.fullmatch(r"[A-Za-z][A-Za-z0-9]{0,63}", short):
                                exception = short
                        native = re.findall(r"\[WinError ([0-9]{1,5})\]", trace)
                        if native:
                            win32 = " Win32=" + native[-1]
                    stage = (suite_label + " execution loaded=" + str(len(ids)) + " run=" + str(result.testsRun) +
                             " errors=" + str(len(result.errors)) + " failures=" + str(len(result.failures)) +
                             " skipped=" + str(len(result.skipped)) + " first=" + exception + win32)
                    phase_totals = {key: sum(1 for phase,_ in result.safe_errors if phase==key)
                                    for key in ("setup","body","teardown","cleanup","unknown")}
                    info = [stage, "Phase counts " + " ".join(k+"="+str(v) for k,v in phase_totals.items())]
                    for phase in phase_totals:
                        first = next((message for recorded,message in result.safe_errors if recorded==phase),None)
                        if first:
                            info.append("First " + phase + " " + first.strip())
                    with (OUT/"synthetic-phases.txt").open("x",encoding="ascii") as diag:
                        diag.write("\n".join(info)+"\n")
                    raise RuntimeError("fixed suite did not pass")
            stage = "approve synthetic proof"
            with (OUT/"synthetic-proof.txt").open("x",encoding="ascii") as out:
                out.write(PASS)
        return 0
    except Exception as error:
        native=getattr(error,"winerror",None)
        number=" Win32="+str(native) if isinstance(native,int) and 0<=native<=65535 else ""
        with (OUT/"synthetic-hold.txt").open("x",encoding="ascii") as out:
            out.write(stage+": "+type(error).__name__+number)
        return 20

if __name__ == "__main__":
    sys.exit(main())
