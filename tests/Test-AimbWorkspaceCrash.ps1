param([switch]$CrashChild,[string]$Root,[string]$OperationId)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$utf8=New-Object Text.UTF8Encoding($false,$true)
$modulePath=Join-Path $PSScriptRoot '../src/AimbWorkspaceMutation.psm1'
$module=Import-Module $modulePath -Force -PassThru
$signer=New-Object Security.Cryptography.RSACryptoServiceProvider(2048)
$signer.PersistKeyInCsp=$false
$publicKey=New-Object Security.Cryptography.RSACryptoServiceProvider
$publicKey.PersistKeyInCsp=$false
$publicKey.ImportParameters($signer.ExportParameters($false))
function HashText([string]$Text) {
    $s=[Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($s.ComputeHash($utf8.GetBytes($Text))).Replace('-','').ToLowerInvariant() }
    finally { $s.Dispose() }
}
function Invoke-TestChange($Action,$Before,$After,$NewText) {
    $digest=HashText (@('aimb-local-v1',$Root,'note.txt',$OperationId,$Action,$Before,$After) -join [char]10)
    $expiry=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+120
    $msg=@('aimb-local-signature-v1',$digest,$expiry.ToString([Globalization.CultureInfo]::InvariantCulture)) -join [char]10
    $sig=$signer.SignData($utf8.GetBytes($msg),[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $p=@{Root=$Root;Name='note.txt';OperationId=$OperationId;Action=$Action;ExpectedBefore=$Before;ExpectedAfter=$After;ApprovedDigest=$digest;ApprovalExpiresUtc=$expiry;ApprovalSignature=$sig;TrustedApprovalKey=$publicKey}
    if ($Action -ceq 'modify') { $p.NewText=$NewText }
    Invoke-AimbLocalTextChange @p
}
function Assert-True([bool]$Condition,[string]$Label) {
    if (-not $Condition) { throw ('Assertion failed: '+$Label) }
    Write-Output ('PASS: '+$Label)
}
function Assert-Refused([scriptblock]$Call,[string]$Expected,[string]$Label) {
    $caught=$false
    try { [void](& $Call) } catch {
        if ($_.Exception.Message -cne $Expected) { throw }
        $caught=$true
    }
    Assert-True $caught $Label
}
$one='AIMB crash fixture original'
$two='AIMB crash fixture modified'
$h1=HashText $one
$h2=HashText $two
if ($CrashChild) {
    # Only the disposable CI-owned synthetic directory may be used.
    $Root=[IO.Path]::GetFullPath($Root)
    $expectedRoot=Join-Path ([IO.Path]::GetFullPath($env:RUNNER_TEMP)) ('aimb-crash-'+$OperationId)
    if ($OperationId -cnotmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' -or $Root -cne $expectedRoot) { throw 'fixture_scope' }
    # Instrument only this disposable child process, never the product on disk.
    # The genuine mutation runs through post-mutation hash verification.
    # Terminate the process immediately before its committed marker is written.
    & $module {
        $script:FixtureOriginalWriteRecord=(Get-Command Write-TransactionRecord -CommandType Function -ErrorAction Stop).ScriptBlock
        function script:Write-TransactionRecord {
            param($Txn,$RecordName,$Value)
            if ($RecordName -ceq 'committed.txt') {
                [Environment]::Exit(77)
            }
            & $script:FixtureOriginalWriteRecord $Txn $RecordName $Value
        }
    }
    [void](Invoke-TestChange 'modify' $h1 $h2 $two)
    throw 'fixture did not terminate at expected phase'
}
$OperationId=[guid]::NewGuid().ToString()
$Root=Join-Path ([IO.Path]::GetFullPath($env:RUNNER_TEMP)) ('aimb-crash-'+$OperationId)
[void][IO.Directory]::CreateDirectory($Root)
$target=Join-Path $Root 'note.txt'
$txn=Join-Path $Root ('aimb-txn-'+$OperationId)
$backup=Join-Path $txn 'original.txt'
$intent=Join-Path $txn 'intent.txt'
$commit=Join-Path $txn 'committed.txt'
$lock=Join-Path $Root '.aimb-local-mutation.lock'
try {
    [IO.File]::WriteAllText($target,$one,$utf8)
    $exe=Join-Path $PSHOME 'powershell.exe'
    & $exe -NoProfile -NonInteractive -File $PSCommandPath -CrashChild -Root $Root -OperationId $OperationId
    $childExit=$LASTEXITCODE
    Assert-True ($childExit -eq 77) 'child process actually terminated at commit boundary'
    # Expected native child termination is now accounted for; do not propagate it
    # to GitHub's outer PowerShell wrapper. Any later assertion still throws.
    $global:LASTEXITCODE=0
    Assert-True ([IO.File]::Exists($target) -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h2) 'actual modified target survived process termination'
    Assert-True ([IO.File]::Exists($backup) -and (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1) 'exact backup survived process termination'
    $record=@('aimb-transaction-v1',$Root,'note.txt',$OperationId,'modify',$h1,$h2) -join [char]10
    Assert-True ([IO.File]::Exists($intent) -and [IO.File]::ReadAllText($intent,$utf8) -ceq $record -and -not [IO.File]::Exists($commit)) 'pending intent persisted without false commit'
    Assert-True (-not [IO.File]::Exists($lock)) 'OS released child mutation lock'
    # Parent is a separate trusted test caller, with a distinct ephemeral CI key.
    Assert-Refused { Invoke-TestChange 'modify' $h1 $h2 $two } 'destination_exists' 'fresh process refuses replay of pending operation'
    Assert-Refused { Invoke-TestChange 'restore-modify' $h2 $h1 '' } 'transaction_record_missing' 'fresh process refuses uncommitted restoration'
    Assert-True ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h2 -and (Get-FileHash -LiteralPath $backup -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1 -and -not [IO.File]::Exists($commit) -and -not [IO.File]::Exists($lock)) 'failed recovery preserves both versions and pending state'
    Write-Output '8/8 PASS: real process termination at instrumented mutation boundary; no remote authorization'
} finally {
    foreach ($p in @($target,$lock)) { if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) } }
    if ([IO.Directory]::Exists($txn)) {
        foreach ($n in @('original.txt','stage.txt','displaced.txt','intent.txt','committed.txt','restore-intent.txt','restored.txt')) {
            $p=Join-Path $txn $n
            if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) }
        }
        [IO.Directory]::Delete($txn,$false)
    }
    [IO.Directory]::Delete($Root,$false)
    $publicKey.Dispose()
    $signer.Dispose()
}

# Reached only after every assertion and cleanup succeeded.
exit 0
