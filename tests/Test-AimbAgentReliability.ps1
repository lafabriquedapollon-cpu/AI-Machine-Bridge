# Synthetic local fixture only; no agent, task, endpoint or credential is used.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot '../agent-reliability.psm1') -Force
$script:checks=0
function Check([bool]$Condition,[string]$Label){if(-not $Condition){throw ('FAIL: '+$Label)};$script:checks++;Write-Output ('PASS: '+$Label)}
function Category([Exception]$Exception){
    Get-AimbFailureCategory ([Management.Automation.ErrorRecord]::new($Exception,'fixture',[Management.Automation.ErrorCategory]::NotSpecified,$null))
}
$base=Join-Path $env:RUNNER_TEMP ('aimb-reliability-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($base)
try{
    Check ((Category ([TimeoutException]::new('fixture'))) -ceq 'network_timeout') 'timeout has a stable failure category'
    Check ((Category ([UnauthorizedAccessException]::new('fixture'))) -ceq 'local_access_denied') 'access denial has a stable failure category'
    Check ((Category ([IO.FileNotFoundException]::new('fixture'))) -ceq 'local_not_found') 'missing local input has a stable failure category'
    Check ((Category ([FormatException]::new('fixture'))) -ceq 'invalid_data') 'invalid data has a stable failure category'
    Check ((Category ([InvalidOperationException]::new('fixture'))) -ceq 'unknown_failure') 'unknown errors stay in a bounded category'
    $delays=@(1..7|ForEach-Object{Get-AimbBackoffSeconds -FailureCount $_ -BaseSeconds 5 -MaximumSeconds 60})
    Check (($delays -join ',') -ceq '5,10,20,40,60,60,60') 'retry backoff doubles and reaches the configured cap'
    $log=Join-Path $base 'agent.log'
    Write-AimbAgentEvent -Path $log -Agent 'commands' -Event 'poll_failed' -Category 'network_timeout' -FailureCount 2 -RetryAfterSeconds 10
    $event=Get-Content -LiteralPath $log -Raw|ConvertFrom-Json
    Check ($event.agent -ceq 'commands' -and $event.event -ceq 'poll_failed' -and $event.category -ceq 'network_timeout' -and $event.failure_count -eq 2 -and $event.retry_after_seconds -eq 10) 'events use a structured privacy-safe schema'
    $parsedTime=[DateTimeOffset]::MinValue
    Check ([DateTimeOffset]::TryParse([string]$event.timestamp_utc,[ref]$parsedTime)) 'events carry a parseable UTC timestamp'
    Check ($event.PSObject.Properties.Name -notcontains 'message') 'events omit exception and user-content messages'
    $stream=[IO.File]::Open($log,[IO.FileMode]::Create,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$stream.SetLength(262144)}finally{$stream.Dispose()}
    Write-AimbAgentEvent -Path $log -Agent 'commands' -Event 'poll_failed' -Category 'network_timeout'
    Check ([IO.File]::Exists($log+'.previous') -and (Get-Item -LiteralPath $log).Length -lt 2048) 'log rotation bounds the active log'
    $commandSource=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../command-agent.ps1'))
    $heartbeatSource=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../heartbeat.ps1'))
    Check ($commandSource.Contains("agent-reliability.psm1") -and $commandSource.Contains('Get-AimbBackoffSeconds')) 'commands agent uses shared bounded backoff'
    Check ($heartbeatSource.Contains("agent-reliability.psm1") -and $heartbeatSource.Contains('Get-AimbFailureCategory')) 'presence agent uses shared failure categories'
    $expected=12
    if(-not [string]::IsNullOrWhiteSpace($env:AIMB_PRIVATE_AGENT_DIR)){
        foreach($name in @('file-agent.ps1','workspace-agent.ps1')){
            $privateSource=[IO.File]::ReadAllText((Join-Path $env:AIMB_PRIVATE_AGENT_DIR $name))
            Check ($privateSource.Contains("agent-reliability.psm1") -and $privateSource.Contains('Get-AimbBackoffSeconds')) ($name+' uses shared bounded backoff')
        }
        $expected+=2
    }
    if($script:checks -ne $expected){throw "assertion_count_mismatch: $script:checks/$expected"}
    Write-Output ("$expected/$expected PASS: bounded backoff, stable categories, agent integration and capped structured logs; no live bridge calls")
}finally{
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue
}
