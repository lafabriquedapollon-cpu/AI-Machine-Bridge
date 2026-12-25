# R13 Workspace agent candidate.
# Workspace-only transport adapter around the reviewed local cycle modules.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$configPath = Join-Path $root 'config.json'
$config = Get-Content -LiteralPath $configPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
$deviceId = [string]$config.device_id
$thumbprint = ([string]$config.certificate_thumbprint).Replace(' ', '').ToUpperInvariant()
if ($deviceId.Length -lt 1 -or $deviceId.Length -gt 128 -or $deviceId -match '[\x00-\x1f]' -or
    $thumbprint -cnotmatch '^[A-F0-9]{40}$') { throw 'agent_config_invalid' }

$store = New-Object Security.Cryptography.X509Certificates.X509Store('My', 'CurrentUser')
try {
    $store.Open([Security.Cryptography.X509Certificates.OpenFlags]::ReadOnly)
    $matches = @($store.Certificates | Where-Object { $_.Thumbprint.Replace(' ', '').ToUpperInvariant() -ceq $thumbprint })
    if ($matches.Count -ne 1) { throw 'signing_certificate_missing' }
    $certificate = New-Object Security.Cryptography.X509Certificates.X509Certificate2($matches[0])
} finally { $store.Close() }
if (-not $certificate.HasPrivateKey) { throw 'signing_key_missing' }
if ($config.PSObject.Properties['fixture_subject'] -and $certificate.Subject -cne [string]$config.fixture_subject) {
    throw 'fixture_subject_mismatch'
}
$rsa = [Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($certificate)
if (-not $rsa) { throw 'signing_key_missing' }

$workspace = Join-Path $env:USERPROFILE 'AI_Machine_Bridge_Workspace'
$endpoint = 'https://ai-machine-bridge-j0d.benmoussa-achraf.workers.dev/agent/workspace'
$logPath = Join-Path $root 'workspace-agent.log'
Import-Module -Name (Join-Path $root 'AimbWorkspaceCycle.psm1') -Force -ErrorAction Stop
$script:AimbWorkspaceLastIdleLogUtc = [DateTime]::MinValue

function Write-AimbWorkspaceEvent([string]$Event, [string]$Action = '', [string]$FailureType = '') {
    if ($Event -cnotin @('idle', 'ack_received', 'ack_missing', 'blocked', 'error')) { return }
    $now = [DateTime]::UtcNow
    if ($Event -ceq 'idle' -and ($now - $script:AimbWorkspaceLastIdleLogUtc).TotalMinutes -lt 5) { return }
    if ($Action -cnotin @('list_workspace_files', 'read_workspace_text', 'create_workspace_text')) { $Action = '-' }
    if ($FailureType -cnotmatch '^[A-Za-z0-9_]{1,80}$') { $FailureType = '-' }
    try {
        Add-Content -LiteralPath $logPath -Encoding UTF8 -Value (
            $now.ToString('o') + ' channel=workspace event=' + $Event +
            ' action=' + $Action + ' failure=' + $FailureType
        ) -ErrorAction Stop
        if ($Event -ceq 'idle') { $script:AimbWorkspaceLastIdleLogUtc = $now }
    } catch { }
}

function Invoke-AimbWorkspacePost([string]$Purpose, [object]$Payload) {
    if ($Purpose -cnotin @('poll', 'result')) { throw 'invalid_purpose' }
    $body = ConvertTo-Json -InputObject $Payload -Compress -Depth 12
    $timestamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString([Globalization.CultureInfo]::InvariantCulture)
    $random = New-Object byte[] 18
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($random) } finally { $rng.Dispose() }
    $nonce = [Convert]::ToBase64String($random).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    $message = $timestamp + [char]10 + $nonce + [char]10 + $body
    $signature = $rsa.SignData(
        [Text.Encoding]::UTF8.GetBytes($message),
        [Security.Cryptography.HashAlgorithmName]::SHA256,
        [Security.Cryptography.RSASignaturePadding]::Pkcs1
    )
    $signatureText = [Convert]::ToBase64String($signature).TrimEnd('=').Replace('+', '-').Replace('/', '_')
    $headers = @{
        'X-Bridge-Timestamp' = $timestamp
        'X-Bridge-Nonce' = $nonce
        'X-Bridge-Signature' = $signatureText
    }
    Invoke-RestMethod -Uri ($endpoint + '/' + $Purpose) -Method Post -Headers $headers `
        -ContentType 'application/json; charset=utf-8' -Body $body -TimeoutSec 15 -ErrorAction Stop
}

$failureCount = 0
try {
    while ($true) {
        $action = ''
        try {
            $poll = Invoke-AimbWorkspacePost 'poll' ([ordered]@{
                device_id = $deviceId
                purpose = 'poll'
                agent_version = '0.5.0'
            })
            $cycle = Invoke-AimbWorkspaceCycle -TrustedRoot $workspace -TrustedDeviceId $deviceId -PollResponse $poll
            if ($cycle.state -ceq 'result_ready') {
                $reply = $cycle.reply
                $action = [string]$reply.action
                $ack = Invoke-AimbWorkspacePost 'result' $reply
                $ackState = Get-AimbWorkspaceAckState -Ack $ack
                Write-AimbWorkspaceEvent $ackState $action
            } elseif ($cycle.state -ceq 'idle') {
                Write-AimbWorkspaceEvent 'idle'
            } else {
                Write-AimbWorkspaceEvent 'blocked'
            }
            $failureCount = 0
        } catch {
            $failureCount = [Math]::Min(30, $failureCount + 1)
            $failureType = $_.Exception.GetType().Name
            Write-AimbWorkspaceEvent 'error' $action $failureType
        }
        $delay = 60
        if ($failureCount -gt 0) {
            $delay = [Math]::Min(300, 60 * [Math]::Pow(2, [Math]::Min(3, $failureCount)))
        }
        Start-Sleep -Seconds $delay
    }
} finally {
    if ($null -ne $rsa) { $rsa.Dispose() }
}
