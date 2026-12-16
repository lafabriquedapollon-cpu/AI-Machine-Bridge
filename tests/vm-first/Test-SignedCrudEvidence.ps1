$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows') { throw 'hosted Windows fixture only' }
Import-Module (Join-Path $PWD 'src/AimbWorkspaceDispatch.psm1') -ErrorAction Stop
Import-Module (Join-Path $PWD 'src/AimbWorkspaceMutation.psm1') -ErrorAction Stop
$root = $env:AIMB_LAB_RECEIPT_ROOT
if ([string]::IsNullOrEmpty($root) -or -not [IO.Directory]::Exists($root) -or [IO.Path]::GetDirectoryName($root) -cne [IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\') -or [IO.Path]::GetFileName($root) -cnotmatch '^aimb-proof-[A-Za-z0-9]+
[void][IO.Directory]::CreateDirectory($root)
$name='note.txt'
$target=Join-Path $root $name
$neighbor=Join-Path $root 'neighbor.txt'
$utf8=[Text.UTF8Encoding]::new($false,$true)
$signer=[Security.Cryptography.RSA]::Create(2048)
$key=[Security.Cryptography.RSA]::Create()
$key.ImportParameters($signer.ExportParameters($false))
function HashText([string]$v) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($v))).ToLowerInvariant() }
$receiptSigner=[Security.Cryptography.RSA]::Create()
$receiptSigner.FromXmlString($env:AIMB_LAB_RECEIPT_KEY)
$port=0
if (-not [int]::TryParse($env:AIMB_LAB_RECEIPT_PORT,[ref]$port) -or $port -lt 1024 -or $port -gt 65535) { throw 'fixture_port_invalid' }
$script:seq=0
function Check([bool]$ok,[string]$label) {
  if (-not $ok) { throw $label }
  $body=ConvertTo-Json -InputObject ([ordered]@{schema='aimb-lab-receipt/v1';seq=$script:seq;label=$label;ok=$true}) -Compress
  $ts=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString([Globalization.CultureInfo]::InvariantCulture)
  $nonce=[guid]::NewGuid().ToString('N')
  $sig=$receiptSigner.SignData($utf8.GetBytes($ts+[char]10+$nonce+[char]10+$body),[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
  $headers=@{'X-Bridge-Timestamp'=$ts;'X-Bridge-Nonce'=$nonce;'X-Bridge-Signature'=[Convert]::ToBase64String($sig).TrimEnd('=').Replace('+','-').Replace('/','_')}
  $uri='http://127.0.0.1:'+$port+'/fixture/evidence'
  if ($script:seq -eq 0) {
    $bad=Invoke-WebRequest -Uri $uri -Method Post -ContentType 'application/json' -Headers $headers -Body $utf8.GetBytes($body+' ') -SkipHttpErrorCheck -TimeoutSec 8
    if ([int]$bad.StatusCode -ne 401) { throw 'tamper_not_refused' }
  }
  $ack=Invoke-WebRequest -Uri $uri -Method Post -ContentType 'application/json' -Headers $headers -Body $utf8.GetBytes($body) -SkipHttpErrorCheck -TimeoutSec 8
  if ([int]$ack.StatusCode -ne 200) { throw 'receipt_not_accepted' }
  $a=ConvertFrom-Json $ack.Content
  if ($a.received -isnot [bool] -or -not $a.received -or $a.seq -ne $script:seq) { throw 'ack_mismatch' }
  if ($script:seq -eq 0) {
    $again=Invoke-WebRequest -Uri $uri -Method Post -ContentType 'application/json' -Headers $headers -Body $utf8.GetBytes($body) -SkipHttpErrorCheck -TimeoutSec 8
    if ([int]$again.StatusCode -ne 409) { throw 'replay_not_refused' }
  }
  $script:seq++
  Write-Output "PASS: $label"
}
function Local($job) { Invoke-AimbWorkspaceLocal -TrustedRoot $root -Job ([pscustomobject]$job) }
function ReadNote { Local @{action='read_workspace_text';filename=$name} }
function Change($id,$action,$before,$after,$text) {
  $digest=HashText (@('aimb-local-v1',$root,$name,$id,$action,$before,$after) -join [char]10)
  $exp=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+120
  $msg=@('aimb-local-signature-v1',$digest,$exp.ToString([Globalization.CultureInfo]::InvariantCulture)) -join [char]10
  $sig=$signer.SignData($utf8.GetBytes($msg),[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
  $p=@{Root=$root;Name=$name;OperationId=$id;Action=$action;ExpectedBefore=$before;ExpectedAfter=$after;ApprovedDigest=$digest;ApprovalExpiresUtc=$exp;ApprovalSignature=$sig;TrustedApprovalKey=$key}
  if ($action -ceq 'modify') {$p.NewText=$text}
  Invoke-AimbLocalTextChange @p
}
try {
  $one='AIMB lab original'
  $two='AIMB lab modified'
  $h1=HashText $one
  $h2=HashText $two
  [IO.File]::WriteAllText($neighbor,'invariant',$utf8)
  $nh=(Get-FileHash -LiteralPath $neighbor).Hash
  $r=Local @{action='read_workspace_text';filename='neighbor.txt'}
  Check ($r.ok -and $r.content -ceq 'invariant') 'POC1 local read'
  $job=@{action='create_workspace_text';filename=$name;content_text=$one;content_sha256=(HashText ($name+[char]10+$one))}
  $r=Local $job
  $read=ReadNote
  Check ($r.ok -and $r.created -and $read.ok -and $read.file_sha256 -ceq $h1) 'POC2 exclusive create and independent readback'
  $r=Local $job
  Check (-not $r.ok -and $r.error -ceq 'already_exists') 'overwrite refused'
  $id=[guid]::NewGuid().ToString()
  $r=Change $id 'modify' $h1 $h2 $two
  $read=ReadNote
  Check ($r.ok -and $read.ok -and $read.file_sha256 -ceq $h2) 'POC3 signed local modification'
  $r=Change $id 'restore-modify' $h2 $h1 ''
  $read=ReadNote
  Check ($r.ok -and $read.ok -and $read.file_sha256 -ceq $h1) 'POC3 exact restore'
  $id2=[guid]::NewGuid().ToString()
  $r=Change $id2 'remove' $h1 'absent' ''
  $read=ReadNote
  Check ($r.ok -and -not $read.ok -and $read.error -ceq 'not_found' -and -not [IO.File]::Exists($target)) 'POC4 reversible removal and absence'
  $r=Change $id2 'restore-remove' 'absent' $h1 ''
  $read=ReadNote
  Check ($r.ok -and $read.ok -and $read.file_sha256 -ceq $h1) 'POC4 exact restore'
  $r=Local @{action='delete_workspace_text';filename=$name}
  Check (-not $r.ok -and $r.error -ceq 'not_allowed') 'existing dispatcher remains closed to deletion'
  Check ((Get-FileHash -LiteralPath $neighbor).Hash -ceq $nh) 'neighbor unchanged'
  Write-Output 'VM_LOCAL_CRUD 4/4 PASS; local fixture only; no MCP transport or official POC admission'
} finally {
  $key.Dispose()
  $signer.Dispose()
  $receiptSigner.Dispose()
  # Parent peer owns cleanup after independent evidence verification.
}
) { throw 'fixture_root_invalid' }
[void][IO.Directory]::CreateDirectory($root)
$name='note.txt'
$target=Join-Path $root $name
$neighbor=Join-Path $root 'neighbor.txt'
$utf8=[Text.UTF8Encoding]::new($false,$true)
$signer=[Security.Cryptography.RSA]::Create(2048)
$key=[Security.Cryptography.RSA]::Create()
$key.ImportParameters($signer.ExportParameters($false))
function HashText([string]$v) { [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($utf8.GetBytes($v))).ToLowerInvariant() }
function Check([bool]$ok,[string]$label) { if (-not $ok) { throw $label }; Write-Output "PASS: $label" }
function Local($job) { Invoke-AimbWorkspaceLocal -TrustedRoot $root -Job ([pscustomobject]$job) }
function ReadNote { Local @{action='read_workspace_text';filename=$name} }
function Change($id,$action,$before,$after,$text) {
  $digest=HashText (@('aimb-local-v1',$root,$name,$id,$action,$before,$after) -join [char]10)
  $exp=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds()+120
  $msg=@('aimb-local-signature-v1',$digest,$exp.ToString([Globalization.CultureInfo]::InvariantCulture)) -join [char]10
  $sig=$signer.SignData($utf8.GetBytes($msg),[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)
  $p=@{Root=$root;Name=$name;OperationId=$id;Action=$action;ExpectedBefore=$before;ExpectedAfter=$after;ApprovedDigest=$digest;ApprovalExpiresUtc=$exp;ApprovalSignature=$sig;TrustedApprovalKey=$key}
  if ($action -ceq 'modify') {$p.NewText=$text}
  Invoke-AimbLocalTextChange @p
}
try {
  $one='AIMB lab original'
  $two='AIMB lab modified'
  $h1=HashText $one
  $h2=HashText $two
  [IO.File]::WriteAllText($neighbor,'invariant',$utf8)
  $nh=(Get-FileHash -LiteralPath $neighbor).Hash
  $r=Local @{action='read_workspace_text';filename='neighbor.txt'}
  Check ($r.ok -and $r.content -ceq 'invariant') 'POC1 local read'
  $job=@{action='create_workspace_text';filename=$name;content_text=$one;content_sha256=(HashText ($name+[char]10+$one))}
  $r=Local $job
  $read=ReadNote
  Check ($r.ok -and $r.created -and $read.ok -and $read.file_sha256 -ceq $h1) 'POC2 exclusive create and independent readback'
  $r=Local $job
  Check (-not $r.ok -and $r.error -ceq 'already_exists') 'overwrite refused'
  $id=[guid]::NewGuid().ToString()
  $r=Change $id 'modify' $h1 $h2 $two
  $read=ReadNote
  Check ($r.ok -and $read.ok -and $read.file_sha256 -ceq $h2) 'POC3 signed local modification'
  $r=Change $id 'restore-modify' $h2 $h1 ''
  $read=ReadNote
  Check ($r.ok -and $read.ok -and $read.file_sha256 -ceq $h1) 'POC3 exact restore'
  $id2=[guid]::NewGuid().ToString()
  $r=Change $id2 'remove' $h1 'absent' ''
  $read=ReadNote
  Check ($r.ok -and -not $read.ok -and $read.error -ceq 'not_found' -and -not [IO.File]::Exists($target)) 'POC4 reversible removal and absence'
  $r=Change $id2 'restore-remove' 'absent' $h1 ''
  $read=ReadNote
  Check ($r.ok -and $read.ok -and $read.file_sha256 -ceq $h1) 'POC4 exact restore'
  $r=Local @{action='delete_workspace_text';filename=$name}
  Check (-not $r.ok -and $r.error -ceq 'not_allowed') 'existing dispatcher remains closed to deletion'
  Check ((Get-FileHash -LiteralPath $neighbor).Hash -ceq $nh) 'neighbor unchanged'
  Write-Output 'VM_LOCAL_CRUD 4/4 PASS; local fixture only; no MCP transport or official POC admission'
} finally {
  $key.Dispose()
  $signer.Dispose()
  Remove-Item -LiteralPath $root -Recurse -Force
}
