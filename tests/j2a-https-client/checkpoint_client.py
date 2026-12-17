"""Fail-closed synchronous checkpoint client; qualification candidate only."""
import http.client
import json
import re
import secrets
import ssl
import time
from urllib.parse import urlsplit
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

class Hold(RuntimeError):
    pass

def encode(v):
    return json.dumps(v, ensure_ascii=True, separators=(",", ":"), allow_nan=False).encode("ascii")

def no_duplicates(pairs):
    d = {}
    for k, v in pairs:
        if k in d:
            raise Hold("duplicate response key")
        d[k] = v
    return d

def valid(v, tx):
    return (type(v) is dict and set(v) == {"transaction", "count", "tip"}
            and v["transaction"] == tx and type(v["count"]) is int
            and 0 <= v["count"] <= 9007199254740991
            and isinstance(v["tip"], str) and re.fullmatch(r"[0-9a-f]{64}", v["tip"])
            and (v["count"] != 0 or v["tip"] == "0"*64))

class CheckpointClient:
    def __init__(self, origin, tx, key, *, context=None, timeout=8):
        u = urlsplit(origin)
        if (u.scheme != "https" or not u.hostname or u.username or u.password
                or u.path not in ("", "/") or u.query or u.fragment):
            raise Hold("invalid HTTPS origin")
        if not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", tx):
            raise Hold("invalid transaction")
        if not isinstance(key, Ed25519PrivateKey):
            raise Hold("invalid key")
        self.host, self.port = u.hostname, u.port or 443
        self.tx, self.key, self.timeout = tx, key, timeout
        self.context = context or ssl.create_default_context()
        if self.context.verify_mode != ssl.CERT_REQUIRED or not self.context.check_hostname:
            raise Hold("unverified TLS prohibited")
        self.context.minimum_version = ssl.TLSVersion.TLSv1_2

    def _call(self, operation, value):
        nonce = secrets.token_hex(32)
        ts = int(time.time())
        msg = ["AIMB-CHECKPOINT-V1", self.tx, operation, ts, nonce, value]
        payload = {"nonce":nonce, "operation":operation,
                   "signature":self.key.sign(encode(msg)).hex(),
                   "timestamp":ts, "transaction":self.tx, "value":value}
        conn = None
        started = time.monotonic()
        try:
            conn = http.client.HTTPSConnection(self.host, self.port, context=self.context, timeout=self.timeout)
            conn.request("POST", "/"+operation, body=encode(payload),
                         headers={"Content-Type":"application/json","Cache-Control":"no-store","Accept":"application/json"})
            r = conn.getresponse()
            if r.status != 200:
                raise Hold("remote HOLD HTTP "+str(r.status))
            if "no-store" not in (r.getheader("Cache-Control") or "").lower():
                raise Hold("cache policy missing")
            if (r.getheader("Age") not in (None, "0")
                    or (r.getheader("CF-Cache-Status") or "").upper() in ("HIT","STALE","UPDATING","REVALIDATED")):
                raise Hold("cached response prohibited")
            if (r.getheader("Content-Type") or "").split(";")[0].strip().lower() != "application/json":
                raise Hold("invalid response type")
            data = r.read(4097)
            if len(data)>4096 or time.monotonic()-started>self.timeout:
                raise Hold("response size/deadline")
            obj = json.loads(data.decode("utf-8"), object_pairs_hook=no_duplicates)
            if type(obj) is not dict or set(obj)!={"nonce","value"} or obj["nonce"]!=nonce or not valid(obj["value"],self.tx):
                raise Hold("invalid response/nonce")
            return obj["value"]
        except Hold:
            raise
        except Exception as exc:
            raise Hold("transport or response invalid; no retry") from exc
        finally:
            if conn is not None:
                conn.close()

    def read(self):
        return self._call("read", None)

    def advance(self, old, new):
        if (not valid(old,self.tx) or not valid(new,self.tx)
                or new["count"]!=old["count"]+1 or new["tip"]==old["tip"]):
            raise Hold("invalid transition")
        # Fixed canonical key order, compatible with JSON.stringify.
        old = {k:old[k] for k in ("transaction","count","tip")}
        new = {k:new[k] for k in ("transaction","count","tip")}
        result = self._call("advance", {"old":old,"next":new})
        if result != new:
            raise Hold("CAS readback mismatch")
        return result
