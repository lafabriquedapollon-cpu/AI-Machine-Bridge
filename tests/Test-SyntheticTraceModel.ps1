# Synthetic-only trace contract. No agent import, network, file operation or secret.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$script:checks=0
$fixtureId='12345678-1234-1234-1234-123456789abc'
function Assert-Test([bool]$Condition,[string]$Name) {
    if(-not $Condition){throw ('FAIL: '+$Name)}
    $script:checks++
    Write-Output ('PASS: '+$Name)
}
function Invoke-SyntheticFixture([string]$Scenario) {
    $phase='poll'
    $correlation=''
    $events=New-Object 'System.Collections.Generic.List[object]'
    $calls=New-Object 'System.Collections.Generic.List[string]'
    $sent=$null
    try {
        $calls.Add('poll')
        if($Scenario -ceq 'poll_error'){throw 'fixture_poll_failure'}
        if($Scenario -ceq 'non_object'){
            $events.Add([pscustomobject]@{phase='poll';event='blocked';job='' })
        } else {
            $candidate=if($Scenario -ceq 'invalid_id_error'){'invalid'}else{$fixtureId}
            if($Scenario -cnotin @('idle','blocked') -and $candidate -cmatch '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'){
                $correlation=$candidate
            }
            $phase='process'
            $calls.Add('cycle')
            if($Scenario -cin @('process_error','invalid_id_error')){throw 'fixture_process_failure'}
            if($Scenario -cin @('idle','blocked')){
                $events.Add([pscustomobject]@{phase='poll';event=$Scenario;job='' })
            } else {
                $events.Add([pscustomobject]@{phase='poll';event='accepted';job=$correlation})
                $phase='result'
                $calls.Add('result')
                $sent=$correlation
                if($Scenario -ceq 'result_error'){throw 'fixture_result_failure'}
                $ack=$true
                if($Scenario -ceq 'false_ack'){$ack=$false}
                if($Scenario -ceq 'string_ack'){$ack='true'}
                $ackEvent=if($ack -is [bool] -and $ack){'ack_received'}else{'ack_missing'}
                $events.Add([pscustomobject]@{phase='result';event=$ackEvent;job=$correlation})
            }
        }
    } catch {
        $events.Add([pscustomobject]@{phase=$phase;event='error';job=$correlation})
    }
    [pscustomobject]@{calls=($calls -join ',');events=$events.ToArray();sent=$sent}
}
$r=Invoke-SyntheticFixture 'success'
Assert-Test ($r.calls -ceq 'poll,cycle,result' -and $r.sent -ceq $fixtureId -and $r.events.Count -eq 2 -and $r.events[0].event -ceq 'accepted' -and $r.events[1].event -ceq 'ack_received' -and $r.events[1].job -ceq $fixtureId) 'synthetic success correlation and call order'
$r=Invoke-SyntheticFixture 'process_error'
Assert-Test ($r.calls -ceq 'poll,cycle' -and $r.events.Count -eq 1 -and $r.events[0].phase -ceq 'process' -and $r.events[0].event -ceq 'error' -and $r.events[0].job -ceq $fixtureId) 'synthetic process failure preserves correlation'
$r=Invoke-SyntheticFixture 'invalid_id_error'
Assert-Test ($r.events.Count -eq 1 -and $r.events[0].event -ceq 'error' -and $r.events[0].job -ceq '' -and $null -eq $r.sent) 'synthetic invalid identifier not correlated'
$r=Invoke-SyntheticFixture 'result_error'
Assert-Test ($r.events.Count -eq 2 -and $r.events[1].event -ceq 'error' -and $r.events[1].phase -ceq 'result' -and $r.events[1].job -ceq $fixtureId) 'synthetic result failure preserves correlation'
$r=Invoke-SyntheticFixture 'poll_error'
Assert-Test ($r.calls -ceq 'poll' -and $r.events.Count -eq 1 -and $r.events[0].phase -ceq 'poll' -and $r.events[0].job -ceq '') 'synthetic poll failure has no fabricated identifier'
$r=Invoke-SyntheticFixture 'idle'
Assert-Test ($r.events.Count -eq 1 -and $r.events[0].event -ceq 'idle' -and $null -eq $r.sent) 'synthetic idle sends no result'
$r=Invoke-SyntheticFixture 'blocked'
Assert-Test ($r.events.Count -eq 1 -and $r.events[0].event -ceq 'blocked' -and $null -eq $r.sent) 'synthetic blocked sends no result'
$r=Invoke-SyntheticFixture 'non_object'
Assert-Test ($r.calls -ceq 'poll' -and $r.events.Count -eq 1 -and $r.events[0].event -ceq 'blocked') 'synthetic malformed poll blocked'
$r=Invoke-SyntheticFixture 'false_ack'
Assert-Test ($r.events.Count -eq 2 -and $r.events[1].event -ceq 'ack_missing') 'synthetic false ACK refused'
$r=Invoke-SyntheticFixture 'string_ack'
Assert-Test ($r.events.Count -eq 2 -and $r.events[1].event -ceq 'ack_missing') 'synthetic string ACK refused'
if($script:checks -ne 10){throw 'assertion count mismatch'}
Write-Output '10/10 PASS: independent synthetic trace model; NOT private integration qualification'
