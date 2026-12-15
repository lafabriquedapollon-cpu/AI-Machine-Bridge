import assert from 'node:assert/strict';
import {createHash,randomBytes} from 'node:crypto';
import {slots,mappingDigest,packCandidate,unpackCandidate} from '../../src/AimbRecoveryMappingCandidate.mjs';
import {seal,open} from '../../src/AimbPortableRecovery.mjs';
if(process.platform!=='win32'||process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted')throw Error('hosted_windows_only');
const hash=b=>createHash('sha256').update(b).digest('hex');
const reference=Buffer.from('synthetic independent inventory document only');
const refHash=hash(reference),key=randomBytes(32);
const entries=slots.map((id,i)=>({id,bytes:i>=34?Buffer.from('\ufeff<?xml version="1.0" encoding="utf-16"?><Fixture>'+i+'</Fixture>\r\n','utf16le'):Buffer.from('fictional bytes '+id)}));
const mapping={referenceSha256:refHash,entries:entries.map((e,i)=>({id:e.id,kind:i<33?'agent-file':i===33?'external-dependency':'task-xml',name:'fixture-'+e.id+(i>=34?'.xml':'.bin'),size:e.bytes.length,sha256:hash(e.bytes),attributes:32,access:'D:P(A;;FA;;;SY)',owner:'S-1-5-18',group:'S-1-5-32-545',sacl:i===0?null:'S:'}))};
const pin=mappingDigest(mapping);
let passes=0;const pass=s=>{passes++;console.log('PASS: '+s);};
try{
 const archive=packCandidate(entries,reference,refHash,mapping,pin,key);
 const recover=(a=archive,r=reference,h=refHash,m=mapping,p=pin)=>unpackCandidate(a,r,h,m,p,key);
 const result=recover();
 assert.equal(result.entries.length,40);assert.equal(result.entries.filter(e=>e.kind==='agent-file').length,33);
 assert.equal(result.entries.filter(e=>e.kind==='external-dependency').length,1);assert(result.entries[33].bytes.equals(entries[33].bytes));
 pass('33 agent files + 1 external dependency + 6 task slots');
 for(let i=34;i<40;i++){assert.equal(result.entries[i].kind,'task-xml');assert(result.entries[i].bytes.equals(entries[i].bytes));}
 pass('raw XML bytes exact 6/6 including encoding and line endings');
 assert.throws(()=>recover(archive,Buffer.from('altered reference')),/reference_pin_mismatch/);pass('independent reference bytes pin enforced');
 const moved=structuredClone(mapping);moved.entries[33].name='other-dependency.bin';
 assert.throws(()=>recover(archive,reference,refHash,moved),/mapping_pin_mismatch/);pass('independently pinned mapping prevents substitution');
 const path=structuredClone(mapping);path.entries[33].name='../outside';
 assert.throws(()=>mappingDigest(path),/invalid_mapping/);pass('path traversal refused');
 const duplicate=structuredClone(mapping);duplicate.entries[33].name=duplicate.entries[0].name.toUpperCase();
 assert.throws(()=>mappingDigest(duplicate),/duplicate_mapping/);pass('case-insensitive mapping collision refused');
 const edit=f=>{const w=JSON.parse(open(archive,key).toString('utf8'));f(w);return seal(Buffer.from(JSON.stringify(w)),key);};
 assert.throws(()=>recover(edit(w=>w.mapping.entries[33].kind='agent-file')),/invalid_mapping/);pass('dependency type cannot be substituted');
 assert.throws(()=>recover(edit(w=>w.entries.splice(33,1))),/inventory_mismatch/);pass('missing external dependency refused');
 assert.throws(()=>recover(edit(w=>w.mapping.entries[0].owner='S-1-5-19')),/mapping_mismatch/);pass('owner/group metadata bound');
 assert.throws(()=>recover(edit(w=>w.mapping.entries[0].sacl='S:')),/mapping_mismatch/);pass('unknown SACL cannot be silently replaced');
 assert.equal(result.metadataComplete,false);assert.equal(result.physicalAdmission,false);pass('missing SACL explicitly held, no admission');
 assert.equal(passes,11);
 console.log('R14B5C_MAPPING_DELTA: 11/11 PASS; synthetic 34+6; byte-only; no native collection, restore, SACL access or certificate recovery');
}finally{key.fill(0);}
