$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot '../src/AimbWorkspaceCycle.psm1') -Force
$root=Join-Path $env:RUNNER_TEMP ('aimb-cycle-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$target=Join-Path $root 'note.txt'
$device='ci-synthetic-device'
$id='ab123456-1234-1234-1234-123456789abc'
$utf8=New-Object Text.UTF8Encoding($false,$true)
$script:checks=0
function Assert-True([bool]$Ok,[string]$Label) {
    if (-not $Ok) { throw ('Assertion failed: '+$Label) }
    $script:checks++
    Write-Output ('PASS: '+$Label)
}
function Cycle($Envelope) {
    $json=ConvertTo-Json -InputObject $Envelope -Compress -Depth 12
    $parsed=ConvertFrom-Json -InputObject $json -ErrorAction Stop
    $r=Invoke-AimbWorkspaceCycle -TrustedRoot $root -TrustedDeviceId $device -PollResponse $parsed
    ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $r -Compress -Depth 12) -ErrorAction Stop
}
function Hash([string]$Text) {
    $s=[Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($s.ComputeHash($utf8.GetBytes($Text))).Replace('-','').ToLowerInvariant() }
    finally { $s.Dispose() }
}
try {
    $r=Cycle @{command=$null}
    Assert-True ($r.state -ceq 'idle' -and $null -eq $r.reply) 'null command is idle'
    $r=Cycle @{unexpected=$null}
    Assert-True ($r.state -ceq 'blocked' -and $null -eq $r.reply) 'missing command blocked'
    $r=Cycle @{command=@(@{id=$id;action='list_workspace_files'})}
    Assert-True ($r.state -ceq 'blocked' -and $null -eq $r.reply) 'command array blocked'
    $r=Cycle @{command=@{id='not-a-uuid';action='list_workspace_files'}}
    Assert-True ($r.state -ceq 'blocked' -and $null -eq $r.reply) 'invalid correlation blocked'
    foreach ($a in @('modify_workspace_text','delete_workspace_text','run_command','list_project_files')) {
        $r=Cycle @{command=@{id=$id;action=$a;filename='note.txt'}}
        Assert-True ($r.state -ceq 'blocked' -and $null -eq $r.reply) ('unadmitted action '+$a)
    }
    $r=Cycle @{command=@{id=$id;action='list_workspace_files';root='C:\'}}
    Assert-True ($r.state -ceq 'blocked' -and $null -eq $r.reply) 'remote root override blocked'
    $r=Cycle @{command=@{id=$id;action='list_workspace_files';device_id='different-device'}}
    Assert-True ($r.state -ceq 'blocked' -and $null -eq $r.reply) 'remote device override blocked'
    $r=Cycle @{command=@{id=$id;action='list_workspace_files';filename=$null;content_text=$null;content_sha256=$null}}
    Assert-True ($r.state -ceq 'result_ready' -and $r.reply.result.ok -and $r.reply.result.files.Count -eq 0 -and (@($r.reply.result.PSObject.Properties.Name | Sort-Object) -join ',') -ceq 'files,ok,truncated') 'list accepts null unused fields and exact wire shape'
    Assert-True ($r.reply.device_id -ceq $device -and $r.reply.job_id -ceq $id -and $r.reply.action -ceq 'list_workspace_files' -and $r.reply.purpose -ceq 'result' -and $r.reply.agent_version -ceq '0.5.0') 'exact reply correlation'
    $text='cycle '+[char]0x00e9
    $h=Hash ('note.txt'+[char]10+$text)
    $create=@{command=@{id=$id;action='create_workspace_text';filename='note.txt';content_text=$text;content_sha256=$h}}
    $r=Cycle $create
    Assert-True ($r.state -ceq 'result_ready' -and $r.reply.result.ok -and $r.reply.result.created -and $r.reply.result.sha256 -ceq $h -and (@($r.reply.result.PSObject.Properties.Name | Sort-Object) -join ',') -ceq 'created,filename,ok,sha256,size_bytes' -and [IO.File]::ReadAllText($target,$utf8) -ceq $text) 'create via JSON cycle'
    $r=Cycle $create
    Assert-True ($r.state -ceq 'result_ready' -and -not $r.reply.result.ok -and $r.reply.result.error -ceq 'already_exists') 'duplicate create returns business refusal'
    $readId='cd123456-1234-1234-1234-123456789abc'
    $r=Cycle @{command=@{id=$readId;action='read_workspace_text';filename='note.txt'}}
    Assert-True ($r.reply.job_id -ceq $readId -and $r.reply.result.ok -and $r.reply.result.content -ceq $text -and $r.reply.result.filename -ceq 'note.txt' -and $r.reply.result.size_bytes -eq $utf8.GetByteCount($text) -and (@($r.reply.result.PSObject.Properties.Name | Sort-Object) -join ',') -ceq 'content,filename,ok,size_bytes') 'read via JSON cycle uses exact legacy wire fields'
    $r=Cycle @{command=@{id=$readId;action='read_workspace_text';filename='missing.txt'}}
    Assert-True ($r.state -ceq 'result_ready' -and -not $r.reply.result.ok -and $r.reply.result.error -ceq 'not_found' -and (@($r.reply.result.PSObject.Properties.Name | Sort-Object) -join ',') -ceq 'error,ok') 'business failure retains exact result envelope'
    Assert-True ((Get-AimbWorkspaceAckState ([pscustomobject]@{received=$true})) -ceq 'ack_received') 'boolean acknowledgement accepted'
    Assert-True ((Get-AimbWorkspaceAckState ([pscustomobject]@{received=$false})) -ceq 'ack_missing') 'false acknowledgement missing'
    Assert-True ((Get-AimbWorkspaceAckState ([pscustomobject]@{received='true'})) -ceq 'ack_missing') 'string acknowledgement refused'
    Assert-True ((Get-AimbWorkspaceAckState $null) -ceq 'ack_missing') 'null acknowledgement missing'
    Assert-True ([IO.File]::ReadAllText($target,$utf8) -ceq $text) 'final contents unchanged by refused actions'
    # The real server limits the full UTF-8 JSON body to 14,000 bytes.
    $plain='a'*8192
    [IO.File]::WriteAllText($target,$plain,$utf8)
    $r=Cycle @{command=@{id=$readId;action='read_workspace_text';filename='note.txt'}}
    Assert-True ($r.reply.result.ok -and $r.reply.result.content -ceq $plain -and $r.reply.result.size_bytes -eq 8192) 'plain 8192-byte read still fits wire limit'
    $escaped='"'*8192
    [IO.File]::WriteAllText($target,$escaped,$utf8)
    $rawReply=[ordered]@{device_id=$device;purpose='result';agent_version='0.5.0';job_id=$readId;action='read_workspace_text';result=[ordered]@{ok=$true;filename='note.txt';content=$escaped;size_bytes=8192}}
    Assert-True ($utf8.GetByteCount((ConvertTo-Json -InputObject $rawReply -Compress -Depth 12)) -gt 14000) 'valid local UTF8 snapshot exceeds wire budget after JSON escaping'
    $r=Cycle @{command=@{id=$readId;action='read_workspace_text';filename='note.txt'}}
    Assert-True ($r.state -ceq 'result_ready' -and $r.reply.job_id -ceq $readId -and $r.reply.result.ok -eq $false -and $r.reply.result.error -ceq 'too_large' -and (@($r.reply.result.PSObject.Properties.Name | Sort-Object) -join ',') -ceq 'error,ok' -and $utf8.GetByteCount((ConvertTo-Json -InputObject $r.reply -Compress -Depth 12)) -le 14000 -and [IO.File]::ReadAllText($target,$utf8) -ceq $escaped) 'oversized serialized read returns correlated admitted refusal without changing source'
    if ($script:checks -ne 24) { throw ('unexpected assertion count '+$script:checks) }
    Write-Output '24/24 PASS: local agent envelope cycle; no network transport or new admission'
} finally {
    if ([IO.File]::Exists($target)) { [IO.File]::Delete($target) }
    [IO.Directory]::Delete($root,$false)
}
