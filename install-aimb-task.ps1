# Register one owner-local AIMB agent task from a private agent directory.
# This installer never copies or publishes agent source files.
[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
param(
    [Parameter(Mandatory)]
    [ValidateSet('AI-Machine-Bridge-Commands','AI-Machine-Bridge-Files','AI-Machine-Bridge-Workspace','AI-Machine-Bridge-Presence')]
    [string]$TaskName,

    [Parameter()]
    [string]$AgentRoot = (Join-Path $env:USERPROFILE 'AI_Machine_Bridge_Agent'),

    [Parameter()]
    [switch]$ReplaceExisting,

    [Parameter()]
    [switch]$Start
)

$ErrorActionPreference = 'Stop'
$config = @{
    'AI-Machine-Bridge-Commands' = @{ Script = 'command-agent.ps1'; IntervalMinutes = 1; LimitSeconds = 0; AtLogOn = $true; Description = 'AI Machine Bridge: signed outbound polling, get_system_info only.' }
    'AI-Machine-Bridge-Files' = @{ Script = 'file-agent.ps1'; IntervalMinutes = 1; LimitSeconds = 0; AtLogOn = $true; Description = 'AI Machine Bridge: bounded read-only access to the configured folder.' }
    'AI-Machine-Bridge-Workspace' = @{ Script = 'workspace-agent.ps1'; IntervalMinutes = 1; LimitSeconds = 0; AtLogOn = $true; Description = 'AI Machine Bridge: bounded workspace actions under the agent policy.' }
    'AI-Machine-Bridge-Presence' = @{ Script = 'heartbeat.ps1'; IntervalMinutes = 3; LimitSeconds = 45; AtLogOn = $false; Description = 'AI Machine Bridge: outbound presence heartbeat; no remote commands.' }
}[$TaskName]

$root = [IO.Path]::GetFullPath($AgentRoot)
if ($root -notmatch '^[A-Za-z]:\\') { throw 'agent_root_must_be_local' }
if (-not (Test-Path -LiteralPath $root -PathType Container)) { throw 'agent_root_missing' }
$agentScript = Join-Path $root $config.Script
$runner = Join-Path $root 'run-hidden-agent.vbs'
foreach ($requiredPath in @($agentScript,$runner)) {
    if (-not (Test-Path -LiteralPath $requiredPath -PathType Leaf)) { throw ('required_file_missing: ' + [IO.Path]::GetFileName($requiredPath)) }
}
$runnerText = [IO.File]::ReadAllText($runner)
if (-not $runnerText.Contains('shell.Run command, 0, True') -or -not $runnerText.Contains('-WindowStyle Hidden')) {
    throw 'hidden_waiting_launcher_required'
}

$existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
if ($null -ne $existing -and -not $ReplaceExisting) { throw 'task_exists_use_ReplaceExisting' }

$who = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$wscript = Join-Path $env:WINDIR 'System32\wscript.exe'
$action = New-ScheduledTaskAction -Execute $wscript -Argument ('//B //NoLogo "{0}" "{1}"' -f $runner,$agentScript)
$repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
    -RepetitionInterval (New-TimeSpan -Minutes $config.IntervalMinutes)
$triggers = @()
if ($config.AtLogOn) { $triggers += New-ScheduledTaskTrigger -AtLogOn -User $who }
$triggers += $repeat
$limit = if ($config.LimitSeconds -eq 0) { [TimeSpan]::Zero } else { New-TimeSpan -Seconds $config.LimitSeconds }
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit $limit -MultipleInstances IgnoreNew `
    -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
$principal = New-ScheduledTaskPrincipal -UserId $who -LogonType Interactive -RunLevel Limited

$operation = if ($null -eq $existing) { 'Register' } else { 'Replace' }
if ($PSCmdlet.ShouldProcess($TaskName, "$operation hidden task for $($config.Script)")) {
    $register = @{
        TaskName = $TaskName
        Action = $action
        Trigger = $triggers
        Settings = $settings
        Principal = $principal
        Description = $config.Description
        ErrorAction = 'Stop'
    }
    if ($ReplaceExisting) { $register.Force = $true }
    Register-ScheduledTask @register | Out-Null
    if ($Start -and $PSCmdlet.ShouldProcess($TaskName, 'Start registered task')) {
        Start-ScheduledTask -TaskName $TaskName -ErrorAction Stop
    }
}

[pscustomobject]@{
    task_name = $TaskName
    agent_script = $agentScript
    launcher = $runner
    multiple_instances = 'IgnoreNew'
    starts_now = [bool]$Start
    replaced_existing = ($null -ne $existing)
}
