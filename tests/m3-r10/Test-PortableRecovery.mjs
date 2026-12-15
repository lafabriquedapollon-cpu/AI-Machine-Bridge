// Hosted Windows-only test with generated, non-sensitive data and ephemeral key.
import assert from 'node:assert/strict';
import {randomBytes,createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {mkdtempSync,writeFileSync,readFileSync,rmSync,mkdirSync} from 'node:fs';
import {join} from 'node:path';
import {tmpdir} from 'node:os';
import {fileURLToPath} from 'node:url';
import {seal,open} from '../../src/AimbPortableRecovery.mjs';
if(process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted'||process.platform!=='win32')throw Error('hosted_windows_only');
const dir=mkdtempSync(join(process.env.RUNNER_TEMP,'aimb-recovery-'));
const key=randomBytes(32);
const wrong=randomBytes(32);
const source=Buffer.concat([Buffer.from('synthetic AIMB recovery fixture\n'),randomBytes(65536)]);
const digest=b=>createHash('sha256').update(b).digest('hex');
let passes=0;
const pass=label=>{passes++;console.log('PASS: '+label);};
try{
 const encrypted=seal(source,key);
 const second=seal(source,key);
 assert(!encrypted.equals(second));pass('independent random nonces');
 assert(open(encrypted,key).equals(source));pass('byte-exact authenticated roundtrip');
 assert.throws(()=>open(encrypted,wrong),/recovery_authentication_failed/);pass('wrong recovery key refused');
 const bad=Buffer.from(encrypted);bad[bad.length-1]^=1;
 assert.throws(()=>open(bad,key),/recovery_authentication_failed/);pass('tampered ciphertext refused');
 assert.throws(()=>open(encrypted.subarray(0,-1),key),/recovery_authentication_failed/);pass('truncation refused');
 assert.throws(()=>open(encrypted,Buffer.alloc(31)),/invalid_recovery_key/);pass('invalid key size refused');
 assert.throws(()=>seal(Buffer.alloc(8*1024*1024+1),key),/invalid_payload_size/);pass('oversized payload refused');
 const archive=join(dir,'synthetic.recovery');
 writeFileSync(archive,encrypted,{flag:'wx'});
 const fresh=join(dir,'alternate-home');mkdirSync(fresh);
 const child=spawnSync(process.execPath,[fileURLToPath(new URL('./Recover-Fixture.mjs',import.meta.url)),archive],{
  env:{...process.env,USERPROFILE:fresh,HOME:fresh},input:key,encoding:'buffer',maxBuffer:1024*1024,timeout:15000
 });
 assert.equal(child.status,0);assert.equal(digest(child.stdout),digest(source));pass('fresh process recovery with separate key and alternate home');
 const failed=spawnSync(process.execPath,[fileURLToPath(new URL('./Recover-Fixture.mjs',import.meta.url)),archive],{input:wrong,encoding:'buffer',timeout:15000});
 assert.notEqual(failed.status,0);assert.equal(failed.stdout.length,0);pass('failed recovery emits no plaintext');
 assert(readFileSync(archive).equals(encrypted));pass('archive unchanged by recovery');
 assert.equal(passes,10);
 console.log('PORTABLE_RECOVERY: 10/10 PASS; synthetic data, no DPAPI, actual account-loss not tested');
}finally{key.fill(0);wrong.fill(0);source.fill(0);rmSync(dir,{recursive:true,force:true});}
