# Owner-local encrypted recovery for AIMB runtime state. Not a machine image.
Set-StrictMode -Version Latest
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.Security

function Get-RecoveryDirectory([string]$Path){
    if($Path -notmatch '^[A-Za-z]:\\'){throw 'local_absolute_directory_required'}
    $full=[IO.Path]::GetFullPath($Path)
    if(Test-Path -LiteralPath $full){$item=Get-Item -LiteralPath $full -Force;if(-not $item.PSIsContainer -or $item.Parent -eq $null){throw 'directory_required'};for($a=$item;$null -ne $a;$a=$a.Parent){if(($a.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'reparse_directory_refused'}}}
    $drive=New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($full))
    if($drive.DriveType -ne [IO.DriveType]::Fixed){throw 'fixed_drive_required'}
    $full
}

function Get-ByteHash([byte[]]$Bytes){$sha=[Security.Cryptography.SHA256]::Create();try{[BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose()}}

function Set-RecoveryAcl([string]$Path){
    $acl=Get-Acl -LiteralPath $Path
    $acl.SetAccessRuleProtection($true,$false)
    foreach($entry in @($acl.Access)){[void]$acl.RemoveAccessRuleSpecific($entry)}
    $ids=@((New-Object Security.Principal.SecurityIdentifier('S-1-5-18')),(New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')),[Security.Principal.WindowsIdentity]::GetCurrent().User)
    foreach($sid in $ids){$rule=New-Object Security.AccessControl.FileSystemAccessRule($sid,[Security.AccessControl.FileSystemRights]::FullControl,([Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit),[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow);[void]$acl.AddAccessRule($rule)}
    Set-Acl -LiteralPath $Path -AclObject $acl
}

function Read-RecoveryArchive([string]$SnapshotDirectory){
    $folder=Get-RecoveryDirectory $SnapshotDirectory
    $path=Join-Path $folder 'recovery.dpapi'
    $cipher=[IO.File]::ReadAllBytes($path)
    $plain=[Security.Cryptography.ProtectedData]::Unprotect($cipher,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
    if($plain.Length -gt 16777216){throw 'recovery_payload_too_large'}
    $memory=New-Object IO.MemoryStream(,$plain)
    try{$zip=New-Object IO.Compression.ZipArchive($memory,[IO.Compression.ZipArchiveMode]::Read,$false);$manifestEntry=$zip.GetEntry('manifest.json');if($null -eq $manifestEntry){throw 'recovery_manifest_missing'};$reader=New-Object IO.StreamReader($manifestEntry.Open(),(New-Object Text.UTF8Encoding($false,$true)));try{$manifest=ConvertFrom-Json -InputObject $reader.ReadToEnd() -ErrorAction Stop}finally{$reader.Dispose()};return [pscustomobject]@{Zip=$zip;Memory=$memory;Plain=$plain;Manifest=$manifest}}catch{$memory.Dispose();[Array]::Clear($plain,0,$plain.Length);throw}
}

function New-AimbLocalRecoverySnapshot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$AgentDirectory,[Parameter(Mandatory)][string]$RecoveryParent,[Parameter()][string[]]$TaskName=@('AI-Machine-Bridge-Presence','AI-Machine-Bridge-Commands','AI-Machine-Bridge-Files','AI-Machine-Bridge-Workspace','AI-Machine-Bridge-Admin-Bootstrap'))
    $source=Get-RecoveryDirectory $AgentDirectory;$parent=Get-RecoveryDirectory $RecoveryParent
    $s=$source.TrimEnd('\')+'\';$p=$parent.TrimEnd('\')+'\';if($s.StartsWith($p,[StringComparison]::OrdinalIgnoreCase)-or$p.StartsWith($s,[StringComparison]::OrdinalIgnoreCase)){throw 'separate_directories_required'}
    $files=@(Get-ChildItem -LiteralPath $source -File -Recurse -Force);if($files.Count -gt 300){throw 'recovery_file_count_exceeded'};$total=0L
    foreach($file in $files){if(($file.Attributes -band [IO.FileAttributes]::ReparsePoint)-ne 0){throw 'reparse_file_refused'};$total+=$file.Length;if($total -gt 12582912){throw 'recovery_source_too_large'}}
    $folder=Join-Path $parent ('aimb-local-recovery-'+[guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($folder);Set-RecoveryAcl $folder
    $ms=New-Object IO.MemoryStream;$zip=New-Object IO.Compression.ZipArchive($ms,[IO.Compression.ZipArchiveMode]::Create,$true);$fileEntries=@()
    try{
        foreach($file in $files){$relative=$file.FullName.Substring($source.Length).TrimStart('\').Replace('\','/');if([string]::IsNullOrWhiteSpace($relative)-or$relative.StartsWith('/')-or$relative.Split('/')-contains '..'){throw 'unsafe_recovery_name'};$name='agent/'+$relative;$entry=$zip.CreateEntry($name,[IO.Compression.CompressionLevel]::Optimal);$stream=$entry.Open();try{$input=[IO.File]::OpenRead($file.FullName);try{$input.CopyTo($stream)}finally{$input.Dispose()}}finally{$stream.Dispose()};$fileEntries+=,[pscustomobject]@{name=$name;sha256=(Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLowerInvariant();length=$file.Length}}
        $taskNames=@();foreach($name in $TaskName){$task=Get-ScheduledTask -TaskName $name -ErrorAction Stop;$xml=Export-ScheduledTask -TaskName $name -ErrorAction Stop;$xmlBytes=(New-Object Text.UTF8Encoding($false,$true)).GetBytes($xml);$entry=$zip.CreateEntry(('tasks/'+$name+'.xml'),[IO.Compression.CompressionLevel]::Optimal);$stream=$entry.Open();try{$stream.Write($xmlBytes,0,$xmlBytes.Length)}finally{$stream.Dispose()};$taskNames+=,[pscustomobject]@{name=$name;state=[string]$task.State;run_level=[string]$task.Principal.RunLevel;sha256=(Get-ByteHash $xmlBytes)}}
        $manifest=[ordered]@{schema='aimb-local-recovery-v1';scope='owner_local_agent_runtime_and_task_xml';created_utc=[DateTime]::UtcNow.ToString('o');agent_file_count=$fileEntries.Count;agent_files=$fileEntries;tasks=$taskNames;encryption='DPAPI CurrentUser';limitations=@('same Windows user profile and machine required to decrypt','private certificate key is not exported and must be re-provisioned if lost','task XML is evidence only and is never imported automatically','not a Windows system image or off-device disaster backup')};$entry=$zip.CreateEntry('manifest.json',[IO.Compression.CompressionLevel]::Optimal);$writer=New-Object IO.StreamWriter($entry.Open(),(New-Object Text.UTF8Encoding($false,$true)));try{$writer.Write((ConvertTo-Json -InputObject $manifest -Depth 5))}finally{$writer.Dispose()}
    }finally{$zip.Dispose()}
    $plain=$ms.ToArray();$ms.Dispose();$cipher=[Security.Cryptography.ProtectedData]::Protect($plain,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser);[Array]::Clear($plain,0,$plain.Length)
    $target=Join-Path $folder 'recovery.dpapi';$handle=[IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);try{$handle.Write($cipher,0,$cipher.Length);$handle.Flush($true)}finally{$handle.Dispose();[Array]::Clear($cipher,0,$cipher.Length)}
    $verified=Test-AimbLocalRecoverySnapshot -SnapshotDirectory $folder
    if(-not $verified.ok){throw 'local_recovery_verification_failed'}
    [pscustomobject]@{ok=$true;scope=$verified.scope;directory=$folder;manifest_sha256=$verified.manifest_sha256;agent_file_count=$verified.agent_file_count;task_count=$verified.task_count;encrypted_bytes=(Get-Item -LiteralPath $target).Length}
}

function Test-AimbLocalRecoverySnapshot {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SnapshotDirectory)
    $archive=Read-RecoveryArchive $SnapshotDirectory
    try{
        $m=$archive.Manifest;if($m.schema -cne 'aimb-local-recovery-v1'-or$m.scope -cne 'owner_local_agent_runtime_and_task_xml'){throw 'recovery_manifest_scope_invalid'}
        $expected=@($m.agent_files);foreach($item in $expected){$entry=$archive.Zip.GetEntry($item.name);if($null-eq$entry-or$entry.Length-ne[long]$item.length){throw 'recovery_entry_invalid'};$stream=$entry.Open();$sha=[Security.Cryptography.SHA256]::Create();try{$actual=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose();$stream.Dispose()};if($actual-cne$item.sha256){throw 'recovery_hash_mismatch'}}
        foreach($task in @($m.tasks)){$taskEntry=$archive.Zip.GetEntry(('tasks/'+$task.name+'.xml'));if($null-eq$taskEntry){throw 'recovery_task_missing'};$stream=$taskEntry.Open();$sha=[Security.Cryptography.SHA256]::Create();try{$actual=[BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-','').ToLowerInvariant()}finally{$sha.Dispose();$stream.Dispose()};if($actual-cne$task.sha256){throw 'recovery_task_hash_mismatch'}}
        if($archive.Zip.Entries.Count-ne($expected.Count+@($m.tasks).Count+1)){throw 'recovery_extra_entry'}
        $manifestEntry=$archive.Zip.GetEntry('manifest.json');$manifestStream=$manifestEntry.Open();$manifestSha=[Security.Cryptography.SHA256]::Create();try{$manifestHash=[BitConverter]::ToString($manifestSha.ComputeHash($manifestStream)).Replace('-','').ToLowerInvariant()}finally{$manifestSha.Dispose();$manifestStream.Dispose()}
        [pscustomobject]@{ok=$true;scope=$m.scope;manifest_sha256=$manifestHash;agent_file_count=$expected.Count;task_count=@($m.tasks).Count}
    }finally{$archive.Zip.Dispose();$archive.Memory.Dispose();[Array]::Clear($archive.Plain,0,$archive.Plain.Length)}
}

function New-AimbLocalRestoreRehearsal {
    [CmdletBinding()]
    param([Parameter(Mandatory)][string]$SnapshotDirectory,[Parameter(Mandatory)][string]$RestoreParent,[Parameter(Mandatory)][string]$ExpectedManifestSha256)
    if($ExpectedManifestSha256-cnotmatch'^[a-f0-9]{64}$'){throw 'manifest_pin_invalid'};$verified=Test-AimbLocalRecoverySnapshot -SnapshotDirectory $SnapshotDirectory;if($verified.manifest_sha256-cne$ExpectedManifestSha256){throw 'manifest_pin_mismatch'}
    $parent=Get-RecoveryDirectory $RestoreParent;$snapshot=Get-RecoveryDirectory $SnapshotDirectory;$p=$parent.TrimEnd('\')+'\';$s=$snapshot.TrimEnd('\')+'\';if($p.StartsWith($s,[StringComparison]::OrdinalIgnoreCase)-or$s.StartsWith($p,[StringComparison]::OrdinalIgnoreCase)){throw 'separate_directories_required'}
    $archive=Read-RecoveryArchive $snapshot;try{$folder=Join-Path $parent ('aimb-restore-rehearsal-'+[guid]::NewGuid().ToString('N'));[void][IO.Directory]::CreateDirectory($folder);Set-RecoveryAcl $folder;$agent=Join-Path $folder 'agent';[void][IO.Directory]::CreateDirectory($agent)
        foreach($item in @($archive.Manifest.agent_files)){$relative=$item.name.Substring(6).Replace('/','\');$target=[IO.Path]::GetFullPath((Join-Path $agent $relative));$root=[IO.Path]::GetFullPath($agent).TrimEnd('\')+'\';if(-not $target.StartsWith($root,[StringComparison]::OrdinalIgnoreCase)){throw 'restore_path_escape'};$dir=[IO.Path]::GetDirectoryName($target);[void][IO.Directory]::CreateDirectory($dir);$entry=$archive.Zip.GetEntry($item.name);$input=$entry.Open();try{$output=[IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);try{$input.CopyTo($output);$output.Flush($true)}finally{$output.Dispose()}}finally{$input.Dispose()};if((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()-cne$item.sha256){throw 'restore_hash_mismatch'}}
        foreach($task in @($archive.Manifest.tasks)){$entry=$archive.Zip.GetEntry(('tasks/'+$task.name+'.xml'));$target=Join-Path $folder ('task-'+$task.name+'.xml');$input=$entry.Open();try{$output=[IO.File]::Open($target,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None);try{$input.CopyTo($output)}finally{$output.Dispose()}}finally{$input.Dispose()}}
        [pscustomobject]@{ok=$true;scope=$verified.scope;directory=$folder;manifest_sha256=$verified.manifest_sha256;agent_file_count=$verified.agent_file_count;task_count=$verified.task_count;tasks_imported=$false;agents_started=$false}
    }finally{$archive.Zip.Dispose();$archive.Memory.Dispose();[Array]::Clear($archive.Plain,0,$archive.Plain.Length)}
}
Export-ModuleMember -Function New-AimbLocalRecoverySnapshot,Test-AimbLocalRecoverySnapshot,New-AimbLocalRestoreRehearsal
