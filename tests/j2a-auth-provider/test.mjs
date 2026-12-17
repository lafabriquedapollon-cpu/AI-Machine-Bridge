import assert from 'node:assert/strict';
import {Miniflare} from 'miniflare';
import {readFile} from 'node:fs/promises';
import {generateKeyPairSync,sign,randomBytes,createHash} from 'node:crypto';
if(process.platform!=='win32'||process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted')throw Error('hosted_fixture_only');
const tx='fixture-'+randomBytes(16).toString('hex');
const kp=generateKeyPairSync('ed25519'),wrong=generateKeyPairSync('ed25519');
const pub=kp.publicKey.export({format:'jwk'}).x;
const key=Buffer.from(pub,'base64url').toString('hex');
const mf=new Miniflare({modules:true,script:await readFile(new URL('./provider.mjs',import.meta.url),'utf8'),compatibilityDate:'2025-11-01',host:'127.0.0.1',port:0,cf:false,d1Databases:{CHECKPOINT:'fixture'},bindings:{TRANSACTION:tx,CLIENT_PUBLIC_KEY:key}});
const db=await mf.getD1Database('CHECKPOINT');
const make=(operation,value,{transaction=tx,timestamp=Math.floor(Date.now()/1000),privateKey=kp.privateKey}={})=>{
 const nonce=randomBytes(32).toString('hex');const signature=sign(null,Buffer.from(JSON.stringify(['AIMB-CHECKPOINT-V1',transaction,operation,timestamp,nonce,value])),privateKey).toString('hex');
 return {nonce,operation,signature,timestamp,transaction,value};
};
const send=async(e,path='/'+e.operation)=>{const r=await mf.dispatchFetch('http://localhost'+path,{method:'POST',body:JSON.stringify(e)});assert.match(r.headers.get('cache-control'),/no-store/);return {status:r.status,...await r.json()}};
const hash=s=>createHash('sha256').update(s).digest('hex');
try{
 await db.prepare('CREATE TABLE checkpoint(tx TEXT NOT NULL,n INTEGER NOT NULL CHECK(n>=0),tip TEXT NOT NULL,PRIMARY KEY(tx,n))').run();
 assert.equal((await send(make('read',null))).status,503);
 const initial={transaction:tx,count:0,tip:'0'.repeat(64)};
 await db.prepare('INSERT INTO checkpoint VALUES(?,?,?)').bind(tx,0,initial.tip).run();
 const rq=make('read',null),read=await send(rq);assert.equal(read.status,200);assert.equal(read.nonce,rq.nonce);assert.deepEqual(read.value,initial);
 assert.equal((await send(make('read',null,{privateKey:wrong.privateKey}))).status,401);
 assert.equal((await send(make('read',null,{timestamp:Math.floor(Date.now()/1000)-60}))).status,401);
 assert.equal((await send(make('read',null,{transaction:'other'}))).status,401);
 assert.equal((await send({...make('read',null),nonce:randomBytes(32).toString('hex')})).status,401);
 assert.equal((await send(make('read',null),'/reset')).status,404);
 const next={transaction:tx,count:1,tip:hash('event')};
 const adv=make('advance',{old:initial,next});
 const tampered={...adv,value:{old:initial,next:{...next,tip:hash('tampered')}}};assert.equal((await send(tampered)).status,401);
 const ok=await send(adv);assert.equal(ok.status,200);assert.equal(ok.nonce,adv.nonce);assert.deepEqual(ok.value,next);
 assert.equal((await send(adv)).status,409);
 assert.equal((await send(make('advance',{old:next,next:{...next,count:3,tip:hash('skip')}}))).status,400);
 assert.deepEqual((await send(make('read',null))).value,next);
 assert.equal((await db.prepare('SELECT COUNT(*) AS n FROM checkpoint').first()).n,2);
 console.log('J2A_AUTH_PROVIDER_DELTA PASS: signed read and CAS, bad key, stale signature, wrong tx, nonce/body tamper, replay advance, reset absent, missing state HOLD. LAB ONLY; no remote custody or TLS qualification.');
}finally{await mf.dispose()}
