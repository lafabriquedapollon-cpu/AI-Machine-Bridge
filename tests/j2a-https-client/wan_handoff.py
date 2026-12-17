"""One-use encrypted owner handoff for synthetic WAN test, never a machine endpoint."""
import base64, concurrent.futures, hashlib, http.client, json, os, re, secrets, ssl, time, urllib.request
from urllib.parse import urlsplit
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ed25519, rsa, padding
from checkpoint_client import CheckpointClient, Hold, encode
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
def main():
    deadline=time.monotonic()+360
    key=ed25519.Ed25519PrivateKey.generate()
    transport=rsa.generate_private_key(public_exponent=65537,key_size=3072)
    tx="fixture-"+secrets.token_hex(16)
    pub=key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw).hex()
    transport_pub=b64(transport.public_key().public_bytes(serialization.Encoding.DER,serialization.PublicFormat.SubjectPublicKeyInfo))
    post("hello",{"tx":tx,"pub":pub,"tag":TAG,"run":RUN,"sha":SHA},transport_pub)
    print("WAN_HANDOFF_HELLO_SENT",flush=True)
    cfg=receive("open",transport,tx,deadline);origin=cfg["origin"]
    status,body,nonce=raw(origin,tx,key,"read",None)
    assert status==503 and body=={"nonce":nonce,"value":"HOLD_checkpoint"}
    wrong=ed25519.Ed25519PrivateKey.generate()
    assert raw(origin,tx,wrong,"read",None)[0]==401
    assert raw(origin,tx,key,"read",None,timestamp=int(time.time())-120)[0]==401
    assert raw(origin,tx+"-other",key,"read",None)[0]==401
    post("missing",{"tag":TAG,"run":RUN,"tx":tx,"missing":503,"wrong_key":401,"expired":401,"wrong_tx":401})
    print("WAN_MISSING_AND_AUTH_PASS",flush=True)
    receive("seeded",transport,tx,deadline)
    c=CheckpointClient(origin,tx,key)
    initial={"transaction":tx,"count":0,"tip":"0"*64}
    assert c.read()==initial
    choices=[{"transaction":tx,"count":1,"tip":hashlib.sha256(x).hexdigest()} for x in (b"fixture-a",b"fixture-b")]
    def attempt(v):
        try:return ("ok",c.advance(initial,v))
        except Hold as exc:
            if str(exc)=="remote HOLD HTTP 409":return ("conflict",None)
            raise
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:result=list(pool.map(attempt,choices))
    assert sorted(x[0] for x in result)==["conflict","ok"]
    winner=next(x[1] for x in result if x[0]=="ok")
    assert c.read()==winner
    assert raw(origin,tx,key,"advance",{"old":initial,"next":winner})[0]==409
    assert raw(origin,tx,key,"advance",{"old":winner,"next":{**winner,"count":3}})[0]==400
    assert raw(origin,tx,key,"reset",None)[0]==404
    post("done",{"tag":TAG,"run":RUN,"tx":tx,"count":1,"tip":winner["tip"],"concurrent":"1/2","stale":409,"skip":400,"reset":404})
    print("J2A_WAN_FIXTURE_PASS; TLS verified, missing/auth, CAS race 1/2, stale/skip/reset rejected; independent custody not proven",flush=True)
if __name__=="__main__":
    try:main()
    except Exception as exc:
        print("WAN_HOLD_"+type(exc).__name__,flush=True)
        raise SystemExit(1)
