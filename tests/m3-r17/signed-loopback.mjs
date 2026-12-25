// Local-only isolated startup check for the R17 Workspace candidate.
import http from 'node:http';
import {createHash, verify, X509Certificate, randomBytes} from 'node:crypto';
import {mkdir, writeFile, rm, readFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {spawn, execFileSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';

if (process.platform !== 'win32') throw Error('windows_required');
const repo = fileURLToPath(new URL('../..', import.meta.url));
const fixture = fileURLToPath(new URL('./', import.meta.url));
const tempName = `aimb-r17-${randomBytes(8).toString('hex')}`;
const tmp = join(tmpdir(), tempName);
const workspace = join(tmp, 'AI_Machine_Bridge_Workspace');
const agentRoot = join(tmp, 'agent');
const archive = join(tmp, 'candidate.zip');
const powershellExe = join(process.env.WINDIR || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe');
const manageCert = join(fixture, 'Manage-FixtureCertificate.ps1');
const stage = join(fixture, 'Stage-Candidate.ps1');
const build = join(fixture, 'Build-Candidate.ps1');
const lifecycleScript = join(fixture, 'Test-InstalledLifecycle.ps1');
const lifecycle = process.argv.includes('--lifecycle');
const device = 'ci-m3-r17-isolated';
const original = 'fixture-é';
const created = 'fixture-created';
const sha = s => createHash('sha256').update(s, 'utf8').digest('hex');
const runPs = (script, args = [], env = process.env) => execFileSync(powershellExe, [
  '-NoProfile', '-NonInteractive', '-File', script, ...args
], {cwd: repo, env, stdio: 'inherit'});
const jobs = [
  {id:'20000000-0000-4000-8000-000000000001',action:'list_workspace_files',filename:null,content_text:null,content_sha256:null},
  {id:'20000000-0000-4000-8000-000000000002',action:'read_workspace_text',filename:'note.txt',content_text:null,content_sha256:null},
  {id:'20000000-0000-4000-8000-000000000003',action:'create_workspace_text',filename:'created.txt',content_text:created,content_sha256:sha('created.txt\n'+created)}
];
let completed=0, leased=false, validPoll=0, malformed=0;
const nonces=new Set();
const keys=(obj,expected)=>obj&&typeof obj==='object'&&!Array.isArray(obj)&&Object.keys(obj).sort().join(',')===expected;
const send=(res,status,obj)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(obj));};
let publicKey;
const server=http.createServer(async(req,res)=>{
  try {
    const purpose=req.url==='/fixture/poll'?'poll':req.url==='/fixture/result'?'result':null;
    if(req.method!=='POST'||!purpose)return send(res,404,{ok:false});
    const chunks=[];let len=0;
    for await(const chunk of req){len+=chunk.length;if(len>14000)return send(res,413,{ok:false});chunks.push(chunk);}
    const body=Buffer.concat(chunks);
    const timestamp=req.headers['x-bridge-timestamp'];
    const nonce=req.headers['x-bridge-nonce'];
    const signature=req.headers['x-bridge-signature'];
    if(typeof timestamp!=='string'||typeof nonce!=='string'||typeof signature!=='string'||
       !/^\d{10,12}$/.test(timestamp)||!/^[A-Za-z0-9_-]{16,64}$/.test(nonce)||
       !/^[A-Za-z0-9_-]{200,1000}$/.test(signature)||Math.abs(Date.now()/1000-Number(timestamp))>90){malformed++;return send(res,401,{ok:false});}
    const signed=Buffer.concat([Buffer.from(timestamp+'\n'+nonce+'\n'),body]);
    if(!verify('RSA-SHA256',signed,publicKey,Buffer.from(signature,'base64url'))){malformed++;return send(res,401,{ok:false});}
    if(nonces.has(nonce)){malformed++;return send(res,409,{ok:false});}
    nonces.add(nonce);
    const message=JSON.parse(body.toString('utf8'));
    if(message.device_id!==device||message.purpose!==purpose||message.agent_version!=='0.5.0')return send(res,400,{ok:false});
    const job=jobs[completed];
    if(purpose==='poll'){
      if(!keys(message,'agent_version,device_id,purpose')||!job||leased)return send(res,400,{ok:false});
      validPoll++;leased=true;return send(res,200,{ok:true,command:job});
    }
    if(!keys(message,'action,agent_version,device_id,job_id,purpose,result')||!job||!leased||
       message.job_id!==job.id||message.action!==job.action)return send(res,400,{ok:false});
    const result=message.result;
    let okay=false;
    if(job.action==='list_workspace_files'){
      okay=keys(result,'files,ok,truncated')&&result.ok===true&&result.truncated===false&&Array.isArray(result.files)&&
        result.files.length===1&&keys(result.files[0],'name,size_bytes')&&result.files[0].name==='note.txt'&&
        result.files[0].size_bytes===Buffer.byteLength(original);
    }else if(job.action==='read_workspace_text'){
      okay=keys(result,'content,filename,ok,size_bytes')&&result.ok===true&&result.filename==='note.txt'&&
        result.content===original&&result.size_bytes===Buffer.byteLength(original);
    }else if(job.action==='create_workspace_text'){
      okay=keys(result,'created,filename,ok,sha256,size_bytes')&&result.ok===true&&result.created===true&&
        result.filename==='created.txt'&&result.sha256===job.content_sha256&&result.size_bytes===Buffer.byteLength(created);
    }
    if(!okay)return send(res,400,{ok:false,error:'bad_result'});
    completed++;leased=false;return send(res,200,{ok:true,received:true});
  }catch{return send(res,500,{ok:false});}
});

try {
  await mkdir(tmp);
  await mkdir(workspace);
  await mkdir(agentRoot);
  await writeFile(join(workspace,'note.txt'),original,'utf8');
  runPs(build,['-OutputPath',archive]);
  runPs(manageCert,['-Action','Create','-FixtureRoot',agentRoot]);
  publicKey=new X509Certificate(await readFile(join(agentRoot,'public.cer'))).publicKey;
  await new Promise((yes,no)=>{server.once('error',no);server.listen(0,'127.0.0.1',yes);});
  runPs(stage,['-FixtureRoot',agentRoot,'-ArchivePath',archive,'-Port',String(server.address().port)]);
  const script=lifecycle?lifecycleScript:join(agentRoot,'workspace-agent.ps1');
  const scriptArgs=lifecycle?['-FixtureRoot',tmp,'-StageRoot',agentRoot,'-Port',String(server.address().port)]:[];
  const child=spawn(powershellExe,['-NoProfile','-NonInteractive','-File',script,...scriptArgs],{
    cwd:repo,stdio:'inherit',env:{...process.env,USERPROFILE:tmp,HOME:tmp}
  });
  const timer=setTimeout(()=>child.kill(),lifecycle?180000:60000);
  try {
    await new Promise((yes,no)=>{child.once('error',no);child.once('exit',code=>code===0?yes():no(Error('candidate_failed_'+code)));});
  } finally { clearTimeout(timer); }
  if(completed!==3||validPoll!==3||malformed!==0||leased)throw Error('peer_counts_mismatch');
  const logRoot=lifecycle?join(tmp,'installed'):agentRoot;
  const log=await readFile(join(logRoot,'workspace-agent.log'),'utf8');
  if((log.match(/channel=workspace event=ack_received /g)||[]).length!==3||/event=(error|blocked|ack_missing) /.test(log)||/channel=projects /.test(log))throw Error('startup_trace');
  if(await readFile(join(workspace,'created.txt'),'utf8')!==created)throw Error('created_file_mismatch');
  console.log(lifecycle?'R17_LIFECYCLE: 3/3 signed ACK; scheduled task install and rollback passed':'R17_STARTUP: 3/3 signed ACK; Workspace only; isolated temp profile');
} finally {
  server.closeAllConnections();
  await new Promise(yes=>server.close(()=>yes()));
  let cleanupError;
  try { runPs(manageCert,['-Action','Remove','-FixtureRoot',agentRoot]); } catch (error) { cleanupError=error; }
  await rm(tmp,{recursive:true,force:true});
  if(cleanupError)throw Error('fixture_cleanup_failed',{cause:cleanupError});
}
