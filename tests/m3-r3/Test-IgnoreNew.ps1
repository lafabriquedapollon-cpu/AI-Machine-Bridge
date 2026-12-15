# Dedicated GitHub-hosted Windows VM diagnostic; temporary benign local fixture.
# No agent, credential, network, production task, or physical PC.
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows'){throw 'github_hosted_windows_only'}
$name='AIMB-VM-IgnoreNew-'+[guid]::NewGuid().ToString('N')
$registered=$false
$scheduler=$null
function Format-Result($Value){
    '0x'+([long]$Value -band 0xffffffffL).ToString('X8')
}
try{
    $action=New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'powershell.exe') -Argument '-NoProfile -NonInteractive -Command "Start-Sleep -Seconds 25"'
    $principal=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
    $settings=New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 1)
    Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Settings $settings -ErrorAction Stop | Out-Null
    $registered=$true
    $scheduler=New-Object -ComObject 'Schedule.Service'
    $scheduler.Connect()
    $fixture=$scheduler.GetFolder('\').GetTask($name)
    Start-ScheduledTask -TaskName $name -ErrorAction Stop
    $deadline=[datetime]::UtcNow.AddSeconds(12)
    do{
        $state=(Get-ScheduledTask -TaskName $name).State
        $instances=$fixture.GetInstances(0).Count
        if($state -eq 'Running' -and $instances -eq 1){break}
        Start-Sleep -Milliseconds 250
    }while([datetime]::UtcNow -lt $deadline)
    if($state -ne 'Running' -or $instances -ne 1){
        Write-Output ('TASK_FIXTURE=BLOCKED initial_state='+$state+' instances='+$instances)
    }else{
        $before=Format-Result (Get-ScheduledTaskInfo -TaskName $name).LastTaskResult
        $duplicate='accepted'
        $errorCode='none'
        try{Start-ScheduledTask -TaskName $name -ErrorAction Stop}catch{
            $duplicate='refused'
            $errorCode=Format-Result $_.Exception.HResult
        }
        Start-Sleep -Milliseconds 500
        $after=Format-Result (Get-ScheduledTaskInfo -TaskName $name).LastTaskResult
        $instances=$fixture.GetInstances(0).Count
        Write-Output ('TASK_FIXTURE initial=Running before='+$before+' duplicate='+$duplicate+' exception='+$errorCode+' last_result='+$after+' instances='+$instances)
        if($instances -ne 1){throw 'IgnoreNew failed to preserve single fixture instance'}
        Write-Output 'TASK_FIXTURE_SINGLE_INSTANCE=PASS'
        if($after -eq '0x800710E0' -or $errorCode -eq '0x800710E0'){
            Write-Output 'TASK_FIXTURE_800710E0=REPRODUCED'
        }else{
            Write-Output 'TASK_FIXTURE_800710E0=NOT_REPRODUCED'
        }
    }
}catch{
    Write-Output ('TASK_FIXTURE=BLOCKED hresult='+(Format-Result $_.Exception.HResult))
    throw
}finally{
    if($registered){
        if((Get-ScheduledTask -TaskName $name -ErrorAction Stop).State -eq 'Running'){Stop-ScheduledTask -TaskName $name -ErrorAction Stop}
        Unregister-ScheduledTask -TaskName $name -Confirm:$false -ErrorAction Stop
        if(Get-ScheduledTask -TaskName $name -ErrorAction SilentlyContinue){throw 'fixture_cleanup_failed'}
        Write-Output 'TASK_FIXTURE_CLEANUP=PASS'
    }
}
