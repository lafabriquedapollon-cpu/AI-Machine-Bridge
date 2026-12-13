$ErrorActionPreference='Stop'
$root=Split-Path -Parent $MyInvocation.MyCommand.Path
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
while($true){
  try{
    $poll=[ordered]@{device_id=$cfg.device_id;purpose='poll';agent_version='0.2.0'}
    $pollTimer=[System.Diagnostics.Stopwatch]::StartNew()
    $p=Send-AgentMessage 'poll' $poll
    $pollTimer.Stop()
    if($null -ne $p.command){
      $job=$p.command
      if($job.action -ne 'get_system_info' -or $job.id -notmatch '^[a-f0-9-]{36}$'){
        Add-Content $trace ((Get-Date).ToString('o')+' rejected unsupported action')
      } else {
        $cimTimer=[System.Diagnostics.Stopwatch]::StartNew()
        $sys=Get-ApprovedSystemInfo
        $cimTimer.Stop()
        $result=[ordered]@{device_id=$cfg.device_id;purpose='result';agent_version='0.2.0';job_id=$job.id;result=$sys}
        $resultTimer=[System.Diagnostics.Stopwatch]::StartNew()
        $ack=Send-AgentMessage 'result' $result
        $resultTimer.Stop()
        if($ack.ok -and $ack.received){Add-Content $trace ((Get-Date).ToString('o')+' get_system_info completed')}
        else{Add-Content $trace ((Get-Date).ToString('o')+' get_system_info not acknowledged')}
        try {
          $timing=('diagnostic_timing poll_ms={0} cim_ms={1} result_ms={2}' -f $pollTimer.ElapsedMilliseconds,$cimTimer.ElapsedMilliseconds,$resultTimer.ElapsedMilliseconds)
          Add-Content $trace ((Get-Date).ToString('o')+' '+$timing)
        } catch {
          # Optional telemetry must not change the diagnostic outcome.
        }
      }
    }
  } catch {
    $type=$_.Exception.GetType().Name
    Add-Content $trace ((Get-Date).ToString('o')+' poll error '+$type)
  }
  $loops++
  if($loops -gt 50000){$loops=0}
  Start-Sleep -Seconds 15
}
