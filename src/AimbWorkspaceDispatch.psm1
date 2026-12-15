Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'AimbWorkspaceRead.psm1') -ErrorAction Stop
# Public local contract; no transport or authority. TrustedRoot must be supplied
# by a trusted local caller, after existing authorization and private ACL checks.
# Project actions stay in their existing separate dispatcher.
function Test-WorkspaceName([string]$Name) {
    return ($Name.Length -le 85 -and $Name -match '^[A-Za-z0-9_][A-Za-z0-9 _().-]{0,74}\.(txt|md|json|csv|py|js|ts|tsx|css|html)$' -and
        -not $Name.Contains('..') -and $Name -notmatch '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(?:\.|$)')
}
function Get-RequestValue($Job,[string]$Field) {
    $p=$Job.PSObject.Properties[$Field]
    if ($null -ne $p) { return ,$p.Value }
    return $null
}
function Test-WorkspaceFile([IO.FileInfo]$File,[string]$Root) {
    $bad=[IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System -bor [IO.FileAttributes]::ReparsePoint
    return ($File.Exists -and $File.DirectoryName -ieq $Root -and (Test-WorkspaceName $File.Name) -and
        $File.Length -le 8192 -and (($File.Attributes -band $bad) -eq 0))
}
function Get-WorkspaceRequestHash([string]$Name,[string]$Content) {
    $sha=[Security.Cryptography.SHA256]::Create()
    try {
        $utf8=New-Object Text.UTF8Encoding($false,$true)
        [BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($Name+[char]10+$Content))).Replace('-','').ToLowerInvariant()
    } finally { $sha.Dispose() }
}
function Invoke-AimbWorkspaceLocal {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$TrustedRoot,[Parameter(Mandatory)][pscustomobject]$Job)
    $action=Get-RequestValue $Job 'action'
    if ($action -isnot [string] -or $action -cnotin @('list_workspace_files','read_workspace_text','create_workspace_text')) {
        return @{ok=$false;error='not_allowed'}
    }
    $fields=switch -CaseSensitive ($action) {
        'list_workspace_files' { @('action') }
        'read_workspace_text' { @('action','filename') }
        'create_workspace_text' { @('action','filename','content_text','content_sha256') }
    }
    foreach ($p in $Job.PSObject.Properties) {
        if ($p.Name -cnotin $fields) { return @{ok=$false;error='not_allowed'} }
    }
    $name=''
    if ($action -cne 'list_workspace_files') {
        $name=Get-RequestValue $Job 'filename'
        if ($name -isnot [string] -or -not (Test-WorkspaceName $name)) { return @{ok=$false;error='not_allowed'} }
    }
    if ($TrustedRoot -notmatch '^[A-Za-z]:\\') { return @{ok=$false;error='not_allowed'} }
    $pins=New-Object 'System.Collections.Generic.List[Microsoft.Win32.SafeHandles.SafeFileHandle]'
    try {
        $rootPath=[IO.Path]::GetFullPath($TrustedRoot)
        $directory=Get-Item -LiteralPath $rootPath -Force -ErrorAction Stop
        if (-not $directory.PSIsContainer -or $null -eq $directory.Parent) { return @{ok=$false;error='not_allowed'} }
        $drive=New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($rootPath))
        if ($drive.DriveType -ne [IO.DriveType]::Fixed) { return @{ok=$false;error='not_allowed'} }
        $chain=New-Object 'System.Collections.Generic.Stack[string]'
        for ($ancestor=$directory; $null -ne $ancestor.Parent; $ancestor=$ancestor.Parent) {
            if (($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { return @{ok=$false;error='not_allowed'} }
            $chain.Push($ancestor.FullName)
        }
        foreach ($entry in $chain) { $pins.Add([Aimb.NativeReadHandleV3]::PinDirectory($entry)) }
        $root=$directory.FullName
        if ($action -ceq 'list_workspace_files') {
            $all=@(Get-ChildItem -LiteralPath $root -File -Force -ErrorAction Stop | Where-Object { Test-WorkspaceFile $_ $root } | Sort-Object Name)
            $files=@($all | Select-Object -First 25 | ForEach-Object { [ordered]@{name=$_.Name;size_bytes=[int]$_.Length} })
            return [ordered]@{ok=$true;files=$files;truncated=($all.Count -gt 25)}
        }
        $path=[IO.Path]::GetFullPath((Join-Path $root $name))
        if ([IO.Path]::GetDirectoryName($path) -ine $root) { return @{ok=$false;error='not_allowed'} }
        if ($action -ceq 'read_workspace_text') {
            $f=Get-Item -LiteralPath $path -Force -ErrorAction Stop
            if ($f -isnot [IO.FileInfo] -or -not (Test-WorkspaceFile $f $root)) { return @{ok=$false;error='not_allowed'} }
            return (Read-AimbWorkspaceSnapshot -Root $root -Name $name)
        }
        $content=Get-RequestValue $Job 'content_text'
        $claimed=Get-RequestValue $Job 'content_sha256'
        if ($claimed -isnot [string] -or $claimed -cnotmatch '^[a-f0-9]{64}$') { return @{ok=$false;error='hash_mismatch'} }
        if ($content -isnot [string]) { return @{ok=$false;error='not_allowed'} }
        $utf8=New-Object Text.UTF8Encoding($false,$true)
        $bytes=$utf8.GetBytes($content)
        if ($bytes.Length -gt 4096) { return @{ok=$false;error='too_large'} }
        $hash=Get-WorkspaceRequestHash $name $content
        if ($hash -cne $claimed) { return @{ok=$false;error='hash_mismatch'} }
        try {
            $stream=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try { $stream.Write($bytes,0,$bytes.Length);$stream.Flush($true) } finally { $stream.Dispose() }
            return [ordered]@{ok=$true;filename=$name;size_bytes=$bytes.Length;sha256=$hash;created=$true}
        } catch [IO.IOException] {
            if (Test-Path -LiteralPath $path) { return @{ok=$false;error='already_exists'} }
            return @{ok=$false;error='io_error'}
        }
    } catch {
        $e=$_.Exception
        while ($null -ne $e) {
            if ($e -is [Text.DecoderFallbackException] -or $e -is [Text.EncoderFallbackException]) { return @{ok=$false;error='not_utf8'} }
            if ($e -is [Management.Automation.ItemNotFoundException]) { return @{ok=$false;error='not_found'} }
            if ($e.Message -ceq 'file_too_large') { return @{ok=$false;error='too_large'} }
            if ($e.Message -cin @('name_not_allowed','root_not_local','root_not_directory','root_not_private_directory','reparse_not_allowed','file_not_regular','hardlink_not_allowed','handle_path_mismatch','directory_not_regular','directory_path_mismatch')) {
                return @{ok=$false;error='not_allowed'}
            }
            $e=$e.InnerException
        }
        return @{ok=$false;error='io_error'}
    } finally {
        for ($i=$pins.Count-1;$i -ge 0;$i--) { $pins[$i].Dispose() }
    }
}
Export-ModuleMember -Function Invoke-AimbWorkspaceLocal
