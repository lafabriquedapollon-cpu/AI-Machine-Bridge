Set-StrictMode -Version Latest

# Local-only candidate. Root is supplied by trusted local configuration, never
# by a remote request. A separately enforced private directory ACL is required.
# Attribute checks do not establish protection from hostile concurrent local
# directory replacement or hard links. Keep the existing runtime admission gate.
function Read-AimbWorkspaceText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Name
    )
    if ($Name -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,58}\.txt$' -or
        $Name.Contains('..') -or
        $Name -match '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(?:\.|$)') {
        throw 'name_not_allowed'
    }
    if ($Root -notmatch '^[A-Za-z]:\\') { throw 'root_not_local' }
    $rootPath = [IO.Path]::GetFullPath($Root)
    $directory = Get-Item -LiteralPath $rootPath -Force -ErrorAction Stop
    if (-not $directory.PSIsContainer) { throw 'root_not_directory' }
    for ($ancestor = $directory; $null -ne $ancestor; $ancestor = $ancestor.Parent) {
        if (($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
            throw 'reparse_not_allowed'
        }
    }
    $path = Join-Path $directory.FullName $Name
    $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw 'file_not_regular'
    }
    $stream = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $buffer = New-Object byte[] 8193
        $length = 0
        while ($length -lt $buffer.Length) {
            $read = $stream.Read($buffer, $length, $buffer.Length - $length)
            if ($read -eq 0) { break }
            $length += $read
        }
        if ($length -gt 8192) { throw 'file_too_large' }
        $sha = [Security.Cryptography.SHA256]::Create()
        try {
            $hash = [BitConverter]::ToString($sha.ComputeHash($buffer,0,$length)).Replace('-','').ToLowerInvariant()
        } finally { $sha.Dispose() }
        $utf8 = New-Object Text.UTF8Encoding($false,$true)
        $content = $utf8.GetString($buffer,0,$length)
        if ($content.Length -gt 0 -and $content[0] -eq [char]0xfeff) {
            $content = $content.Substring(1)
        }
        [ordered]@{ok=$true; filename=$Name; content=$content; size_bytes=$length; file_sha256=$hash}
    } finally { $stream.Dispose() }
}
Export-ModuleMember -Function Read-AimbWorkspaceText
