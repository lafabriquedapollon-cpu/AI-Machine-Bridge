"""One-use encrypted owner handoff for synthetic WAN test, never a machine endpoint."""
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
    def __init__(self, client):self.client=client
    def read(self):
        try:return self.client.read()
        except Hold as exc:raise NativeHold("checkpoint HOLD") from exc
    def advance(self,old,new):
        try:return self.client.advance(old,new)
        except Hold as exc:raise NativeHold("CAS HOLD") from exc

import os, sys, tempfile, uuid, json, subprocess, time
from pathlib import Path
from transaction import Transaction, Journal, Hold as NativeHold, digest, require


def run(cp, tx):
    require(os.name=='nt' and os.environ.get('GITHUB_ACTIONS')=='true' and os.environ.get('RUNNER_ENVIRONMENT')=='github-hosted' and os.environ.get('RUNNER_OS')=='Windows','HOLD: disposable GitHub-hosted Windows runner only')
    from windows_backend import WindowsBackend, Handle, plain_path, normalize_task, PS
    runner=plain_path(Path(os.environ['RUNNER_TEMP']))
    name='AIMB-J2A-FIXTURE-'+uuid.uuid4().hex
    require(name.startswith('AIMB-J2A-FIXTURE-') and name!='AI-Machine-Bridge-Workspace','fixture name')
    root=Path(tempfile.mkdtemp(prefix='aimb-j2a-',dir=runner)); live=root/'live';live.mkdir()
    old=b'J2A inert baseline'; dep=b'J2A inert dependency'
    script='workspace-agent.ps1'; names=('AimbWorkspaceText.psm1','AimbWorkspaceRead.psm1','AimbWorkspaceDispatch.psm1','AimbWorkspaceCycle.psm1')
    payload={script:b'J2A inert candidate content',**{n:('J2A inert '+n).encode() for n in names}}
    (live/script).write_bytes(old);(live/'project-read.ps1').write_bytes(dep);(live/'config.json').write_bytes(b'{}');backup=root/'baseline.fixture';backup.write_bytes(old)
    def ps(code):
        return subprocess.run([str(PS),'-NoProfile','-NonInteractive','-Command',"$ErrorActionPreference='Stop'; [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);"+code],capture_output=True,encoding='utf-8',timeout=50,check=True).stdout.strip()
    # Only the random task name enters these commands; the action never reads the fixture files.
    base=f"$s=New-Object -ComObject Schedule.Service; $s.Connect(); $t=$s.GetFolder('\\').GetTask('{name}');"
    class FixtureBackend(WindowsBackend):
        def __init__(self):
            self.root=plain_path(live);self.backup=plain_path(backup);self.root_handle=Handle(self.root,dir=True,share=3)
            self.proof={'protected':{'project-read.ps1':{},'config.json':{}}}
        def status(self):
            return json.loads(ps(base+"[pscustomobject]@{enabled=[bool]$t.Enabled;instances=$t.GetInstances(0).Count;xml=$t.Xml}|ConvertTo-Json -Compress"))
        def is_quiet(self):
            s=self.status();return not s['enabled'] and s['instances']==0
        def disable_and_stop(self):
            ps(base+"$t.Enabled=$false;if($t.Enabled){throw 'disable failed'};if($t.GetInstances(0).Count -gt 0){$t.Stop(0)}")
            for _ in range(20):
                if self.is_quiet():return
                time.sleep(1)
            raise NativeHold('fixture not quiet')
        def restore_enabled(self,enabled):
            require(enabled and self.is_quiet(),'fixture not quiet');ps(base+"$t.Enabled=$true;if(-not $t.Enabled){throw 'enable failed'}")
    registered=False
    try:
        # Registration is for this one disposable task, not an existing task. No elevation.
        ps(f"$a=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -NonInteractive -Command Start-Sleep -Seconds 120'; $p=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited; $g=New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1) -RepetitionDuration (New-TimeSpan -Minutes 5); Register-ScheduledTask -TaskName '{name}' -Action $a -Principal $p -Trigger $g -Settings (New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 3)) | Out-Null")
        registered=True
        with FixtureBackend() as b:
            # Prove actual task activity before the suspension, not just an idle task.
            ps(f"Start-ScheduledTask -TaskName '{name}'")
            for _ in range(20):
                if b.status()['instances']>0: break
                time.sleep(1)
            require(b.status()['instances']>0,'fixture task did not start')
            baseline=b.observe(script);task=b.task_definition();protected=b.protected_snapshot();j=root/'journal.jsonl'
            # Restore an independent preimage before any baseline mutation.
            restored=root/'restored';restored.mkdir()
            import shutil
            restored_file=restored/script
            shutil.copy2(backup,restored_file)
            with Handle(restored_file) as rh:
                require(rh.read()==old and rh.security()==baseline['security'] and rh.attributes()==baseline['attrs'],'preimage metadata/bytes mismatch')
            require(b.observe(script)==baseline,'preimage proof mutated baseline')
            print('INTEGRATED_PREIMAGE_PASS (owner/group/DACL/attributes; SACL not observed)',flush=True)
            with j.open('xb') as jf:jf.flush();os.fsync(jf.fileno())
            lock=root/'journal.lock';lock.write_bytes(b'0')
            with LocalLock(lock), SessionJournal(j,cp,tx) as guard:
                t=Transaction(b,guard,old,payload,digest(dep));t.apply()
                require(guard.value()==cp.read(),'apply checkpoint mismatch')
                applied=guard.value()
                require(guard.events('CANDIDATE_VERIFIED_DISABLED'),'candidate not recorded')
            require(b.is_quiet() and b.task_definition()==task,'native scheduler drift')
            require(b.observe(script)['id']==baseline['id'],'native identity drift')
            require(b.protected_snapshot()==protected,'protected drift')
            print('PASS native apply and task quiescence',flush=True)
            # Reopen the journal before invoking rollback (not a simulated power failure).
            with LocalLock(lock), SessionJournal(j,cp,tx) as guard:
                require(guard.value()==applied,'reopen checkpoint mismatch')
                t=Transaction(b,guard,old,payload,digest(dep));t.rollback();t.release_baseline()
                final=guard.value();require(final==cp.read(),'rollback checkpoint mismatch')
                require(guard.events('BASELINE_RELEASED'),'baseline release missing')
                events=[r['event'] for r in guard.records]
                require(events.count('PREPARED')==1 and events.count('CANDIDATE_VERIFIED_DISABLED')==1 and events.count('BASELINE_RELEASED')==1,'event coverage mismatch')
                require(events.count('CREATED')==4 and events.count('DELETED')==4,'module event coverage mismatch')
            require(b.observe(script)==baseline and b.task_definition()==task and b.enabled(),'native rollback mismatch')
            require(all(b.absent(n) for n in names),'modules remain')
            print('PASS native rollback, exact same file object, task enabled restored',flush=True)
            print('INTEGRATED_NATIVE_WAN_PASS',flush=True)
            return final
    finally:
        if registered:
            ps(f"if((Get-ScheduledTask -TaskName '{name}').State -eq 'Running'){{Stop-ScheduledTask -TaskName '{name}'}};Unregister-ScheduledTask -TaskName '{name}' -Confirm:$false")
        # Only a freshly created fixture directory, never the live agent.
        import shutil
        shutil.rmtree(root)

def main():
    deadline=time.monotonic()+540
    key=ed25519.Ed25519PrivateKey.generate()
    transport=rsa.generate_private_key(public_exponent=65537,key_size=3072)
    tx="fixture-integrated-"+secrets.token_hex(12)
    pub=key.public_key().public_bytes(serialization.Encoding.Raw,serialization.PublicFormat.Raw).hex()
    transport_pub=b64(transport.public_key().public_bytes(serialization.Encoding.DER,serialization.PublicFormat.SubjectPublicKeyInfo))
    post("hello",{"tx":tx,"pub":pub,"tag":TAG,"run":RUN,"sha":SHA},transport_pub)
    print("INTEGRATED_HELLO",flush=True)
    cfg=receive("open",transport,tx,deadline);origin=cfg["origin"]
    cp=Adapter(CheckpointClient(origin,tx,key))
    try:cp.read()
    except NativeHold:pass
    else:raise AssertionError("missing checkpoint accepted")
    post("missing",{"tag":TAG,"run":RUN,"tx":tx,"hold":True})
    receive("seeded",transport,tx,deadline)
    assert cp.read()=={"transaction":tx,"count":0,"tip":"0"*64}
    result=run(cp,tx)
    assert result==cp.read()
    post("done",{"tag":TAG,"run":RUN,"tx":tx,"count":result["count"],"tip":result["tip"],"native":True})
    print("J2A_INTEGRATED_NATIVE_WAN_PASS; fixture only; SACL and administrative custody not certified",flush=True)
if __name__=="__main__":
    try:main()
    except Exception as exc:
        print("INTEGRATED_HOLD_"+type(exc).__name__,flush=True)
        raise
