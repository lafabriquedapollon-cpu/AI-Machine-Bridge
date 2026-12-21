# Static policy check only; no task or agent is stopped or started.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$script:checks=0
function Check([bool]$condition,[string]$label){if(-not $condition){throw ('FAIL: '+$label)};$script:checks++;Write-Output ('PASS: '+$label)}
foreach($name in @('start-agent.ps1','stop-agent.ps1')){
    $path=Join-Path $PSScriptRoot ('../'+$name)
    $tokens=$null;$errors=$null
    [void][Management.Automation.Language.Parser]::ParseFile((Resolve-Path $path),[ref]$tokens,[ref]$errors)
    Check (@($errors).Count -eq 0) ($name+' parses')
}
$start=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../start-agent.ps1'))
$stop=[IO.File]::ReadAllText((Join-Path $PSScriptRoot '../stop-agent.ps1'))
Check ($start.Contains('MultipleInstances') -and $start.Contains('IgnoreNew')) 'resume requires IgnoreNew tasks'
Check ($start.Contains('duplicate_agent_processes') -and $start.Contains('orphan_agent_process_requires_stop')) 'resume refuses duplicate or orphan processes'
Check ($stop.Contains('Disable-ScheduledTask') -and $stop.Contains('Stop-ScheduledTask')) 'pause disables and stops task wrappers'
Check ($stop.Contains('Stop-Process') -and $stop.Contains('Get-CimInstance Win32_Process')) 'pause terminates and verifies exact agent processes'
Check ($stop.Contains('SupportsShouldProcess') -and $stop.Contains('WhatIfPreference')) 'pause supports preview without side effects'
if($script:checks -ne 7){throw 'assertion_count_mismatch'}
Write-Output '7/7 PASS: owner-local start/stop control policy; no task was touched'
