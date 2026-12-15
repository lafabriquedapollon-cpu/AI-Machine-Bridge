# Isolated installation and rollback of the bounded VM variant, not production.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows'){throw 'hosted_windows_only'}
$stage=[IO.Path]::GetFullPath($env:AIMB_FIXTURE_AGENT)
$fixture=Split-Path -Parent $stage
if((Split-Path -Leaf $stage) -cne 'agent' -or (Split-Path -Leaf $fixture) -notmatch '^aimb-r5-http-[A-Za-z0-9]+$' -or (Split-Path -Parent $fixture) -ine [IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')){throw 'fixture_root_guard'}
$workspace=Join-Path $fixture 'fixture'
if([IO.Path]::GetFullPath($env:AIMB_FIXTURE_ROOT) -ine $workspace){throw 'workspace_guard'}
$port=0
if(-not [int]::TryParse($env:AIMB_FIXTURE_PORT,[ref]$port) -or $port -lt 1024 -or $port -gt 65535){throw 'port_guard'}
$active=Join-Path $fixture 'installed'
$backup=Join-Path $fixture 'recovery'
$name='AIMB-VM-Lifecycle-'+[guid]::NewGuid().ToString('N')
$registered=$false
$baselineScript=Join-Path $active 'WorkspaceVmAgent.ps1'
$launcher=Join-Path $active 'Launch-Fixture.ps1'
$baselineText='[IO.File]::WriteAllText((Join-Path $PSScriptRoot "baseline-ran.txt"),"baseline-ok")'
$utf8=New-Object Text.UTF8Encoding($false)
$files=@('WorkspaceVmAgent.ps1','AimbWorkspaceRead.psm1','AimbWorkspaceDispatch.psm1','AimbWorkspaceCycle.psm1','workspace-review-block.ps1','config.json')
function HashFile([string]$Path){(Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()}
function AssertTaskDefinition([string]$Expected){
 if((Export-ScheduledTask -TaskName $name) -cne $Expected){throw 'task_definition_changed'}
}
function RunTask([string]$Marker){
 $markerPath=Join-Path $active $Marker
 if(Test-Path -LiteralPath $markerPath){throw 'stale_marker'}
 Start-ScheduledTask -TaskName $name -ErrorAction Stop
 $deadline=[DateTime]::UtcNow.AddSeconds(50)
 do{
  if((Test-Path -LiteralPath $markerPath) -and (Get-ScheduledTask -TaskName $name).State -ne 'Running'){break}
  Start-Sleep -Milliseconds 250
 }while([DateTime]::UtcNow -lt $deadline)
 if(-not (Test-Path -LiteralPath $markerPath) -or (Get-ScheduledTask -TaskName $name).State -eq 'Running'){throw 'task_run_timeout'}
 if((Get-ScheduledTaskInfo -TaskName $name).LastTaskResult -ne 0){throw 'task_exit_failure'}
 if([IO.File]::ReadAllText($markerPath) -cne 'ok'){throw 'task_marker_invalid'}
}
try{
 [void][IO.Directory]::CreateDirectory($active)
 [void][IO.Directory]::CreateDirectory($backup)
 [IO.File]::WriteAllText($baselineScript,$baselineText,$utf8)
 # Launcher has only fixed local paths and fixture environment.
 # Explicitly set test flags in the scheduled-task process; parent runner is guarded.
 $launchTemplate=@'
$ErrorActionPreference='Stop'
$env:GITHUB_ACTIONS='true'
$env:RUNNER_ENVIRONMENT='github-hosted'
$env:RUNNER_OS='Windows'
$env:AIMB_FIXTURE_ROOT=Join-Path (Split-Path -Parent $PSScriptRoot) 'fixture'
$env:AIMB_FIXTURE_PORT='__PORT__'
try{
 & (Join-Path $PSScriptRoot 'WorkspaceVmAgent.ps1')
 [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'task-completed.txt'),'ok')
}catch{
 exit 1
}
'@
 [IO.File]::WriteAllText($launcher,$launchTemplate.Replace('__PORT__',[string]$port),$utf8)
 $baselineHash=HashFile $baselineScript
 $launcherHash=HashFile $launcher
 $baselineAcl=(Get-Acl -LiteralPath $baselineScript).Sddl
 $baselineAttributes=[IO.File]::GetAttributes($baselineScript)
 [IO.File]::Copy($baselineScript,(Join-Path $backup 'WorkspaceVmAgent.ps1'),$false)
 if((HashFile (Join-Path $backup 'WorkspaceVmAgent.ps1')) -cne $baselineHash){throw 'backup_hash'}
 # This fixture uses a plain synthetic baseline, not production secrets or a DPAPI blob.
 $action=New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') -Argument ('-NoProfile -NonInteractive -File "'+$launcher+'"')
 $principal=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
 $settings=New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 1)
 Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Settings $settings -ErrorAction Stop | Out-Null
 $registered=$true
 $definition=Export-ScheduledTask -TaskName $name
 RunTask 'task-completed.txt'
 if([IO.File]::ReadAllText((Join-Path $active 'baseline-ran.txt')) -cne 'baseline-ok'){throw 'baseline_failed'}
 Remove-Item -LiteralPath (Join-Path $active 'task-completed.txt') -Force
 Remove-Item -LiteralPath (Join-Path $active 'baseline-ran.txt') -Force
 Write-Output 'LIFECYCLE_BASELINE=PASS'
 $stageHashes=@{}
 foreach($file in $files){
  $source=Join-Path $stage $file
  $target=Join-Path $active $file
  $stageHashes[$file]=HashFile $source
  if($file -cne 'WorkspaceVmAgent.ps1' -and (Test-Path -LiteralPath $target)){throw 'install_collision'}
  # Write bytes into the baseline file to preserve its ACL and attributes.
  [IO.File]::WriteAllBytes($target,[IO.File]::ReadAllBytes($source))
  if((HashFile $target) -cne $stageHashes[$file]){throw 'install_hash'}
 }
 if((Get-Acl -LiteralPath $baselineScript).Sddl -cne $baselineAcl -or [IO.File]::GetAttributes($baselineScript) -ne $baselineAttributes){throw 'baseline_metadata_changed'}
 AssertTaskDefinition $definition
 Write-Output 'LIFECYCLE_INSTALL=PASS 6/6 fixture files, ACL and task definition unchanged'
 RunTask 'task-completed.txt'
 $logs=@(Get-Content -LiteralPath (Join-Path $active 'workspace-agent.log'))
 if(@($logs|Where-Object {$_ -match 'channel=workspace phase=result event=ack_received '}).Count -ne 3){throw 'ack_count'}
 if(@($logs|Where-Object {$_ -match 'event=(error|blocked|ack_missing) '}).Count -ne 0){throw 'trace_error'}
 if([IO.File]::ReadAllText((Join-Path $workspace 'created.txt')) -cne 'fixture-created'){throw 'creation_failed'}
 Write-Output 'LIFECYCLE_SCHEDULED_TRANSPORT=PASS 3/3 ACK'
 # Preflight every target before mutating any target on rollback.
 foreach($file in $files){if((HashFile (Join-Path $active $file)) -cne $stageHashes[$file]){throw 'rollback_target_changed'}}
 if((HashFile (Join-Path $backup 'WorkspaceVmAgent.ps1')) -cne $baselineHash){throw 'recovery_copy_changed'}
 [IO.File]::WriteAllBytes($baselineScript,[IO.File]::ReadAllBytes((Join-Path $backup 'WorkspaceVmAgent.ps1')))
 foreach($file in $files){if($file -cne 'WorkspaceVmAgent.ps1'){[IO.File]::Delete((Join-Path $active $file))}}
 foreach($file in @('workspace-agent.log','task-completed.txt')){[IO.File]::Delete((Join-Path $active $file))}
 if((HashFile $baselineScript) -cne $baselineHash -or (HashFile $launcher) -cne $launcherHash -or (Get-Acl -LiteralPath $baselineScript).Sddl -cne $baselineAcl -or [IO.File]::GetAttributes($baselineScript) -ne $baselineAttributes){throw 'rollback_mismatch'}
 if(@([IO.Directory]::GetFiles($active)).Count -ne 2){throw 'rollback_inventory'}
 AssertTaskDefinition $definition
 RunTask 'task-completed.txt'
 if([IO.File]::ReadAllText((Join-Path $active 'baseline-ran.txt')) -cne 'baseline-ok'){throw 'rollback_restart'}
 Write-Output 'LIFECYCLE_ROLLBACK=PASS exact baseline bytes, metadata, task definition and restart'
}finally{
 if($registered){
  if((Get-ScheduledTask -TaskName $name -ErrorAction Stop).State -eq 'Running'){Stop-ScheduledTask -TaskName $name -ErrorAction Stop}
  Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction Stop
  if(Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue){throw 'task_cleanup_failed'}
  Write-Output 'LIFECYCLE_TASK_CLEANUP=PASS'
 }
}
