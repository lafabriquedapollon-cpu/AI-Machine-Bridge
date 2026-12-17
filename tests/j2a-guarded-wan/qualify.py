"""One-use encrypted owner handoff for synthetic WAN test, never a machine endpoint."""
import base64, concurrent.futures, hashlib, http.client, json, os, re, secrets, ssl, time, urllib.request
from urllib.parse import urlsplit
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ed25519, rsa, padding
import sys, tempfile
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
for d in ("j2a-native-review","j2a-checkpoint-review","j2a-https-client"):
    sys.path.insert(0,str(ROOT/d))
from checkpoint_client import CheckpointClient, Hold, encode
from transaction import Journal, Hold as NativeHold
from review_guards import GuardedJournal, LocalLock
if os.name!="nt" or os.environ.get("RUNNER_ENVIRONMENT")!="github-hosted" or os.environ.get("GITHUB_ACTIONS")!="true":
    raise SystemExit("hosted Windows fixture only")
TAG=os.environ["QUAL_TAG"]
ISSUE=int(os.environ["QUAL_ISSUE"])
RUN=os.environ["GITHUB_RUN_ID"]
ATTEMPT=os.environ["GITHUB_RUN_ATTEMPT"]
SHA=os.environ["GITHUB_SHA"]
REPO=os.environ["GITHUB_REPOSITORY"]
TOKEN=os.environ["GH_TOKEN"]
OWNER=serialization.load_der_public_key(base64.b64decode(os.environ["QUAL_OWNER_PUB"],validate=True))
OAEP=padding.OAEP(mgf=padding.MGF1(hashes.SHA256()),algorithm=hashes.SHA256(),label=None)
PSS=padding.PSS(mgf=padding.MGF1(hashes.SHA256()),salt_length=32)
api="https://api.github.com/repos/"+REPO+"/issues/"+str(ISSUE)+"/comments"
def b64(x):return base64.b64encode(x).decode("ascii")
def un64(x):return base64.b64decode(x,validate=True)
def gh(method,body=None):
    r=urllib.request.Request(api,data=None if body is None else encode(body),method=method,headers={"Authorization":"Bearer "+TOKEN,"Accept":"application/vnd.github+json","X-GitHub-Api-Version":"2022-11-28","User-Agent":"AIMB-WAN-Fixture","Content-Type":"application/json"})
    with urllib.request.urlopen(r,timeout=10) as f:return json.load(f)
def post(phase, obj, transport=None):
    envelope={"tag":TAG,"phase":phase,"run":RUN,"attempt":ATTEMPT,"cipher":b64(OWNER.encrypt(encode(obj),OAEP))}
    if transport is not None:envelope["transport"]=transport
    gh("POST",{"body":json.dumps(envelope,separators=(",",":"))})
def receive(phase,key,tx,deadline):
    while time.monotonic()<deadline:
        for c in gh("GET"):
            try:
                e=json.loads(c["body"])
                if e.get("tag")!=TAG or e.get("phase")!=phase or e.get("run")!=RUN or e.get("attempt")!=ATTEMPT:continue
                cipher=un64(e["cipher"])
                OWNER.verify(un64(e["sig"]),cipher,PSS,hashes.SHA256())
                v=json.loads(key.decrypt(cipher,OAEP))
                if v["phase"]!=phase or v["tag"]!=TAG or v["run"]!=RUN or v["tx"]!=tx or not int(time.time())<v["expires"]<=int(time.time())+300:continue
                return v
            except Exception:continue
        time.sleep(4)
    raise Hold("owner handoff timed out")
def raw(origin,tx,key,op,value,*,timestamp=None):
    u=urlsplit(origin)
    if u.scheme!="https" or not u.hostname or not u.hostname.endswith(".workers.dev") or u.port not in (None,443) or u.path not in ("","/") or u.query or u.fragment or u.username:raise Hold("origin")
    ts=int(time.time()) if timestamp is None else timestamp
    nonce=secrets.token_hex(32)
    payload={"nonce":nonce,"operation":op,"signature":key.sign(encode(["AIMB-CHECKPOINT-V1",tx,op,ts,nonce,value])).hex(),"timestamp":ts,"transaction":tx,"value":value}
    ctx=ssl.create_default_context();ctx.minimum_version=ssl.TLSVersion.TLSv1_2
    c=http.client.HTTPSConnection(u.hostname,443,context=ctx,timeout=8)
    try:
        c.request("POST","/"+op,body=encode(payload),headers={"Content-Type":"application/json","Cache-Control":"no-store"})
        r=c.getresponse();status=r.status
        if "no-store" not in (r.getheader("Cache-Control") or "").lower():raise Hold("cache")
        data=json.loads(r.read(4097))
        return status,data,nonce
    finally:c.close()
class Adapter:
    """Translate the qualified transport's HOLD into the exact journal contract."""
    def __init__(self, client):
        self.client=client
    def read(self):
        try:return self.client.read()
        except Hold as exc:raise NativeHold("checkpoint transport HOLD") from exc
    def advance(self,old,new):
        try:return self.client.advance(old,new)
        except Hold as exc:raise NativeHold("checkpoint CAS HOLD") from exc

class BeforeAdvanceFailure:
    def __init__(self, cp):self.cp=cp
    def read(self):return self.cp.read()
    def advance(self,old,new):raise NativeHold("fixture interruption before remote CAS")

def expect_hold(fn):
    try:fn()
    except NativeHold:return
    raise AssertionError("native HOLD expected")

def main():
    deadline=time.monotonic()+360
    key=ed25519.Ed25519PrivateKey.generate()
    transport=rsa.generate_private_key(public_exponent=65537,key_size=3072)
    tx="fixture-gj-"+secrets.token_hex(16)
    pub=key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw).hex()
    transport_pub=b64(transport.public_key().public_bytes(serialization.Encoding.DER,serialization.PublicFormat.SubjectPublicKeyInfo))
    post("hello",{"tx":tx,"pub":pub,"tag":TAG,"run":RUN,"sha":SHA},transport_pub)
    print("GJ_WAN_HELLO_SENT",flush=True)
    cfg=receive("open",transport,tx,deadline);origin=cfg["origin"]
    cp=Adapter(CheckpointClient(origin,tx,key))
    with tempfile.TemporaryDirectory(prefix="aimb-gj-") as d:
        p=Path(d);lock=p/"journal.lock";lock.write_bytes(b"0")
        live=p/"live.jsonl"
        with LocalLock(lock):
            expect_hold(lambda:GuardedJournal(live,cp,tx,create=True))
            assert live.read_bytes()==b""
            post("missing",{"tag":TAG,"run":RUN,"tx":tx,"hold":True})
            print("GJ_MISSING_NATIVE_HOLD",flush=True)
            receive("seeded",transport,tx,deadline)
            g=GuardedJournal(live,cp,tx)
            assert g.value()=={"transaction":tx,"count":0,"tip":"0"*64}
            g.add("FIXTURE_A",marker="inert")
            old=live.read_bytes()
            g.add("FIXTURE_B",marker="inert")
            current=live.read_bytes();want=g.value()
            assert want["count"]==2 and cp.read()==want
            assert GuardedJournal(live,cp,tx).value()==want
            stale=p/"stale.jsonl";stale.write_bytes(old)
            assert len(Journal(stale).records)==1
            expect_hold(lambda:GuardedJournal(stale,cp,tx))
            assert stale.read_bytes()==old and cp.read()==want
            ahead=p/"ahead.jsonl";ahead.write_bytes(current)
            interrupted=GuardedJournal(ahead,BeforeAdvanceFailure(cp),tx)
            expect_hold(lambda:interrupted.add("FIXTURE_INTERRUPTED"))
            assert len(Journal(ahead).records)==3 and cp.read()==want
            ahead_bytes=ahead.read_bytes()
            expect_hold(lambda:GuardedJournal(ahead,cp,tx))
            assert ahead.read_bytes()==ahead_bytes
            wrong=Adapter(CheckpointClient(origin,tx,ed25519.Ed25519PrivateKey.generate()))
            expect_hold(lambda:GuardedJournal(live,wrong,tx))
            assert live.read_bytes()==current and cp.read()==want
            assert GuardedJournal(live,cp,tx).value()==want
    post("done",{"tag":TAG,"run":RUN,"tx":tx,"count":want["count"],"tip":want["tip"],"old":True,"ahead":True,"wrong":True})
    print("J2A_GUARDED_JOURNAL_WAN_PASS; exact guard, native HOLD, stale valid chain rejected, interrupted local append rejected on reopen, wrong key HOLD, remote tip unchanged; fixture only",flush=True)
if __name__=="__main__":
    try:main()
    except Exception as exc:
        print("GJ_WAN_HOLD_"+type(exc).__name__,flush=True)
        raise SystemExit(1)
