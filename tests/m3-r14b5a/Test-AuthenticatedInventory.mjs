import assert from 'node:assert/strict';
import {randomBytes,createHash} from 'node:crypto';
import {slots,packMetadataFixture,unpackMetadataFixture} from '../../src/AimbAuthenticatedInventoryFixture.mjs';
import {seal,open} from '../../src/AimbPortableRecovery.mjs';
if(process.platform!=='win32'||process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted')throw Error('hosted_windows_only');
const key=randomBytes(32),wrong=randomBytes(32);
const hash=b=>createHash('sha256').update(b).digest('hex');
const entries=slots.map((id,i)=>({id,bytes:Buffer.from('fictional payload '+i)}));
// Synthetic opaque ACL strings. Native ACL behavior was separately tested in B3/B4.
const pins=entries.map((e,i)=>({id:e.id,size:e.bytes.length,sha256:hash(e.bytes),attributes:i%2?32:33,access:'D:P(A;;FA;;;SY)(A;;FR;;;BU)'}));
let passes=0;const pass=s=>{passes++;console.log('PASS: '+s);};
try{
 const expected=structuredClone(pins),env=packMetadataFixture(entries,pins,key),before=hash(env);
 const result=unpackMetadataFixture(env,expected,key);
 assert.equal(result.length,39);
 for(let i=0;i<39;i++){assert(result[i].bytes.equals(entries[i].bytes));const {bytes,...metadata}=result[i];assert.deepEqual(metadata,expected[i]);}
 pass('39/39 content and authenticated metadata exact');
 assert.throws(()=>unpackMetadataFixture(env,expected,wrong),/recovery_authentication_failed/);pass('wrong key rejected');
 const tamper=Buffer.from(env);tamper[tamper.length-1]^=1;
 assert.throws(()=>unpackMetadataFixture(tamper,expected,key),/recovery_authentication_failed/);pass('ciphertext tampering rejected');
 const edit=f=>{const obj=JSON.parse(open(env,key).toString('utf8'));f(obj);return seal(Buffer.from(JSON.stringify(obj)),key);};
 assert.throws(()=>unpackMetadataFixture(edit(o=>o.manifest[0].access='D:P(A;;FA;;;WD)'),expected,key),/manifest_mismatch/);pass('authenticated ACL substitution rejected against independent pins');
 assert.throws(()=>unpackMetadataFixture(edit(o=>o.manifest[0].attributes=0),expected,key),/manifest_mismatch/);pass('attribute substitution rejected');
 assert.throws(()=>unpackMetadataFixture(edit(o=>o.entries[0].data=Buffer.from('changed').toString('base64')),expected,key),/content_mismatch/);pass('content substitution rejected');
 assert.throws(()=>unpackMetadataFixture(edit(o=>o.entries[0].id='../outside'),expected,key),/invalid_entry/);pass('unadmitted slot rejected');
 assert.throws(()=>unpackMetadataFixture(edit(o=>o.entries.pop()),expected,key),/inventory_mismatch/);pass('missing slot rejected');
 assert.throws(()=>unpackMetadataFixture(edit(o=>o.entries[1].id=o.entries[0].id),expected,key),/invalid_entry/);pass('duplicate slot rejected');
 const changed=structuredClone(expected);changed[0].sha256='0'.repeat(64);
 assert.throws(()=>unpackMetadataFixture(env,changed,key),/manifest_mismatch/);pass('independent pin disagreement rejected');
 assert.equal(hash(env),before);assert.deepEqual(pins,expected);pass('archive and manifest unchanged');
 assert.equal(passes,11);
 console.log('R14B5A_AUTH_METADATA: 11/11 PASS; synthetic opaque slots only; no native collection or ACL application');
}finally{key.fill(0);wrong.fill(0);}
