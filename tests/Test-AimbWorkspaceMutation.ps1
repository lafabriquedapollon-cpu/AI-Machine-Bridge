$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot '../src/AimbWorkspaceMutation.psm1') -Force
$root = Join-Path $env:RUNNER_TEMP ('aimb-mutation-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$target = Join-Path $root 'note.txt'
$neighbor = Join-Path $root 'neighbor.txt'
$utf8 = New-Object Text.UTF8Encoding($false,$true)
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
    $r=RunChange $id1 'modify' $h1 $h2 (Approve $id1 'modify' $h1 $h2) $two
    Assert-True ($r.ok -and $r.after_sha256 -ceq $h2 -and [IO.File]::ReadAllText($target,$utf8) -ceq $two) 'actual modification'
    Assert-True ((Get-FileHash -LiteralPath (Join-Path $txn1 'original.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1) 'exact original backup'
    Assert-Refused { RunChange $id1 'modify' $h1 $h2 (Approve $id1 'modify' $h1 $h2) $two } 'destination_exists' 'duplicate transaction refused'
    $r=RunChange $id1 'restore-modify' $h2 $h1 (Approve $id1 'restore-modify' $h2 $h1) ''
    Assert-True ($r.ok -and (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1) 'explicit restore after modification'
    Assert-True ((Get-FileHash -LiteralPath (Join-Path $txn1 'displaced.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h2) 'displaced version retained'
    $r=RunChange $id2 'remove' $h1 'absent' (Approve $id2 'remove' $h1 'absent') ''
    Assert-True ($r.ok -and -not [IO.File]::Exists($target) -and (Get-FileHash -LiteralPath (Join-Path $txn2 'original.txt') -Algorithm SHA256).Hash.ToLowerInvariant() -ceq $h1) 'actual reversible removal'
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
    Write-Output '15/15 PASS: local mutation and recovery component; not remote AIMB authorization'
} finally {
    # Only known synthetic paths in this job. Preserve evidence on failure in logs.
    foreach ($p in @($target,$neighbor,(Join-Path $root '.aimb-local-mutation.lock'))) {
        if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) }
    }
    foreach ($d in @($txn1,$txn2,$txn3)) {
        if ([IO.Directory]::Exists($d)) {
            foreach ($name in @('original.txt','stage.txt','displaced.txt')) {
                $p=Join-Path $d $name
                if ([IO.File]::Exists($p)) { [IO.File]::Delete($p) }
            }
            [IO.Directory]::Delete($d,$false)
        }
    }
    [IO.Directory]::Delete($root,$false)
}
