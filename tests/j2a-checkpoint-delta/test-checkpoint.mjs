// Checkpoint delta only. Inert local D1 fixture, no deployed Worker or machine endpoint.
// This validates monotonic compare-and-set, NOT independent administrative custody.
import assert from 'node:assert/strict';
import {Miniflare} from 'miniflare';
import {mkdtemp,rm} from 'node:fs/promises';
import {join} from 'node:path';
import {createHash,randomBytes} from 'node:crypto';
if(process.platform!=='win32'||process.env.GITHUB_ACTIONS!=='true'||
 process.env.RUNNER_ENVIRONMENT!=='github-hosted'||process.env.RUNNER_OS!=='Windows')
 throw Error('hosted_fixture_only');
const root=await mkdtemp(join(process.env.RUNNER_TEMP,'aimb-cp-delta-'));
const tx='fixture-'+randomBytes(16).toString('hex');
const zero='0'.repeat(64);
const hash=x=>createHash('sha256').update(x).digest('hex');
const valid=x=>x&&Object.keys(x).sort().join(',')==='count,tip,transaction'&&x.transaction===tx&&
 Number.isSafeInteger(x.count)&&x.count>=0&&x.count<1000&&/^[a-f0-9]{64}$/.test(x.tip)&&
 (x.count!==0||x.tip===zero);
const make=()=>new Miniflare({modules:true,script:'export default {fetch(){return new Response(null,{status:404})}}',
 compatibilityDate:'2025-11-01',host:'127.0.0.1',port:0,cf:false,
 d1Databases:{CHECKPOINT:'fixture-cp'},d1Persist:join(root,'db')});
let mf=make(), db;
const open=async()=>{db=await mf.getD1Database('CHECKPOINT')};
const read=async()=>{
 const row=await db.prepare('SELECT tx AS "transaction", n AS count, tip FROM checkpoint WHERE tx=? ORDER BY n DESC LIMIT 1').bind(tx).first();
 if(!valid(row))throw Error('HOLD_missing_checkpoint');
 return row;
};
// Append-only history, atomic predecessor match; no update/delete/reset operation in candidate.
// Actual service must authenticate caller and enforce this fixed interface; no direct DB access.
async function advance(old,next){
 if(!valid(old)||!valid(next)||next.count!==old.count+1||next.tip===old.tip)throw Error('HOLD_invalid_transition');
 const result=await db.prepare('INSERT INTO checkpoint(tx,n,tip) SELECT ?,?,? WHERE EXISTS (SELECT 1 FROM checkpoint WHERE tx=? AND n=? AND tip=?) AND ?=(SELECT MAX(n) FROM checkpoint WHERE tx=?) ON CONFLICT DO NOTHING')
 .bind(tx,next.count,next.tip,tx,old.count,old.tip,old.count,tx).run();
 if(result.meta.changes!==1)throw Error('HOLD_CAS_conflict');
 const current=await read();
 if(current.count!==next.count||current.tip!==next.tip)throw Error('HOLD_readback_mismatch');
 return current;
}
const guard=async local=>{assert.deepEqual(await read(),local,'HOLD_checkpoint_mismatch')};
try{
 await open();
 // Separate explicit fixture provisioning. Never automatic on restart.
 await db.prepare('CREATE TABLE checkpoint(tx TEXT NOT NULL,n INTEGER NOT NULL CHECK(n>=0),tip TEXT NOT NULL,PRIMARY KEY(tx,n))').run();
 await assert.rejects(read,/HOLD_missing_checkpoint/);
 await db.prepare('INSERT INTO checkpoint VALUES(?,0,?)').bind(tx,zero).run();
 const start={transaction:tx,count:0,tip:zero};
 const first={transaction:tx,count:1,tip:hash('fixture-event-1')};
 await guard(start);assert.deepEqual(await advance(start,first),first);
 await assert.rejects(advance(start,first),/HOLD_CAS_conflict/);
 await assert.rejects(advance(first,{...first,count:3,tip:hash('skip')}),/HOLD_invalid_transition/);
 await assert.rejects(guard(start),/HOLD_checkpoint_mismatch/);
 await mf.dispose();mf=make();await open();await guard(first);
 const a={transaction:tx,count:2,tip:hash('fixture-event-2a')};
 const b={transaction:tx,count:2,tip:hash('fixture-event-2b')};
 const race=await Promise.allSettled([advance(first,a),advance(first,b)]);
 assert.equal(race.filter(x=>x.status==='fulfilled').length,1);
 assert.equal(race.filter(x=>x.status==='rejected'&&/HOLD_CAS_conflict/.test(x.reason.message)).length,1);
 const winner=race.find(x=>x.status==='fulfilled').value;
 await guard(winner);await assert.rejects(guard(first),/HOLD_checkpoint_mismatch/);
 await mf.dispose();mf=make();await open();await guard(winner);
 assert.equal((await db.prepare('SELECT COUNT(*) AS n FROM checkpoint WHERE tx=?').bind(tx).first()).n,3);
 console.log('J2A_CHECKPOINT_D1_DELTA: PASS; missing state, stale CAS, skipped count, old journal refused; concurrent CAS 1/2 accepted; restart persistence; LAB_ONLY');
 console.log('Independent custody, authenticated remote provider, and physical admission NOT established.');
}finally{try{await mf.dispose()}finally{await rm(root,{recursive:true,force:true})}}
