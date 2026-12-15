# Bounded VM-only variant of the pinned R2.1 candidate.
# Production routing, project channel, and perpetual scheduling are absent.
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows'){throw 'hosted_windows_only'}
$root=Split-Path -Parent $MyInvocation.MyCommand.Path
$config=Get-Content -LiteralPath (Join-Path $root 'config.json') -Raw|ConvertFrom-Json
if($config.device_id -cne 'ci-m3-r5-isolated' -or $config.certificate_thumbprint -cnotmatch '^[A-Fa-f0-9]{40}$' -or $config.fixture_subject -cnotmatch '^CN=AIMB-VM-[a-f0-9]{32}$'){throw 'fixture_identity'}
$cert=Get-Item -LiteralPath ('Cert:\CurrentUser\My\'+$config.certificate_thumbprint) -ErrorAction Stop
if($cert.Subject -cne $config.fixture_subject){throw 'fixture_subject'}
$rsa=[Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert)
if(-not $rsa){throw 'signing_key_missing'}
$workspace=$env:AIMB_FIXTURE_ROOT
$port=0
if(-not [int]::TryParse($env:AIMB_FIXTURE_PORT,[ref]$port) -or $port -lt 1024 -or $port -gt 65535){throw 'fixture_port'}
if([IO.Path]::GetFullPath($workspace) -ine (Join-Path (Split-Path -Parent $root) 'fixture')){throw 'fixture_workspace'}
$endpoint='http://127.0.0.1:'+$port+'/fixture'
$log=Join-Path $root 'workspace-agent.log'
function Post-Signed([string]$purpose,[object]$payload,[string]$channel='workspace'){
 $body=ConvertTo-Json -InputObject $payload -Compress -Depth 12
 $time=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString()
 $rnd=New-Object byte[] 18;$rng=[Security.Cryptography.RandomNumberGenerator]::Create();$rng.GetBytes($rnd)
 $nonce=[Convert]::ToBase64String($rnd).TrimEnd('=').Replace('+','-').Replace('/','_')
 $message=$time+[char]10+$nonce+[char]10+$body
 $sig=$rsa.SignData([Text.Encoding]::UTF8.GetBytes($message),[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
 $b64=[Convert]::ToBase64String($sig).TrimEnd('=').Replace('+','-').Replace('/','_')
 $hdr=@{'X-Bridge-Timestamp'=$time;'X-Bridge-Nonce'=$nonce;'X-Bridge-Signature'=$b64}
 if($channel -cne 'workspace' -or $purpose -cnotin @('poll','result')){throw 'invalid_fixture_route'}
 $target=$endpoint
 return Invoke-RestMethod -Uri ($target+'/'+$purpose) -Method Post -Headers $hdr -ContentType 'application/json; charset=utf-8' -Body $body -TimeoutSec 15 -ErrorAction Stop
}
# Same trace function as the candidate, with a VM-local log.
$traceIdleUtc=@{workspace=[DateTime]::MinValue;projects=[DateTime]::MinValue}
function Write-AimbTrace([string]$channel,[string]$phase,[string]$event,[string]$jobId='', [System.Exception]$failure=$null,[string]$action='',[string]$resultOk='') {
 try {
  if($channel -notin @('workspace','projects') -or $phase -notin @('poll','process','result') -or $event -notin @('idle','accepted','ack_received','ack_missing','blocked','error')){return}
  $now=[DateTime]::UtcNow
  if($event -eq 'idle' -and ($now-$traceIdleUtc[$channel]).TotalSeconds -lt 300){return}
  $id=if($jobId -cmatch '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'){$jobId}else{'-'}
  if($action -cnotin @('list_workspace_files','read_workspace_text','create_workspace_text','list_project_files','read_project_text')){$action='-'}
  if($resultOk -in @('True','False')){$resultOk=$resultOk.ToLowerInvariant()}else{$resultOk='-'}
  $kind='-';$transport='-';$http='-'
  if($null -ne $failure){
   $kind=$failure.GetType().Name
   if($kind -cnotmatch '^[A-Za-z0-9_]{1,100}$'){$kind='unknown'}
   $e=$failure
   for($i=0;$i -lt 3 -and $null -ne $e;$i++){
    if($e -is [Net.WebException]){
     $transport=$e.Status.ToString()
     if($transport -cnotmatch '^[A-Za-z0-9_]{1,100}$'){$transport='unknown'}
     if($e.Response -is [Net.HttpWebResponse]){$http=[string][int]$e.Response.StatusCode}
     break
    }
    $e=$e.InnerException
   }
  }
  Add-Content -LiteralPath $log -Value ($now.ToString('o')+' channel='+$channel+' phase='+$phase+' event='+$event+' job_id='+$id+' action='+$action+' ok='+$resultOk+' exception='+$kind+' transport='+$transport+' http='+$http) -ErrorAction Stop
  if($event -eq 'idle'){$traceIdleUtc[$channel]=$now}
 }catch{ # Logging must not interrupt the existing agent loop.
 }
}
try{
 $blockPath=Join-Path $root 'workspace-review-block.ps1'
 if((Get-FileHash -LiteralPath $blockPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne '78f4b05ff9d92051ec474ea346d8bf25f392e472d14f555958e9f041bcf23d21'){throw 'review_block_pin'}
 $block=[scriptblock]::Create([IO.File]::ReadAllText($blockPath))
 for($cycleNumber=0;$cycleNumber -lt 3;$cycleNumber++){& $block}
 $logs=@(Get-Content -LiteralPath $log)
 if(@($logs | Where-Object {$_ -match 'channel=workspace phase=result event=ack_received '}).Count -ne 3){throw 'ack_trace_count'}
 if(@($logs | Where-Object {$_ -match 'event=(error|blocked|ack_missing) '}).Count -ne 0){throw 'trace_error'}
 if([IO.File]::ReadAllText((Join-Path $workspace 'created.txt')) -cne 'fixture-created'){throw 'created_bytes'}
 Write-Output 'CERTIFICATE_VM_AGENT: 3/3 ACK, native CurrentUser certificate lookup and original Workspace signing path'
}finally{$rsa.Dispose()}
