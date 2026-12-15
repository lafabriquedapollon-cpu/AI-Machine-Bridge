$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows'){throw 'hosted_windows_only'}
$tag=[Guid]::NewGuid().ToString('N')
$root=Join-Path $env:RUNNER_TEMP ('aimb-r16q-'+$tag)
$name='aimb'+$tag.Substring(0,12)
$runner=[Security.Principal.WindowsIdentity]::GetCurrent().User
$system=New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
$created=$false;$rootCreated=$false;$user=$null
function Rule($a,$sid,[Security.AccessControl.FileSystemRights]$rights,[bool]$inherit){
 $flags=[Security.AccessControl.InheritanceFlags]::None
 if($inherit){$flags=[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'}
 $a.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($sid,$rights,$flags,[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow)))
}
function Policy($p,$sid,[Security.AccessControl.FileSystemRights]$rights,[bool]$dir){
 $a=Get-Acl -LiteralPath $p
 $a.SetAccessRuleProtection($true,$false)
 foreach($r in @($a.Access)){[void]$a.RemoveAccessRuleAll($r)}
 Rule $a $runner FullControl $dir
 Rule $a $system FullControl $dir
 Rule $a $sid $rights $dir
 if($dir){[IO.Directory]::SetAccessControl($p,$a)}else{[IO.File]::SetAccessControl($p,$a)}
}
function Meta($p){
 $a=Get-Acl -LiteralPath $p -Audit
 $s=$a.GetSecurityDescriptorSddlForm([Security.AccessControl.AccessControlSections]::All)
 if($s -notmatch 'S:'){throw 'sacl_not_observed'}
 return ($s+'|'+[int][IO.File]::GetAttributes($p))
}
function Hash($p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash}
$task='AIMB-R16Q-'+$tag
$taskRegistered=$false
function FileId($p){
 $id=(& fsutil.exe file queryfileid $p | Out-String).Trim()
 if($LASTEXITCODE -ne 0 -or -not $id){throw 'file_identity_unavailable'}
 return $id
}
function Invoke-Child($phase,[int]$expected){
 if((Get-ScheduledTask -TaskName $task).State -eq 'Running'){throw 'fixture_task_running'}
 $argsLine='-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$script+'" -Root "'+$root+'" -ExpectedSid "'+$sid.Value+'" -Phase '+$phase
 $p=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -Credential $cred -LoadUserProfile -WorkingDirectory $root -ArgumentList $argsLine -Wait -PassThru
 if($p.ExitCode -ne $expected){throw ('unexpected_child_exit_'+$phase+'_'+$p.ExitCode)}
 if((Meta $target) -cne $meta -or (FileId $target) -cne $id){throw 'target_metadata_or_identity_changed'}
 if((Export-ScheduledTask -TaskName $task) -cne $definition){throw 'task_definition_changed'}
 if((Hash $sentinel) -cne $sentinelPin){throw 'unrelated_fixture_changed'}
}
function Assert-Baseline{
 if((Hash $target) -cne $pin -or (Hash $backup) -cne $backupPin){throw 'baseline_or_backup_mismatch'}
 if(@(Get-ChildItem -LiteralPath $live -Force).Count -ne 2){throw 'rollback_inventory'}
}
function Assert-Installed{
 if([IO.File]::ReadAllText($target) -cne 'synthetic candidate workspace'){throw 'candidate_mismatch'}
 foreach($n in $names){if([IO.File]::ReadAllText((Join-Path $live $n)) -cne ('synthetic candidate '+$n)){throw 'module_mismatch'}}
 if(@(Get-ChildItem -LiteralPath $live -Force).Count -ne 6){throw 'install_inventory'}
}
function Run-BaselineTask{
 if(Test-Path -LiteralPath $marker){Remove-Item -LiteralPath $marker}
 Start-ScheduledTask -TaskName $task
 $until=[DateTime]::UtcNow.AddSeconds(45)
 do{
  if((Test-Path -LiteralPath $marker) -and (Get-ScheduledTask -TaskName $task).State -ne 'Running'){break}
  Start-Sleep -Milliseconds 250
 }while([DateTime]::UtcNow -lt $until)
 if(-not (Test-Path -LiteralPath $marker) -or (Get-ScheduledTask -TaskName $task).State -eq 'Running' -or (Get-ScheduledTaskInfo -TaskName $task).LastTaskResult -ne 0 -or [IO.File]::ReadAllText($marker) -cne 'ok'){throw 'baseline_task_failed'}
 if((Export-ScheduledTask -TaskName $task) -cne $definition){throw 'task_definition_changed'}
}
try{
 if(Get-LocalUser -Name $name -ErrorAction SilentlyContinue){throw 'account_collision'}
 $pw=ConvertTo-SecureString (([Guid]::NewGuid().ToString('N'))+'aA9!') -AsPlainText -Force
 $user=New-LocalUser -Name $name -Password $pw -Description 'Ephemeral hosted VM fixture'
 $created=$true;$sid=$user.SID
 $group=Get-LocalGroup -SID (New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545'))
 if(-not @(Get-LocalGroupMember -Group $group | Where-Object {$_.SID.Value -eq $sid.Value}).Count){Add-LocalGroupMember -Group $group -Member $user}
 [void](New-Item -ItemType Directory -Path $root -ErrorAction Stop);$rootCreated=$true
 Policy $root $sid ReadAndExecute $true
 foreach($n in @('live','input','code')){[void](New-Item -ItemType Directory -Path (Join-Path $root $n))}
 $live=Join-Path $root 'live'
 Policy $live $sid Modify $true
 $target=Join-Path $live 'workspace.fixture'
 $sentinel=Join-Path $live 'unrelated.fixture'
 $backup=Join-Path $root 'input\baseline.fixture'
 $script=Join-Path $root 'code\Write-FiveFixture.ps1'
 $names=@('module-a.fixture','module-b.fixture','module-c.fixture','module-d.fixture')
 Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Write-FiveFixture.ps1') -Destination $script
 [IO.File]::WriteAllBytes($target,[Text.Encoding]::UTF8.GetBytes('synthetic baseline workspace'))
 [IO.File]::Copy($target,$backup,$false)
 [IO.File]::WriteAllText($sentinel,'unrelated synthetic invariant')
 Policy $target $sid ([Security.AccessControl.FileSystemRights]'Read,Write') $false
 Policy $sentinel $sid ReadAndExecute $false
 $a=Get-Acl -LiteralPath $target -Audit
 $a.SetAuditRuleProtection($true,$false)
 $a.AddAuditRule((New-Object Security.AccessControl.FileSystemAuditRule($sid,[Security.AccessControl.FileSystemRights]::ReadData,[Security.AccessControl.AuditFlags]::Success)))
 [IO.File]::SetAccessControl($target,$a)
 $audit=Get-Acl -LiteralPath $target -Audit
 $matches=@($audit.GetAuditRules($true,$false,[Security.Principal.SecurityIdentifier])|Where-Object {$_.IdentityReference.Value -eq $sid.Value -and ($_.AuditFlags -band [Security.AccessControl.AuditFlags]::Success)})
 if($matches.Count -ne 1 -or -not $audit.AreAuditRulesProtected){throw 'fixture_sacl_not_observed'}
 $meta=Meta $target;$id=FileId $target;$pin=Hash $target;$backupPin=Hash $backup;$sentinelPin=Hash $sentinel
 if($pin -cne $backupPin){throw 'backup_mismatch'}
 $cred=New-Object Management.Automation.PSCredential(('.\'+$name),$pw)
 # A separate limited fixture task runs only an inert baseline check as the observer identity.
 $marker=Join-Path $root 'baseline-marker.txt'
 $taskScript=Join-Path $root 'code\Check-Baseline.ps1'
 $taskBody=@'
$ErrorActionPreference='Stop'
$r=Split-Path -Parent $PSScriptRoot
if([IO.File]::ReadAllText((Join-Path $r 'live\workspace.fixture')) -cne 'synthetic baseline workspace'){exit 1}
[IO.File]::WriteAllText((Join-Path $r 'baseline-marker.txt'),'ok')
'@
 [IO.File]::WriteAllText($taskScript,$taskBody)
 $action=New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') -Argument ('-NoProfile -NonInteractive -File "'+$taskScript+'"')
 $principal=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
 $settings=New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 1)
 Register-ScheduledTask -TaskName $task -Action $action -Principal $principal -Settings $settings | Out-Null
 $taskRegistered=$true;$definition=Export-ScheduledTask -TaskName $task
 Run-BaselineTask
 # Refuse collision and damaged preimage before writing.
 $collision=Join-Path $live $names[0]
 [IO.File]::WriteAllText($collision,'unrelated collision')
 $collisionPin=Hash $collision
 Invoke-Child 'install' 1
 if((Hash $target) -cne $pin -or (Hash $collision) -cne $collisionPin -or @(Get-ChildItem -LiteralPath $live -Force).Count -ne 3){throw 'collision_mutation'}
 Remove-Item -LiteralPath $collision
 [IO.File]::WriteAllText($backup,'damaged fixture backup')
 Invoke-Child 'install' 1
 if((Hash $target) -cne $pin -or @(Get-ChildItem -LiteralPath $live -Force).Count -ne 2){throw 'bad_backup_mutation'}
 [IO.File]::Copy($target,$backup,$true)
 Assert-Baseline
 Write-Output 'PASS: collision and damaged backup refused before any write'
 Invoke-Child 'install' 0;Assert-Installed
 Invoke-Child 'rollback' 0;Assert-Baseline
 Write-Output 'PASS: complete five-file installation and rollback; same file identity and full descriptor'
 Invoke-Child 'partial-script' 77
 if((Hash $target) -ceq $pin -or @(Get-ChildItem -LiteralPath $live -Force).Count -ne 2){throw 'partial_script_not_observed'}
 Invoke-Child 'rollback' 0;Assert-Baseline
 Write-Output 'PASS: controlled exit after partial script write and exact restoration'
 Invoke-Child 'partial-module' 77
 if(-not (Test-Path -LiteralPath (Join-Path $live $names[1])) -or @(Get-ChildItem -LiteralPath $live -Force).Count -ne 4){throw 'partial_module_not_observed'}
 Invoke-Child 'rollback' 0;Assert-Baseline
 Write-Output 'PASS: controlled exit after partial module creation and exact restoration'
 Invoke-Child 'install' 0;Assert-Installed
 $changed=Join-Path $live $names[2]
 [IO.File]::WriteAllText($changed,'unexpected drift')
 $driftPin=Hash $changed;$candidatePin=Hash $target
 Invoke-Child 'rollback' 1
 if((Hash $target) -cne $candidatePin -or (Hash $changed) -cne $driftPin -or @(Get-ChildItem -LiteralPath $live -Force).Count -ne 6){throw 'drift_mutation'}
 [IO.File]::WriteAllText($changed,('synthetic candidate '+$names[2]))
 Invoke-Child 'rollback' 0;Assert-Baseline
 Write-Output 'PASS: unknown module state refused before any rollback write'
 Run-BaselineTask
 Write-Output 'PASS: limited fixture task definition unchanged and baseline restart'
}finally{
 if($taskRegistered){
  if((Get-ScheduledTask -TaskName $task).State -eq 'Running'){Stop-ScheduledTask -TaskName $task}
  Unregister-ScheduledTask -TaskName $task -Confirm:$false
  if(Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue){throw 'task_cleanup_failed'}
 }
 if($rootCreated -and (Test-Path -LiteralPath $root)){Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop}
 if($created){
  Remove-LocalUser -SID $user.SID -ErrorAction Stop
  $profile=Get-CimInstance Win32_UserProfile -Filter ("SID='"+$user.SID.Value+"'")
  if($profile){if($profile.Loaded){throw 'fixture_profile_still_loaded'};Remove-CimInstance -InputObject $profile -ErrorAction Stop}
  if(Get-LocalUser -SID $user.SID -ErrorAction SilentlyContinue){throw 'fixture_account_cleanup_failed'}
 }
}
if(Test-Path -LiteralPath $root){throw 'fixture_root_cleanup_failed'}
Write-Output 'PASS: exact fixture cleanup'
Write-Output 'R16Q_FIVE_FILE: 7/7 PASS; controlled exits and fixed synthetic states only; no production admission'
