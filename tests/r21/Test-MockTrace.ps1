# Offline mock harness only. Run in an isolated Windows VM, with no production config.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$spec=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'review.json') -Raw | ConvertFrom-Json
$blockPath=Join-Path $PSScriptRoot 'workspace-review-block.ps1'
$tokens=$null;$parseErrors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile($blockPath,[ref]$tokens,[ref]$parseErrors)
if($parseErrors.Count -ne 0){throw 'block_parse_failed'}
$source=Get-Content -LiteralPath $blockPath -Raw
$block=[scriptblock]::Create($source)
$root=$PSScriptRoot;$workspace='synthetic-only';$config=[pscustomobject]@{device_id='mock-device'}
$id='12345678-1234-1234-1234-123456789abc'
function Import-Module { [CmdletBinding()]param([string]$Name) if([IO.Path]::GetFileName($Name) -cne 'AimbWorkspaceCycle.psm1'){throw 'unexpected_import'} }
function Post-Signed($purpose,$body){
    $script:calls.Add($purpose)
    if($purpose -ceq 'poll'){ if($script:scenario -ceq 'poll_error'){throw 'mock_poll_failure'};return $script:poll }
    if($purpose -cne 'result'){throw 'unexpected_purpose'}
    $script:sent=$body
    if($script:scenario -ceq 'result_error'){throw 'mock_result_failure'}
    return $script:ack
}
function Invoke-AimbWorkspaceCycle { [CmdletBinding()]param($TrustedRoot,$TrustedDeviceId,$PollResponse)
    $script:calls.Add('cycle')
    if($TrustedRoot -cne 'synthetic-only' -or $TrustedDeviceId -cne 'mock-device'){throw 'unexpected_config'}
    if($script:scenario -in @('process_error','invalid_id_error')){throw 'mock_cycle_failure'}
    if($script:scenario -ceq 'idle'){return @{state='idle'}}
    if($script:scenario -ceq 'blocked'){return @{state='blocked'}}
    return @{state='result_ready';reply=[ordered]@{job_id=$id;action='read_workspace_text';result=@{ok=$true}}}
}
function Get-AimbWorkspaceAckState {param($Ack) if($Ack.received -is [bool] -and $Ack.received){return 'ack_received'};return 'ack_missing'}
function Write-AimbTrace([string]$channel,[string]$phase,[string]$event,[string]$jobId='', [System.Exception]$failure=$null,[string]$action='',[string]$resultOk=''){
    $script:traces.Add([pscustomobject]@{channel=$channel;phase=$phase;event=$event;job=$jobId})
}
function Check([bool]$Condition,[string]$Label){if(-not $Condition){throw ('FAIL: '+$Label)};Write-Output ('PASS: '+$Label)}
function Run-Scenario([string]$Name){
    $script:scenario=$Name;$script:calls=New-Object 'System.Collections.Generic.List[string]';$script:traces=New-Object 'System.Collections.Generic.List[object]';$script:sent=$null
    $script:poll=[pscustomobject]@{command=[pscustomobject]@{id=$id;action='read_workspace_text'}}
    $script:ack=[pscustomobject]@{received=$true}
    switch($Name){
      'invalid_id_error' {$script:poll.command.id='invalid'}
      'idle' {$script:poll.command=$null}
      'blocked' {$script:poll.command.action='not_admitted'}
      'non_object' {$script:poll='not-an-object'}
      'false_ack' {$script:ack.received=$false}
      'string_ack' {$script:ack.received='true'}
    }
    & $block
}
Run-Scenario 'success'
Check (($calls -join ',') -ceq 'poll,cycle,result' -and $sent.job_id -ceq $id -and $traces.Count -eq 2 -and $traces[0].event -ceq 'accepted' -and $traces[1].event -ceq 'ack_received' -and $traces[1].job -ceq $id) 'success correlation and call order'
Run-Scenario 'process_error'
Check (($calls -join ',') -ceq 'poll,cycle' -and $traces.Count -eq 1 -and $traces[0].phase -ceq 'process' -and $traces[0].event -ceq 'error' -and $traces[0].job -ceq $id) 'process exception retains job ID'
Run-Scenario 'invalid_id_error'
Check ($traces.Count -eq 1 -and $traces[0].event -ceq 'error' -and $traces[0].job -ceq '' -and $null -eq $sent) 'invalid ID is not recorded as correlated'
Run-Scenario 'result_error'
Check ($traces.Count -eq 2 -and $traces[1].event -ceq 'error' -and $traces[1].phase -ceq 'result' -and $traces[1].job -ceq $id) 'result exception retains job ID'
Run-Scenario 'poll_error'
Check (($calls -join ',') -ceq 'poll' -and $traces.Count -eq 1 -and $traces[0].phase -ceq 'poll' -and $traces[0].job -ceq '') 'poll exception has no fabricated ID'
Run-Scenario 'idle'
Check ($traces.Count -eq 1 -and $traces[0].event -ceq 'idle' -and $null -eq $sent) 'idle produces no result'
Run-Scenario 'blocked'
Check ($traces.Count -eq 1 -and $traces[0].event -ceq 'blocked' -and $null -eq $sent) 'blocked produces no result'
Run-Scenario 'non_object'
Check (($calls -join ',') -ceq 'poll' -and $traces.Count -eq 1 -and $traces[0].event -ceq 'blocked') 'non-object poll blocked before cycle'
Run-Scenario 'false_ack'
Check ($traces.Count -eq 2 -and $traces[1].event -ceq 'ack_missing') 'false ACK not accepted'
Run-Scenario 'string_ack'
Check ($traces.Count -eq 2 -and $traces[1].event -ceq 'ack_missing') 'string ACK not accepted'
Write-Output '10/10 mock trace scenarios PASS (mock transport and cycle only)'
