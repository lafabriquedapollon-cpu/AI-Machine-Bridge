// Generated fixtures only, on hosted Windows. No live machine or secrets.
import assert from 'node:assert/strict';
import {createHash,randomBytes} from 'node:crypto';
import {mkdtempSync,mkdirSync,writeFileSync,readFileSync,readdirSync,existsSync,rmSync} from 'node:fs';
import {join} from 'node:path';
import {fixtureNames,packFixture,unpackFixture} from '../../src/AimbStructuredRecoveryFixture.mjs';
import {seal,open} from '../../src/AimbPortableRecovery.mjs';
if(process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted'||process.platform!=='win32')throw Error('hosted_windows_only');
const root=mkdtempSync(join(process.env.RUNNER_TEMP,'aimb-r14b-'));
const key=randomBytes(32),wrong=randomBytes(32);
const hash=b=>createHash('sha256').update(b).digest('hex');
let passes=0;const pass=s=>{passes++;console.log('PASS: '+s);};
try{
 const source=join(root,'source');mkdirSync(source);
 for(const [i,name] of fixtureNames.entries()){
  const bytes=i<33?Buffer.concat([Buffer.from('synthetic file '+i+'\r\n'),randomBytes(1024+i)]):Buffer.from('<?xml version="1.0"?><FixtureTask><Index>'+i+'</Index></FixtureTask>','utf8');
  writeFileSync(join(source,name),bytes,{flag:'wx'});
 }
 // Independent inventory and digests from source disk, not the archive.
 const pins=readdirSync(source).sort().map(name=>{const b=readFileSync(join(source,name));return {name,size:b.length,sha256:hash(b)};});
 assert.equal(pins.filter(p=>p.name.endsWith('.bin')).length,33);assert.equal(pins.filter(p=>p.name.endsWith('.xml')).length,6);pass('source inventory 33 files and 6 XML');
 const entries=fixtureNames.map(name=>({name,bytes:readFileSync(join(source,name))}));
 const archive=join(root,'fixture.recovery');const encrypted=packFixture(entries,pins,key);
 writeFileSync(archive,encrypted,{flag:'wx'});const archiveHash=hash(readFileSync(archive));pass('structured encrypted archive created');
 const independent=JSON.parse(JSON.stringify(pins));
 const restore=(env,k,pinsArg,target)=>{
  const validated=unpackFixture(env,pinsArg,k); // all authenticated and pinned before any write
  mkdirSync(target); // exclusive: existing destination is always refused
  for(const entry of validated)writeFileSync(join(target,entry.name),entry.bytes,{flag:'wx'});
 };
 const target=join(root,'restored');
 restore(readFileSync(archive),key,independent,target);
 assert.deepEqual(readdirSync(target).sort(),fixtureNames);pass('restored inventory exact 39/39');
 for(const p of independent){const b=readFileSync(join(target,p.name));assert.equal(b.length,p.size);assert.equal(hash(b),p.sha256);}
 pass('restored bytes and independent hashes 39/39');
 const bad=join(root,'wrong-key');assert.throws(()=>restore(encrypted,wrong,independent,bad),/recovery_authentication_failed/);assert(!existsSync(bad));pass('wrong key refuses before output');
 const tamper=Buffer.from(encrypted);tamper[tamper.length-1]^=1;
 const bad2=join(root,'tampered');assert.throws(()=>restore(tamper,key,independent,bad2),/recovery_authentication_failed/);assert(!existsSync(bad2));pass('tamper refuses before output');
 const wrongPins=structuredClone(independent);wrongPins[0].sha256='0'.repeat(64);
 const bad3=join(root,'wrong-pin');assert.throws(()=>restore(encrypted,key,wrongPins,bad3),/pin_mismatch/);assert(!existsSync(bad3));pass('external manifest mismatch refuses before output');
 const edit=(fn)=>{const wire=JSON.parse(open(encrypted,key).toString('utf8'));fn(wire);return seal(Buffer.from(JSON.stringify(wire)),key);};
 const bad4=join(root,'traversal');assert.throws(()=>restore(edit(d=>d.entries[0].name='../outside.bin'),key,independent,bad4),/invalid_entry/);assert(!existsSync(bad4));assert(!existsSync(join(root,'outside.bin')));pass('path escape rejected even when authenticated');
 const bad5=join(root,'duplicate');assert.throws(()=>restore(edit(d=>d.entries[1].name=d.entries[0].name),key,independent,bad5),/invalid_entry/);assert(!existsSync(bad5));pass('duplicate rejected');
 const bad6=join(root,'missing');assert.throws(()=>restore(edit(d=>d.entries.pop()),key,independent,bad6),/inventory_mismatch/);assert(!existsSync(bad6));pass('missing entry rejected');
 const existing=join(root,'existing');mkdirSync(existing);writeFileSync(join(existing,'sentinel.txt'),'keep',{flag:'wx'});
 assert.throws(()=>restore(encrypted,key,independent,existing),e=>e.code==='EEXIST');assert.deepEqual(readdirSync(existing),['sentinel.txt']);assert.equal(readFileSync(join(existing,'sentinel.txt'),'utf8'),'keep');pass('existing destination unchanged');
 assert.equal(hash(readFileSync(archive)),archiveHash);
 for(const p of independent)assert.equal(hash(readFileSync(join(source,p.name))),p.sha256);
 pass('archive and source unchanged');
 assert.equal(passes,12);
 console.log('R14B2_STRUCTURED_RECOVERY: 12/12 PASS; 33/33 files + 6/6 XML; synthetic; same Windows identity; ACL restoration not tested');
}finally{key.fill(0);wrong.fill(0);rmSync(root,{recursive:true,force:true});}
