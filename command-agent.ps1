$ErrorActionPreference='Stop'
$root=Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $root 'agent-reliability.psm1') -Force
$cfg=Get-Content (Join-Path $root 'config.json') -Raw | ConvertFrom-Json
$cert=Get-Item ('Cert:\CurrentUser\My\'+$cfg.certificate_thumbprint) -ErrorAction Stop
if(-not $cert.HasPrivateKey){throw 'private_key_missing'}
$private=[System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert)
$base='https://ai-machine-bridge-j0d.benmoussa-achraf.workers.dev'
function Sign-Request([string]$body){
    $stamp=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString()
    $nonceBytes=New-Object byte[] 18
    $random=[Security.Cryptography.RandomNumberGenerator]::Create()
    $random.GetBytes($nonceBytes)
    $nonce=[Convert]::ToBase64String($nonceBytes).TrimEnd('=').Replace('+','-').Replace('/','_')
    $raw=$stamp+"`n"+$nonce+"`n"+$body
    $sig=$private.SignData([Text.Encoding]::UTF8.GetBytes($raw),[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $signature=[Convert]::ToBase64String($sig).TrimEnd('=').Replace('+','-').Replace('/','_')
    return @{'X-Bridge-Timestamp'=$stamp;'X-Bridge-Nonce'=$nonce;'X-Bridge-Signature'=$signature}
}
function Send-AgentMessage([string]$purpose,[object]$payload){
    $json=$payload|ConvertTo-Json -Compress -Depth 8
    $headers=Sign-Request $json
    return Invoke-RestMethod -Method Post -Uri ($base+'/agent/commands/'+$purpose) -ContentType 'application/json; charset=utf-8' -Body $json -Headers $headers -TimeoutSec 12 -ErrorAction Stop
}
function Get-ApprovedSystemInfo {
    $os=Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop
    return [ordered]@{hostname=[Environment]::MachineName;windows_name=[string]$os.Caption;windows_version=[string]$os.Version;os_build=[string]$os.BuildNumber;connected=$true}
}
$trace=Join-Path $root 'command-agent.log'
$loops=0
$failureCount=0
while($true){
  try{
    $poll=[ordered]@{device_id=$cfg.device_id;purpose='poll';agent_version='0.2.0'}
    $p=Send-AgentMessage 'poll' $poll
    if($null -ne $p.command){
      $job=$p.command
      if($job.action -ne 'get_system_info' -or $job.id -notmatch '^[a-f0-9-]{36}$'){
        Add-Content $trace ((Get-Date).ToString('o')+' rejected unsupported action')
      } else {
        $sys=Get-ApprovedSystemInfo
        $result=[ordered]@{device_id=$cfg.device_id;purpose='result';agent_version='0.2.0';job_id=$job.id;result=$sys}
        $ack=Send-AgentMessage 'result' $result
        if($ack.ok -and $ack.received){Write-AimbAgentEvent -Path $trace -Agent 'commands' -Event 'job_completed'}
        else{Write-AimbAgentEvent -Path $trace -Agent 'commands' -Event 'result_unacknowledged' -Category 'remote_result_unacknowledged'}
      }
    }
    $failureCount=0
  } catch {
    $failureCount=[math]::Min(30,$failureCount+1)
    $category=Get-AimbFailureCategory $_
    $delay=Get-AimbBackoffSeconds -FailureCount $failureCount -BaseSeconds 15 -MaximumSeconds 300
    Write-AimbAgentEvent -Path $trace -Agent 'commands' -Event 'poll_failed' -Category $category -FailureCount $failureCount -RetryAfterSeconds $delay
    Start-Sleep -Seconds $delay
    continue
  }
  $loops++
  if($loops -gt 50000){$loops=0}
  Start-Sleep -Seconds 15
}
