$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows') { throw 'hosted_fixture_only' }
# Inert files only; no live agent, task, credentials, SACL or checkpoint access.
$root = Join-Path $env:RUNNER_TEMP ('aimb-preimage-' + [Guid]::NewGuid().ToString('N'))
$utf8 = [Text.UTF8Encoding]::new($false, $true)
$sections = [Security.AccessControl.AccessControlSections]'Owner,Group,Access'
function Require($ok, [string]$why) { if (-not $ok) { throw $why } }
function Digest([byte[]]$bytes) {
    $h = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($h.ComputeHash($bytes))).Replace('-','').ToLowerInvariant() }
    finally { $h.Dispose() }
}
function Read-Bounded([string]$path) {
    $item = Get-Item -LiteralPath $path
    Require (-not $item.PSIsContainer -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'invalid_fixture_file'
    $f = [IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None)
    try {
        Require ($f.Length -le 1048576) 'fixture_size_limit'
        $m = [IO.MemoryStream]::new()
        try { $f.CopyTo($m); return ,($m.ToArray()) }
        finally { $m.Dispose() }
    } finally { $f.Dispose() }
}
function Write-New([string]$path,[byte[]]$bytes) {
    $f = [IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $f.Write($bytes,0,$bytes.Length); $f.Flush($true) }
    finally { $f.Dispose() }
}
function Snapshot([string]$path) {
    $bytes = Read-Bounded $path
    $acl = Get-Acl -LiteralPath $path
    [ordered]@{
        size = $bytes.Length
        sha256 = (Digest $bytes)
        security = $acl.GetSecurityDescriptorSddlForm($sections)
        attributes = [int][IO.File]::GetAttributes($path)
    }
}
function Equal-State($actual,$expected) {
    foreach($k in @('size','sha256','security','attributes')) {
        Require ([string]$actual[$k] -ceq [string]$expected[$k]) ('state_mismatch_'+$k)
    }
}
function Assert-ModulesAbsent([string]$dir) {
    foreach ($name in @('module-a.inert','module-b.inert','module-c.inert','module-d.inert')) {
        Require (-not (Test-Path -LiteralPath (Join-Path $dir $name))) 'module_collision'
    }
}
function Restore-Verified([string]$backup,[string]$target,$expected) {
    # Check bytes before creating any destination; use exclusive creation.
    $bytes = Read-Bounded $backup
    Require ($bytes.Length -eq $expected.size -and (Digest $bytes) -ceq $expected.sha256) 'preimage_pin_mismatch'
    Write-New $target $bytes
    $acl = Get-Acl -LiteralPath $target
    $acl.SetSecurityDescriptorSddlForm($expected.security,$sections)
    Set-Acl -LiteralPath $target -AclObject $acl
    [IO.File]::SetAttributes($target,[IO.FileAttributes][int]$expected.attributes)
    Equal-State (Snapshot $target) $expected
}
$created = $false
try {
    [void](New-Item -ItemType Directory -Path $root -ErrorAction Stop)
    $created = $true
    $sourceDir = Join-Path $root 'source'
    $restoreDir = Join-Path $root 'restored'
    [void](New-Item -ItemType Directory -Path $sourceDir)
    [void](New-Item -ItemType Directory -Path $restoreDir)
    $source = Join-Path $sourceDir 'baseline.inert'
    $backup = Join-Path $root 'preimage.inert'
    $restored = Join-Path $restoreDir 'baseline.inert'
    $bytes = $utf8.GetBytes('inert fixture baseline - not executable')
    Write-New $source $bytes
    # Make metadata restoration meaningful: protect this single fixture DACL.
    $acl = Get-Acl -LiteralPath $source
    $acl.SetAccessRuleProtection($true,$true)
    Set-Acl -LiteralPath $source -AclObject $acl
    [IO.File]::SetAttributes($source,[IO.FileAttributes]::Archive)
    $baseline = Snapshot $source
    Require ($baseline.sha256 -ceq (Digest $bytes)) 'baseline_pin_mismatch'
    Assert-ModulesAbsent $sourceDir
    Write-New $backup (Read-Bounded $source)
    $manifest = Join-Path $root 'preimage-manifest.json'
    Write-New $manifest ($utf8.GetBytes(($baseline | ConvertTo-Json -Compress)))
    $manifestPin = Digest (Read-Bounded $manifest)
    # Consume the persisted preimage and manifest, not the source bytes.
    $saved = Read-Bounded $manifest
    Require ((Digest $saved) -ceq $manifestPin) 'manifest_pin_mismatch'
    $expected = $utf8.GetString($saved) | ConvertFrom-Json -AsHashtable
    Restore-Verified $backup $restored $expected
    Equal-State (Snapshot $source) $baseline
    Assert-ModulesAbsent $sourceDir
    Assert-ModulesAbsent $restoreDir
    Write-Host 'PASS preimage restored before any source mutation; bytes, owner/group/DACL and attributes exact; four module absences'
    $bad = Join-Path $root 'corrupt-preimage.inert'
    Write-New $bad ($utf8.GetBytes('wrong fixture bytes'))
    $rejected = Join-Path $restoreDir 'rejected.inert'
    $held = $false
    try { Restore-Verified $bad $rejected $expected }
    catch { if ($_.Exception.Message -ne 'preimage_pin_mismatch') { throw }; $held = $true }
    Require ($held -and -not (Test-Path -LiteralPath $rejected)) 'corrupt_preimage_not_refused'
    $collision = $false
    try { Restore-Verified $backup $restored $expected }
    catch [IO.IOException] { $collision = $true }
    catch { if ($_.Exception.InnerException -is [IO.IOException]) { $collision = $true } else { throw } }
    Require $collision 'restore_overwrite_not_refused'
    Equal-State (Snapshot $restored) $baseline
    Equal-State (Snapshot $source) $baseline
    Require ((Digest (Read-Bounded $manifest)) -ceq $manifestPin) 'manifest_changed'
    Require ((Digest (Read-Bounded $backup)) -ceq $baseline.sha256) 'backup_changed'
    Write-Host 'PASS corrupt preimage and destination collision refused; source and evidence unchanged'
    Write-Host 'J2A_PREIMAGE_DELTA: PASS; isolated fixture only; same identity; SACL unknown; no physical admission'
} finally {
    if ($created) { Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction Stop }
}
