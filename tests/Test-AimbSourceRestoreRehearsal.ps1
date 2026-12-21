# Isolated synthetic Windows rehearsal. No installed agent, tasks or secrets.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot '../src/AimbSourceSnapshot.psm1') -Force
Import-Module (Join-Path $PSScriptRoot '../src/AimbSourceRestoreRehearsal.psm1') -Force
$base=Join-Path $env:RUNNER_TEMP ('aimb-rehearsal-test-'+[guid]::NewGuid().ToString('N'))
$source=Join-Path $base 'source';$backup=Join-Path $base 'backup';$target=Join-Path $base 'rehearsal'
foreach($dir in @($source,$backup,$target)){[void][IO.Directory]::CreateDirectory($dir)}
$names=@('README.md','heartbeat.ps1','command-agent.ps1','file-agent.ps1','workspace-agent.ps1','project-read.ps1','agent-reliability.psm1','run-hidden-agent.vbs','install-aimb-task.ps1','start-agent.ps1','stop-agent.ps1')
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
    foreach($name in $names){[IO.File]::WriteAllBytes((Join-Path $source $name),[byte[]]@(1,0,255,13,10,42))}
    $s=New-AimbSourceSnapshot -SourceDirectory $source -BackupParent $backup
    $r=New-AimbSourceRestoreRehearsal -SnapshotDirectory $s.directory -RehearsalParent $target -ExpectedManifestSha256 $s.manifest_sha256
    Check ($r.ok -and $r.file_count -eq 11 -and $r.scope -ceq 'eleven_source_files_only' -and $r.mode -ceq 'isolated_rehearsal') 'isolated eleven-file rehearsal completed'
    Check ((Test-AimbSourceSnapshot -SnapshotDirectory $r.directory).manifest_sha256 -ceq $s.manifest_sha256) 'restored manifest independently verified'
    $exact=$true
    foreach($name in $names){
        if((Get-FileHash -LiteralPath (Join-Path $source $name)).Hash -cne (Get-FileHash -LiteralPath (Join-Path $r.directory $name)).Hash){$exact=$false}
    }
    Check $exact 'all eleven restored byte hashes match originals'
    $r2=New-AimbSourceRestoreRehearsal -SnapshotDirectory $s.directory -RehearsalParent $target -ExpectedManifestSha256 $s.manifest_sha256
    Check ($r.directory -cne $r2.directory -and (Test-Path -LiteralPath $r.directory)) 'second rehearsal does not overwrite first'
    $count=@(Get-ChildItem -LiteralPath $target -Force).Count
    Reject {New-AimbSourceRestoreRehearsal -SnapshotDirectory $s.directory -RehearsalParent $target -ExpectedManifestSha256 ('0'*64)} 'valid-format incorrect manifest pin rejected'
    Check (@(Get-ChildItem -LiteralPath $target -Force).Count -eq $count) 'wrong pin rejected before destination creation'
    Reject {New-AimbSourceRestoreRehearsal -SnapshotDirectory $s.directory -RehearsalParent $target -ExpectedManifestSha256 'invalid'} 'malformed pin rejected'
    Reject {New-AimbSourceRestoreRehearsal -SnapshotDirectory $s.directory -RehearsalParent $backup -ExpectedManifestSha256 $s.manifest_sha256} 'overlap rejected'
    [IO.File]::WriteAllText((Join-Path $s.directory 'workspace-agent.ps1'),'synthetic alteration')
    Reject {New-AimbSourceRestoreRehearsal -SnapshotDirectory $s.directory -RehearsalParent $target -ExpectedManifestSha256 $s.manifest_sha256} 'altered snapshot rejected'
    Check (@(Get-ChildItem -LiteralPath $target -Force).Count -eq $count -and (Test-AimbSourceSnapshot -SnapshotDirectory $r.directory).manifest_sha256 -ceq $s.manifest_sha256) 'failed rehearsal leaves previous verified copy intact'
    if($script:checks -ne 10){throw 'assertion count mismatch'}
    Write-Output '10/10 PASS: isolated eleven-source restore rehearsal; not a full system restore'
}finally{Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction Stop}
