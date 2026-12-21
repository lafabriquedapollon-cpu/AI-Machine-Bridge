# Resume the installed owner-local AIMB tasks without creating duplicate agents.
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Medium')]
param(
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
foreach ($taskName in $agents.Keys) {
    $agentPath = Join-Path $root $agents[$taskName]
    if (-not (Test-Path -LiteralPath $agentPath -PathType Leaf)) { throw ('agent_script_missing: ' + $agents[$taskName]) }
    $task = Get-ScheduledTask -TaskName $taskName -ErrorAction Stop
    if ($task.Settings.MultipleInstances -ne 'IgnoreNew' -or $task.Actions.Execute -notlike '*wscript.exe' -or $task.Actions.Arguments -notlike ('*' + $root + '*') -or $task.Actions.Arguments -notlike ('*' + $agents[$taskName] + '*')) {
        throw ('installed_task_does_not_match_agent_root: ' + $taskName)
    }
    $escapedPath = [regex]::Escape($agentPath)
    $pattern = '(?i)(?:^|\s)-File\s+"?' + $escapedPath + '"?(?:\s|$)'
    $processes = @(Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -match $pattern })
    if ($processes.Count -gt 1) { throw ('duplicate_agent_processes: ' + $taskName) }
    if ($processes.Count -eq 1 -and $task.State -eq 'Running') {
        Write-Output ('ALREADY_RUNNING: ' + $taskName)
        continue
    }
    if ($processes.Count -eq 1) { throw ('orphan_agent_process_requires_stop: ' + $taskName) }
    if ($task.State -ne 'Ready' -and $task.State -ne 'Disabled') { throw ('unexpected_task_state: ' + $taskName) }
    if ($PSCmdlet.ShouldProcess($taskName, 'Enable and start hidden agent')) {
        if ($task.State -eq 'Disabled') { Enable-ScheduledTask -TaskName $taskName -ErrorAction Stop | Out-Null }
        Start-ScheduledTask -TaskName $taskName -ErrorAction Stop
        Write-Output ('START_REQUESTED: ' + $taskName)
    }
}
