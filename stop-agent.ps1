# Pause selected AIMB tasks and terminate their exact hidden agent processes.
# Task Scheduler can stop wscript.exe without stopping its PowerShell child.
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
    [Parameter()]
    [ValidateSet('AI-Machine-Bridge-Commands','AI-Machine-Bridge-Files','AI-Machine-Bridge-Workspace','AI-Machine-Bridge-Presence')]
    [string[]]$TaskName = @('AI-Machine-Bridge-Workspace','AI-Machine-Bridge-Files','AI-Machine-Bridge-Commands','AI-Machine-Bridge-Presence'),

    [Parameter()]
    [string]$AgentRoot = (Join-Path $env:USERPROFILE 'AI_Machine_Bridge_Agent')
)

$ErrorActionPreference = 'Stop'
$root = [IO.Path]::GetFullPath($AgentRoot)
$agents = @{
    'AI-Machine-Bridge-Commands' = 'command-agent.ps1'
    'AI-Machine-Bridge-Files' = 'file-agent.ps1'
    'AI-Machine-Bridge-Workspace' = 'workspace-agent.ps1'
    'AI-Machine-Bridge-Presence' = 'heartbeat.ps1'
}
foreach ($name in $TaskName) {
    $task = Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue
    if ($null -eq $task) { Write-Output ('NOT_INSTALLED: ' + $name); continue }
    if ($task.State -eq 'Running' -and $PSCmdlet.ShouldProcess($name, 'Stop scheduled task wrapper')) {
        Stop-ScheduledTask -TaskName $name -ErrorAction Stop
    }
    if ($task.State -ne 'Disabled' -and $PSCmdlet.ShouldProcess($name, 'Disable scheduled task triggers')) {
        Disable-ScheduledTask -TaskName $name -ErrorAction Stop | Out-Null
    }
    $agentPath = Join-Path $root $agents[$name]
    $escapedPath = [regex]::Escape($agentPath)
    $pattern = '(?i)(?:^|\s)-File\s+"?' + $escapedPath + '"?(?:\s|$)'
    $processes = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match $pattern })
    foreach ($process in $processes) {
        if ($PSCmdlet.ShouldProcess(('PID ' + $process.ProcessId), ('Stop exact agent ' + $agents[$name]))) {
            Stop-Process -Id $process.ProcessId -Force -ErrorAction Stop
        }
    }
    if (-not $WhatIfPreference) {
        $deadline = [datetime]::UtcNow.AddSeconds(10)
        do {
            Start-Sleep -Milliseconds 200
            $remaining = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match $pattern })
        } while ($remaining.Count -gt 0 -and [datetime]::UtcNow -lt $deadline)
        if ($remaining.Count -gt 0) { throw ('agent_process_stop_timeout: ' + $name) }
        $after = Get-ScheduledTask -TaskName $name -ErrorAction Stop
        if ($after.State -ne 'Disabled') { throw ('task_not_disabled: ' + $name) }
    }
    $status = if ($WhatIfPreference) { 'WOULD_PAUSE' } else { 'PAUSED' }
    Write-Output ($status + ': ' + $name + '; target_agent_processes=' + $processes.Count)
}
