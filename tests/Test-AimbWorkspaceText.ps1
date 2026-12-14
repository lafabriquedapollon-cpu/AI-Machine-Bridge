$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot '../src/AimbWorkspaceText.psm1') -Force
$root = Join-Path $env:RUNNER_TEMP ('aimb-read-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$path = Join-Path $root 'note.txt'
$utf8 = New-Object Text.UTF8Encoding($false,$true)
function Assert-True([bool]$Condition, [string]$Label) {
    if (-not $Condition) { throw ('Assertion failed: ' + $Label) }
    Write-Output ('PASS: ' + $Label)
}
function Assert-Refused([scriptblock]$Operation,[string]$Expected,[string]$Label) {
    $caught = $false
    try { [void](& $Operation) } catch {
        if ($_.Exception.Message -ne $Expected) { throw }
        $caught = $true
    }
    Assert-True $caught $Label
}
try {
    $text = 'AIMB native snapshot ' + [char]0x00e9
    [IO.File]::WriteAllText($path,$text,$utf8)
    $r = Read-AimbWorkspaceText -Root $root -Name 'note.txt'
    Assert-True ($r.ok -and $r.filename -ceq 'note.txt' -and $r.content -ceq $text -and $r.size_bytes -eq $utf8.GetByteCount($text)) 'UTF8 local read'
    Assert-True ($r.file_sha256 -ceq (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()) 'raw SHA256'
    [IO.File]::WriteAllBytes($path,[byte[]](0xef,0xbb,0xbf,0x41))
    $r = Read-AimbWorkspaceText -Root $root -Name 'note.txt'
    Assert-True ($r.content -ceq 'A' -and $r.size_bytes -eq 4 -and $r.file_sha256 -ceq (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()) 'BOM display stripped, raw hash preserved'
    [IO.File]::WriteAllBytes($path,[byte[]]@())
    $r = Read-AimbWorkspaceText -Root $root -Name 'note.txt'
    Assert-True ($r.size_bytes -eq 0 -and $r.content -ceq '' -and $r.file_sha256 -ceq 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855') 'empty file'
    [IO.File]::WriteAllText($path,('x' * 8192),$utf8)
    $r = Read-AimbWorkspaceText -Root $root -Name 'note.txt'
    Assert-True ($r.size_bytes -eq 8192 -and $r.content.Length -eq 8192) '8192-byte boundary'
    [IO.File]::WriteAllText($path,('x' * 8193),$utf8)
    Assert-Refused { Read-AimbWorkspaceText -Root $root -Name 'note.txt' } 'file_too_large' 'oversized file refused'
    foreach ($name in @('../note.txt','..\note.txt','C:\note.txt','a.txt:other','a..txt','CON.txt','note.exe')) {
        Assert-Refused { Read-AimbWorkspaceText -Root $root -Name $name } 'name_not_allowed' ('invalid name rejected: ' + $name)
    }
    [IO.File]::WriteAllBytes($path,[byte[]](0xc3,0x28))
    $invalid = $false
    try { [void](Read-AimbWorkspaceText -Root $root -Name 'note.txt') } catch {
        $e = $_.Exception
        while ($null -ne $e) {
            if ($e -is [Text.DecoderFallbackException]) { $invalid = $true; break }
            $e = $e.InnerException
        }
        if (-not $invalid) { throw }
    }
    Assert-True $invalid 'invalid UTF8 rejected'
    $folder = Join-Path $root 'folder.txt'
    [void][IO.Directory]::CreateDirectory($folder)
    try {
        Assert-Refused { Read-AimbWorkspaceText -Root $root -Name 'folder.txt' } 'file_not_regular' 'directory rejected'
    } finally { [IO.Directory]::Delete($folder,$false) }
    $missing = $false
    try { [void](Read-AimbWorkspaceText -Root $root -Name 'missing.txt') } catch [System.Management.Automation.ItemNotFoundException] { $missing = $true }
    Assert-True $missing 'missing file rejected'
    Write-Output '16/16 PASS: local product candidate on native Windows; not remote AIMB qualification'
} finally {
    if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
    [IO.Directory]::Delete($root,$false)
}
