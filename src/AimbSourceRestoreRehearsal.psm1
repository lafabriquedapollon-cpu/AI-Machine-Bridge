# Owner-local rehearsal only: copies verified source files and manifest
# into a new isolated directory. Never overwrites a live installation.
# Trusted, private, quiescent local directories are mandatory. No network.
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'AimbSourceSnapshot.psm1') -ErrorAction Stop
function Get-RehearsalDirectory([string]$Path){
    if($Path -notmatch '^[A-Za-z]:\\'){throw 'local_absolute_directory_required'}
    $d=Get-Item -LiteralPath ([IO.Path]::GetFullPath($Path)) -Force -ErrorAction Stop
    if(-not $d.PSIsContainer -or $null -eq $d.Parent){throw 'non_root_directory_required'}
    $drive=New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($d.FullName))
    if($drive.DriveType -ne [IO.DriveType]::Fixed){throw 'fixed_drive_required'}
    for($a=$d;$null -ne $a;$a=$a.Parent){
        if(($a.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'reparse_directory_refused'}
    }
    $d.FullName
}
function New-AimbSourceRestoreRehearsal {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$SnapshotDirectory,
        [Parameter(Mandatory)][string]$RehearsalParent,
        [Parameter(Mandatory)][string]$ExpectedManifestSha256
    )
    if($ExpectedManifestSha256 -cnotmatch '^[a-f0-9]{64}$'){throw 'invalid_manifest_pin'}
    $source=Get-RehearsalDirectory $SnapshotDirectory
    $parent=Get-RehearsalDirectory $RehearsalParent
    $s=$source.TrimEnd('\')+'\';$p=$parent.TrimEnd('\')+'\'
    if($s.StartsWith($p,[StringComparison]::OrdinalIgnoreCase) -or $p.StartsWith($s,[StringComparison]::OrdinalIgnoreCase)){throw 'separate_directories_required'}
    $before=Test-AimbSourceSnapshot -SnapshotDirectory $source
    if(-not $before.ok -or $before.manifest_sha256 -cne $ExpectedManifestSha256){throw 'manifest_pin_mismatch'}
    $folder=Join-Path $parent ('aimb-rehearsal-'+[guid]::NewGuid().ToString('N'))
    if(Test-Path -LiteralPath $folder){throw 'rehearsal_already_exists'}
    [void][IO.Directory]::CreateDirectory($folder)
    $manifest=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText((Join-Path $source 'manifest.json'))) -ErrorAction Stop
    foreach($entry in @($manifest.files)){
        [IO.File]::Copy((Join-Path $source $entry.name),(Join-Path $folder $entry.name),$false)
    }
    [IO.File]::Copy((Join-Path $source 'manifest.json'),(Join-Path $folder 'manifest.json'),$false)
    $after=Test-AimbSourceSnapshot -SnapshotDirectory $source
    $restored=Test-AimbSourceSnapshot -SnapshotDirectory $folder
    if(-not $after.ok -or -not $restored.ok -or $after.manifest_sha256 -cne $ExpectedManifestSha256 -or $restored.manifest_sha256 -cne $ExpectedManifestSha256){throw 'rehearsal_verification_failed'}
    [pscustomobject]@{ok=$true;scope=$restored.scope;mode='isolated_rehearsal';directory=$folder;manifest_sha256=$restored.manifest_sha256;file_count=$restored.file_count}
}
Export-ModuleMember -Function New-AimbSourceRestoreRehearsal
