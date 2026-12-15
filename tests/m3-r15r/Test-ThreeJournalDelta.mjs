import assert from 'node:assert/strict';
import {createHash,randomBytes} from 'node:crypto';
import {slots,mappingDigest} from '../../src/AimbRecoveryMappingCandidate.mjs';
import {journalSlots,packThreeJournalDelta,unpackThreeJournalDelta} from '../../src/AimbThreeJournalDelta.mjs';
if(process.platform!=='win32'||process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted')throw Error('hosted_windows_only');
const sha=b=>createHash('sha256').update(b).digest('hex');
const reference=Buffer.from('synthetic reference'),refPin=sha(reference),key=randomBytes(32);
const locationBytes=Buffer.from('synthetic separately pinned location document'),locationPin=sha(locationBytes);
const entries=slots.map((id,i)=>({id,bytes:i===1?Buffer.alloc(0):i>=34?Buffer.from('<?xml version="1.0"?><Fixture/>','utf8'):Buffer.from('fictional '+id)}));
const baseline={referenceSha256:refPin,entries:entries.map((e,i)=>({id:e.id,kind:i<33?'agent-file':i===33?'external-dependency':'task-xml',name:journalSlots.find(j=>j.id===e.id)?.name??(i===2?'decoy.log':i===3||i===33?'shared-fixture.ps1':'fixture-'+e.id+'.bin'),size:e.bytes.length,sha256:sha(e.bytes),attributes:32,access:'D:P(A;;FA;;;SY)',owner:'S-1-5-18',group:'S-1-5-32-545',sacl:null}))};
const baselinePin=mappingDigest(baseline);
const capture=structuredClone(baseline);
const payload=entries.map(e=>{
 if(!journalSlots.some(j=>j.id===e.id)||e.id==='file-09')return e;
 const bytes=Buffer.concat([e.bytes,Buffer.from(' synthetic suffix')]);
 Object.assign(capture.entries.find(x=>x.id===e.id),{size:bytes.length,sha256:sha(bytes)});
 return {id:e.id,bytes};
});
const observations=journalSlots.map(j=>{const b=payload.find(e=>e.id===j.id).bytes;return {id:j.id,before:Buffer.from(b),after:Buffer.from(b)};});
const c={reference,refPin,baseline,baselinePin,capture,capturePin:mappingDigest(capture),locationBytes,locationPin};
const withCapture=m=>({...c,capture:m,capturePin:mappingDigest(m)});
const pack=(ctx=c,o=observations,p=payload)=>packThreeJournalDelta(p,ctx,o,key);
let n=0;const pass=s=>{n++;console.log('PASS: '+s);};
try{
 const archive=pack(),r=unpackThreeJournalDelta(archive,c,key);
 assert.equal(r.entries.length,40);for(const e of r.entries)assert(e.bytes.equals(payload.find(p=>p.id===e.id).bytes));
 pass('40/40 roundtrip, three exact journal identities, mixed unchanged and appended');
 for(const j of journalSlots){
  const m=structuredClone(capture),bad=Buffer.from(payload.find(e=>e.id===j.id).bytes);bad[0]^=1;
  Object.assign(m.entries.find(e=>e.id===j.id),{sha256:sha(bad),size:bad.length});
  const o=observations.map(e=>e.id===j.id?{id:e.id,before:bad,after:bad}:e);
  assert.throws(()=>pack(withCapture(m),o),/journal_prefix_mismatch/);
 }
 pass('historical prefix enforced independently for all three');
 for(const e of baseline.entries.filter(e=>!journalSlots.some(j=>j.id===e.id))){
  const m=structuredClone(capture),v=m.entries.find(x=>x.id===e.id);
  if(v.size===0){v.size=1;v.sha256=sha(Buffer.from('x'));}else v.sha256='0'.repeat(64);
  assert.throws(()=>pack(withCapture(m)),/static_slot_changed/);
 }
 pass('all 37 other slots immutable, including decoy log and empty file');
 const m=structuredClone(capture);m.entries.find(e=>e.id==='file-13').attributes=33;
 assert.throws(()=>pack(withCapture(m)),/journal_metadata_changed/);pass('journal metadata change refused');
 const renamed=structuredClone(capture);renamed.entries.find(e=>e.id==='file-13').name='rotated.log';
 assert.throws(()=>pack(withCapture(renamed)),/journal_identity_mismatch/);pass('journal renaming refused');
 const old=entries.find(e=>e.id==='file-13').bytes,short=old.subarray(0,old.length-1);
 const trunc=structuredClone(capture);Object.assign(trunc.entries.find(e=>e.id==='file-13'),{size:short.length,sha256:sha(short)});
 assert.throws(()=>pack(withCapture(trunc),observations.map(o=>o.id==='file-13'?{id:o.id,before:short,after:short}:o)),/journal_prefix_mismatch/);pass('truncation refused');
 assert.throws(()=>pack(c,observations.map(o=>o.id==='file-31'?{...o,after:Buffer.concat([o.after,Buffer.from('drift')])}:o)),/journal_unstable/);pass('unstable capture refused');
 assert.throws(()=>pack(c,observations.slice(0,2)),/journal_observation_inventory/);
 assert.throws(()=>pack(c,[observations[0],observations[0],observations[2]]),/journal_observation_inventory/);pass('missing or duplicate observations refused');
 assert.throws(()=>pack(c,observations,payload.map(e=>e.id==='file-13'?{id:e.id,bytes:old}:e)),/journal_payload_mismatch/);pass('different journal payload refused');
 assert.throws(()=>pack({...c,capturePin:'0'.repeat(64)}),/mapping_pin_mismatch/);
 assert.throws(()=>pack({...c,baselinePin:'0'.repeat(64)}),/mapping_pin_mismatch/);pass('both independent mapping pins enforced');
 assert.throws(()=>pack({...c,locationBytes:Buffer.from('different document')}),/location_pin_mismatch/);
 assert.throws(()=>unpackThreeJournalDelta(archive,{...c,locationPin:'0'.repeat(64)},key),/location_pin_mismatch/);pass('independent location document pin enforced on both paths');
 for(const e of r.entries.filter(e=>e.kind==='task-xml'))assert(e.bytes.equals(payload.find(x=>x.id===e.id).bytes));
 const badXml=payload.map(e=>e.id==='task-01'?{id:e.id,bytes:Buffer.from('<?xml version="1.0"?><Fixture/>','utf16le')}:e);
 assert.throws(()=>pack(c,observations,badXml),/invalid_export_representation/);pass('six exact UTF-8 exports, physical UTF-16 refused');
 assert.equal(mappingDigest(baseline),baselinePin);assert.equal(r.physicalAdmission,false);assert.equal(r.metadataComplete,false);
 pass('baseline unchanged, unknown SACL preserved, no physical admission');
 assert.equal(n,13);console.log('R15_R_THREE_JOURNALS: 13/13 PASS; synthetic only; no native capture or path admission');
}finally{key.fill(0);}
