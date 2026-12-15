// Test-only independent loopback peer with ephemeral RSA key and synthetic files.
import http from 'node:http';
import {generateKeyPairSync, verify, createHash, X509Certificate} from 'node:crypto';
import {mkdtemp, writeFile, mkdir, rm, readFile, copyFile} from 'node:fs/promises';
import {join, resolve} from 'node:path';
import {spawn,execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';
if(process.env.GITHUB_ACTIONS!=='true'||process.env.RUNNER_ENVIRONMENT!=='github-hosted'||process.platform!=='win32')throw Error('hosted_windows_only');
const exact=process.argv.includes('--exact-candidate');
const lifecycle=process.argv.includes('--vm-lifecycle');
const full=process.argv.includes('--r12-startup');
const certificate=full||lifecycle||process.argv.includes('--certificate-candidate');
if(full&&lifecycle)throw Error('fixture_mode_conflict');
if(exact&&certificate)throw Error('fixture_mode_conflict');
if(exact&&process.env.AIMB_PRIVATE_REPO!=='true')throw Error('private_repo_required');
const tmp=await mkdtemp(join(process.env.RUNNER_TEMP,'aimb-r5-http-'));
const workspace=join(tmp,full?'AI_Machine_Bridge_Workspace':'fixture');
const keyPath=join(tmp,'fixture-key.xml');
const {privateKey,publicKey:generatedPublicKey}=generateKeyPairSync('rsa',{modulusLength:2048});
let publicKey=generatedPublicKey;
const agentRoot=join(tmp,'agent');
const manageCert=fileURLToPath(new URL('../m3-r6/Manage-FixtureCertificate.ps1',import.meta.url));
const manage=(action)=>execFileSync('powershell.exe',['-NoProfile','-NonInteractive','-File',manageCert,'-Action',action,'-FixtureRoot',agentRoot],{stdio:'inherit'});
const jwk=privateKey.export({format:'jwk'});
const b64=v=>Buffer.from(v,'base64url').toString('base64');
const xml='<RSAKeyValue>'+[['Modulus','n'],['Exponent','e'],['P','p'],['Q','q'],['DP','dp'],['DQ','dq'],['InverseQ','qi'],['D','d']].map(([tag,k])=>'<'+tag+'>'+b64(jwk[k])+'</'+tag+'>').join('')+'</RSAKeyValue>';
const device='ci-m3-r5-isolated';
const original='fixture-'+String.fromCharCode(0xe9);
const created='fixture-created';
const sha=s=>createHash('sha256').update(s,'utf8').digest('hex');
const jobs=[
 {id:'10000000-0000-4000-8000-000000000001',action:'list_workspace_files',filename:null,content_text:null,content_sha256:null},
 {id:'10000000-0000-4000-8000-000000000002',action:'read_workspace_text',filename:'note.txt',content_text:null,content_sha256:null},
 {id:'10000000-0000-4000-8000-000000000003',action:'create_workspace_text',filename:'created.txt',content_text:created,content_sha256:sha('created.txt\n'+created)}
];
let completed=0, leased=false, tamper=0,replay=0,shape=0,validPoll=0;
const nonces=new Set();
const keys=(obj,expected)=>obj&&typeof obj==='object'&&!Array.isArray(obj)&&Object.keys(obj).sort().join(',')===expected;
const send=(res,status,obj)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(obj));};
const server=http.createServer(async(req,res)=>{
 try{
  const purpose=req.url==='/fixture/poll'?'poll':req.url==='/fixture/result'?'result':null;
  if(req.method!=='POST'||!purpose)return send(res,404,{ok:false});
  let chunks=[],len=0;
  for await(const c of req){len+=c.length;if(len>14000)return send(res,413,{ok:false});chunks.push(c);}
  const body=Buffer.concat(chunks);
  const ts=req.headers['x-bridge-timestamp'],nonce=req.headers['x-bridge-nonce'],sig=req.headers['x-bridge-signature'];
  if(typeof ts!=='string'||typeof nonce!=='string'||typeof sig!=='string'||!/^\d{10,12}$/.test(ts)||!/^[A-Za-z0-9_-]{16,64}$/.test(nonce)||!/^[A-Za-z0-9_-]{200,1000}$/.test(sig)||Math.abs(Date.now()/1000-Number(ts))>90)return send(res,401,{ok:false});
  if(!verify('RSA-SHA256',Buffer.concat([Buffer.from(ts+'\n'+nonce+'\n'),body]),publicKey,Buffer.from(sig,'base64url'))){tamper++;return send(res,401,{ok:false});}
  if(nonces.has(nonce)){replay++;return send(res,409,{ok:false});}
  nonces.add(nonce);
  const x=JSON.parse(body.toString('utf8'));
  if(x.device_id!==device||x.purpose!==purpose||x.agent_version!=='0.5.0')return send(res,400,{ok:false});
  const job=jobs[completed];
  if(purpose==='poll'){
   if(!keys(x,'agent_version,device_id,purpose')||!job||leased)return send(res,400,{ok:false});
   validPoll++;leased=true;return send(res,200,{ok:true,command:job});
  }
  if(!keys(x,'action,agent_version,device_id,job_id,purpose,result')||!job||!leased||x.job_id!==job.id||x.action!==job.action)return send(res,400,{ok:false});
  const r=x.result;
  let ok=false;
  if(job.action==='list_workspace_files'){
   ok=keys(r,'files,ok,truncated')&&r.ok===true&&r.truncated===false&&Array.isArray(r.files)&&r.files.length===1&&keys(r.files[0],'name,size_bytes')&&r.files[0].name==='note.txt'&&r.files[0].size_bytes===Buffer.byteLength(original);
  }else if(job.action==='read_workspace_text'){
   ok=keys(r,'content,filename,ok,size_bytes')&&r.ok===true&&r.filename==='note.txt'&&r.content===original&&r.size_bytes===Buffer.byteLength(original);
  }else if(job.action==='create_workspace_text'){
   ok=keys(r,'created,filename,ok,sha256,size_bytes')&&r.ok===true&&r.created===true&&r.filename==='created.txt'&&r.sha256===job.content_sha256&&r.size_bytes===Buffer.byteLength(created);
  }
  if(!ok){shape++;return send(res,400,{ok:false,error:'bad_result'});}
  completed++;leased=false;
  return send(res,200,{ok:true,received:true});
 }catch{send(res,500,{ok:false});}
});
try{
 await mkdir(workspace);
 await writeFile(join(workspace,'note.txt'),original,'utf8');
 if(full){
  await mkdir(agentRoot);
  manage('Create');
  publicKey=new X509Certificate(await readFile(join(agentRoot,'public.cer'))).publicKey;
 }else if(certificate){
  await mkdir(agentRoot);
  const pins={
   'AimbWorkspaceRead.psm1':'320913a687a29a132c8a88b6395e7546dc2fd02ae38f59b4bc6cd9dbc8cdb44d',
   'AimbWorkspaceDispatch.psm1':'6b56125b9e723f3fa0a1c4c882049b7d260a099a1966081740c593a580e08c98',
   'AimbWorkspaceCycle.psm1':'23d202d3936a52c4178110106745b6faccde76c2b0ff45b626706cd92576d915'
  };
  for(const [name,pin] of Object.entries(pins)){
   const bytes=execFileSync('git',['show','HEAD:src/'+name],{cwd:process.env.GITHUB_WORKSPACE});
   if(createHash('sha256').update(bytes).digest('hex')!==pin)throw Error('module_pin_'+name);
   await writeFile(join(agentRoot,name),bytes);
  }
  const block=execFileSync('git',['show','HEAD:tests/r21/workspace-review-block.ps1'],{cwd:process.env.GITHUB_WORKSPACE});
  if(createHash('sha256').update(block).digest('hex')!=='78f4b05ff9d92051ec474ea346d8bf25f392e472d14f555958e9f041bcf23d21')throw Error('review_block_pin');
  await writeFile(join(agentRoot,'workspace-review-block.ps1'),block);
  await copyFile(fileURLToPath(new URL('../m3-r6/WorkspaceVmAgent.ps1',import.meta.url)),join(agentRoot,'WorkspaceVmAgent.ps1'));
  manage('Create');
  publicKey=new X509Certificate(await readFile(join(agentRoot,'public.cer'))).publicKey;
  console.log('VM_AGENT_STAGE: 3/3 exact module pins, reviewed block pin, ephemeral CurrentUser certificate');
 }else await writeFile(keyPath,xml,'utf8');
 await new Promise((yes,no)=>{server.once('error',no);server.listen(0,'127.0.0.1',yes);});
 if(full){
  const stage=fileURLToPath(new URL('../m3-r13/Stage-IsolatedCandidate.ps1',import.meta.url));
  execFileSync('powershell.exe',['-NoProfile','-NonInteractive','-File',stage,'-FixtureRoot',agentRoot,'-Port',String(server.address().port)],{stdio:'inherit'});
 }
 const script=full?join(agentRoot,'workspace-agent.ps1'):lifecycle?fileURLToPath(new URL('../m3-r7/Test-InstalledLifecycle.ps1',import.meta.url)):certificate?join(agentRoot,'WorkspaceVmAgent.ps1'):fileURLToPath(new URL(exact?'../m3-r6/Test-ExactCandidate.ps1':'./Test-SignedLoopback.ps1',import.meta.url));
 const child=spawn('powershell.exe',['-NoProfile','-NonInteractive','-File',script],{stdio:'inherit',env:{...process.env,AIMB_FIXTURE_PORT:String(server.address().port),AIMB_FIXTURE_ROOT:workspace,AIMB_FIXTURE_KEY:keyPath,AIMB_FIXTURE_AGENT:agentRoot,...(full?{USERPROFILE:tmp,HOME:tmp}:{})}});
 const timer=setTimeout(()=>child.kill(),lifecycle?150000:60000);
 try{await new Promise((yes,no)=>{child.once('error',no);child.once('exit',(code)=>code===0?yes():no(Error('client_failed_'+code)));});}
 finally{clearTimeout(timer);}
 if(completed!==3||validPoll!==3||tamper!==((exact||certificate)?0:1)||replay!==((exact||certificate)?0:3)||shape!==((exact||certificate)?0:1)||leased)throw Error('peer_counts_mismatch');
 if(full){
  const log=await readFile(join(agentRoot,'workspace-agent.log'),'utf8');
  if((log.match(/channel=workspace phase=result event=ack_received /g)||[]).length!==3||/event=(error|blocked|ack_missing) |channel=projects /.test(log))throw Error('full_startup_trace');
  if(await readFile(join(workspace,'created.txt'),'utf8')!==created)throw Error('full_startup_file');
  console.log('R12_STARTUP: 3/3 ACK; exact dependency loaded; isolated profile; projects disabled');
 }
 console.log(certificate?'CERTIFICATE_VM_PEER: 3/3 results from certificate-backed candidate variant':exact?'EXACT_CANDIDATE_PEER: 3/3 results, real local HTTP and crypto':'PEER: 3/3 results; 3/3 replay refusals; 1 tamper refusal; 1 shape refusal; real local HTTP and crypto');
}finally{
 server.closeAllConnections();
 await new Promise(yes=>server.close(()=>yes()));
 try{if(certificate)manage('Remove');}finally{await rm(tmp,{recursive:true,force:true});}
}
