$tracePhase='poll';$traceJob=''
try {
   Import-Module -Name (Join-Path $root 'AimbWorkspaceCycle.psm1') -ErrorAction Stop
   $x=Post-Signed 'poll' ([ordered]@{device_id=$config.device_id;purpose='poll';agent_version='0.5.0'})
   if($x -isnot [pscustomobject]){Write-AimbTrace 'workspace' 'poll' 'blocked'}
   else {
    # Diagnostic only: never authorize or dispatch using these values.
    $cp=@($x.PSObject.Properties | Where-Object {$_.Name -ceq 'command'})
    if($cp.Count -eq 1 -and $cp[0].Value -is [pscustomobject]){
      $jp=$cp[0].Value
      $ip=@($jp.PSObject.Properties | Where-Object {$_.Name -ceq 'id'})
      $ap=@($jp.PSObject.Properties | Where-Object {$_.Name -ceq 'action'})
      if($ip.Count -eq 1 -and $ip[0].Value -is [string] -and $ip[0].Value -cmatch '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' -and $ap.Count -eq 1 -and $ap[0].Value -is [string] -and $ap[0].Value -cin @('list_workspace_files','read_workspace_text','create_workspace_text')){
        $traceJob=$ip[0].Value
      }
    }
    $tracePhase='process'
    $cycle=Invoke-AimbWorkspaceCycle -TrustedRoot $workspace -TrustedDeviceId $config.device_id -PollResponse $x
    if($cycle.state -ceq 'result_ready'){
      $reply=$cycle.reply
      $traceJob=[string]$reply.job_id
      # Accepted means the local cycle returned a result, not remote ACK.
      Write-AimbTrace 'workspace' 'poll' 'accepted' $traceJob -action ([string]$reply.action)
      $tracePhase='result'
      $ack=Post-Signed 'result' $reply
      $ackState=Get-AimbWorkspaceAckState -Ack $ack
      Write-AimbTrace 'workspace' 'result' $ackState $traceJob -action ([string]$reply.action) -resultOk ([string]$reply.result.ok)
    }elseif($cycle.state -ceq 'idle'){Write-AimbTrace 'workspace' 'poll' 'idle'}
    else{Write-AimbTrace 'workspace' 'poll' 'blocked'}
   }
 }catch{Write-AimbTrace 'workspace' $tracePhase 'error' $traceJob $_.Exception}
