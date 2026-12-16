// Disposable hosted Windows test only. Fixed receipts; no command endpoint.
import http from 'node:http';
import {Miniflare} from 'miniflare';
import {randomBytes} from 'node:crypto';
import {fileURLToPath} from 'node:url';
import {generateKeyPairSync,verify,createHash} from 'node:crypto';
import {mkdtemp,readFile,rm,access} from 'node:fs/promises';
import {join} from 'node:path';
import {spawn} from 'node:child_process';
if(process.platform!=='win32'||process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted'||process.env.RUNNER_OS!=='Windows')throw Error('hosted_windows_only');
const root=await mkdtemp(join(process.env.RUNNER_TEMP,'aimb-proof-'));
const {privateKey,publicKey}=generateKeyPairSync('rsa',{modulusLength:2048});
const jwk=privateKey.export({format:'jwk'});
const xml='<RSAKeyValue>'+[['Modulus','n'],['Exponent','e'],['P','p'],['Q','q'],['DP','dp'],['DQ','dq'],['InverseQ','qi'],['D','d']].map(([t,k])=>'<'+t+'>'+Buffer.from(jwk[k],'base64url').toString('base64')+'</'+t+'>').join('')+'</RSAKeyValue>';
const labels=['POC1 local read','POC2 exclusive create and independent readback','overwrite refused','POC3 signed local modification','POC3 exact restore','POC4 reversible removal and absence','POC4 exact restore','existing dispatcher remains closed to deletion','neighbor unchanged'];
const states=[null,'AIMB lab original','AIMB lab original','AIMB lab modified','AIMB lab original',null,'AIMB lab original','AIMB lab original','AIMB lab original'];
const hash=b=>createHash('sha256').update(b).digest('hex');
const readToken=randomBytes(32).toString('hex');
const makeRuntime=()=>new Miniflare({modules:true,scriptPath:fileURLToPath(new URL('./lab-persistent-worker.mjs',import.meta.url)),compatibilityDate:'2025-11-01',host:'127.0.0.1',port:0,cf:false,d1Databases:{LAB_DB:'aimb-lab-evidence-v1'},d1Persist:join(root,'d1-lab'),bindings:{LAB_ONLY:'true',LAB_PUBLIC_JWK:JSON.stringify(publicKey.export({format:'jwk'})),LAB_READ_TOKEN:readToken}});
let mf=makeRuntime(),lastWire=null,midRestart=false;
const restart=async()=>{await mf.dispose();mf=makeRuntime();await mf.ready;};
const provision=async()=>{
 const db=await mf.getD1Database('LAB_DB');
 await db.prepare('CREATE TABLE receipts(seq INTEGER PRIMARY KEY CHECK(seq BETWEEN 0 AND 8),nonce TEXT NOT NULL UNIQUE,ts TEXT NOT NULL,signature TEXT NOT NULL,body TEXT NOT NULL)').run();
 await db.prepare('CREATE TABLE diagnostics(id INTEGER PRIMARY KEY CHECK(id=1),tamper INTEGER NOT NULL,replay INTEGER NOT NULL)').run();
 await db.prepare('INSERT INTO diagnostics VALUES(1,0,0)').run();
};
const forward=async(raw,ts,nonce,sig,expected)=>{
 const r=await mf.dispatchFetch('http://lab.invalid/fixture/evidence',{method:'POST',headers:{'x-bridge-timestamp':ts,'x-bridge-nonce':nonce,'x-bridge-signature':sig,'content-type':'application/json'},body:raw});
 if(r.status!==expected)throw Error('worker_evidence_status_'+r.status+'_expected_'+expected);
 const x=await r.json();
 return x;
};
const mcp=async(method,params,id,auth=true)=>{
 const body={jsonrpc:'2.0',method,params,...(id===undefined?{}:{id})};
 return mf.dispatchFetch('http://lab.invalid/mcp',{method:'POST',headers:{'content-type':'application/json','accept':'application/json, text/event-stream','MCP-Protocol-Version':'2025-06-18',...(auth?{authorization:'Bearer '+readToken}:{})},body:JSON.stringify(body)});
};
let accepted=0,tamper=0,replay=0;const nonces=new Set();
const send=(res,status,obj)=>{res.writeHead(status,{'content-type':'application/json'});res.end(JSON.stringify(obj));};
const server=http.createServer(async(req,res)=>{
 try{
  if(req.method!=='POST'||req.url!=='/fixture/evidence')return send(res,404,{ok:false});
  const chunks=[];let size=0;for await(const b of req){size+=b.length;if(size>1024)return send(res,413,{ok:false});chunks.push(b);}
  const raw=Buffer.concat(chunks),ts=req.headers['x-bridge-timestamp'],nonce=req.headers['x-bridge-nonce'],sig=req.headers['x-bridge-signature'];
  if(typeof ts!=='string'||!/^\d{10}$/.test(ts)||Math.abs(Date.now()/1000-Number(ts))>90||typeof nonce!=='string'||!/^[a-f0-9]{32}$/.test(nonce)||typeof sig!=='string'||!/^[A-Za-z0-9_-]{342}$/.test(sig))return send(res,401,{ok:false});
  if(!verify('RSA-SHA256',Buffer.concat([Buffer.from(ts+'\n'+nonce+'\n'),raw]),publicKey,Buffer.from(sig,'base64url'))){await forward(raw,ts,nonce,sig,401);tamper++;return send(res,401,{ok:false});}
  if(nonces.has(nonce)){await forward(raw,ts,nonce,sig,409);replay++;return send(res,409,{ok:false});}
  nonces.add(nonce);
  const x=JSON.parse(raw.toString('utf8'));
  if(!x||Object.keys(x).sort().join(',')!=='label,ok,schema,seq'||x.schema!=='aimb-lab-receipt/v1'||x.seq!==accepted||x.ok!==true||x.label!==labels[accepted])return send(res,400,{ok:false});
  const expected=states[accepted],path=join(root,'note.txt');
  if(expected===null){try{await access(path);throw Error('unexpected_target');}catch(e){if(e.code!=='ENOENT')throw e;}}
  else if(hash(await readFile(path))!==hash(expected))throw Error('independent_target_mismatch');
  if(hash(await readFile(join(root,'neighbor.txt')))!==hash('invariant'))throw Error('neighbor_mismatch');
  const ack=await forward(raw,ts,nonce,sig,200);if(ack.received!==true||ack.seq!==x.seq)throw Error('worker_ack_mismatch');accepted++;lastWire={raw,ts,nonce,sig};
  if(accepted===4){
   await restart();
   const p=(await (await mcp('tools/call',{name:'read_lab_evidence',arguments:{}},90)).json()).result?.structuredContent;
   if(p?.accepted!==4||p.tamper_refused!==1||p.replay_refused!==1||p.complete!==false)throw Error('mid_restart_mismatch');
   midRestart=true;
  }
  return send(res,200,{received:true,seq:x.seq});
 }catch(e){console.error('peer rejected fixture evidence:',e.message);return send(res,500,{ok:false});}
});
try{
 await provision();
 await new Promise((yes,no)=>{server.once('error',no);server.listen(0,'127.0.0.1',yes);});
 const child=spawn('pwsh',['-NoProfile','-NonInteractive','-File','tests/vm-first/Test-SignedCrudEvidence.ps1'],{stdio:'inherit',env:{...process.env,AIMB_LAB_RECEIPT_ROOT:root,AIMB_LAB_RECEIPT_PORT:String(server.address().port),AIMB_LAB_RECEIPT_KEY:xml}});
 const timer=setTimeout(()=>child.kill(),60000);
 try{await new Promise((yes,no)=>{child.once('error',no);child.once('exit',code=>code===0?yes():no(Error('fixture_failed_'+code)));});}finally{clearTimeout(timer);}
 if(accepted!==9||tamper!==1||replay!==1)throw Error('receipt_counts_mismatch');
 const unauthorized=await mcp('tools/list',{},1,false);
 if(unauthorized.status!==401)throw Error('mcp_auth_missing');
 const init=await (await mcp('initialize',{protocolVersion:'2025-06-18',capabilities:{},clientInfo:{name:'vm-fixture',version:'1'}},2)).json();
 if(init.result?.protocolVersion!=='2025-06-18')throw Error('mcp_init');
 if((await mcp('notifications/initialized',{},undefined)).status!==202)throw Error('mcp_notification');
 const list=await (await mcp('tools/list',{},3)).json();
 if(list.result?.tools?.length!==1||list.result.tools[0].name!=='read_lab_evidence'||list.result.tools[0].annotations.readOnlyHint!==true)throw Error('mcp_catalog');
 const evidence=await (await mcp('tools/call',{name:'read_lab_evidence',arguments:{}},4)).json();
 const p=evidence.result?.structuredContent;
 if(!p||p.accepted!==9||p.tamper_refused!==1||p.replay_refused!==1||p.complete!==true||p.remote_commands!==false||p.operational_authorization!==false)throw Error('mcp_evidence');
 const denied=await (await mcp('tools/call',{name:'modify_workspace_text',arguments:{}},5)).json();
 if(denied.error?.code!==-32602)throw Error('unexpected_mutation_tool');
 const extra=await (await mcp('tools/call',{name:'read_lab_evidence',arguments:{path:'anything'}},6)).json();
 if(extra.error?.code!==-32602)throw Error('unexpected_arguments');
 const after=await (await mcp('tools/call',{name:'read_lab_evidence',arguments:{}},7)).json();
 if(JSON.stringify(after.result?.structuredContent)!==JSON.stringify(p))throw Error('refusal_changed_state');
 if(!midRestart||!lastWire)throw Error('mid_restart_missing');
 await restart();
 const read=async()=>(await (await mcp('tools/call',{name:'read_lab_evidence',arguments:{}},91)).json()).result?.structuredContent;
 if(JSON.stringify(await read())!==JSON.stringify(p))throw Error('final_restart_mismatch');
 const db=await mf.getD1Database('LAB_DB');
 const rows=(await db.prepare('SELECT seq,nonce,ts,signature,body FROM receipts ORDER BY seq').all()).results;
 if(rows.length!==9||!rows.every((row,i)=>row.seq===i&&JSON.parse(row.body).label===labels[i]&&verify('RSA-SHA256',Buffer.from(row.ts+'\n'+row.nonce+'\n'+row.body),publicKey,Buffer.from(row.signature,'base64url'))))throw Error('stored_receipt_integrity');
 const x=lastWire;
 await forward(x.raw,x.ts,x.nonce,x.sig,409);
 const replayed=await read();
 if(replayed.accepted!==9||replayed.replay_refused!==2||replayed.tamper_refused!==1||!replayed.complete)throw Error('restart_replay_mismatch');
 console.log('VM_D1_PERSISTENCE: mid-run restart 4/4, full restart 9/9, stored signatures 9/9, replay after restart refused; LAB_ONLY');
 console.log('VM_WORKER_MCP_READBACK: 9/9 signed receipts, 8/8 MCP assertions; LAB_ONLY');
 console.log('VM_SIGNED_CRUD_EVIDENCE: 9/9 independent file-state checks and signed ACKs, 1 tamper + 1 replay refused; no remote commands or MCP/Cloudflare admission');
}finally{server.closeAllConnections();await new Promise(yes=>server.close(yes));try{await mf.dispose();}finally{await rm(root,{recursive:true,force:true});}}
