param(
    [Parameter(Mandatory)][string]$FixtureRoot,
    [Parameter(Mandatory)][string]$ArchivePath,
    [Parameter(Mandatory)][int]$Port
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.IO.Compression.FileSystem

$full = [IO.Path]::GetFullPath($FixtureRoot)
$parent = [IO.Path]::GetDirectoryName($full)
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
if ([IO.Path]::GetFileName($full) -cne 'agent' -or
    [IO.Path]::GetDirectoryName($parent) -ine $tempRoot -or
    [IO.Path]::GetFileName($parent) -cnotmatch '^aimb-r17-[a-f0-9]{16}$') { throw 'fixture_root_guard' }
if ($Port -lt 1024 -or $Port -gt 65535) { throw 'fixture_port' }
$archiveFull = [IO.Path]::GetFullPath($ArchivePath)
if ([IO.Path]::GetDirectoryName($archiveFull) -ine $parent -or -not [IO.File]::Exists($archiveFull)) { throw 'archive_location' }
if (-not [IO.Directory]::Exists($full)) { throw 'fixture_agent_missing' }
if (Test-Path -LiteralPath (Join-Path $full 'enable-project-tools.flag')) { throw 'project_flag_forbidden' }

$sourceNames = @(
    'payload/workspace-agent.ps1',
    'payload/AimbWorkspaceRead.psm1',
    'payload/AimbWorkspaceDispatch.psm1',
    'payload/AimbWorkspaceCycle.psm1'
)
$archive = [IO.Compression.ZipFile]::OpenRead($archiveFull)
$verifiedBytes = @{}
try {
    if ($archive.Entries.Count -ne 5) { throw 'archive_entry_count' }
    $manifestEntries = @($archive.Entries | Where-Object { $_.FullName -ceq 'manifest.json' })
    if ($manifestEntries.Count -ne 1) { throw 'archive_manifest_entry' }
    $manifestStream = $manifestEntries[0].Open()
    $manifestMemory = New-Object IO.MemoryStream
    try { $manifestStream.CopyTo($manifestMemory); $manifestText = (New-Object Text.UTF8Encoding($false, $true)).GetString($manifestMemory.ToArray()) }
    finally { $manifestMemory.Dispose(); $manifestStream.Dispose() }
    $manifest = ConvertFrom-Json -InputObject $manifestText -ErrorAction Stop
    if ($manifest.schema -cne 'aimb-workspace-candidate-v1' -or $manifest.scope -cne 'workspace-only' -or @($manifest.files).Count -ne 4) { throw 'archive_manifest_shape' }
    foreach ($name in $sourceNames) {
        $members = @($archive.Entries | Where-Object { $_.FullName -ceq $name })
        $pins = @($manifest.files | Where-Object { $_.name -ceq $name })
        if ($members.Count -ne 1 -or $pins.Count -ne 1 -or $pins[0].sha256 -cnotmatch '^[a-f0-9]{64}$') { throw 'archive_source_entry' }
        $input = $members[0].Open()
        $memory = New-Object IO.MemoryStream
        try { $input.CopyTo($memory); $bytes = $memory.ToArray() } finally { $memory.Dispose(); $input.Dispose() }
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $actual = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-', '').ToLowerInvariant() } finally { $sha.Dispose() }
        if ($actual -cne [string]$pins[0].sha256) { throw 'archive_source_hash' }
        $verifiedBytes[$name] = $bytes
    }
    foreach ($entry in $archive.Entries) {
        if ($entry.FullName -cne 'manifest.json' -and $entry.FullName -cnotin $sourceNames) { throw 'archive_extra_entry' }
    }
} finally { $archive.Dispose() }

foreach ($name in $sourceNames) {
    $target = Join-Path $full ([IO.Path]::GetFileName($name))
    if ([IO.File]::Exists($target)) { throw 'fixture_collision' }
    [IO.File]::WriteAllBytes($target, [byte[]]$verifiedBytes[$name])
    $tokens = $null; $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($target, [ref]$tokens, [ref]$errors)
    if ($errors.Count -ne 0) { throw 'source_parse' }
}
Write-Output 'R17_STAGE: 4/4 package pins and PowerShell parses PASS'

$agentPath = Join-Path $full 'workspace-agent.ps1'
$agent = [IO.File]::ReadAllText($agentPath)
$urls = [regex]::Matches($agent, 'https://[^\s''"]+')
if ($urls.Count -ne 1 -or -not $urls[0].Value.EndsWith('/agent/workspace') -or $agent.Contains('/agent/projects')) { throw 'endpoint_shape' }
$base = 'http://127.0.0.1:' + $Port
$agent = $agent.Replace($urls[0].Value, $base + '/fixture')
if ([regex]::Matches($agent, [regex]::Escape('while ($true) {')).Count -ne 1 -or
    [regex]::Matches($agent, [regex]::Escape('Start-Sleep -Seconds $delay')).Count -ne 1) { throw 'loop_shape' }
$agent = $agent.Replace('while ($true) {', 'for ($fixtureCycle = 0; $fixtureCycle -lt 3; $fixtureCycle++) {')
$agent = $agent.Replace('Start-Sleep -Seconds $delay', 'Start-Sleep -Milliseconds 100')
$remaining = [regex]::Matches($agent, 'https?://[^\s''"]+')
if ($remaining.Count -ne 1 -or $remaining[0].Value -cne ($base + '/fixture')) { throw 'network_isolation' }
[IO.File]::WriteAllText($agentPath, $agent, (New-Object Text.UTF8Encoding($false)))
$tokens = $null; $errors = $null
$null = [Management.Automation.Language.Parser]::ParseFile($agentPath, [ref]$tokens, [ref]$errors)
if ($errors.Count -ne 0) { throw 'isolated_parse' }
Write-Output 'R17_ISOLATION: loopback only; three bounded cycles; projects disabled'
