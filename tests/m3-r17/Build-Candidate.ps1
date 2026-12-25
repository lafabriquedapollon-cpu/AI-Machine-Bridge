param([Parameter(Mandatory)][string]$OutputPath)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$repo = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$output = [IO.Path]::GetFullPath($OutputPath)
$outputParent = [IO.Path]::GetDirectoryName($output)
if ([string]::IsNullOrWhiteSpace($outputParent) -or [IO.File]::Exists($output)) { throw 'candidate_output_guard' }
[void][IO.Directory]::CreateDirectory($outputParent)
function Get-CandidateFileSha256([string]$Path) {
    $stream = [IO.File]::OpenRead($Path)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '').ToLowerInvariant() }
    finally { $sha.Dispose(); $stream.Dispose() }
}

$sources = [ordered]@{
    'payload/workspace-agent.ps1' = 'src/AimbWorkspaceAgent.ps1'
    'payload/AimbWorkspaceRead.psm1' = 'src/AimbWorkspaceRead.psm1'
    'payload/AimbWorkspaceDispatch.psm1' = 'src/AimbWorkspaceDispatch.psm1'
    'payload/AimbWorkspaceCycle.psm1' = 'src/AimbWorkspaceCycle.psm1'
}
$entries = @(
    foreach ($name in $sources.Keys) {
        $path = Join-Path $repo $sources[$name]
        if (-not [IO.File]::Exists($path)) { throw 'candidate_source_missing' }
        $tokens = $null; $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$tokens, [ref]$errors)
        if ($errors.Count -ne 0) { throw 'candidate_source_parse' }
        [ordered]@{ name = $name; sha256 = Get-CandidateFileSha256 $path }
    }
)
$manifest = [ordered]@{ schema = 'aimb-workspace-candidate-v1'; scope = 'workspace-only'; files = $entries }
$manifestBytes = (New-Object Text.UTF8Encoding($false)).GetBytes((ConvertTo-Json -InputObject $manifest -Depth 5 -Compress))
$stream = [IO.File]::Open($output, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
try {
    $zip = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Create, $true)
    try {
        foreach ($name in $sources.Keys) {
            $sourcePath = Join-Path $repo $sources[$name]
            $null = [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $sourcePath, $name, [IO.Compression.CompressionLevel]::Optimal)
        }
        $manifestEntry = $zip.CreateEntry('manifest.json', [IO.Compression.CompressionLevel]::Optimal)
        $manifestStream = $manifestEntry.Open()
        try { $manifestStream.Write($manifestBytes, 0, $manifestBytes.Length) } finally { $manifestStream.Dispose() }
    } finally { $zip.Dispose() }
} finally { $stream.Dispose() }

$verified = [IO.Compression.ZipFile]::OpenRead($output)
try {
    if ($verified.Entries.Count -ne 5) { throw 'candidate_entry_count' }
    foreach ($name in $sources.Keys) {
        $entry = @($verified.Entries | Where-Object { $_.FullName -ceq $name })
        if ($entry.Count -ne 1) { throw 'candidate_entry_missing' }
        $input = $entry[0].Open()
        $memory = New-Object IO.MemoryStream
        try { $input.CopyTo($memory); $bytes = $memory.ToArray() } finally { $memory.Dispose(); $input.Dispose() }
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $actual = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '').ToLowerInvariant() } finally { $sha.Dispose() }
        $expected = [string](($entries | Where-Object { $_.name -ceq $name }).sha256)
        if ($actual -cne $expected) { throw 'candidate_archive_hash' }
    }
} finally { $verified.Dispose() }
Write-Output ('R17_PACKAGE: 4/4 source files, 1 manifest; sha256=' + (Get-CandidateFileSha256 $output))
