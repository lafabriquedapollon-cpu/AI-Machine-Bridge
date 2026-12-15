$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT'){throw 'hosted_windows_only'}
$repo=(Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$tag=[Guid]::NewGuid().ToString('N')
$root=Join-Path $env:RUNNER_TEMP ('aimb-r14bc-'+$tag)
$name='aimb'+$tag.Substring(0,12)
$runnerSid=[Security.Principal.WindowsIdentity]::GetCurrent().User
$systemSid=New-Object Security.Principal.SecurityIdentifier('S-1-5-18')
$user=$null
$created=$false
$rootCreated=$false
$pass=0
function Pass([string]$label){$script:pass++;Write-Output ('PASS: '+$label)}
function Add-Rule($acl,$sid,[Security.AccessControl.FileSystemRights]$rights,[bool]$inherit){
 $flags=[Security.AccessControl.InheritanceFlags]::None
 if($inherit){$flags=[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'}
 $rule=New-Object Security.AccessControl.FileSystemAccessRule($sid,$rights,$flags,[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow)
 $acl.AddAccessRule($rule)
}
function Set-FolderPolicy([string]$path,$childSid,[Security.AccessControl.FileSystemRights]$childRights){
 $a=Get-Acl -LiteralPath $path
 $a.SetAccessRuleProtection($true,$false)
 foreach($r in @($a.Access)){[void]$a.RemoveAccessRuleAll($r)}
 Add-Rule $a $runnerSid FullControl $true
 Add-Rule $a $systemSid FullControl $true
 Add-Rule $a $childSid $childRights $true
 Set-Acl -LiteralPath $path -AclObject $a
}
function AccessSddl($path){(Get-Acl -LiteralPath $path).GetSecurityDescriptorSddlForm([Security.AccessControl.AccessControlSections]::Access)}
function Hash($path){(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()}
try{
 if(Get-LocalUser -Name $name -ErrorAction SilentlyContinue){throw 'account_collision'}
 $password=ConvertTo-SecureString (([Guid]::NewGuid().ToString('N'))+'aA9!') -AsPlainText -Force
 $user=New-LocalUser -Name $name -Password $password -Description 'Ephemeral AIMB hosted VM fixture' -ErrorAction Stop
 $created=$true
 $sid=$user.SID
 if($sid.Value -eq $runnerSid.Value){throw 'sid_not_distinct'}
 $usersGroup=Get-LocalGroup -SID (New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545'))
 if(-not @(Get-LocalGroupMember -Group $usersGroup | Where-Object {$_.SID.Value -eq $sid.Value}).Count){Add-LocalGroupMember -Group $usersGroup -Member $user}
 [void](New-Item -ItemType Directory -Path $root -ErrorAction Stop)
 $rootCreated=$true
 Set-FolderPolicy $root $sid ReadAndExecute
 foreach($n in @('input','code','out')){[void](New-Item -ItemType Directory -Path (Join-Path $root $n))}
 Set-FolderPolicy (Join-Path $root 'out') $sid FullControl
 foreach($n in @('AimbPortableRecovery.mjs','AimbStructuredRecoveryFixture.mjs')){Copy-Item -LiteralPath (Join-Path $repo ('src\'+$n)) -Destination (Join-Path $root ('code\'+$n))}
 foreach($n in @('Fixture.mjs','Restore-AsFixtureUser.ps1')){Copy-Item -LiteralPath (Join-Path $PSScriptRoot $n) -Destination (Join-Path $root ('code\'+$n))}
 $node=(Get-Command node.exe -ErrorAction Stop).Source
 & $node (Join-Path $root 'code\Fixture.mjs') prepare $root
 if($LASTEXITCODE -ne 0){throw 'prepare_failed'}
 $metadata=@()
 $source=Join-Path $root 'source'
 $i=0
 foreach($f in @(Get-ChildItem -LiteralPath $source -File | Sort-Object Name)){
  $a=Get-Acl -LiteralPath $f.FullName
  $a.SetAccessRuleProtection($true,$false)
  foreach($r in @($a.Access)){[void]$a.RemoveAccessRuleAll($r)}
  Add-Rule $a $runnerSid FullControl $false
  Add-Rule $a $systemSid FullControl $false
  Add-Rule $a $sid ReadAndExecute $false
  Set-Acl -LiteralPath $f.FullName -AclObject $a
  $attrs=[IO.FileAttributes]::Archive
  if(($i%2) -eq 0){$attrs=$attrs -bor [IO.FileAttributes]::ReadOnly}
  [IO.File]::SetAttributes($f.FullName,$attrs)
  $metadata+=@{name=$f.Name;attributes=[int][IO.File]::GetAttributes($f.FullName);access=(AccessSddl $f.FullName)}
  $i++
 }
 if($metadata.Count -ne 39){throw 'source_metadata_count'}
 $metadata | ConvertTo-Json -Depth 4 -Compress | Set-Content -LiteralPath (Join-Path $root 'input\metadata.json') -Encoding ASCII
 $pins=Get-Content -LiteralPath (Join-Path $root 'input\pins.json') -Raw | ConvertFrom-Json
 $archiveHash=Hash (Join-Path $root 'input\archive.bin')
 $metaHash=Hash (Join-Path $root 'input\metadata.json')
 $pinsHash=Hash (Join-Path $root 'input\pins.json')
 Pass 'independent source inventory and native metadata 39/39'
 $cred=New-Object Management.Automation.PSCredential(('.\'+$name),$password)
 $scriptPath=Join-Path $root 'code\Restore-AsFixtureUser.ps1'
 $argsLine='-NoLogo -NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "'+$scriptPath+'" -Root "'+$root+'" -ExpectedSid "'+$sid.Value+'" -Node "'+$node+'"'
 $p=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -Credential $cred -LoadUserProfile -WorkingDirectory $root -ArgumentList $argsLine -Wait -PassThru
 if($p.ExitCode -ne 0){throw ('fixture_child_failed_'+$p.ExitCode)}
 $receipt=Get-Content -LiteralPath (Join-Path $root 'out\receipt.json') -Raw | ConvertFrom-Json
 if($receipt.sid -ne $sid.Value -or $receipt.sid -eq $runnerSid.Value -or $receipt.non_admin -ne $true -or $receipt.count -ne 39){throw 'identity_receipt_invalid'}
 Pass 'separate actual Windows SID, standard non-admin account'
 $target=Join-Path $root 'out\restored'
 $files=@(Get-ChildItem -LiteralPath $target -File)
 if($files.Count -ne 39){throw 'restore_inventory'}
 foreach($p in $pins){
  $path=Join-Path $target $p.name
  if((Get-Item -LiteralPath $path).Length -ne $p.size -or (Hash $path) -ne $p.sha256){throw 'restored_pin_mismatch'}
 }
 Pass 'cross-identity authenticated restoration 39/39 exact hashes'
 foreach($m in $metadata){
  $path=Join-Path $target $m.name
  if((AccessSddl $path) -cne $m.access){throw 'restored_dacl_mismatch'}
  if([int][IO.File]::GetAttributes($path) -ne $m.attributes){throw 'restored_attributes_mismatch'}
  if(-not (Get-Acl -LiteralPath $path).AreAccessRulesProtected){throw 'unexpected_acl_inheritance'}
 }
 Pass 'native DACL protected and exact access SDDL 39/39'
 Pass 'native file attributes exact 39/39'
 if((Hash (Join-Path $root 'input\archive.bin')) -ne $archiveHash -or (Hash (Join-Path $root 'input\metadata.json')) -ne $metaHash -or (Hash (Join-Path $root 'input\pins.json')) -ne $pinsHash){throw 'input_changed'}
 foreach($p in $pins){if((Hash (Join-Path $source $p.name)) -ne $p.sha256){throw 'source_changed'}}
 Pass 'archive, independent manifests and source unchanged'
}finally{
 if($rootCreated -and (Test-Path -LiteralPath $root)){Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop}
 if($created){
  Remove-LocalUser -SID $user.SID -ErrorAction Stop
  # Only the exact generated SID; no other account or profile.
  $profile=Get-CimInstance Win32_UserProfile -Filter ("SID='"+$user.SID.Value+"'")
  if($profile){if($profile.Loaded){throw 'fixture_profile_still_loaded'};Remove-CimInstance -InputObject $profile -ErrorAction Stop}
  if(Get-LocalUser -SID $user.SID -ErrorAction SilentlyContinue){throw 'fixture_account_cleanup_failed'}
 }
}
if($pass -ne 6 -or (Test-Path -LiteralPath $root)){throw 'incomplete_fixture'}
Write-Output 'PASS: exact fixture root and temporary account cleanup'
Write-Output 'R14B3B4: 7/7 PASS; actual distinct Windows SID; 39/39 content, DACL and attributes; owner/group/SACL not certified; synthetic only'
