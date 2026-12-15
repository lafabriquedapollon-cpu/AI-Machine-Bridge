# Native test, entirely synthetic files; no installed agent or credentials.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot '../src/AimbSourceSnapshot.psm1') -Force
$base=Join-Path $env:RUNNER_TEMP ('aimb-snapshot-'+[guid]::NewGuid().ToString('N'))
$source=Join-Path $base 'source';$parent=Join-Path $base 'backup'
[void][IO.Directory]::CreateDirectory($source);[void][IO.Directory]::CreateDirectory($parent)
$names=@('README.md','heartbeat.ps1','command-agent.ps1','file-agent.ps1','workspace-agent.ps1')
$script:checks=0
function Check([bool]$Condition,[string]$Label){
    if(-not $Condition){throw ('FAIL: '+$Label)}
    $script:checks++;Write-Output ('PASS: '+$Label)
}
function Reject([scriptblock]$Case,[string]$Label){
    $failed=$false
    try{& $Case | Out-Null}catch{$failed=$true}
    Check $failed $Label
}
try{
    foreach($name in $names){[IO.File]::WriteAllBytes((Join-Path $source $name),[byte[]]@(0,1,2,13,10,255))}
    [IO.File]::WriteAllText((Join-Path $source 'unlisted.txt'),'synthetic exclusion')
    $r=New-AimbSourceSnapshot -SourceDirectory $source -BackupParent $parent
    Check ($r.ok -and $r.file_count -eq 5) 'five source files snapshot'
    Check ((Test-AimbSourceSnapshot -SnapshotDirectory $r.directory).manifest_sha256 -ceq $r.manifest_sha256) 'manifest verified independently'
    Check ((Get-FileHash (Join-Path $source 'workspace-agent.ps1')).Hash -ceq (Get-FileHash (Join-Path $r.directory 'workspace-agent.ps1')).Hash) 'exact source bytes preserved'
    Check (-not (Test-Path -LiteralPath (Join-Path $r.directory 'unlisted.txt'))) 'unlisted source excluded'
    $r2=New-AimbSourceSnapshot -SourceDirectory $source -BackupParent $parent
    Check ($r2.directory -cne $r.directory -and (Test-Path -LiteralPath $r.directory)) 'second snapshot never overwrites first'
    Reject {New-AimbSourceSnapshot -SourceDirectory $source -BackupParent $source} 'overlapping directory refused'
    [IO.File]::WriteAllText((Join-Path $r.directory 'workspace-agent.ps1'),'tampered')
    Reject {Test-AimbSourceSnapshot -SnapshotDirectory $r.directory} 'altered snapshot rejected'
    [IO.File]::WriteAllText((Join-Path $r2.directory 'unexpected.txt'),'extra')
    Reject {Test-AimbSourceSnapshot -SnapshotDirectory $r2.directory} 'extra entry rejected'
    [IO.File]::Delete((Join-Path $source 'README.md'))
    Reject {New-AimbSourceSnapshot -SourceDirectory $source -BackupParent $parent} 'missing required source rejected'
    Check ((Get-FileHash (Join-Path $source 'workspace-agent.ps1')).Hash -ceq (Get-FileHash (Join-Path $r2.directory 'workspace-agent.ps1')).Hash) 'source untouched'
    if($script:checks -ne 10){throw 'assertion count mismatch'}
    Write-Output '10/10 PASS: owner-local source snapshot only; no install, remote permission or full backup'
}finally{
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction Stop
}
