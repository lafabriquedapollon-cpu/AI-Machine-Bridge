// Disposable hosted Windows test only. Fixed receipts; no command endpoint.
import http from 'node:http';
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
let accepted=0,tamper=0,replay=0;const nonces=new Set();
const send=(res,status,obj)=>{res.writeHead(status,{'content-type':'application/json'});res.end(JSON.stringify(obj));};
const server=http.createServer(async(req,res)=>{
 try{
  if(req.method!=='POST'||req.url!=='/fixture/evidence')return send(res,404,{ok:false});
  const chunks=[];let size=0;for await(const b of req){size+=b.length;if(size>1024)return send(res,413,{ok:false});chunks.push(b);}
  const raw=Buffer.concat(chunks),ts=req.headers['x-bridge-timestamp'],nonce=req.headers['x-bridge-nonce'],sig=req.headers['x-bridge-signature'];
  if(typeof ts!=='string'||!/^\d{10}$/.test(ts)||Math.abs(Date.now()/1000-Number(ts))>90||typeof nonce!=='string'||!/^[a-f0-9]{32}$/.test(nonce)||typeof sig!=='string'||!/^[A-Za-z0-9_-]{342}$/.test(sig))return send(res,401,{ok:false});
  if(!verify('RSA-SHA256',Buffer.concat([Buffer.from(ts+'\n'+nonce+'\n'),raw]),publicKey,Buffer.from(sig,'base64url'))){tamper++;return send(res,401,{ok:false});}
  if(nonces.has(nonce)){replay++;return send(res,409,{ok:false});}
  nonces.add(nonce);
  const x=JSON.parse(raw.toString('utf8'));
  if(!x||Object.keys(x).sort().join(',')!=='label,ok,schema,seq'||x.schema!=='aimb-lab-receipt/v1'||x.seq!==accepted||x.ok!==true||x.label!==labels[accepted])return send(res,400,{ok:false});
  const expected=states[accepted],path=join(root,'note.txt');
  if(expected===null){try{await access(path);throw Error('unexpected_target');}catch(e){if(e.code!=='ENOENT')throw e;}}
  else if(hash(await readFile(path))!==hash(expected))throw Error('independent_target_mismatch');
  if(hash(await readFile(join(root,'neighbor.txt')))!==hash('invariant'))throw Error('neighbor_mismatch');
  accepted++;return send(res,200,{received:true,seq:x.seq});
 }catch(e){console.error('peer rejected fixture evidence:',e.message);return send(res,500,{ok:false});}
});
try{
 await new Promise((yes,no)=>{server.once('error',no);server.listen(0,'127.0.0.1',yes);});
 const child=spawn('pwsh',['-NoProfile','-NonInteractive','-File','tests/vm-first/Test-SignedCrudEvidence.ps1'],{stdio:'inherit',env:{...process.env,AIMB_LAB_RECEIPT_ROOT:root,AIMB_LAB_RECEIPT_PORT:String(server.address().port),AIMB_LAB_RECEIPT_KEY:xml}});
 const timer=setTimeout(()=>child.kill(),60000);
 try{await new Promise((yes,no)=>{child.once('error',no);child.once('exit',code=>code===0?yes():no(Error('fixture_failed_'+code)));});}finally{clearTimeout(timer);}
 if(accepted!==9||tamper!==1||replay!==1)throw Error('receipt_counts_mismatch');
 console.log('VM_SIGNED_CRUD_EVIDENCE: 9/9 independent file-state checks and signed ACKs, 1 tamper + 1 replay refused; no remote commands or MCP/Cloudflare admission');
}finally{server.closeAllConnections();await new Promise(yes=>server.close(yes));await rm(root,{recursive:true,force:true});}
