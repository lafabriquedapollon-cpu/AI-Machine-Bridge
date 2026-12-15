$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows'){throw 'hosted_windows_only'}
$tag=[Guid]::NewGuid().ToString('N')
$root=Join-Path $env:RUNNER_TEMP ('aimb-r16p-'+$tag)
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
 $target=Join-Path $root 'live\workspace.fixture'
 $backup=Join-Path $root 'input\baseline.fixture'
 $script=Join-Path $root 'code\Write-Fixture.ps1'
 Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Write-Fixture.ps1') -Destination $script
 [IO.File]::WriteAllBytes($target,[Text.Encoding]::UTF8.GetBytes('synthetic baseline workspace'))
 [IO.File]::Copy($target,$backup,$false)
 Policy $target $sid ([Security.AccessControl.FileSystemRights]'Read,Write') $false
 # Observer sets a nonempty protected audit ACL only on the synthetic VM file.
 $a=Get-Acl -LiteralPath $target -Audit
 $a.SetAuditRuleProtection($true,$false)
 $a.AddAuditRule((New-Object Security.AccessControl.FileSystemAuditRule($sid,[Security.AccessControl.FileSystemRights]::ReadData,[Security.AccessControl.AuditFlags]::Success)))
 [IO.File]::SetAccessControl($target,$a)
 $audit=Get-Acl -LiteralPath $target -Audit
 $matches=@($audit.GetAuditRules($true,$false,[Security.Principal.SecurityIdentifier])|Where-Object {$_.IdentityReference.Value -eq $sid.Value -and ($_.AuditFlags -band [Security.AccessControl.AuditFlags]::Success)})
 if($matches.Count -ne 1 -or -not $audit.AreAuditRulesProtected){throw 'fixture_sacl_not_observed'}
 $meta=Meta $target;$pin=Hash $target;$backupPin=Hash $backup
 if($pin -cne $backupPin){throw 'backup_mismatch'}
 $id=(& fsutil.exe file queryfileid $target | Out-String).Trim()
 if($LASTEXITCODE -ne 0 -or -not $id){throw 'file_identity_unavailable'}
 $cred=New-Object Management.Automation.PSCredential(('.\'+$name),$pw)
 foreach($phase in @('install','rollback')){
  $argsLine='-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$script+'" -Root "'+$root+'" -ExpectedSid "'+$sid.Value+'" -Phase '+$phase
  $p=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -Credential $cred -LoadUserProfile -WorkingDirectory $root -ArgumentList $argsLine -Wait -PassThru
  if($p.ExitCode -ne 0){throw ('standard_user_'+$phase+'_failed')}
  if((Meta $target) -cne $meta -or (Hash $backup) -cne $backupPin){throw 'metadata_or_backup_changed'}
  $afterId=(& fsutil.exe file queryfileid $target | Out-String).Trim()
  if($LASTEXITCODE -ne 0 -or $afterId -cne $id){throw 'file_identity_changed'}
  if($phase -eq 'install' -and [IO.File]::ReadAllText($target) -cne 'synthetic candidate workspace'){throw 'candidate_mismatch'}
  if($phase -eq 'rollback' -and (Hash $target) -cne $pin){throw 'rollback_mismatch'}
  Write-Output ('PASS: standard user '+$phase+'; same file ID, full descriptor and attributes unchanged')
 }
}finally{
 if($rootCreated -and (Test-Path -LiteralPath $root)){Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop}
 if($created){
  Remove-LocalUser -SID $user.SID -ErrorAction Stop
  $profile=Get-CimInstance Win32_UserProfile -Filter ("SID='"+$user.SID.Value+"'")
  if($profile){if($profile.Loaded){throw 'fixture_profile_still_loaded'};Remove-CimInstance -InputObject $profile -ErrorAction Stop}
  if(Get-LocalUser -SID $user.SID -ErrorAction SilentlyContinue){throw 'fixture_account_cleanup_failed'}
 }
}
if(Test-Path -LiteralPath $root){throw 'fixture_root_cleanup_failed'}
Write-Output 'PASS: exact synthetic fixture cleanup'
Write-Output 'R16P_CONTENT_ONLY: 3/3 PASS; synthetic primitive only; no production admission'
