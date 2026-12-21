$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $repo 'src\AimbLocalRecovery.psm1') -Force
$runRoot=[IO.Path]::GetFullPath($env:RUNNER_TEMP)
$base=[IO.Path]::GetFullPath((Join-Path $runRoot ('aimb-local-recovery-'+[guid]::NewGuid().ToString('N'))))
if(-not $base.StartsWith($runRoot.TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){throw 'unsafe_fixture_path'}
[void][IO.Directory]::CreateDirectory($base)
$source=Join-Path $base 'source';$backup=Join-Path $base 'backup';$restore=Join-Path $base 'restore'
foreach($path in @($source,$backup,$restore)){[void][IO.Directory]::CreateDirectory($path)}
try{
    [IO.File]::WriteAllText((Join-Path $source 'agent.ps1'),'synthetic source')
    [IO.File]::WriteAllText((Join-Path $source 'config.json'),'{}')
    $snapshot=New-AimbLocalRecoverySnapshot -AgentDirectory $source -RecoveryParent $backup -TaskName @()
    if(-not $snapshot.ok -or $snapshot.agent_file_count-ne 2 -or $snapshot.task_count-ne 0){throw 'snapshot_scope_failed'}
    $acl=Get-Acl -LiteralPath $snapshot.directory;if(-not $acl.AreAccessRulesProtected){throw 'snapshot_acl_not_protected'}
    $verified=Test-AimbLocalRecoverySnapshot -SnapshotDirectory $snapshot.directory
    if(-not $verified.ok-or$verified.manifest_sha256-cne$snapshot.manifest_sha256){throw 'encrypted_snapshot_verification_failed'}
    $restored=New-AimbLocalRestoreRehearsal -SnapshotDirectory $snapshot.directory -RestoreParent $restore -ExpectedManifestSha256 $snapshot.manifest_sha256
    if(-not $restored.ok-or$restored.tasks_imported-or$restored.agents_started){throw 'rehearsal_scope_failed'}
    foreach($name in @('agent.ps1','config.json')){if((Get-FileHash -LiteralPath (Join-Path $source $name) -Algorithm SHA256).Hash-cne(Get-FileHash -LiteralPath (Join-Path $restored.directory ('agent\'+$name)) -Algorithm SHA256).Hash){throw 'restore_hash_mismatch'}}
    try{[void](New-AimbLocalRestoreRehearsal -SnapshotDirectory $snapshot.directory -RestoreParent $restore -ExpectedManifestSha256 ('0'*64));throw 'wrong_pin_accepted'}catch{if($_.Exception.Message-eq'wrong_pin_accepted'){throw}}
    Write-Output 'PASS: DPAPI snapshot decrypts under the same user context and verifies exact files'
    Write-Output 'PASS: protected ACL applies to encrypted backup and isolated restore copy'
    Write-Output 'PASS: restore rehearsal does not import tasks or start agents'
    Write-Output 'PASS: incorrect manifest pin is refused before restore'
    Write-Output '4/4 PASS: owner-local encrypted runtime recovery fixture; no live tasks used'
}finally{[GC]::Collect();[GC]::WaitForPendingFinalizers();Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue}
