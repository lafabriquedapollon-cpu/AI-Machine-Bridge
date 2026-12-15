import assert from 'node:assert/strict';
import {createHash,randomBytes} from 'node:crypto';
import {slots,mappingDigest,packCandidate,unpackCandidate} from '../../src/AimbRecoveryMappingCandidate.mjs';
import {packDelta,unpackDelta} from '../../src/AimbJournalExportDelta.mjs';
if(process.platform!=='win32'||process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted')throw Error('hosted_windows_only');
const sha=b=>createHash('sha256').update(b).digest('hex');
const ref=Buffer.from('fictional reference'),rp=sha(ref),key=randomBytes(32);
const entries=slots.map((id,i)=>({id,bytes:i===1?Buffer.alloc(0):i>=34?Buffer.from('<?xml version="1.0"?><Fixture/>','utf8'):Buffer.from('fictional '+id)}));
const baseline={referenceSha256:rp,entries:entries.map((e,i)=>({id:e.id,kind:i<33?'agent-file':i===33?'external-dependency':'task-xml',name:i===0?'workspace-agent.log':i===1?'empty-fixture.flag':i===2||i===33?'shared-fixture.ps1':'fixture-'+e.id+'.bin',size:e.bytes.length,sha256:sha(e.bytes),attributes:32,access:'D:P(A;;FA;;;SY)',owner:'S-1-5-18',group:'S-1-5-32-545',sacl:null}))};
let n=0;const pass=s=>{n++;console.log('PASS: '+s);};
try{
 const bp=mappingDigest(baseline);
 const archive=packCandidate(entries,ref,rp,baseline,bp,key);
 const result=unpackCandidate(archive,ref,rp,baseline,bp,key);
 assert.equal(result.entries[1].bytes.length,0);assert.equal(result.entries[1].sha256,sha(Buffer.alloc(0)));pass('empty static file preserved exactly');
 assert.equal(result.entries[2].name,result.entries[33].name);assert.notEqual(result.entries[2].kind,result.entries[33].kind);assert(result.entries[2].bytes.equals(entries[2].bytes));assert(result.entries[33].bytes.equals(entries[33].bytes));pass('same basename in distinct typed slots preserved');
 const wrong=structuredClone(baseline);wrong.entries[1].sha256='0'.repeat(64);assert.throws(()=>mappingDigest(wrong),/invalid_mapping/);pass('empty file with false digest refused');
 const nonempty=entries.map((e,i)=>i===1?{id:e.id,bytes:Buffer.from('not empty')}:e);assert.throws(()=>packCandidate(nonempty,ref,rp,baseline,bp,key),/content_mismatch/);pass('nonempty substitute refused');
 const emptyTask=structuredClone(baseline);Object.assign(emptyTask.entries[34],{size:0,sha256:sha(Buffer.alloc(0))});assert.throws(()=>mappingDigest(emptyTask),/invalid_mapping/);pass('empty task XML refused');
 const dup=structuredClone(baseline);dup.entries[3].name=dup.entries[2].name.toUpperCase();assert.throws(()=>mappingDigest(dup),/duplicate_mapping/);pass('same namespace collision refused');
 const moved=structuredClone(baseline);moved.entries[33].name='other.ps1';assert.throws(()=>unpackCandidate(archive,ref,rp,moved,bp,key),/mapping_pin_mismatch/);pass('external identity substitution refused');
 const path=structuredClone(baseline);path.entries[33].name='../shared-fixture.ps1';assert.throws(()=>mappingDigest(path),/invalid_mapping/);pass('arbitrary path refused');
 const journal=Buffer.concat([entries[0].bytes,Buffer.from(' suffix')]);const capture=structuredClone(baseline);Object.assign(capture.entries[0],{size:journal.length,sha256:sha(journal)});const cp=mappingDigest(capture);const payload=entries.map((e,i)=>i===0?{id:e.id,bytes:journal}:e);
 const delta=packDelta(payload,ref,rp,baseline,bp,capture,cp,journal,journal,key);
 const out=unpackDelta(delta,ref,rp,baseline,bp,capture,cp,key);assert.equal(out.entries.length,40);assert.equal(out.entries[1].bytes.length,0);assert.equal(out.physicalAdmission,false);pass('journal delta integrates both cases without admission');
 const changed=structuredClone(capture);Object.assign(changed.entries[1],{size:1,sha256:sha(Buffer.from('x'))});assert.throws(()=>packDelta(payload,ref,rp,baseline,bp,changed,mappingDigest(changed),journal,journal,key),/static_slot_changed/);pass('empty static file cannot change during capture');
 assert.equal(n,10);console.log('R14B5CNFIT: 10/10 PASS; synthetic only');
}finally{key.fill(0);}
