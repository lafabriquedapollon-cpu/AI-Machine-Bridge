Set-StrictMode -Version Latest

# Local-only candidate. Root is supplied by trusted local configuration, never
# by a remote request. A separately enforced private directory ACL is required.
# Handle checks reject multiple links and unexpected resolved paths before read.
# Hold directory handles without delete sharing during the snapshot.
# This is not a proof against a privileged hostile actor or changes before admission.
# Keep the private ACL and existing runtime admission gate.
# Inspect the actual open file, not just its pathname.
if (-not ('Aimb.NativeReadHandleV3' -as [type])) {
    Add-Type -Language CSharp -ErrorAction Stop -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Aimb {
    public static class NativeReadHandleV3 {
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
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true, ExactSpelling=true)]
        private static extern SafeFileHandle CreateFileW(string path, uint access, uint share,
            IntPtr security, uint disposition, uint flags, IntPtr template);

        public static SafeFileHandle PinDirectory(string expected) {
            // FILE_LIST_DIRECTORY | FILE_READ_ATTRIBUTES, no delete sharing.
            // OPEN_EXISTING, BACKUP_SEMANTICS | OPEN_REPARSE_POINT.
            SafeFileHandle handle = CreateFileW(expected, 0x81U, 3U, IntPtr.Zero, 3U, 0x02200000U, IntPtr.Zero);
            if (handle.IsInvalid) {
                handle.Dispose();
                throw new System.IO.IOException("directory_pin_unavailable");
            }
            try {
                FileInfo info;
                if (!GetFileInformationByHandle(handle, out info))
                    throw new System.IO.IOException("directory_info_unavailable");
                if ((info.Attributes & 0x400U) != 0 || (info.Attributes & 0x10U) == 0)
                    throw new System.IO.IOException("directory_not_regular");
                if (!MatchesPath(handle, expected))
                    throw new System.IO.IOException("directory_path_mismatch");
                return handle;
            } catch {
                handle.Dispose();
                throw;
            }
        }

        private static bool MatchesPath(SafeFileHandle handle, string expected) {
            StringBuilder path = new StringBuilder(32768);
            uint length = GetFinalPathNameByHandleW(handle, path, (uint)path.Capacity, 0);
            return length > 0 && length < path.Capacity &&
                String.Equals(path.ToString(), @"\\?\" + expected, StringComparison.OrdinalIgnoreCase);
        }

        public static string Validate(SafeFileHandle handle, string expected) {
            FileInfo info;
            if (!GetFileInformationByHandle(handle, out info)) return "handle_info_unavailable";
            if ((info.Attributes & 0x416U) != 0) return "file_not_regular";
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


function Read-AimbWorkspaceSnapshot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Name
    )
    if ($Name.Length -gt 85 -or $Name -notmatch '^[A-Za-z0-9_][A-Za-z0-9 _().-]{0,74}\.(txt|md|json|csv|py|js|ts|tsx|css|html)$' -or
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
    if ($null -eq $directory.Parent) { throw 'root_not_private_directory' }
    $chain = New-Object 'System.Collections.Generic.Stack[string]'
    for ($ancestor = $directory; $null -ne $ancestor.Parent; $ancestor = $ancestor.Parent) {
        $chain.Push($ancestor.FullName)
    }
    $pins = New-Object 'System.Collections.Generic.List[Microsoft.Win32.SafeHandles.SafeFileHandle]'
    try {
        foreach ($entry in $chain) {
            $pins.Add([Aimb.NativeReadHandleV3]::PinDirectory($entry))
        }
    $path = Join-Path $directory.FullName $Name
    $item = Get-Item -LiteralPath $path -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::Hidden -bor [IO.FileAttributes]::System)) -ne 0) {
        throw 'file_not_regular'
    }
    $stream = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
    try {
        $status = [Aimb.NativeReadHandleV3]::Validate($stream.SafeFileHandle, $path)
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
        $status = [Aimb.NativeReadHandleV3]::Validate($stream.SafeFileHandle, $path)
        if ($status -cne 'ok') { throw $status }
        $utf8 = New-Object Text.UTF8Encoding($false,$true)
        $content = $utf8.GetString($buffer,0,$length)
        if ($content.Length -gt 0 -and $content[0] -eq [char]0xfeff) {
            $content = $content.Substring(1)
        }
        [ordered]@{ok=$true; filename=$Name; content=$content; size_bytes=$length; file_sha256=$hash}
    } finally { $stream.Dispose() }
    } finally {
        for ($i = $pins.Count - 1; $i -ge 0; $i--) { $pins[$i].Dispose() }
    }
}
Export-ModuleMember -Function Read-AimbWorkspaceSnapshot
