Set-StrictMode -Version Latest

# Local-only candidate. Root is supplied by trusted local configuration, never
# by a remote request. A separately enforced private directory ACL is required.
# Handle checks reject multiple links and unexpected resolved paths before read.
# They do not establish a race-free root identity against a hostile local actor.
# Keep the private ACL and existing runtime admission gate.
# Inspect the actual open file, not just its pathname.
if (-not ('Aimb.NativeReadHandleV1' -as [type])) {
    Add-Type -Language CSharp -ErrorAction Stop -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Aimb {
    public static class NativeReadHandleV1 {
        [StructLayout(LayoutKind.Sequential)]
        private struct FileInfo {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Created;
            public System.Runtime.InteropServices.ComTypes.FILETIME Accessed;
            public System.Runtime.InteropServices.ComTypes.FILETIME Written;
            public uint VolumeSerial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }
        [DllImport("kernel32.dll", SetLastError=true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetFileInformationByHandle(SafeFileHandle handle, out FileInfo info);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
        private static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle, StringBuilder path, uint length, uint flags);
        public static string Validate(SafeFileHandle handle, string expected) {
            FileInfo info;
            if (!GetFileInformationByHandle(handle, out info)) return "handle_info_unavailable";
            if ((info.Attributes & 0x410U) != 0) return "file_not_regular";
            if (info.Links != 1) return "hardlink_not_allowed";
            StringBuilder path = new StringBuilder(32768);
            uint length = GetFinalPathNameByHandleW(handle, path, (uint)path.Capacity, 0);
            if (length == 0 || length >= path.Capacity) return "handle_path_unavailable";
            if (!String.Equals(path.ToString(), @"\\?\" + expected, StringComparison.OrdinalIgnoreCase))
                return "handle_path_mismatch";
            return "ok";
        }
    }
}
'@
}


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
    $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($rootPath))
    if ($drive.DriveType -ne [IO.DriveType]::Fixed) { throw 'root_not_local' }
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
        $status = [Aimb.NativeReadHandleV1]::Validate($stream.SafeFileHandle, $path)
        if ($status -cne 'ok') { throw $status }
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
