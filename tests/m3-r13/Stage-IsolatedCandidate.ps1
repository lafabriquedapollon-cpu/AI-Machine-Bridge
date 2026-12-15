# Verify and stage the exact private R12 sources in an isolated hosted VM.
param([Parameter(Mandatory)][string]$FixtureRoot,[Parameter(Mandatory)][int]$Port)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows'){throw 'hosted_windows_only'}
$full=[IO.Path]::GetFullPath($FixtureRoot)
$parent=Split-Path -Parent $full
if((Split-Path -Leaf $full) -cne 'agent' -or (Split-Path -Leaf $parent) -notmatch '^aimb-r5-http-[A-Za-z0-9]+$' -or (Split-Path -Parent $parent) -ine [IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')){throw 'fixture_root_guard'}
if($Port -lt 1024 -or $Port -gt 65535){throw 'fixture_port'}
$zip=$env:AIMB_R12_VM_ARCHIVE
if([string]::IsNullOrWhiteSpace($zip) -or (Split-Path -Parent ([IO.Path]::GetFullPath($zip))) -ine [IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')){throw 'archive_location'}
if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -cne 'c9d6c60d3fa368bb421c99523425554e93aec131b1e8e9ea0b52ce6c26b39b05'){throw 'archive_pin'}
$pins=[ordered]@{
 'payload/workspace-agent.ps1'='2b73110961d89f5a272ea670d572c660f185237dcf3610c9307980b5ced3a853'
 'payload/AimbWorkspaceText.psm1'='5a3a75a5ca58c5376293e1791768135dea8bdf34b4d99e4f035a673e97fb4f47'
 'payload/AimbWorkspaceRead.psm1'='320913a687a29a132c8a88b6395e7546dc2fd02ae38f59b4bc6cd9dbc8cdb44d'
 'payload/AimbWorkspaceDispatch.psm1'='6b56125b9e723f3fa0a1c4c882049b7d260a099a1966081740c593a580e08c98'
 'payload/AimbWorkspaceCycle.psm1'='23d202d3936a52c4178110106745b6faccde76c2b0ff45b626706cd92576d915'
 'baseline/project-read.ps1'='793aa34a4d82a78b4d66940941a32991e16cbca980fe22aa8c9a11abc75fcdbd'
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::OpenRead($zip)
try{
 foreach($name in $pins.Keys){
  $entries=@($archive.Entries|Where-Object {$_.FullName -ceq $name})
  if($entries.Count -ne 1){throw 'source_entry'}
  $target=Join-Path $full ([IO.Path]::GetFileName($name))
  [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0],$target,$false)
  if((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant() -cne $pins[$name]){throw 'source_pin'}
  $tokens=$null;$errors=$null
  $null=[Management.Automation.Language.Parser]::ParseFile($target,[ref]$tokens,[ref]$errors)
  if($errors.Count -ne 0){throw 'source_parse'}
 }
}finally{$archive.Dispose()}
Write-Output 'R12_STAGE: 6/6 original source pins and native parses PASS'
if(Test-Path -LiteralPath (Join-Path $full 'enable-project-tools.flag')){throw 'project_flag_forbidden'}
$path=Join-Path $full 'workspace-agent.ps1'
$source=[IO.File]::ReadAllText($path)
# Exactly two known HTTPS literals in the pinned source; do not log them.
$urls=[regex]::Matches($source,'https://[^\s''"]+')
if($urls.Count -ne 2 -or -not $urls[0].Value.EndsWith('/agent/workspace') -or -not $urls[1].Value.EndsWith('/agent/projects')){throw 'endpoint_shape'}
$base='http://127.0.0.1:'+$Port
$source=$source.Replace($urls[0].Value,$base+'/fixture').Replace($urls[1].Value,$base+'/disabled-projects')
$loop='while($true){'
$sleep='Start-Sleep -Seconds 60'
if([regex]::Matches($source,[regex]::Escape($loop)).Count -ne 1 -or [regex]::Matches($source,[regex]::Escape($sleep)).Count -ne 1){throw 'loop_shape'}
$source=$source.Replace($loop,'for($fixtureCycle=0;$fixtureCycle -lt 3;$fixtureCycle++){').Replace($sleep,'Start-Sleep -Milliseconds 100')
$remaining=[regex]::Matches($source,'https?://[^\s''"]+')
if($remaining.Count -ne 2 -or $remaining[0].Value -cne ($base+'/fixture') -or $remaining[1].Value -cne ($base+'/disabled-projects')){throw 'network_isolation'}
[IO.File]::WriteAllText($path,$source,(New-Object Text.UTF8Encoding($false)))
$tokens=$null;$errors=$null
$null=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
if($errors.Count -ne 0){throw 'isolated_parse'}
if((Get-FileHash -LiteralPath (Join-Path $full 'project-read.ps1') -Algorithm SHA256).Hash.ToLowerInvariant() -cne $pins['baseline/project-read.ps1']){throw 'dependency_pin'}
Write-Output 'R12_ISOLATION: two loopback targets only; three bounded iterations; original dependency intact'
