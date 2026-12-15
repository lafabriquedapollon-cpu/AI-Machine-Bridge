"""Local transaction engine. Native actions are provided by an explicit backend.
No network, remote execution, elevation or permission modification.
"""
import hashlib, json, os
from pathlib import Path

class Hold(RuntimeError): pass

def require(ok, reason):
    if not ok: raise Hold(reason)

def digest(data): return hashlib.sha256(data).hexdigest()
def prefix_state(data, before, desired):
    # A single forward write from offset zero; no arbitrary mixed-sector assumption.
    if data in (before,desired): return True
    return any(data == desired[:n]+before[n:] for n in range(1,len(desired)+1))
def canon(obj): return json.dumps(obj, sort_keys=True, separators=(',', ':'), ensure_ascii=True).encode()

class Journal:
    """Append-only, flushed records; detects torn lines and chain inconsistencies.
    A hash chain cannot detect removal of complete trailing records without an independent tip,
    and is not authentication against a writer with directory access.
    """
    def __init__(self, path, create=False):
        self.path=Path(path)
        if create:
            with self.path.open('xb') as f: f.flush(); os.fsync(f.fileno())
        self.records=[]; self.tip='0'*64
        raw=self.path.read_bytes()
        require(not raw or raw.endswith(b'\n'), 'torn journal; manual review')
        for line in raw.splitlines():
            try: record=json.loads(line); body=record['body']; h=record['hash']
            except Exception as e: raise Hold('invalid journal') from e
            require(body['seq']==len(self.records) and body['prev']==self.tip and digest(canon(body))==h, 'journal chain mismatch')
            self.records.append(body); self.tip=h
    def add(self, event, **details):
        body={'seq':len(self.records),'prev':self.tip,'event':event,**details}; h=digest(canon(body))
        with self.path.open('ab', buffering=0) as f:
            data=canon({'body':body,'hash':h})+b'\n'
            require(f.write(data)==len(data),'short journal write'); os.fsync(f.fileno())
        self.records.append(body); self.tip=h
    def events(self,e): return [r for r in self.records if r['event']==e]
    def one(self,e):
        rows=self.events(e); require(len(rows)==1,'missing/duplicate '+e); return rows[0]

class Transaction:
    def __init__(self, backend, journal, old, payload, dep_pin):
        self.b=backend; self.j=journal; self.old=old; self.payload=payload; self.dep_pin=dep_pin
        self.script='workspace-agent.ps1'; self.modules=tuple(n for n in payload if n!=self.script)
        require(len(self.modules)==4 and len(payload)==5,'scope mismatch')
    def _invariants(self, state):
        require(self.b.root_identity()==state['root'],'root drift')
        require(self.b.task_definition()==state['task'],'task definition drift')
        require(self.b.protected_snapshot()==state['protected'],'protected file drift')
        require(self.b.observe('project-read.ps1')['sha']==self.dep_pin,'dependency drift')
    def _quiet(self,state):
        self._invariants(state)
        require(self.b.is_quiet(),'Workspace is not disabled and stopped')
    def _script(self,state):
        v=self.b.observe(self.script)
        require(v['id']==state['script']['id'] and v['security']==state['script']['security'] and v['attrs']==state['script']['attrs'],'script identity or metadata drift')
        return v
    def prepare(self):
        require(not self.j.records,'existing transaction: review, do not replay apply')
        script=self.b.observe(self.script)
        require(script['sha']==digest(self.old),'R2 pin mismatch')
        require(all(self.b.absent(n) for n in self.modules),'module collision')
        require(self.b.observe('project-read.ps1')['sha']==self.dep_pin,'dependency mismatch')
        self.b.verify_backup(self.old)
        state={'root':self.b.root_identity(),'script':script,'task':self.b.task_definition(),'enabled':self.b.enabled(),'protected':self.b.protected_snapshot(),'old':digest(self.old),'payload':{n:digest(v) for n,v in self.payload.items()}}
        require(state['enabled'],'baseline task must be enabled')
        self.j.add('PREPARED',state=state)
        return state
    def state(self):
        s=self.j.one('PREPARED')['state']
        require(s['old']==digest(self.old) and s['payload']=={n:digest(v) for n,v in self.payload.items()},'transaction pins mismatch')
        self.b.verify_backup(self.old)
        return s
    def apply(self):
        state=self.prepare()
        self.j.add('DISABLE_INTENT'); self.b.disable_and_stop(); self._quiet(state); self.j.add('QUIET')
        for name in self.modules:
            self._quiet(state); require(self.b.absent(name),'module collision')
            self.j.add('CREATE_INTENT',name=name)
            # The creation gap is deliberately HOLD on recovery if no durable ID exists.
            with self.b.create(name) as h:
                oid=h.identity(); self.j.add('CREATED',name=name,id=oid)
                h.write_exact(self.payload[name]); require(h.read()==self.payload[name],'module readback mismatch')
            v=self.b.observe(name); require(v['id']==oid and v['sha']==digest(self.payload[name]),'module pin/identity mismatch')
            self.j.add('MODULE_VERIFIED',name=name,id=oid)
        self._quiet(state); self._script(state)
        self.j.add('SCRIPT_INTENT')
        with self.b.open_existing(self.script,write=True) as h:
            require(h.identity()==state['script']['id'] and h.read()==self.old and h.security()==state['script']['security'] and h.attributes()==state['script']['attrs'],'script changed before write')
            h.write_exact(self.payload[self.script]); require(h.read()==self.payload[self.script],'script readback mismatch')
        require(self._script(state)['sha']==digest(self.payload[self.script]),'script pin mismatch')
        self._quiet(state); self.verify_candidate(state); self.j.add('CANDIDATE_VERIFIED_DISABLED')
        # Never re-enable or start R12 here. The official admission and transport gate are separate.
    def verify_candidate(self,state):
        require(self._script(state)['sha']==digest(self.payload[self.script]),'candidate script mismatch')
        for n in self.modules:
            ids=[r['id'] for r in self.j.events('CREATED') if r['name']==n]
            require(len(ids)==1,'missing durable creation identity')
            v=self.b.observe(n); require(v['id']==ids[0] and v['sha']==digest(self.payload[n]),'candidate module drift')
    def rollback(self):
        state=self.state(); self._quiet(state)
        # Read the exact observed bytes under a handle. Recognize forward prefix states
        # only when the corresponding durable intent exists. Unknown states HOLD.
        s=self._script(state)
        with self.b.open_existing(self.script) as h:
            data=h.read(); require(h.identity()==s['id'] and digest(data)==s['sha'],'script drift during recovery observation')
        desired=self.payload[self.script]
        allowed=data==self.old or (bool(self.j.events('SCRIPT_INTENT')) and prefix_state(data,self.old,desired))
        if self.j.events('SCRIPT_ROLLBACK_INTENT') and not allowed:
            # A second interruption during rollback can yield a mixed state; refuse it.
            raise Hold('interrupted rollback state ambiguous')
        require(allowed,'unknown partial script: HOLD')
        planned=[]
        for n in self.modules:
            intents=[r for r in self.j.events('CREATE_INTENT') if r['name']==n]
            ids=[r['id'] for r in self.j.events('CREATED') if r['name']==n]
            if self.b.absent(n):
                require(not ids or any(r['name']==n for r in self.j.events('DELETE_INTENT')),'recorded module unexpectedly absent')
                continue
            require(len(intents)==1 and len(ids)==1,'unattributed module: HOLD')
            v=self.b.observe(n)
            require(v['id']==ids[0] and any(v['sha']==digest(self.payload[n][:k]) for k in range(len(self.payload[n])+1)),'unknown module bytes or identity: HOLD')
            planned.append((n,v))
        self.j.add('ROLLBACK_INTENT')
        if s['sha']!=digest(self.old):
            self.j.add('SCRIPT_ROLLBACK_INTENT',id=s['id'],observed_sha=s['sha'])
            with self.b.open_existing(self.script,write=True) as h:
                require(h.identity()==s['id'] and digest(h.read())==s['sha'] and h.security()==state['script']['security'] and h.attributes()==state['script']['attrs'],'script drift before rollback')
                h.write_exact(self.old); require(h.read()==self.old,'R2 readback mismatch')
        for n,v in reversed(planned):
            self._quiet(state)
            self.j.add('DELETE_INTENT',name=n,id=v['id'])
            self.b.delete_exact(n,v['id'],v['sha']); require(self.b.absent(n),'module removal not verified')
            self.j.add('DELETED',name=n)
        self._quiet(state); self.verify_baseline(state); self.j.add('BASELINE_VERIFIED_DISABLED')
    def verify_baseline(self,state):
        require(self._script(state)['sha']==digest(self.old),'R2 not restored')
        require(all(self.b.absent(n) for n in self.modules),'modules remain')
    def release_baseline(self):
        state=self.state(); self._quiet(state); self.verify_baseline(state)
        require(self.j.events('BASELINE_VERIFIED_DISABLED'),'rollback not verified')
        self.j.add('ENABLE_BASELINE_INTENT'); self.b.restore_enabled(state['enabled'])
        self._invariants(state); require(self.b.enabled()==state['enabled'],'task enable state mismatch')
        self.j.add('BASELINE_RELEASED')
