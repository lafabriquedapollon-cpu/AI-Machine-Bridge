$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$script:checks=0
Import-Module (Join-Path $PSScriptRoot '../src/AimbWorkspaceText.psm1') -Force
$root = Join-Path $env:RUNNER_TEMP ('aimb-read-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$path = Join-Path $root 'note.txt'
$utf8 = New-Object Text.UTF8Encoding($false,$true)
function Assert-True([bool]$Condition, [string]$Label) {
    if (-not $Condition) { throw ('Assertion failed: ' + $Label) }
    $script:checks++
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
    [IO.File]::WriteAllText($path,'native lock check',$utf8)
    $writer = [IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Write,[IO.FileShare]::ReadWrite)
    try {
        $blocked = $false
        try { [void](Read-AimbWorkspaceText -Root $root -Name 'note.txt') } catch {
            $e = $_.Exception
            while ($null -ne $e) {
                if ($e -is [IO.IOException] -and ($e.HResult -band 0xffff) -eq 32) { $blocked = $true; break }
                $e = $e.InnerException
            }
            if (-not $blocked) { throw }
        }
        Assert-True $blocked 'concurrent writer refused'
    } finally { $writer.Dispose() }
    $r = Read-AimbWorkspaceText -Root $root -Name 'note.txt'
    Assert-True ($r.content -ceq 'native lock check') 'read succeeds after writer closes'
    $hard = Join-Path $root 'hard.txt'
    try {
        [void](New-Item -ItemType HardLink -Path $hard -Target $path -ErrorAction Stop)
        Assert-Refused { Read-AimbWorkspaceText -Root $root -Name 'hard.txt' } 'hardlink_not_allowed' 'hardlink alias refused'
        Assert-Refused { Read-AimbWorkspaceText -Root $root -Name 'note.txt' } 'hardlink_not_allowed' 'original with multiple links refused'
    } finally { if ([IO.File]::Exists($hard)) { [IO.File]::Delete($hard) } }
    $r = Read-AimbWorkspaceText -Root $root -Name 'note.txt'
    Assert-True ($r.content -ceq 'native lock check') 'single link restored'
    $target = Join-Path $root 'target'
    $junction = Join-Path $root 'junction'
    $child = Join-Path $target 'child'
    [void][IO.Directory]::CreateDirectory($child)
    try {
        [void](New-Item -ItemType Junction -Path $junction -Target $target -ErrorAction Stop)
        Assert-Refused { Read-AimbWorkspaceText -Root $junction -Name 'note.txt' } 'reparse_not_allowed' 'junction root refused'
        Assert-Refused { Read-AimbWorkspaceText -Root (Join-Path $junction 'child') -Name 'note.txt' } 'reparse_not_allowed' 'junction ancestor refused'
    } finally {
        if ([IO.Directory]::Exists($junction)) { [IO.Directory]::Delete($junction,$false) }
        [IO.Directory]::Delete($child,$false)
        [IO.Directory]::Delete($target,$false)
    }
    $parent = Join-Path $root 'pin-parent'
    $nested = Join-Path $parent 'pin-child'
    $parentMoved = Join-Path $root 'pin-parent-moved'
    $nestedMoved = Join-Path $parent 'pin-child-moved'
    [void][IO.Directory]::CreateDirectory($nested)
    try {
        $parentPin = [Aimb.NativeReadHandleV2]::PinDirectory($parent)
        try {
            $childPin = [Aimb.NativeReadHandleV2]::PinDirectory($nested)
            try {
                $blocked = $false
                try { [IO.Directory]::Move($nested,$nestedMoved) }
                catch [IO.IOException] { $blocked = $true }
                catch [UnauthorizedAccessException] { $blocked = $true }
                Assert-True ($blocked -and [IO.Directory]::Exists($nested) -and -not [IO.Directory]::Exists($nestedMoved)) 'pinned root rename refused'
                $blocked = $false
                try { [IO.Directory]::Move($parent,$parentMoved) }
                catch [IO.IOException] { $blocked = $true }
                catch [UnauthorizedAccessException] { $blocked = $true }
                Assert-True ($blocked -and [IO.Directory]::Exists($parent) -and -not [IO.Directory]::Exists($parentMoved)) 'pinned ancestor rename refused'
            } finally { $childPin.Dispose() }
        } finally { $parentPin.Dispose() }
        [IO.Directory]::Move($nested,$nestedMoved)
        Assert-True ([IO.Directory]::Exists($nestedMoved)) 'root rename succeeds after release'
        [IO.Directory]::Move($nestedMoved,$nested)
        [IO.Directory]::Move($parent,$parentMoved)
        Assert-True ([IO.Directory]::Exists($parentMoved)) 'ancestor rename succeeds after release'
        [IO.Directory]::Move($parentMoved,$parent)
    } finally {
        foreach ($p in @($parent,$parentMoved)) {
            foreach ($childName in @('pin-child','pin-child-moved')) {
                $p2 = Join-Path $p $childName
                if ([IO.Directory]::Exists($p2)) { [IO.Directory]::Delete($p2,$false) }
            }
            if ([IO.Directory]::Exists($p)) { [IO.Directory]::Delete($p,$false) }
        }
    }
    $sym = Join-Path $root 'symbolic.txt'
    $symbolicLinkCreated=$false
    try {
        [void](New-Item -ItemType SymbolicLink -Path $sym -Target $path -ErrorAction Stop)
        $symbolicLinkCreated=$true
        Assert-Refused { Read-AimbWorkspaceText -Root $root -Name 'symbolic.txt' } 'file_not_regular' 'symbolic file refused'
    } catch [UnauthorizedAccessException] {
        Write-Output 'SKIP: symbolic link fixture requires Windows Developer Mode or elevation'
    } finally { if ([IO.File]::Exists($sym)) { [IO.File]::Delete($sym) } }
    $r = Read-AimbWorkspaceText -Root $root -Name 'note.txt'
    Assert-True ($r.content -ceq 'native lock check') 'read remains available after directory lease checks'
    $expected=if($symbolicLinkCreated){29}else{28}
    if($script:checks -ne $expected){throw ('unexpected assertion count '+$script:checks+'/'+$expected)}
    $linkStatus=if($symbolicLinkCreated){'PASS'}else{'SKIP'}
    Write-Output ("$($script:checks)/$expected PASS: local product candidate on native Windows; symbolic-link fixture=$linkStatus")
} finally {
    if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
    [IO.Directory]::Delete($root,$false)
}
