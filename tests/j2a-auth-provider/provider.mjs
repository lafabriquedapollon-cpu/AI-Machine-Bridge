// Generic candidate; no live identifiers, credentials, provisioning or reset route.
const enc = new TextEncoder();
const hex = s => typeof s === 'string' && /^[0-9a-f]{64}$/.test(s);
const shape = (v,keys) => v && typeof v === 'object' && !Array.isArray(v) && Object.keys(v).sort().join(',')===keys;
const valid = (v,tx) => shape(v,'count,tip,transaction') && v.transaction===tx &&
 Number.isSafeInteger(v.count) && v.count>=0 && hex(v.tip) && (v.count!==0 || v.tip==='0'.repeat(64));
const bytes = s => Uint8Array.from(s.match(/../g).map(x=>parseInt(x,16)));
const out = (status,nonce,value) => new Response(JSON.stringify({nonce,value}),{status,headers:{'Content-Type':'application/json','Cache-Control':'no-store, private','X-Content-Type-Options':'nosniff'}});
export default {async fetch(req,env){
 const u=new URL(req.url);
 if(req.method!=='POST'||u.search||!['/read','/advance'].includes(u.pathname)) return out(404,null,'HOLD_route');
 const tx=env.TRANSACTION;
 if(typeof tx!=='string'||!tx||!hex(env.CLIENT_PUBLIC_KEY))return out(503,null,'HOLD_unprovisioned');
 let raw='',e;
 try {const b=await req.arrayBuffer();if(b.byteLength>2048)return out(413,null,'HOLD_size');raw=new TextDecoder('utf-8',{fatal:true}).decode(b);e=JSON.parse(raw);
 if(!shape(e,'nonce,operation,signature,timestamp,transaction,value')||e.transaction!==tx||e.operation!==u.pathname.slice(1)||!hex(e.nonce)||!Number.isSafeInteger(e.timestamp)||Math.abs(Math.floor(Date.now()/1000)-e.timestamp)>30||typeof e.signature!=='string'||! /^[0-9a-f]{128}$/.test(e.signature)||raw!==JSON.stringify(e))return out(401,null,'HOLD_auth');
 const msg=JSON.stringify(['AIMB-CHECKPOINT-V1',e.transaction,e.operation,e.timestamp,e.nonce,e.value]);
 const pk=await crypto.subtle.importKey('raw',bytes(env.CLIENT_PUBLIC_KEY),{name:'Ed25519'},false,['verify']);
 if(!await crypto.subtle.verify('Ed25519',pk,bytes(e.signature),enc.encode(msg)))return out(401,null,'HOLD_auth');
 }catch{return out(401,null,'HOLD_auth')}
 try {
 const db=env.CHECKPOINT;
 const read=async()=>{const row=await db.prepare('SELECT tx AS "transaction", n AS count, tip FROM checkpoint WHERE tx=? ORDER BY n DESC LIMIT 1').bind(tx).first();if(!valid(row,tx))throw Error('HOLD_missing');return row};
 if(e.operation==='read'){if(e.value!==null)return out(400,e.nonce,'HOLD_shape');return out(200,e.nonce,await read())}
 const v=e.value;
 if(!shape(v,'next,old')||!valid(v.old,tx)||!valid(v.next,tx)||v.next.count!==v.old.count+1||v.next.tip===v.old.tip)return out(400,e.nonce,'HOLD_transition');
 const {old,next}=v;
 const r=await db.prepare('INSERT INTO checkpoint(tx,n,tip) SELECT ?,?,? WHERE EXISTS (SELECT 1 FROM checkpoint WHERE tx=? AND n=? AND tip=?) AND ?=(SELECT MAX(n) FROM checkpoint WHERE tx=?) ON CONFLICT DO NOTHING').bind(tx,next.count,next.tip,tx,old.count,old.tip,old.count,tx).run();
 if(r.meta.changes!==1)return out(409,e.nonce,'HOLD_CAS_conflict');
 const current=await read();if(current.count!==next.count||current.tip!==next.tip)return out(409,e.nonce,'HOLD_readback');
 return out(200,e.nonce,current);
 }catch{return out(503,e.nonce,'HOLD_checkpoint')}
}};
