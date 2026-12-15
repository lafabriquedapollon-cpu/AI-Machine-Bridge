# Exact R2.1 block + real local cycle/dispatcher; transport and trace sink are mocks.
# Only a unique synthetic Windows runner directory; never start an agent or use network.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../src'))
$blockPath=Join-Path $PSScriptRoot 'workspace-review-block.ps1'
if((Get-FileHash -LiteralPath $blockPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne '78f4b05ff9d92051ec474ea346d8bf25f392e472d14f555958e9f041bcf23d21'){throw 'block hash mismatch'}
$block=[scriptblock]::Create([IO.File]::ReadAllText($blockPath))
$workspace=Join-Path $env:RUNNER_TEMP ('aimb-r21-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($workspace)
$config=[pscustomobject]@{device_id='ci-r21-synthetic'}
$id='12345678-1234-1234-1234-123456789abc'
$target=Join-Path $workspace 'note.txt'
$utf8=New-Object Text.UTF8Encoding($false,$true)
$script:checks=0
function Check([bool]$Condition,[string]$Label){
    if(-not $Condition){throw ('FAIL: '+$Label)}
    $script:checks++
    Write-Output ('PASS: '+$Label)
}
function Hash([string]$Value){
    $sha=[Security.Cryptography.SHA256]::Create()
    try{[BitConverter]::ToString($sha.ComputeHash($utf8.GetBytes($Value))).Replace('-','').ToLowerInvariant()}
    finally{$sha.Dispose()}
}
function RoundTrip($Object){ConvertFrom-Json -InputObject (ConvertTo-Json -InputObject $Object -Depth 12 -Compress) -ErrorAction Stop}
function Post-Signed($Purpose,$Body){
    $script:calls.Add($Purpose)
    if($Purpose -ceq 'poll'){
        if($Body.device_id -cne $config.device_id -or $Body.purpose -cne 'poll'){throw 'invalid_mock_poll'}
        return (RoundTrip $script:envelope)
    }
    if($Purpose -cne 'result'){throw 'unexpected_mock_purpose'}
    $script:sent=RoundTrip $Body
    if($script:failResult){throw 'mock_result_failure'}
    return (RoundTrip $script:ack)
}
function Write-AimbTrace([string]$Channel,[string]$Phase,[string]$Event,[string]$JobId='', [System.Exception]$Failure=$null,[string]$Action='',[string]$ResultOk=''){
    $script:traces.Add([pscustomobject]@{phase=$Phase;event=$Event;job=$JobId;action=$Action;resultOk=$ResultOk})
}
function Run-Case($Command,$Ack=@{received=$true},[bool]$FailResult=$false){
    $script:calls=New-Object 'System.Collections.Generic.List[string]'
    $script:traces=New-Object 'System.Collections.Generic.List[object]'
    $script:sent=$null
    $script:envelope=@{command=$Command}
    $script:ack=$Ack
    $script:failResult=$FailResult
    & $block
}
try{
    $content='synthetic R2.1 note'
    $create=@{id=$id;action='create_workspace_text';filename='note.txt';content_text=$content;content_sha256=(Hash ('note.txt'+[char]10+$content))}
    Run-Case $create
    Check (($calls -join ',') -ceq 'poll,result' -and $sent.result.ok -eq $true -and [IO.File]::Exists($target) -and [IO.File]::ReadAllText($target) -ceq $content) 'exact block creates synthetic file through real cycle'
    Check ($sent.job_id -ceq $id -and $sent.device_id -ceq $config.device_id -and $sent.action -ceq 'create_workspace_text' -and $sent.purpose -ceq 'result' -and $traces.Count -eq 2 -and $traces[1].event -ceq 'ack_received') 'real result identity and ACK'
    Run-Case @{id=$id;action='read_workspace_text';filename='note.txt'}
    Check ($sent.result.ok -eq $true -and $sent.result.content -ceq $content -and $sent.result.filename -ceq 'note.txt' -and $sent.result.size_bytes -eq $utf8.GetByteCount($content) -and (@($sent.result.PSObject.Properties.Name | Sort-Object) -join ',') -ceq 'content,filename,ok,size_bytes') 'exact block reads bytes using legacy wire shape'
    Run-Case @{id=$id;action='list_workspace_files'}
    Check ($sent.result.ok -eq $true -and @($sent.result.files).Count -eq 1 -and $sent.result.files[0].name -ceq 'note.txt') 'exact block lists synthetic directory'
    Run-Case $create
    Check ($sent.result.ok -eq $false -and $sent.result.error -ceq 'already_exists' -and $traces[1].event -ceq 'ack_received' -and [IO.File]::ReadAllText($target) -ceq $content) 'duplicate create refused despite transport ACK'
    Run-Case @{id=$id;action='modify_workspace_text';filename='note.txt'}
    Check (($calls -join ',') -ceq 'poll' -and $null -eq $sent -and $traces.Count -eq 1 -and $traces[0].event -ceq 'blocked') 'non-admitted mutation blocked by real cycle'
    Run-Case @{id=$id;action='read_workspace_text';filename='note.txt';root='not-authorized'}
    Check ($null -eq $sent -and $traces[0].event -ceq 'blocked') 'remote root override blocked'
    Run-Case $null
    Check (($calls -join ',') -ceq 'poll' -and $null -eq $sent -and $traces[0].event -ceq 'idle') 'real cycle idle'
    Run-Case @{id='invalid';action='read_workspace_text';filename='note.txt'}
    Check ($null -eq $sent -and $traces[0].event -ceq 'blocked') 'invalid correlation blocked'
    Run-Case @{id=$id;action='read_workspace_text';filename='note.txt'} @{received='true'}
    Check ($sent.result.ok -eq $true -and $traces[1].event -ceq 'ack_missing') 'real ACK parser rejects string'
    Run-Case @{id=$id;action='read_workspace_text';filename='note.txt'} @{received=$true} $true
    Check ($traces.Count -eq 2 -and $traces[1].event -ceq 'error' -and $traces[1].phase -ceq 'result' -and $traces[1].job -ceq $id) 'simulated result failure preserves real job identity'
    Check ([IO.File]::ReadAllText($target) -ceq $content -and @([IO.Directory]::GetFiles($workspace)).Count -eq 1) 'synthetic inventory unchanged by rejected requests'
    if($script:checks -ne 12){throw 'assertion count mismatch'}
    Write-Output '12/12 PASS: exact R2.1 block with real local cycle and dispatcher; mock transport only'
}finally{
    if([IO.File]::Exists($target)){[IO.File]::Delete($target)}
    [IO.Directory]::Delete($workspace,$false)
}
