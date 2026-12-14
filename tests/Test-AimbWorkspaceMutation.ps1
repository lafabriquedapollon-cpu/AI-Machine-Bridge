$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot '../src/AimbWorkspaceMutation.psm1') -Force
$root = Join-Path $env:RUNNER_TEMP ('aimb-mutation-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$target = Join-Path $root 'note.txt'
$neighbor = Join-Path $root 'neighbor.txt'
$utf8 = New-Object Text.UTF8Encoding($false,$true)
# Ephemeral CI-only RSA key. No real identity, certificate or credential.
$signer=New-Object Security.Cryptography.RSACryptoServiceProvider(2048)
$signer.PersistKeyInCsp=$false
$publicKey=New-Object Security.Cryptography.RSACryptoServiceProvider
$publicKey.PersistKeyInCsp=$false
$publicKey.ImportParameters($signer.ExportParameters($false))
function New-TestSignature([string]$Digest,[long]$Expires) {
    $message=@('aimb-local-signature-v1',$Digest,$Expires.ToString([Globalization.CultureInfo]::InvariantCulture)) -join [char]10
    ,$signer.SignData($utf8.GetBytes($message),[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
}
function HashText([string]$Text) {
    $s = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($s.ComputeHash($utf8.GetBytes($Text))).Replace('-','').ToLowerInvariant() }
    finally { $s.Dispose() }
}
function Approve($Id,$Action,$Before,$After) {
    HashText (@('aimb-local-v1',$root,'note.txt',$Id,$Action,$Before,$After) -join [char]10)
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
function RunChange($Id,$Action,$Before,$After,$Approval,$Text) {
    $p=@{Root=$root;Name='note.txt';OperationId=$Id;Action=$Action;ExpectedBefore=$Before;ExpectedAfter=$After;ApprovedDigest=$Approval}
    $expires=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+120
    $p.ApprovalExpiresUtc=$expires
    $p.ApprovalSignature=New-TestSignature $Approval $expires
    $p.TrustedApprovalKey=$publicKey
    if ($Action -ceq 'modify') { $p.NewText=$Text }
    Invoke-AimbLocalTextChange @p
}
$one='AIMB native original'
$two='AIMB native modified'
$h1=HashText $one
$h2=HashText $two
$id1=[guid]::NewGuid().ToString()
$id2=[guid]::NewGuid().ToString()
$id3=[guid]::NewGuid().ToString()
$txn1=Join-Path $root ('aimb-txn-'+$id1)
$txn2=Join-Path $root ('aimb-txn-'+$id2)
$txn3=Join-Path $root ('aimb-txn-'+$id3)
try {
    [IO.File]::WriteAllText($target,$one,$utf8)
    [IO.File]::WriteAllText($neighbor,'neighbor unchanged',$utf8)
    $nh=(Get-FileHash -LiteralPath $neighbor -Algorithm SHA256).Hash
    Assert-Refused { RunChange $id1 'modify' $h1 $h2 ('0'*64) $two } 'approval_mismatch' 'wrong consent digest refused'
    Assert-Refused { RunChange $id1 'modify' $h2 $h1 (Approve $id1 'modify' $h2 $h1) $one } 'stale_hash' 'stale initial hash refused'
    Assert-Refused { RunChange $id1 'modify' $h1 $h2 (Approve $id1 'modify' $h1 $h2) 'wrong bytes' } 'content_mismatch' 'modified content not matching consent refused'
    Assert-True ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1 -and -not [IO.Directory]::Exists($txn1)) 'refusals leave file and transaction inventory unchanged'
    $digest=Approve $id1 'modify' $h1 $h2
    $expires=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+120
    $sig=New-TestSignature $digest $expires
    $proof=@{Root=$root;Name='note.txt';OperationId=$id1;Action='modify';ExpectedBefore=$h1;ExpectedAfter=$h2;ApprovedDigest=$digest;ApprovalExpiresUtc=$expires;ApprovalSignature=$sig;TrustedApprovalKey=$publicKey;NewText=$two}
    $bad= $proof.Clone()
    $bad.ApprovalSignature=[byte[]]$sig.Clone()
    $bad.ApprovalSignature[0]=$bad.ApprovalSignature[0] -bxor 1
    Assert-Refused { Invoke-AimbLocalTextChange @bad } 'approval_signature_invalid' 'tampered signature refused'
    $bad=$proof.Clone()
    $bad.ApprovalExpiresUtc=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()-1
    $bad.ApprovalSignature=New-TestSignature $digest $bad.ApprovalExpiresUtc
    Assert-Refused { Invoke-AimbLocalTextChange @bad } 'approval_expired_or_unbounded' 'expired signed approval refused'
    $bad=$proof.Clone()
    $bad.ApprovalExpiresUtc=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+600
    $bad.ApprovalSignature=New-TestSignature $digest $bad.ApprovalExpiresUtc
    Assert-Refused { Invoke-AimbLocalTextChange @bad } 'approval_expired_or_unbounded' 'overlong signed approval refused'
    $bad=$proof.Clone()
    $bad.ApprovalExpiresUtc=$expires+1
    Assert-Refused { Invoke-AimbLocalTextChange @bad } 'approval_signature_invalid' 'altered expiry refused'
    $untrusted=New-Object Security.Cryptography.RSACryptoServiceProvider(2048)
    $untrusted.PersistKeyInCsp=$false
    try {
        $bad=$proof.Clone()
        $bad.TrustedApprovalKey=$untrusted
        Assert-Refused { Invoke-AimbLocalTextChange @bad } 'approval_signature_invalid' 'untrusted signing key refused'
    } finally { $untrusted.Dispose() }
    Assert-True ((Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1 -and -not [IO.Directory]::Exists($txn1)) 'signature refusals preserve original and inventory'
    $r=RunChange $id1 'modify' $h1 $h2 (Approve $id1 'modify' $h1 $h2) $two
    Assert-True ($r.ok -and $r.after_sha256 -ceq $h2 -and [IO.File]::ReadAllText($target,$utf8) -ceq $two) 'actual modification'
    Assert-True ((Get-FileHash -LiteralPath (Join-Path $txn1 'original.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1) 'exact original backup'
    Assert-Refused { RunChange $id1 'modify' $h1 $h2 (Approve $id1 'modify' $h1 $h2) $two } 'destination_exists' 'duplicate transaction refused'
    $intent1=Join-Path $txn1 'intent.txt'
    $commit1=Join-Path $txn1 'committed.txt'
    Assert-True ([IO.File]::Exists($intent1) -and [IO.File]::Exists($commit1) -and
        [IO.File]::ReadAllText($intent1,$utf8) -ceq [IO.File]::ReadAllText($commit1,$utf8)) 'durable intent and commit records match'
    $other=Join-Path $root 'other.txt'
    try {
        [IO.File]::WriteAllText($other,$two,$utf8)
        $wrongNameApproval=HashText (@('aimb-local-v1',$root,'other.txt',$id1,'restore-modify',$h2,$h1) -join [char]10)
        $otherExpiry=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+120
        $otherSig=New-TestSignature $wrongNameApproval $otherExpiry
        Assert-Refused { Invoke-AimbLocalTextChange -Root $root -Name 'other.txt' -OperationId $id1 -Action 'restore-modify' -ExpectedBefore $h2 -ExpectedAfter $h1 -ApprovedDigest $wrongNameApproval -ApprovalExpiresUtc $otherExpiry -ApprovalSignature $otherSig -TrustedApprovalKey $publicKey } 'transaction_record_mismatch' 'restore to different name refused'
        Assert-True ([IO.File]::ReadAllText($other,$utf8) -ceq $two) 'other file unchanged'
    } finally { if ([IO.File]::Exists($other)) { [IO.File]::Delete($other) } }
    $originalRecord=[IO.File]::ReadAllText($commit1,$utf8)
    [IO.File]::WriteAllText($commit1,'invalid record',$utf8)
    try {
        Assert-Refused { RunChange $id1 'restore-modify' $h2 $h1 (Approve $id1 'restore-modify' $h2 $h1) '' } 'transaction_record_mismatch' 'corrupt commit record refused'
    } finally { [IO.File]::WriteAllText($commit1,$originalRecord,$utf8) }
    [IO.File]::Delete($commit1)
    try {
        Assert-Refused { RunChange $id1 'restore-modify' $h2 $h1 (Approve $id1 'restore-modify' $h2 $h1) '' } 'transaction_record_missing' 'incomplete commit refuses automatic recovery'
        Assert-True ([IO.File]::ReadAllText($target,$utf8) -ceq $two -and [IO.File]::Exists((Join-Path $txn1 'original.txt'))) 'incomplete transaction preserves target and backup'
    } finally { [IO.File]::WriteAllText($commit1,$originalRecord,$utf8) }
    $r=RunChange $id1 'restore-modify' $h2 $h1 (Approve $id1 'restore-modify' $h2 $h1) ''
    Assert-True ($r.ok -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1) 'explicit restore after modification'
    Assert-True ((Get-FileHash -LiteralPath (Join-Path $txn1 'displaced.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h2) 'displaced version retained'
    Assert-True ([IO.File]::Exists((Join-Path $txn1 'restore-intent.txt')) -and [IO.File]::Exists((Join-Path $txn1 'restored.txt'))) 'durable restore records present'
    Assert-Refused { RunChange $id1 'restore-modify' $h2 $h1 (Approve $id1 'restore-modify' $h2 $h1) '' } 'destination_exists' 'completed restore replay refused'
    $r=RunChange $id2 'remove' $h1 'absent' (Approve $id2 'remove' $h1 'absent') ''
    Assert-True ($r.ok -and -not [IO.File]::Exists($target) -and (Get-FileHash -LiteralPath (Join-Path $txn2 'original.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1) 'actual reversible removal'
    # Model a missing commit record after an applied removal. The process-crash
    # test separately covers actual termination after an applied modification.
    $commit2=Join-Path $txn2 'committed.txt'
    [IO.File]::Delete($commit2)
    $r=RunChange $id2 'inspect-remove' $h1 'absent' (Approve $id2 'inspect-remove' $h1 'absent') ''
    Assert-True ($r.ok -and $r.state -ceq 'pending_applied' -and -not [IO.File]::Exists($commit2)) 'inspection of applied removal leaves pending marker absent'
    [IO.File]::WriteAllText($target,$two,$utf8)
    try {
        Assert-Refused { RunChange $id2 'reconcile-remove' $h1 'absent' (Approve $id2 'reconcile-remove' $h1 'absent') '' } 'destination_exists' 'removal reconciliation refuses recreated target'
        Assert-True ([IO.File]::ReadAllText($target,$utf8) -ceq $two -and -not [IO.File]::Exists($commit2)) 'recreated target preserved during reconciliation refusal'
    } finally { [IO.File]::Delete($target) }
    $r=RunChange $id2 'reconcile-remove' $h1 'absent' (Approve $id2 'reconcile-remove' $h1 'absent') ''
    Assert-True ($r.ok -and $r.state -ceq 'reconciled' -and -not [IO.File]::Exists($target) -and [IO.File]::Exists($commit2) -and (Get-FileHash -LiteralPath (Join-Path $txn2 'original.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1) 'removal reconciled without another removal'
    [IO.File]::WriteAllText($target,$two,$utf8)
    Assert-Refused { RunChange $id2 'restore-remove' 'absent' $h1 (Approve $id2 'restore-remove' 'absent' $h1) '' } 'destination_exists' 'restore refuses recreated target'
    Assert-True ([IO.File]::ReadAllText($target,$utf8) -ceq $two) 'recreated target unchanged'
    [IO.File]::Delete($target)
    $r=RunChange $id2 'restore-remove' 'absent' $h1 (Approve $id2 'restore-remove' 'absent' $h1) ''
    Assert-True ($r.ok -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1) 'explicit restore after removal'
    $lock=Join-Path $root '.aimb-local-mutation.lock'
    $held=[IO.File]::Open($lock,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try {
        $blocked=$false
        try { [void](RunChange $id3 'remove' $h1 'absent' (Approve $id3 'remove' $h1 'absent') '') } catch {
            $e=$_.Exception
            while ($null -ne $e) {
                if ($e -is [IO.IOException]) { $blocked=$true; break }
                $e=$e.InnerException
            }
            if (-not $blocked) { throw }
        }
        Assert-True ($blocked -and [IO.File]::Exists($target) -and -not [IO.Directory]::Exists($txn3)) 'cooperative concurrent mutation refused'
    } finally { $held.Dispose(); [IO.File]::Delete($lock) }
    Assert-True ((Get-FileHash -LiteralPath $neighbor -Algorithm SHA256).Hash -ceq $nh) 'neighbor unchanged'
    Write-Output '33/33 PASS: local mutation and recovery component; not remote AIMB authorization'
} finally {
    # Only known synthetic paths in this job. Preserve evidence on failure in logs.
    foreach ($p in @($target,$neighbor,(Join-Path $root '.aimb-local-mutation.lock'))) {
        if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) }
    }
    foreach ($d in @($txn1,$txn2,$txn3)) {
        if ([IO.Directory]::Exists($d)) {
            foreach ($name in @('original.txt','stage.txt','displaced.txt','intent.txt','committed.txt','restore-intent.txt','restored.txt','reconcile-intent.txt')) {
                $p=Join-Path $d $name
                if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) }
            }
            [IO.Directory]::Delete($d,$false)
        }
    }
    [IO.Directory]::Delete($root,$false)
    $publicKey.Dispose()
    $signer.Dispose()
}
