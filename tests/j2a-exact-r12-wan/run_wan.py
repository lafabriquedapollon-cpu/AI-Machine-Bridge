"""One-use encrypted control handoff; no private package content sent to GitHub issues."""
import base64, concurrent.futures, hashlib, http.client, json, os, re, secrets, ssl, time, urllib.request
from urllib.parse import urlsplit
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ed25519, rsa, padding
import sys
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
for d in ("j2a-native-review","j2a-checkpoint-review","j2a-journal-session","j2a-https-client"):
    sys.path.insert(0,str(ROOT/d))
from checkpoint_client import CheckpointClient, Hold, encode
from transaction import Hold as NativeHold
from review_guards import LocalLock
from session_guard import SessionJournal
if os.name!="nt" or os.environ.get("RUNNER_ENVIRONMENT")!="github-hosted" or os.environ.get("GITHUB_ACTIONS")!="true":
    raise SystemExit("hosted Windows fixture only")
TAG=os.environ["QUAL_TAG"]
ISSUE=int(os.environ["QUAL_ISSUE"])
RUN=os.environ["GITHUB_RUN_ID"]
ATTEMPT=os.environ["GITHUB_RUN_ATTEMPT"]
SHA=os.environ["GITHUB_SHA"]
REPO=os.environ["GITHUB_REPOSITORY"]
TOKEN=os.environ.pop("GH_TOKEN")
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
    def __init__(self, client):self.client=client
    def read(self):
        try:return self.client.read()
        except Hold as exc:raise NativeHold("checkpoint HOLD") from exc
    def advance(self,old,new):
        try:return self.client.advance(old,new)
        except Hold as exc:raise NativeHold("CAS HOLD") from exc

sys.path.insert(0,str(ROOT/"j2a-exact-r12-wan"))
from exact_fixture import package, run
def main():
    deadline=time.monotonic()+540
    payload,dep=package()
    key=ed25519.Ed25519PrivateKey.generate()
    transport=rsa.generate_private_key(public_exponent=65537,key_size=3072)
    tx="fixture-exact-wan-"+secrets.token_hex(12)
    pub=key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw).hex()
    transport_pub=b64(transport.public_key().public_bytes(serialization.Encoding.DER,serialization.PublicFormat.SubjectPublicKeyInfo))
    post("hello",{"tx":tx,"pub":pub,"tag":TAG,"run":RUN,"sha":SHA},transport_pub)
    print("EXACT_WAN_HELLO",flush=True)
    cfg=receive("open",transport,tx,deadline)
    origin=cfg["origin"]
    u=urlsplit(origin)
    if u.scheme!="https" or not u.hostname or not u.hostname.endswith(".workers.dev") or u.port not in (None,443) or u.path not in ("","/") or u.query or u.fragment or u.username:raise Hold("origin")
    cp=Adapter(CheckpointClient(origin,tx,key))
    try:cp.read()
    except NativeHold:pass
    else:raise AssertionError("missing checkpoint accepted")
    post("missing",{"tag":TAG,"run":RUN,"tx":tx,"hold":True})
    receive("seeded",transport,tx,deadline)
    assert cp.read()=={"transaction":tx,"count":0,"tip":"0"*64}
    result=run(payload,dep,cp,tx)
    assert result==cp.read() and result["count"]==30
    post("done",{"tag":TAG,"run":RUN,"tx":tx,"count":result["count"],"tip":result["tip"],"native":True})
    print("EXACT_R12_WAN_PASS; fixture only; historical baseline and administrative custody not certified",flush=True)
if __name__=="__main__":
    try:main()
    except Exception as exc:
        print("EXACT_R12_WAN_HOLD_"+type(exc).__name__,flush=True)
        sys.exit(1)
