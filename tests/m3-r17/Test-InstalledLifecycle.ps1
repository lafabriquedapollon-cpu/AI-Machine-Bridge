param(
    [Parameter(Mandatory)][string]$FixtureRoot,
    [Parameter(Mandatory)][string]$StageRoot,
    [Parameter(Mandatory)][int]$Port
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows') { throw 'hosted_windows_only' }
$fixture = [IO.Path]::GetFullPath($FixtureRoot)
$stage = [IO.Path]::GetFullPath($StageRoot)
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
if ([IO.Path]::GetDirectoryName($fixture) -ine $tempRoot -or
    [IO.Path]::GetFileName($fixture) -cnotmatch '^aimb-r17-[a-f0-9]{16}$' -or
    $stage -ine (Join-Path $fixture 'agent')) { throw 'fixture_root_guard' }
if ($Port -lt 1024 -or $Port -gt 65535) { throw 'fixture_port' }

$workspace = Join-Path $fixture 'AI_Machine_Bridge_Workspace'
$active = Join-Path $fixture 'installed'
$backup = Join-Path $fixture 'recovery'
$taskName = 'AIMB-R17-Lifecycle-' + [guid]::NewGuid().ToString('N')
$registered = $false
$baselinePath = Join-Path $active 'workspace-agent.ps1'
$launcherPath = Join-Path $active 'Launch-Fixture.ps1'
$utf8 = New-Object Text.UTF8Encoding($false)
$files = @('workspace-agent.ps1', 'AimbWorkspaceRead.psm1', 'AimbWorkspaceDispatch.psm1', 'AimbWorkspaceCycle.psm1', 'config.json')

function Get-LifecycleHash([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose(); $stream.Dispose() }
}
function Assert-TaskDefinition([string]$Expected) {
    if ((Export-ScheduledTask -TaskName $taskName) -cne $Expected) { throw 'task_definition_changed' }
}
function Invoke-TaskAndWait([string]$Marker) {
    $markerPath = Join-Path $active $Marker
    if (Test-Path -LiteralPath $markerPath) { throw 'stale_marker' }
    Start-ScheduledTask -TaskName $taskName -ErrorAction Stop
    $deadline = [DateTime]::UtcNow.AddSeconds(60)
    do {
        if ((Test-Path -LiteralPath $markerPath) -and (Get-ScheduledTask -TaskName $taskName).State -ne 'Running') { break }
        Start-Sleep -Milliseconds 250
    } while ([DateTime]::UtcNow -lt $deadline)
    if (-not (Test-Path -LiteralPath $markerPath) -or (Get-ScheduledTask -TaskName $taskName).State -eq 'Running') { throw 'task_run_timeout' }
    if ((Get-ScheduledTaskInfo -TaskName $taskName).LastTaskResult -ne 0) { throw 'task_exit_failure' }
    if ([IO.File]::ReadAllText($markerPath) -cne 'ok') { throw 'task_marker_invalid' }
}

try {
    [void][IO.Directory]::CreateDirectory($active)
    [void][IO.Directory]::CreateDirectory($backup)
    $baselineText = '[IO.File]::WriteAllText((Join-Path $PSScriptRoot "baseline-ran.txt"),"baseline-ok")'
    [IO.File]::WriteAllText($baselinePath, $baselineText, $utf8)
    $launcher = @'
$ErrorActionPreference='Stop'
$fixture=Split-Path -Parent $PSScriptRoot
$env:USERPROFILE=$fixture
$env:HOME=$fixture
try{
 & (Join-Path $PSScriptRoot 'workspace-agent.ps1')
 [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'task-completed.txt'),'ok')
}catch{exit 1}
'@
    [IO.File]::WriteAllText($launcherPath, $launcher, $utf8)
    $baselineHash = Get-LifecycleHash $baselinePath
    $launcherHash = Get-LifecycleHash $launcherPath
    $baselineAcl = (Get-Acl -LiteralPath $baselinePath).Sddl
    $baselineAttributes = [IO.File]::GetAttributes($baselinePath)
    [IO.File]::Copy($baselinePath, (Join-Path $backup 'workspace-agent.ps1'), $false)
    if ((Get-LifecycleHash (Join-Path $backup 'workspace-agent.ps1')) -cne $baselineHash) { throw 'backup_hash' }

    $action = New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') `
        -Argument ('-NoProfile -NonInteractive -File "' + $launcherPath + '"')
    $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) `
        -LogonType Interactive -RunLevel Limited
    $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 2)
    Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings -ErrorAction Stop | Out-Null
    $registered = $true
    $taskDefinition = Export-ScheduledTask -TaskName $taskName
    Invoke-TaskAndWait 'task-completed.txt'
    if ([IO.File]::ReadAllText((Join-Path $active 'baseline-ran.txt')) -cne 'baseline-ok') { throw 'baseline_failed' }
    Remove-Item -LiteralPath (Join-Path $active 'task-completed.txt'), (Join-Path $active 'baseline-ran.txt') -Force
    Write-Output 'R17_LIFECYCLE_BASELINE=PASS'

    $installedHashes = @{}
    foreach ($file in $files) {
        $source = Join-Path $stage $file
        $target = Join-Path $active $file
        if (-not [IO.File]::Exists($source)) { throw 'candidate_source_missing' }
        $installedHashes[$file] = Get-LifecycleHash $source
        if ($file -cne 'workspace-agent.ps1' -and (Test-Path -LiteralPath $target)) { throw 'install_collision' }
        [IO.File]::WriteAllBytes($target, [IO.File]::ReadAllBytes($source))
        if ((Get-LifecycleHash $target) -cne $installedHashes[$file]) { throw 'install_hash' }
    }
    if ((Get-Acl -LiteralPath $baselinePath).Sddl -cne $baselineAcl -or
        [IO.File]::GetAttributes($baselinePath) -ne $baselineAttributes) { throw 'baseline_metadata_changed' }
    Assert-TaskDefinition $taskDefinition
    Write-Output 'R17_LIFECYCLE_INSTALL=PASS 5/5 files; baseline ACL and task unchanged'

    Invoke-TaskAndWait 'task-completed.txt'
    $logs = @(Get-Content -LiteralPath (Join-Path $active 'workspace-agent.log'))
    if (@($logs | Where-Object { $_ -match 'channel=workspace event=ack_received ' }).Count -ne 3) { throw 'ack_count' }
    if (@($logs | Where-Object { $_ -match 'event=(error|blocked|ack_missing) ' }).Count -ne 0) { throw 'trace_error' }
    if ([IO.File]::ReadAllText((Join-Path $workspace 'created.txt')) -cne 'fixture-created') { throw 'create_result_mismatch' }
    Write-Output 'R17_LIFECYCLE_AGENT=PASS 3/3 signed ACK under temporary scheduled task'

    foreach ($file in $files) {
        if ((Get-LifecycleHash (Join-Path $active $file)) -cne $installedHashes[$file]) { throw 'rollback_target_changed' }
    }
    if ((Get-LifecycleHash (Join-Path $backup 'workspace-agent.ps1')) -cne $baselineHash) { throw 'recovery_copy_changed' }
    [IO.File]::WriteAllBytes($baselinePath, [IO.File]::ReadAllBytes((Join-Path $backup 'workspace-agent.ps1')))
    foreach ($file in $files) { if ($file -cne 'workspace-agent.ps1') { [IO.File]::Delete((Join-Path $active $file)) } }
    foreach ($file in @('workspace-agent.log', 'task-completed.txt')) { [IO.File]::Delete((Join-Path $active $file)) }
    if ((Get-LifecycleHash $baselinePath) -cne $baselineHash -or
        (Get-LifecycleHash $launcherPath) -cne $launcherHash -or
        (Get-Acl -LiteralPath $baselinePath).Sddl -cne $baselineAcl -or
        [IO.File]::GetAttributes($baselinePath) -ne $baselineAttributes) { throw 'rollback_mismatch' }
    if (@([IO.Directory]::GetFiles($active)).Count -ne 2) { throw 'rollback_inventory' }
    Assert-TaskDefinition $taskDefinition
    Write-Output 'R17_LIFECYCLE_ROLLBACK=PASS exact baseline bytes and metadata'

    Invoke-TaskAndWait 'task-completed.txt'
    if ([IO.File]::ReadAllText((Join-Path $active 'baseline-ran.txt')) -cne 'baseline-ok') { throw 'rollback_restart' }
    Write-Output 'R17_LIFECYCLE_RESTART=PASS baseline scheduled task restarted'
} finally {
    if ($registered) {
        $task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        if ($null -ne $task) {
            if ($task.State -eq 'Running') { Stop-ScheduledTask -TaskName $taskName -ErrorAction Stop }
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction Stop
        }
        if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) { throw 'task_cleanup_failed' }
        Write-Output 'R17_LIFECYCLE_TASK_CLEANUP=PASS'
    }
}
