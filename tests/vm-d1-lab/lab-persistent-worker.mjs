// LAB FIXTURE ONLY. Read-only MCP evidence, no commands or production bindings.
const labels=['POC1 local read','POC2 exclusive create and independent readback','overwrite refused','POC3 signed local modification','POC3 exact restore','POC4 reversible removal and absence','POC4 exact restore','existing dispatcher remains closed to deletion','neighbor unchanged'];
const enc=new TextEncoder();
async function snapshot(db){
 const row=await db.prepare('SELECT (SELECT COUNT(*) FROM receipts) AS accepted,tamper,replay FROM diagnostics WHERE id=1').first();
 if(!row)throw Error('unprovisioned_fixture');
 return row;
}
const json=(x,status=200)=>Response.json(x,{status});
const decode=s=>Uint8Array.from(atob(s.replace(/-/g,'+').replace(/_/g,'/')+'='.repeat((4-s.length%4)%4)),c=>c.charCodeAt(0));
const exact=(x,k)=>x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).sort().join(',')===k;
const rpc=(id,result)=>json({jsonrpc:'2.0',id,result});
const err=(id,code,message)=>json({jsonrpc:'2.0',id,error:{code,message}});
export default {async fetch(req,env){
 if(env.LAB_ONLY!=='true'||!env.LAB_DB||req.method!=='POST')return json({ok:false},404);
 const path=new URL(req.url).pathname;
 if(path==='/fixture/evidence'){
  const ts=req.headers.get('x-bridge-timestamp'),nonce=req.headers.get('x-bridge-nonce'),sig=req.headers.get('x-bridge-signature');
  if(!ts||!/^\d{10}$/.test(ts)||Math.abs(Date.now()/1000-Number(ts))>90||!nonce||!/^[a-f0-9]{32}$/.test(nonce)||!sig||!/^[A-Za-z0-9_-]{342}$/.test(sig))return json({ok:false},401);
  const raw=new Uint8Array(await req.arrayBuffer());
  if(raw.length>1024)return json({ok:false},413);
  const prefix=enc.encode(ts+'\n'+nonce+'\n'),msg=new Uint8Array(prefix.length+raw.length);msg.set(prefix);msg.set(raw,prefix.length);
  const key=await crypto.subtle.importKey('jwk',JSON.parse(env.LAB_PUBLIC_JWK),{name:'RSASSA-PKCS1-v1_5',hash:'SHA-256'},false,['verify']);
  if(!await crypto.subtle.verify('RSASSA-PKCS1-v1_5',key,decode(sig),msg)){await env.LAB_DB.prepare('UPDATE diagnostics SET tamper=tamper+1 WHERE id=1').run();return json({ok:false},401);}
  if(await env.LAB_DB.prepare('SELECT seq FROM receipts WHERE nonce=?').bind(nonce).first()){await env.LAB_DB.prepare('UPDATE diagnostics SET replay=replay+1 WHERE id=1').run();return json({ok:false},409);}
  let x;try{x=JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(raw));}catch{return json({ok:false},400);}
  if(!exact(x,'label,ok,schema,seq')||x.schema!=='aimb-lab-receipt/v1'||!Number.isInteger(x.seq)||x.seq<0||x.seq>=labels.length||x.label!==labels[x.seq]||x.ok!==true)return json({ok:false},400);
  await snapshot(env.LAB_DB);
  const inserted=await env.LAB_DB.prepare('INSERT INTO receipts(seq,nonce,ts,signature,body) SELECT ?,?,?,?,? WHERE ?=(SELECT COUNT(*) FROM receipts) ON CONFLICT DO NOTHING').bind(x.seq,nonce,ts,sig,new TextDecoder().decode(raw),x.seq).run();
  if(inserted.meta.changes!==1){
   if(await env.LAB_DB.prepare('SELECT seq FROM receipts WHERE nonce=?').bind(nonce).first()){await env.LAB_DB.prepare('UPDATE diagnostics SET replay=replay+1 WHERE id=1').run();return json({ok:false},409);}
   return json({ok:false},409);
  }
  return json({received:true,seq:x.seq});
 }
 if(path!=='/mcp')return json({ok:false},404);
 if(req.headers.get('authorization')!=='Bearer '+env.LAB_READ_TOKEN)return json({ok:false},401);
 let x;try{x=await req.json();}catch{return err(null,-32700,'Parse error');}
 if(!x||x.jsonrpc!=='2.0'||typeof x.method!=='string')return err(null,-32600,'Invalid request');
 if(x.method==='initialize'){
  if(x.params?.protocolVersion!=='2025-06-18')return err(x.id,-32602,'Unsupported fixture version');
  return rpc(x.id,{protocolVersion:'2025-06-18',capabilities:{tools:{}},serverInfo:{name:'aimb-lab-evidence-only',version:'1.0.0'}});
 }
 if(req.headers.get('MCP-Protocol-Version')!=='2025-06-18')return json({ok:false},400);
 if(x.method==='notifications/initialized')return new Response(null,{status:202});
 if(x.method==='tools/list')return rpc(x.id,{tools:[{name:'read_lab_evidence',description:'Read synthetic receipt counts only; no machine access.',inputSchema:{type:'object',properties:{},additionalProperties:false},annotations:{readOnlyHint:true,destructiveHint:false}}]});
 if(x.method==='tools/call'){
  if(x.params?.name!=='read_lab_evidence'||!exact(x.params.arguments??{},''))return err(x.id,-32602,'Tool or arguments not allowed');
  const d=await snapshot(env.LAB_DB);
  const report={scope:'LAB_ONLY',accepted:d.accepted,tamper_refused:d.tamper,replay_refused:d.replay,complete:d.accepted===9,remote_commands:false,operational_authorization:false};
  return rpc(x.id,{content:[{type:'text',text:JSON.stringify(report)}],structuredContent:report,isError:false});
 }
 return err(x.id,-32601,'Method not found');
}};
