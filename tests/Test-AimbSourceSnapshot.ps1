# Native test, entirely synthetic files; no installed agent or credentials.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot '../src/AimbSourceSnapshot.psm1') -Force
$base=Join-Path $env:RUNNER_TEMP ('aimb-snapshot-'+[guid]::NewGuid().ToString('N'))
$source=Join-Path $base 'source';$parent=Join-Path $base 'backup'
[void][IO.Directory]::CreateDirectory($source);[void][IO.Directory]::CreateDirectory($parent)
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
    foreach($name in $names){
        if($name -ceq 'agent-reliability.psm1'){
            [IO.File]::Copy((Join-Path $PSScriptRoot '../agent-reliability.psm1'),(Join-Path $source $name),$false)
        }elseif($name -ceq 'run-hidden-agent.vbs'){
            [IO.File]::Copy((Join-Path $PSScriptRoot '../run-hidden-agent.vbs'),(Join-Path $source $name),$false)
        }elseif($name -ceq 'install-aimb-task.ps1'){
            [IO.File]::Copy((Join-Path $PSScriptRoot '../install-aimb-task.ps1'),(Join-Path $source $name),$false)
        }elseif($name -ceq 'start-agent.ps1' -or $name -ceq 'stop-agent.ps1'){
            [IO.File]::Copy((Join-Path $PSScriptRoot ('../'+$name)),(Join-Path $source $name),$false)
        }else{[IO.File]::WriteAllBytes((Join-Path $source $name),[byte[]]@(0,1,2,13,10,255))}
    }
    [IO.File]::WriteAllText((Join-Path $source 'unlisted.txt'),'synthetic exclusion')
    $r=New-AimbSourceSnapshot -SourceDirectory $source -BackupParent $parent
    Check ($r.ok -and $r.file_count -eq 11 -and $r.scope -ceq 'eleven_source_files_only') 'all eleven required source files snapshot'
    Check ((Test-AimbSourceSnapshot -SnapshotDirectory $r.directory).manifest_sha256 -ceq $r.manifest_sha256) 'manifest verified independently'
    Check ((Get-FileHash (Join-Path $source 'workspace-agent.ps1')).Hash -ceq (Get-FileHash (Join-Path $r.directory 'workspace-agent.ps1')).Hash) 'exact source bytes preserved'
    Check ((Get-FileHash (Join-Path $source 'run-hidden-agent.vbs')).Hash -ceq (Get-FileHash (Join-Path $r.directory 'run-hidden-agent.vbs')).Hash) 'hidden launcher included in source snapshot'
    Check ((Get-FileHash (Join-Path $source 'install-aimb-task.ps1')).Hash -ceq (Get-FileHash (Join-Path $r.directory 'install-aimb-task.ps1')).Hash) 'parameterized task installer included in source snapshot'
    Check ((Get-FileHash (Join-Path $source 'start-agent.ps1')).Hash -ceq (Get-FileHash (Join-Path $r.directory 'start-agent.ps1')).Hash) 'safe start control included in source snapshot'
    Check ((Get-FileHash (Join-Path $source 'stop-agent.ps1')).Hash -ceq (Get-FileHash (Join-Path $r.directory 'stop-agent.ps1')).Hash) 'child-aware stop control included in source snapshot'
    Check ((Get-FileHash (Join-Path $source 'agent-reliability.psm1')).Hash -ceq (Get-FileHash (Join-Path $r.directory 'agent-reliability.psm1')).Hash) 'retry and structured-event module included in source snapshot'
    Check ((Get-FileHash (Join-Path $source 'project-read.ps1')).Hash -ceq (Get-FileHash (Join-Path $r.directory 'project-read.ps1')).Hash) 'private workspace agent dependency included in source snapshot'
    $launcher=[IO.File]::ReadAllText((Join-Path $r.directory 'run-hidden-agent.vbs'))
    Check ($launcher.Contains('shell.Run command, 0, True') -and $launcher.Contains('-WindowStyle Hidden')) 'launcher hides PowerShell and waits for the child process'
    Check (-not (Test-Path -LiteralPath (Join-Path $r.directory 'unlisted.txt'))) 'unlisted source excluded'
    $r2=New-AimbSourceSnapshot -SourceDirectory $source -BackupParent $parent
    Check ($r2.directory -cne $r.directory -and (Test-Path -LiteralPath $r.directory)) 'second snapshot never overwrites first'
    $splitSource=Join-Path $base 'split-source';$privateSource=Join-Path $base 'private-agents'
    [void][IO.Directory]::CreateDirectory($splitSource);[void][IO.Directory]::CreateDirectory($privateSource)
    foreach($name in $names){
        $destination=if($name -cin @('file-agent.ps1','workspace-agent.ps1','project-read.ps1')){Join-Path $privateSource $name}else{Join-Path $splitSource $name}
        [IO.File]::Copy((Join-Path $source $name),$destination,$false)
    }
    $split=New-AimbSourceSnapshot -SourceDirectory $splitSource -PrivateAgentDirectory $privateSource -BackupParent $parent
    Check ($split.ok -and $split.file_count -eq 11 -and (Test-AimbSourceSnapshot -SnapshotDirectory $split.directory).ok) 'public source plus private agent directory snapshot'
    Reject {New-AimbSourceSnapshot -SourceDirectory $splitSource -BackupParent $parent} 'missing private agent directory rejected'
    Reject {New-AimbSourceSnapshot -SourceDirectory $source -BackupParent $source} 'overlapping directory refused'
    [IO.File]::WriteAllText((Join-Path $r.directory 'workspace-agent.ps1'),'tampered')
    Reject {Test-AimbSourceSnapshot -SnapshotDirectory $r.directory} 'altered snapshot rejected'
    [IO.File]::WriteAllText((Join-Path $r2.directory 'unexpected.txt'),'extra')
    Reject {Test-AimbSourceSnapshot -SnapshotDirectory $r2.directory} 'extra entry rejected'
    [IO.File]::Delete((Join-Path $source 'README.md'))
    Reject {New-AimbSourceSnapshot -SourceDirectory $source -BackupParent $parent} 'missing required source rejected'
    Check ((Get-FileHash (Join-Path $source 'workspace-agent.ps1')).Hash -ceq (Get-FileHash (Join-Path $r2.directory 'workspace-agent.ps1')).Hash) 'source untouched'
    $legacy=Join-Path $base 'legacy-v1';[void][IO.Directory]::CreateDirectory($legacy)
    $legacyEntries=@(foreach($name in @('README.md','heartbeat.ps1','command-agent.ps1','file-agent.ps1','workspace-agent.ps1')){
        $path=Join-Path $legacy $name
        [IO.File]::WriteAllBytes($path,[byte[]]@(9,8,7,0,255))
        [pscustomobject]@{name=$name;sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()}
    })
    $legacyManifest=[ordered]@{schema='aimb-source-snapshot-v1';scope='five_source_files_only';files=$legacyEntries}
    [IO.File]::WriteAllText((Join-Path $legacy 'manifest.json'),(ConvertTo-Json -InputObject $legacyManifest -Depth 4),(New-Object Text.UTF8Encoding($false)))
    $legacyResult=Test-AimbSourceSnapshot -SnapshotDirectory $legacy
    Check ($legacyResult.ok -and $legacyResult.scope -ceq 'five_source_files_only' -and $legacyResult.file_count -eq 5) 'legacy v1 snapshot remains verifiable'
    $legacy2=Join-Path $base 'legacy-v2';[void][IO.Directory]::CreateDirectory($legacy2)
    $legacy2Entries=@(foreach($name in @('README.md','heartbeat.ps1','command-agent.ps1','file-agent.ps1','workspace-agent.ps1','run-hidden-agent.vbs')){
        $path=Join-Path $legacy2 $name
        [IO.File]::WriteAllBytes($path,[byte[]]@(4,3,2,1,0))
        [pscustomobject]@{name=$name;sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()}
    })
    $legacy2Manifest=[ordered]@{schema='aimb-source-snapshot-v2';scope='six_source_files_only';files=$legacy2Entries}
    [IO.File]::WriteAllText((Join-Path $legacy2 'manifest.json'),(ConvertTo-Json -InputObject $legacy2Manifest -Depth 4),(New-Object Text.UTF8Encoding($false)))
    $legacy2Result=Test-AimbSourceSnapshot -SnapshotDirectory $legacy2
    Check ($legacy2Result.ok -and $legacy2Result.scope -ceq 'six_source_files_only' -and $legacy2Result.file_count -eq 6) 'legacy v2 snapshot remains verifiable'
    $legacy3=Join-Path $base 'legacy-v3';[void][IO.Directory]::CreateDirectory($legacy3)
    $legacy3Entries=@(foreach($name in @('README.md','heartbeat.ps1','command-agent.ps1','file-agent.ps1','workspace-agent.ps1','run-hidden-agent.vbs','install-aimb-task.ps1')){$path=Join-Path $legacy3 $name;[IO.File]::WriteAllBytes($path,[byte[]]@(6,5,4,3,2,1));[pscustomobject]@{name=$name;sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()}})
    $legacy3Manifest=[ordered]@{schema='aimb-source-snapshot-v3';scope='seven_source_files_only';files=$legacy3Entries}
    [IO.File]::WriteAllText((Join-Path $legacy3 'manifest.json'),(ConvertTo-Json -InputObject $legacy3Manifest -Depth 4),(New-Object Text.UTF8Encoding($false)))
    $legacy3Result=Test-AimbSourceSnapshot -SnapshotDirectory $legacy3
    Check ($legacy3Result.ok -and $legacy3Result.scope -ceq 'seven_source_files_only' -and $legacy3Result.file_count -eq 7) 'legacy v3 snapshot remains verifiable'
    $legacy4=Join-Path $base 'legacy-v4';[void][IO.Directory]::CreateDirectory($legacy4)
    $legacy4Names=@('README.md','heartbeat.ps1','command-agent.ps1','file-agent.ps1','workspace-agent.ps1','run-hidden-agent.vbs','install-aimb-task.ps1','start-agent.ps1','stop-agent.ps1')
    $legacy4Entries=@(foreach($name in $legacy4Names){$path=Join-Path $legacy4 $name;[IO.File]::WriteAllBytes($path,[byte[]]@(7,6,5,4,3,2,1));[pscustomobject]@{name=$name;sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()}})
    $legacy4Manifest=[ordered]@{schema='aimb-source-snapshot-v4';scope='nine_source_files_only';files=$legacy4Entries}
    [IO.File]::WriteAllText((Join-Path $legacy4 'manifest.json'),(ConvertTo-Json -InputObject $legacy4Manifest -Depth 4),(New-Object Text.UTF8Encoding($false)))
    $legacy4Result=Test-AimbSourceSnapshot -SnapshotDirectory $legacy4
    Check ($legacy4Result.ok -and $legacy4Result.scope -ceq 'nine_source_files_only' -and $legacy4Result.file_count -eq 9) 'legacy v4 snapshot remains verifiable'
    if($script:checks -ne 23){throw "assertion count mismatch: $script:checks"}
    Write-Output '23/23 PASS: owner-local v5 snapshot, private runtime dependencies, launcher and controls, legacy v1-v4 verification; no install or full backup'
}finally{
    Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction Stop
}
