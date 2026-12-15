import assert from 'node:assert/strict';
import {createHash,randomBytes} from 'node:crypto';
import {slots,mappingDigest} from '../../src/AimbRecoveryMappingCandidate.mjs';
import {packDelta,unpackDelta,validateSchedulerExport} from '../../src/AimbJournalExportDelta.mjs';
const sha=b=>createHash('sha256').update(b).digest('hex');
const key=randomBytes(32),ref=Buffer.from('fictional independent reference'),rp=sha(ref);
const oldBytes=Buffer.from('fictional log history\n'),newBytes=Buffer.concat([oldBytes,Buffer.from('new entry\n')]);
const entries=slots.map((id,i)=>({id,bytes:i===0?oldBytes:i>=34?Buffer.from('<?xml version="1.0" encoding="UTF-16"?><Fixture>'+i+'</Fixture>\r\n','utf8'):Buffer.from('fictional '+id)}));
const baseline={referenceSha256:rp,entries:entries.map((e,i)=>({id:e.id,kind:i<33?'agent-file':i===33?'external-dependency':'task-xml',name:i===0?'workspace-agent.log':'fixture-'+e.id+(i>=34?'.xml':'.bin'),size:e.bytes.length,sha256:sha(e.bytes),attributes:32,access:'D:P(A;;FA;;;SY)',owner:'S-1-5-18',group:'S-1-5-32-545',sacl:null}))};
const bp=mappingDigest(baseline);
const capture=structuredClone(baseline);Object.assign(capture.entries[0],{size:newBytes.length,sha256:sha(newBytes)});
const cp=mappingDigest(capture),payload=entries.map((e,i)=>i===0?{id:e.id,bytes:newBytes}:e);
const pack=(m=capture,p=cp,b=newBytes,a=newBytes,items=payload)=>packDelta(items,ref,rp,baseline,bp,m,p,b,a,key);
let n=0;const pass=s=>{n++;console.log('PASS: '+s);};
try{
 const archive=pack(),result=unpackDelta(archive,ref,rp,baseline,bp,capture,cp,key);
 assert.equal(result.entries.length,40);assert(result.entries[0].bytes.equals(newBytes));pass('one journal append with exact historical prefix and 40 slots');
 const changed=structuredClone(capture);changed.entries[1].sha256='0'.repeat(64);
 assert.throws(()=>pack(changed,mappingDigest(changed)),/static_slot_changed/);pass('39 static pins cannot be relaxed');
 const altered=Buffer.from(newBytes);altered[0]^=1;
 const am=structuredClone(capture);am.entries[0].sha256=sha(altered);
 assert.throws(()=>pack(am,mappingDigest(am),altered,altered),/journal_prefix_mismatch/);pass('same-length historical prefix mutation refused');
 assert.throws(()=>pack(capture,cp,oldBytes,oldBytes),/journal_capture_pin_mismatch/);pass('capture pin must match current bytes');
 const short=oldBytes.subarray(0,oldBytes.length-1),sm=structuredClone(capture);Object.assign(sm.entries[0],{size:short.length,sha256:sha(short)});
 assert.throws(()=>pack(sm,mappingDigest(sm),short,short),/journal_prefix_mismatch/);pass('truncation refused');
 assert.throws(()=>pack(capture,cp,newBytes,Buffer.concat([newBytes,Buffer.from('drift')])),/journal_unstable/);pass('changed before/after observation refused');
 const meta=structuredClone(capture);meta.entries[0].attributes=33;
 assert.throws(()=>pack(meta,mappingDigest(meta)),/journal_metadata_changed/);pass('journal metadata change refused');
 const bad=payload.map((e,i)=>i===0?{id:e.id,bytes:oldBytes}:e);
 assert.throws(()=>pack(capture,cp,newBytes,newBytes,bad),/journal_payload_mismatch/);pass('different payload refused');
 assert.throws(()=>pack(capture,'0'.repeat(64)),/mapping_pin_mismatch/);pass('independent capture pin enforced');
 for(let i=34;i<40;i++){assert(result.entries[i].bytes.equals(payload[i].bytes));assert.equal(validateSchedulerExport(payload[i].bytes).sha256,sha(payload[i].bytes));}
 pass('UTF-8 export transport preserved verbatim 6/6');
 assert.throws(()=>validateSchedulerExport(Buffer.from('<?xml version="1.0"?><Fixture/>','utf16le')),/invalid_export_representation/);
 assert.throws(()=>validateSchedulerExport(Buffer.from([0xff,0xfe,0x00])),/invalid_export_utf8/);pass('UTF-16 backing-file representation and invalid UTF-8 refused');
 assert.equal(mappingDigest(baseline),bp);assert.equal(result.physicalAdmission,false);pass('baseline immutable and physical admission false');
 assert.equal(n,12);console.log('R14B5CNR_DELTA: 12/12 PASS; byte-only synthetic; observations not native stability proof');
}finally{key.fill(0);}
