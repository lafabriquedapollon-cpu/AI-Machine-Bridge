Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'AimbWorkspaceText.psm1') -ErrorAction Stop

# LOCAL CANDIDATE ONLY. A trusted local caller must establish a private workspace
# ACL, root identity, and actual user consent independently. The digest below binds
# an intent; it is NOT a signature, credential or authorization mechanism.
# All mutations must use the cooperative lock. External writers are not supported.
# No remote dispatcher, irreversible deletion, automatic replay or rollback.
function Get-LocalSha([byte[]]$Bytes) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash($Bytes)).Replace('-','').ToLowerInvariant() }
    finally { $sha.Dispose() }
}
function Assert-LocalIntent($Root,$Name,$Id,$Action,$Before,$After,$Approved) {
    if ($Name -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,58}\.txt$' -or
        $Name.Contains('..') -or $Name -match '^(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(?:\.|$)') { throw 'name_not_allowed' }
    if ($Id -cnotmatch '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$') { throw 'id_not_allowed' }
    if ($Before -cnotmatch '^([0-9a-f]{64}|absent)$' -or $After -cnotmatch '^([0-9a-f]{64}|absent)$' -or
        $Approved -cnotmatch '^[0-9a-f]{64}$') { throw 'intent_not_allowed' }
    $intent = @('aimb-local-v1',$Root,$Name,$Id,$Action,$Before,$After) -join [char]10
    if ((Get-LocalSha ([Text.Encoding]::UTF8.GetBytes($intent))) -cne $Approved) { throw 'approval_mismatch' }
}
# Local verification boundary only: the trusted caller supplies an independently
# admitted public key, never a key from the requested operation. CI keys are
# ephemeral. This does not establish production key enrollment or owner consent.
function Assert-LocalSignature([string]$Digest,[long]$Expires,[byte[]]$Signature,[Security.Cryptography.RSA]$TrustedKey) {
    $now = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    if ($Expires -le $now -or $Expires -gt ($now + 300)) { throw 'approval_expired_or_unbounded' }
    if ($null -eq $TrustedKey -or $TrustedKey.KeySize -lt 2048 -or
        $null -eq $Signature -or $Signature.Length -ne ($TrustedKey.KeySize / 8)) { throw 'approval_signature_invalid' }
    $message = @('aimb-local-signature-v1',$Digest,$Expires.ToString([Globalization.CultureInfo]::InvariantCulture)) -join [char]10
    $valid = $TrustedKey.VerifyData([Text.Encoding]::UTF8.GetBytes($message),$Signature,
        [Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
    if (-not $valid) { throw 'approval_signature_invalid' }
}
function Assert-LocalSnapshot($Root,$Name,$Expected) {
    $r = Read-AimbWorkspaceText -Root $Root -Name $Name
    if ($r.file_sha256 -cne $Expected) { throw 'stale_hash' }
}
function Assert-Absent($Path) {
    # Get-Item -Force sees directories and reparse entries, not just regular files.
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue -ErrorVariable itemError
    if ($null -ne $item) { throw 'destination_exists' }
    foreach ($e in @($itemError)) {
        if ($null -ne $e -and $e.Exception -isnot [System.Management.Automation.ItemNotFoundException]) { throw $e }
    }
}
# Immutable phase records, protected by the trusted private directory ACL.
# These are not cryptographically authenticated records against a local writer.
function Get-TransactionRecord($Root,$Name,$Id,$Action,$Before,$After) {
    @('aimb-transaction-v1',$Root,$Name,$Id,$Action,$Before,$After) -join [char]10
}
function Write-TransactionRecord($Txn,$RecordName,$Value) {
    $utf8 = New-Object Text.UTF8Encoding($false,$true)
    $bytes = $utf8.GetBytes($Value)
    if ($bytes.Length -gt 8192) { throw 'record_too_large' }
    $p = Join-Path $Txn $RecordName
    $s = [IO.File]::Open($p,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
    try { $s.Write($bytes,0,$bytes.Length); $s.Flush($true) } finally { $s.Dispose() }
    Assert-TransactionRecord $Txn $RecordName $Value
}
function Assert-TransactionRecord($Txn,$RecordName,$Expected) {
    try { $r = Read-AimbWorkspaceText -Root $Txn -Name $RecordName }
    catch [System.Management.Automation.ItemNotFoundException] { throw 'transaction_record_missing' }
    $utf8 = New-Object Text.UTF8Encoding($false,$true)
    if ($r.content -cne $Expected -or $r.file_sha256 -cne (Get-LocalSha ($utf8.GetBytes($Expected)))) {
        throw 'transaction_record_mismatch'
    }
}
function Invoke-AimbLocalTextChange {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Root,
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$OperationId,
        [Parameter(Mandatory)][ValidateSet('modify','remove','restore-modify','restore-remove','inspect-modify','inspect-remove','reconcile-modify','reconcile-remove')][string]$Action,
        [Parameter(Mandatory)][string]$ExpectedBefore,
        [Parameter(Mandatory)][string]$ExpectedAfter,
        [Parameter(Mandatory)][string]$ApprovedDigest,
        [Parameter(Mandatory)][long]$ApprovalExpiresUtc,
        [Parameter(Mandatory)][byte[]]$ApprovalSignature,
        [Parameter(Mandatory)][Security.Cryptography.RSA]$TrustedApprovalKey,
        [AllowEmptyString()][string]$NewText
    )
    if ($Root -notmatch '^[A-Za-z]:\\' -or $Root -match '[\r\n]') { throw 'root_not_local' }
    if ($Action -cnotin @('modify','remove','restore-modify','restore-remove','inspect-modify','inspect-remove','reconcile-modify','reconcile-remove')) { throw 'intent_not_allowed' }
    $rootPath = [IO.Path]::GetFullPath($Root)
    Assert-LocalIntent $rootPath $Name $OperationId $Action $ExpectedBefore $ExpectedAfter $ApprovedDigest
    Assert-LocalSignature $ApprovedDigest $ApprovalExpiresUtc $ApprovalSignature $TrustedApprovalKey
    $utf8 = New-Object Text.UTF8Encoding($false,$true)
    if ($Action -ceq 'modify') {
        if (-not $PSBoundParameters.ContainsKey('NewText')) { throw 'new_text_required' }
        $newBytes = $utf8.GetBytes($NewText)
        if ($newBytes.Length -gt 8192) { throw 'file_too_large' }
        if ((Get-LocalSha $newBytes) -cne $ExpectedAfter -or $ExpectedBefore -eq 'absent' -or $ExpectedBefore -ceq $ExpectedAfter) { throw 'content_mismatch' }
    } elseif ($PSBoundParameters.ContainsKey('NewText')) { throw 'unexpected_content' }
    if (($Action -ceq 'remove' -and ($ExpectedBefore -eq 'absent' -or $ExpectedAfter -ne 'absent')) -or
        ($Action -ceq 'restore-remove' -and ($ExpectedBefore -ne 'absent' -or $ExpectedAfter -eq 'absent')) -or
        ($Action -ceq 'restore-modify' -and ($ExpectedBefore -eq 'absent' -or $ExpectedAfter -eq 'absent' -or $ExpectedBefore -ceq $ExpectedAfter))) { throw 'intent_not_allowed' }
    if (($Action -cin @('inspect-modify','reconcile-modify') -and ($ExpectedBefore -eq 'absent' -or $ExpectedAfter -eq 'absent' -or $ExpectedBefore -ceq $ExpectedAfter)) -or
        ($Action -cin @('inspect-remove','reconcile-remove') -and ($ExpectedBefore -eq 'absent' -or $ExpectedAfter -ne 'absent'))) { throw 'intent_not_allowed' }
    $directory = Get-Item -LiteralPath $rootPath -Force -ErrorAction Stop
    if (-not $directory.PSIsContainer -or $null -eq $directory.Parent) { throw 'root_not_private_directory' }
    $drive = New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($rootPath))
    if ($drive.DriveType -ne [IO.DriveType]::Fixed) { throw 'root_not_local' }
    $chain = New-Object 'System.Collections.Generic.Stack[string]'
    for ($ancestor = $directory; $null -ne $ancestor.Parent; $ancestor = $ancestor.Parent) {
        if (($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'reparse_not_allowed' }
        $chain.Push($ancestor.FullName)
    }
    $pins = New-Object 'System.Collections.Generic.List[Microsoft.Win32.SafeHandles.SafeFileHandle]'
    $lock = $null
    try {
        foreach ($entry in $chain) { $pins.Add([Aimb.NativeReadHandleV2]::PinDirectory($entry)) }
        $lockPath = Join-Path $directory.FullName '.aimb-local-mutation.lock'
        $lock = New-Object IO.FileStream($lockPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None,4096,[IO.FileOptions]::DeleteOnClose)
        Assert-LocalSignature $ApprovedDigest $ApprovalExpiresUtc $ApprovalSignature $TrustedApprovalKey
        $target = Join-Path $directory.FullName $Name
        $txn = Join-Path $directory.FullName ('aimb-txn-' + $OperationId)
        $backup = Join-Path $txn 'original.txt'
        if ($Action -ceq 'modify' -or $Action -ceq 'remove') {
            Assert-Absent $txn
            Assert-LocalSnapshot $directory.FullName $Name $ExpectedBefore
            [void][IO.Directory]::CreateDirectory($txn)
            $pins.Add([Aimb.NativeReadHandleV2]::PinDirectory($txn))
            $record = Get-TransactionRecord $directory.FullName $Name $OperationId $Action $ExpectedBefore $ExpectedAfter
            Write-TransactionRecord $txn 'intent.txt' $record
            if ($Action -ceq 'modify') {
                $stage = Join-Path $txn 'stage.txt'
                $s = [IO.File]::Open($stage,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                try { $s.Write($newBytes,0,$newBytes.Length); $s.Flush($true) } finally { $s.Dispose() }
                Assert-LocalSnapshot $txn 'stage.txt' $ExpectedAfter
                Assert-LocalSnapshot $directory.FullName $Name $ExpectedBefore
                [IO.File]::Replace($stage,$target,$backup,$false)
                Assert-LocalSnapshot $directory.FullName $Name $ExpectedAfter
            } else {
                Assert-LocalSnapshot $directory.FullName $Name $ExpectedBefore
                [IO.File]::Move($target,$backup)
                Assert-Absent $target
            }
            Assert-LocalSnapshot $txn 'original.txt' $ExpectedBefore
            Write-TransactionRecord $txn 'committed.txt' $record
        } elseif ($Action -cin @('inspect-modify','inspect-remove','reconcile-modify','reconcile-remove')) {
            # Local-only, independently signed inspection/reconciliation. Never
            # reapply an interrupted mutation. Only acknowledge exact applied
            # state, with the original intent and both expected hashes present.
            $pins.Add([Aimb.NativeReadHandleV2]::PinDirectory($txn))
            $originalAction = if ($Action -cin @('inspect-modify','reconcile-modify')) { 'modify' } else { 'remove' }
            $record = Get-TransactionRecord $directory.FullName $Name $OperationId $originalAction $ExpectedBefore $ExpectedAfter
            Assert-TransactionRecord $txn 'intent.txt' $record
            foreach ($marker in @('committed.txt','restore-intent.txt','restored.txt','displaced.txt','stage.txt','reconcile-intent.txt')) {
                Assert-Absent (Join-Path $txn $marker)
            }
            Assert-LocalSnapshot $txn 'original.txt' $ExpectedBefore
            if ($originalAction -ceq 'modify') {
                Assert-LocalSnapshot $directory.FullName $Name $ExpectedAfter
            } else { Assert-Absent $target }
            if ($Action -cin @('inspect-modify','inspect-remove')) {
                return [ordered]@{ok=$true; action=$Action; state='pending_applied'; filename=$Name; operation_id=$OperationId; before_sha256=$ExpectedBefore; after_sha256=$ExpectedAfter; business_file_changed=$false}
            }
            Assert-LocalSignature $ApprovedDigest $ApprovalExpiresUtc $ApprovalSignature $TrustedApprovalKey
            $reconcileRecord = Get-TransactionRecord $directory.FullName $Name $OperationId $Action $ExpectedBefore $ExpectedAfter
            Write-TransactionRecord $txn 'reconcile-intent.txt' $reconcileRecord
            # Recheck exact bytes before recording the already-applied commit.
            # If this phase itself is interrupted, leave the marker and HOLD.
            Assert-LocalSnapshot $txn 'original.txt' $ExpectedBefore
            if ($originalAction -ceq 'modify') {
                Assert-LocalSnapshot $directory.FullName $Name $ExpectedAfter
            } else { Assert-Absent $target }
            Write-TransactionRecord $txn 'committed.txt' $record
            return [ordered]@{ok=$true; action=$Action; state='reconciled'; filename=$Name; operation_id=$OperationId; before_sha256=$ExpectedBefore; after_sha256=$ExpectedAfter; business_file_changed=$false}
        } else {
            # Recovery is a distinct, explicitly approved operation. Never overwrite
            # a newly recreated name or automatically replay a failed transaction.
            $pins.Add([Aimb.NativeReadHandleV2]::PinDirectory($txn))
            $originalAction = if ($Action -ceq 'restore-modify') { 'modify' } else { 'remove' }
            $record = Get-TransactionRecord $directory.FullName $Name $OperationId $originalAction $ExpectedAfter $ExpectedBefore
            Assert-TransactionRecord $txn 'intent.txt' $record
            Assert-TransactionRecord $txn 'committed.txt' $record
            Assert-Absent (Join-Path $txn 'restore-intent.txt')
            Assert-Absent (Join-Path $txn 'restored.txt')
            Assert-LocalSnapshot $txn 'original.txt' $ExpectedAfter
            $restoreRecord = Get-TransactionRecord $directory.FullName $Name $OperationId $Action $ExpectedBefore $ExpectedAfter
            if ($Action -ceq 'restore-modify') {
                $displaced = Join-Path $txn 'displaced.txt'
                Assert-Absent $displaced
                Assert-LocalSnapshot $directory.FullName $Name $ExpectedBefore
                Write-TransactionRecord $txn 'restore-intent.txt' $restoreRecord
                [IO.File]::Replace($backup,$target,$displaced,$false)
                Assert-LocalSnapshot $txn 'displaced.txt' $ExpectedBefore
            } else {
                Assert-Absent $target
                Write-TransactionRecord $txn 'restore-intent.txt' $restoreRecord
                [IO.File]::Move($backup,$target)
            }
            Assert-LocalSnapshot $directory.FullName $Name $ExpectedAfter
            Write-TransactionRecord $txn 'restored.txt' $restoreRecord
        }
        [ordered]@{ok=$true; action=$Action; filename=$Name; operation_id=$OperationId; before_sha256=$ExpectedBefore; after_sha256=$ExpectedAfter}
    } finally {
        # On any ambiguous error leave transaction artifacts for inspection.
        if ($null -ne $lock) { $lock.Dispose() }
        for ($i=$pins.Count-1; $i -ge 0; $i--) { $pins[$i].Dispose() }
    }
}
Export-ModuleMember -Function Invoke-AimbLocalTextChange
