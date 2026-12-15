// Hosted fixture only. Never follows real source mappings or accepts actual files.
import assert from 'node:assert/strict';
import {readFileSync,writeFileSync,mkdirSync,readdirSync} from 'node:fs';
import {join,resolve,dirname,basename} from 'node:path';
import {createHash,randomBytes} from 'node:crypto';
import {mappingDigest,packCandidate,unpackCandidate} from '../../src/AimbRecoveryMappingCandidate.mjs';
const [root,refPin,metaPin]=process.argv.slice(2);
if(process.platform!=='win32'||process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted'||!root||dirname(resolve(root)).toLowerCase()!==resolve(process.env.RUNNER_TEMP).toLowerCase()||!/^aimb-rec-ready-[a-f0-9]{32}$/.test(basename(root)))throw Error('fixture_only');
const sha=b=>createHash('sha256').update(b).digest('hex');
const ref=readFileSync(join(root,'reference.json')),meta=readFileSync(join(root,'metadata.json'));
assert.equal(sha(ref),refPin);assert.equal(sha(meta),metaPin);
const mapping={referenceSha256:refPin,entries:JSON.parse(meta.toString('utf8'))};
const pin=mappingDigest(mapping);
const entries=mapping.entries.map(e=>({id:e.id,bytes:readFileSync(join(root,'source',e.kind,e.name))}));
const key=randomBytes(32);
try{
 const archive=packCandidate(entries,ref,refPin,mapping,pin,key);
 writeFileSync(join(root,'archive.bin'),archive,{flag:'wx'});
 const opened=unpackCandidate(readFileSync(join(root,'archive.bin')),ref,refPin,mapping,pin,key);
 assert.equal(opened.entries.length,40);assert.equal(opened.metadataComplete,true);assert.equal(opened.physicalAdmission,false);
 const target=join(root,'restored');mkdirSync(target);
 for(const k of ['agent-file','external-dependency','task-xml'])mkdirSync(join(target,k));
 for(const e of opened.entries)writeFileSync(join(target,e.kind,e.name),e.bytes,{flag:'wx'});
 for(const e of mapping.entries){const b=readFileSync(join(target,e.kind,e.name));assert.equal(b.length,e.size);assert.equal(sha(b),e.sha256);}
 assert.equal(readdirSync(join(target,'agent-file')).length,33);assert.equal(readdirSync(join(target,'external-dependency')).length,1);assert.equal(readdirSync(join(target,'task-xml')).length,6);
 writeFileSync(join(root,'receipt.json'),JSON.stringify({count:40,referenceSha256:refPin,metadataSha256:metaPin,archiveSha256:sha(archive)}),{flag:'wx'});
 console.log('PASS: integrated authenticated archive and exclusive fixture restoration 40/40');
}finally{key.fill(0);}
