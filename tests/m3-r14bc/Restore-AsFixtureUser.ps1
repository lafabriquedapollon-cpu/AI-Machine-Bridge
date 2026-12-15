param([Parameter(Mandatory=$true)][string]$Root,[Parameter(Mandatory=$true)][string]$ExpectedSid,[Parameter(Mandatory=$true)][string]$Node)
$ErrorActionPreference='Stop'
try {
 $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
 if($sid -ne $ExpectedSid){throw 'wrong_windows_identity'}
 $principal=New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
 if($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'fixture_identity_is_admin'}
 & $Node (Join-Path $Root 'code\Fixture.mjs') restore $Root
 if($LASTEXITCODE -ne 0){throw 'restore_failed'}
 $metadata=Get-Content -LiteralPath (Join-Path $Root 'input\metadata.json') -Raw | ConvertFrom-Json
 if(@($metadata).Count -ne 39){throw 'metadata_count'}
 $target=Join-Path $Root 'out\restored'
 $seen=@{}
 foreach($m in $metadata){
  if($m.name -notmatch '^(file-(0[1-9]|[12][0-9]|3[0-3])\.bin|task-0[1-6]\.xml)$' -or $seen.ContainsKey($m.name)){throw 'invalid_metadata_name'}
  $seen[$m.name]=$true
  $file=Join-Path $target $m.name
  [IO.File]::SetAttributes($file,[IO.FileAttributes][int]$m.attributes)
  $acl=Get-Acl -LiteralPath $file
  $acl.SetSecurityDescriptorSddlForm([string]$m.access,[Security.AccessControl.AccessControlSections]::Access)
  Set-Acl -LiteralPath $file -AclObject $acl
 }
 @{sid=$sid;non_admin=$true;count=$seen.Count} | ConvertTo-Json -Compress | Set-Content -LiteralPath (Join-Path $Root 'out\receipt.json') -Encoding ASCII
 exit 0
}catch{
 # Do not emit credential material or private paths.
 exit 1
}
