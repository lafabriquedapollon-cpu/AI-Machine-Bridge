$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT'){throw 'hosted_windows_only'}
$root=Join-Path $env:RUNNER_TEMP ('aimb-rec-ready-'+[Guid]::NewGuid().ToString('N'))
$runnerSid=[Security.Principal.WindowsIdentity]::GetCurrent().User
$systemSid=[Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$sections=[Security.AccessControl.AccessControlSections]::All
$access=[Security.AccessControl.AccessControlSections]::Access
$audit=[Security.AccessControl.AccessControlSections]::Audit
$utf8=[Text.UTF8Encoding]::new($false,$true)
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Get-Meta([string]$p){
 $a=Get-Acl -LiteralPath $p -Audit
 $s=$a.GetSecurityDescriptorSddlForm($audit)
 if([string]::IsNullOrWhiteSpace($s) -or -not $s.StartsWith('S:')){throw 'sacl_unavailable'}
 [ordered]@{access=$a.GetSecurityDescriptorSddlForm($access);owner=$a.GetOwner([Security.Principal.SecurityIdentifier]).Value;group=$a.GetGroup([Security.Principal.SecurityIdentifier]).Value;sacl=$s;attributes=[int][IO.File]::GetAttributes($p)}
}
function Set-SourcePolicy([string]$p,[bool]$directory){
 $a=Get-Acl -LiteralPath $p -Audit
 $a.SetAccessRuleProtection($true,$false)
 foreach($r in @($a.Access)){[void]$a.RemoveAccessRuleAll($r)}
 $inherit=[Security.AccessControl.InheritanceFlags]::None
 if($directory){$inherit=[Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'}
 foreach($sid in @($runnerSid,$systemSid)){
  $a.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,[Security.AccessControl.FileSystemRights]::FullControl,$inherit,[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow))
 }
 $a.SetAuditRuleProtection($true,$false)
 foreach($r in @($a.Audit)){[void]$a.RemoveAuditRuleAll($r)}
 $a.AddAuditRule([Security.AccessControl.FileSystemAuditRule]::new($runnerSid,[Security.AccessControl.FileSystemRights]::ReadData,[Security.AccessControl.AuditFlags]::Success))
 # Persist the modified security descriptor through the native .NET file/directory API.
 if($directory){[IO.Directory]::SetAccessControl($p,$a)}else{[IO.File]::SetAccessControl($p,$a)}
 $readback=Get-Acl -LiteralPath $p -Audit
 $rules=@($readback.GetAuditRules($true,$false,[Security.Principal.SecurityIdentifier]))
 $matched=@($rules | Where-Object {
  $_.IdentityReference.Value -eq $runnerSid.Value -and
  ($_.FileSystemRights -band [Security.AccessControl.FileSystemRights]::ReadData) -eq [Security.AccessControl.FileSystemRights]::ReadData -and
  ($_.AuditFlags -band [Security.AccessControl.AuditFlags]::Success) -eq [Security.AccessControl.AuditFlags]::Success
 })
 if($matched.Count -ne 1 -or -not $readback.AreAuditRulesProtected){throw 'fixture_audit_rule_not_observed'}
 $null=Get-Meta $p
}
function Restore-Meta([string]$p,$m){
 $a=Get-Acl -LiteralPath $p -Audit
 $s='O:'+$m.owner+'G:'+$m.group+$m.access+$m.sacl
 $a.SetSecurityDescriptorSddlForm($s,$sections)
 if([IO.Directory]::Exists($p)){[IO.Directory]::SetAccessControl($p,$a)}else{[IO.File]::SetAccessControl($p,$a)}
 [IO.File]::SetAttributes($p,[IO.FileAttributes][int]$m.attributes)
 $actual=Get-Meta $p
 foreach($k in @('access','owner','group','sacl','attributes')){if([string]$actual[$k] -cne [string]$m.$k){throw ('native_metadata_mismatch_'+$k)}}
}
$created=$false
try{
 [void](New-Item -ItemType Directory -Path $root -ErrorAction Stop);$created=$true
 # Fixture-only ACL/SACL; no privilege configuration or global auditing changes.
 Set-SourcePolicy $root $true
 $source=Join-Path $root 'source'
 [void](New-Item -ItemType Directory -Path $source)
 Set-SourcePolicy $source $true
 foreach($k in @('agent-file','external-dependency','task-xml')){[void](New-Item -ItemType Directory -Path (Join-Path $source $k))}
 $meta=@()
 for($i=0;$i -lt 40;$i++){
  if($i -lt 33){$id=('file-{0:D2}' -f ($i+1));$kind='agent-file'}
  elseif($i -eq 33){$id='dependency-01';$kind='external-dependency'}
  else{$id=('task-{0:D2}' -f ($i-33));$kind='task-xml'}
  $name=$id+'.bin'
  if($i -eq 0){$name='workspace-agent.log'}
  if($i -eq 1){$name='empty-fixture.flag'}
  if($i -eq 2 -or $i -eq 33){$name='shared-fixture.ps1'}
  if($i -ge 34){$name=$id+'.xml'}
  $p=Join-Path (Join-Path $source $kind) $name
  if($i -eq 1){[IO.File]::WriteAllBytes($p,[byte[]]@())}
  elseif($i -ge 34){[IO.File]::WriteAllBytes($p,$utf8.GetBytes('<?xml version="1.0"?><Fixture>'+[string]$i+'</Fixture>'))}
  else{[IO.File]::WriteAllBytes($p,$utf8.GetBytes('fictional bytes '+$id))}
  Set-SourcePolicy $p $false
  [IO.File]::SetAttributes($p,[IO.FileAttributes]::Archive)
  $m=Get-Meta $p
  $meta += [ordered]@{id=$id;kind=$kind;name=$name;size=(Get-Item -LiteralPath $p).Length;sha256=(Hash $p);attributes=$m.attributes;access=$m.access;owner=$m.owner;group=$m.group;sacl=$m.sacl}
 }
 if($meta.Count -ne 40){throw 'inventory_mismatch'}
 $rootMeta=Get-Meta $source
 # Root metadata is separately pinned and authenticated with the synthetic reference.
 $ref=[ordered]@{rootMetadata=$rootMeta;fixture='synthetic-40'}
 [IO.File]::WriteAllText((Join-Path $root 'reference.json'),($ref|ConvertTo-Json -Depth 6 -Compress),$utf8)
 [IO.File]::WriteAllText((Join-Path $root 'metadata.json'),(ConvertTo-Json -InputObject $meta -Depth 6 -Compress),$utf8)
 Write-Host 'PASS: native fixture owner/group/DACL/SACL observed 40/40'
 $refHash=Hash (Join-Path $root 'reference.json')
 $metaHash=Hash (Join-Path $root 'metadata.json')
 & node (Join-Path $PSScriptRoot 'FixtureRecovery.mjs') $root $refHash $metaHash
 if($LASTEXITCODE -ne 0){throw 'fixture_archive_restore_failed'}
 $receipt=Get-Content -LiteralPath (Join-Path $root 'receipt.json') -Raw|ConvertFrom-Json
 if($receipt.count -ne 40 -or $receipt.referenceSha256 -ne $refHash -or $receipt.metadataSha256 -ne $metaHash){throw 'receipt_mismatch'}
 $target=Join-Path $root 'restored'
 foreach($m in $meta){
  $p=Join-Path (Join-Path $target $m.kind) $m.name
  if((Hash $p) -ne $m.sha256 -or (Get-Item -LiteralPath $p).Length -ne $m.size){throw 'restored_content_mismatch'}
  Restore-Meta $p $m
 }
 Restore-Meta $target ([pscustomobject]$rootMeta)
 Write-Host 'PASS: native exact owner/group/DACL/SACL and attributes restored 40/40 plus root'
 foreach($m in $meta){
  $p=Join-Path (Join-Path $source $m.kind) $m.name
  if((Hash $p) -ne $m.sha256){throw 'source_changed'}
  $a=Get-Meta $p
  foreach($k in @('access','owner','group','sacl','attributes')){if([string]$a[$k] -cne [string]$m.$k){throw 'source_metadata_changed'}}
 }
 if((Hash (Join-Path $root 'reference.json')) -ne $refHash -or (Hash (Join-Path $root 'metadata.json')) -ne $metaHash -or (Hash (Join-Path $root 'archive.bin')) -ne $receipt.archiveSha256){throw 'proof_changed'}
 Write-Host 'PASS: source, metadata, reference and encrypted archive unchanged'
}finally{
 if($created -and (Test-Path -LiteralPath $root)){Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop}
 if(Test-Path -LiteralPath $root){throw 'fixture_cleanup_failed'}
}
Write-Host 'PASS: isolated fixture cleanup'
Write-Host 'R14_REC_READY_NATIVE: PASS; 40/40 synthetic bytes and metadata; same hosted identity; no real recovery or admission'
