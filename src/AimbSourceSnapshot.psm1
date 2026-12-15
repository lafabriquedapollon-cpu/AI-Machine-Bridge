# Owner-local source snapshot only. No remote dispatcher, install, restore or execution.
# Requires trusted local directories with private ACLs and a quiescent source.
Set-StrictMode -Version Latest
$script:Names=@('README.md','heartbeat.ps1','command-agent.ps1','file-agent.ps1','workspace-agent.ps1')
function Get-LocalDirectory([string]$Path){
    if($Path -notmatch '^[A-Za-z]:\\'){throw 'local_absolute_directory_required'}
    $full=[IO.Path]::GetFullPath($Path)
    $d=Get-Item -LiteralPath $full -Force -ErrorAction Stop
    if(-not $d.PSIsContainer -or $null -eq $d.Parent){throw 'non_root_directory_required'}
    $drive=New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($full))
    if($drive.DriveType -ne [IO.DriveType]::Fixed){throw 'fixed_drive_required'}
    for($a=$d;$null -ne $a;$a=$a.Parent){
        if(($a.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'reparse_directory_refused'}
    }
    $d.FullName
}
function Get-SourceDigest([string]$Path){
    $f=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if($f -isnot [IO.FileInfo] -or ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $f.Length -gt 1048576){throw 'source_not_regular_or_too_large'}
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
}
function New-AimbSourceSnapshot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SourceDirectory,[Parameter(Mandatory)][string]$BackupParent)
    $source=Get-LocalDirectory $SourceDirectory
    $parent=Get-LocalDirectory $BackupParent
    $s=$source.TrimEnd('\')+'\';$p=$parent.TrimEnd('\')+'\'
    if($s.StartsWith($p,[StringComparison]::OrdinalIgnoreCase) -or $p.StartsWith($s,[StringComparison]::OrdinalIgnoreCase)){throw 'separate_directories_required'}
    $entries=@(foreach($name in $script:Names){
        $path=Join-Path $source $name
        [pscustomobject]@{name=$name;sha256=(Get-SourceDigest $path)}
    })
    $folder=Join-Path $parent ('aimb-source-'+[guid]::NewGuid().ToString('N'))
    if(Test-Path -LiteralPath $folder){throw 'snapshot_already_exists'}
    [void][IO.Directory]::CreateDirectory($folder)
    # A partial snapshot is never advertised as verified; no automatic deletion.
    foreach($entry in $entries){
        $from=Join-Path $source $entry.name
        $to=Join-Path $folder $entry.name
        [IO.File]::Copy($from,$to,$false)
        if((Get-SourceDigest $to) -cne $entry.sha256 -or (Get-SourceDigest $from) -cne $entry.sha256){throw 'source_changed_or_copy_mismatch'}
    }
    foreach($entry in $entries){
        if((Get-SourceDigest (Join-Path $source $entry.name)) -cne $entry.sha256){throw 'source_changed_during_snapshot'}
    }
    $manifest=[ordered]@{schema='aimb-source-snapshot-v1';scope='five_source_files_only';files=$entries}
    $json=ConvertTo-Json -InputObject $manifest -Depth 4
    $utf8=New-Object Text.UTF8Encoding($false,$true)
    $stream=[IO.File]::Open((Join-Path $folder 'manifest.json'),[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try{$bytes=$utf8.GetBytes($json);$stream.Write($bytes,0,$bytes.Length);$stream.Flush($true)}finally{$stream.Dispose()}
    $verified=Test-AimbSourceSnapshot -SnapshotDirectory $folder
    if(-not $verified.ok){throw 'snapshot_verification_failed'}
    [pscustomobject]@{ok=$true;scope='five_source_files_only';directory=$folder;manifest_sha256=$verified.manifest_sha256;file_count=5}
}
function Test-AimbSourceSnapshot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SnapshotDirectory)
    $folder=Get-LocalDirectory $SnapshotDirectory
    $manifestPath=Join-Path $folder 'manifest.json'
    $manifestHash=Get-SourceDigest $manifestPath
    $m=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($manifestPath)) -ErrorAction Stop
    if($m.schema -cne 'aimb-source-snapshot-v1' -or $m.scope -cne 'five_source_files_only' -or @($m.files).Count -ne 5){throw 'manifest_scope_invalid'}
    $seen=@()
    foreach($entry in $m.files){
        if($entry.name -isnot [string] -or $entry.name -cnotin $script:Names -or $entry.name -cin $seen -or $entry.sha256 -isnot [string] -or $entry.sha256 -cnotmatch '^[a-f0-9]{64}$'){throw 'manifest_entry_invalid'}
        $seen+= $entry.name
        if((Get-SourceDigest (Join-Path $folder $entry.name)) -cne $entry.sha256){throw 'snapshot_hash_mismatch'}
    }
    if(@(Get-ChildItem -LiteralPath $folder -Force -ErrorAction Stop).Count -ne 6){throw 'unexpected_snapshot_entry'}
    if((Get-SourceDigest $manifestPath) -cne $manifestHash){throw 'manifest_changed'}
    [pscustomobject]@{ok=$true;scope='five_source_files_only';manifest_sha256=$manifestHash;file_count=5}
}
Export-ModuleMember -Function New-AimbSourceSnapshot,Test-AimbSourceSnapshot
