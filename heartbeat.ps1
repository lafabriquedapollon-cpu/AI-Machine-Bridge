$ErrorActionPreference='Stop'
$homeFolder=Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $homeFolder 'agent-reliability.psm1') -Force
$cfg=Get-Content -Path (Join-Path $homeFolder 'config.json') -Raw | ConvertFrom-Json
$cert=Get-Item -Path ('Cert:\CurrentUser\My\'+$cfg.certificate_thumbprint) -ErrorAction Stop
if(-not $cert.HasPrivateKey){throw 'missing_private_key'}
$priv=[System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert)
$payload=[ordered]@{device_id=$cfg.device_id;state='online';capabilities=@('heartbeat_only');agent_version='0.1.0'}
$body=$payload | ConvertTo-Json -Compress -Depth 5
$timestamp=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString()
$random=New-Object byte[] 16
$rng=[Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($random)
$nonce=[Convert]::ToBase64String($random).TrimEnd('=').Replace('+','-').Replace('/','_')
$raw=$timestamp+"`n"+$nonce+"`n"+$body
$bytes=[Text.Encoding]::UTF8.GetBytes($raw)
$signature=$priv.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
$signatureB64=[Convert]::ToBase64String($signature).TrimEnd('=').Replace('+','-').Replace('/','_')
$headers=@{'X-Bridge-Timestamp'=$timestamp;'X-Bridge-Nonce'=$nonce;'X-Bridge-Signature'=$signatureB64}
try{
    $response=Invoke-RestMethod -Uri $cfg.worker_url -Method Post -Headers $headers -Body $body -ContentType 'application/json; charset=utf-8' -TimeoutSec 18 -ErrorAction Stop
    if(-not $response.ok -or $response.mode -ne 'presence_only'){throw 'unrecognized_server_response'}
    Write-AimbAgentEvent -Path (Join-Path $homeFolder 'heartbeat-agent.log') -Agent 'presence' -Event 'heartbeat_ok'
    Write-Output ('HEARTBEAT=PASS DEVICE='+$cfg.device_id+' MODE='+$response.mode)
}catch{
    Write-AimbAgentEvent -Path (Join-Path $homeFolder 'heartbeat-agent.log') -Agent 'presence' -Event 'heartbeat_failed' -Category (Get-AimbFailureCategory $_) -FailureCount 1 -RetryAfterSeconds 180
    throw
}
