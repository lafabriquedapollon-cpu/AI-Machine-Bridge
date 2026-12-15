# Synthetic DPAPI recovery on an ephemeral GitHub Windows VM only.
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows'){throw 'github_hosted_windows_only'}
Add-Type -AssemblyName System.Security
$payload=[Text.Encoding]::UTF8.GetBytes('AIMB VM synthetic recovery fixture')
$entropy=[Text.Encoding]::UTF8.GetBytes('AIMB VM synthetic entropy')
$scope=[Security.Cryptography.DataProtectionScope]::CurrentUser
$encrypted=[Security.Cryptography.ProtectedData]::Protect($payload,$entropy,$scope)
$expected=[Convert]::ToBase64String($payload)
if([Convert]::ToBase64String([Security.Cryptography.ProtectedData]::Unprotect($encrypted,$entropy,$scope)) -cne $expected){throw 'same_process_recovery_failed'}
Write-Output 'DPAPI_SAME_PROCESS=PASS'
$job=$null
try{
    $job=Start-Job -ArgumentList ([Convert]::ToBase64String($encrypted)),([Convert]::ToBase64String($entropy)),([Security.Principal.WindowsIdentity]::GetCurrent().User.Value),$expected -ScriptBlock {
        param($Cipher,$Entropy,$ExpectedSid,$Expected)
        $ErrorActionPreference='Stop'
        Add-Type -AssemblyName System.Security
        $sameSid=([Security.Principal.WindowsIdentity]::GetCurrent().User.Value -ceq $ExpectedSid)
        $value=[Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($Cipher),[Convert]::FromBase64String($Entropy),[Security.Cryptography.DataProtectionScope]::CurrentUser)
        [pscustomobject]@{sameSid=$sameSid;matches=([Convert]::ToBase64String($value) -ceq $Expected)}
    }
    $done=Wait-Job -Job $job -Timeout 20
    if($null -eq $done -or $job.State -ne 'Completed'){throw 'cross_process_recovery_not_completed'}
    $result=Receive-Job -Job $job -ErrorAction Stop
    if(-not $result.sameSid -or -not $result.matches){throw 'cross_process_recovery_mismatch'}
    Write-Output 'DPAPI_SAME_USER_CROSS_PROCESS=PASS'
}finally{
    if($null -ne $job){Remove-Job -Job $job -Force}
}
$denied=$false
try{
    [void][Security.Cryptography.ProtectedData]::Unprotect($encrypted,[byte[]]@(1,2,3),$scope)
}catch [Security.Cryptography.CryptographicException]{$denied=$true}
if(-not $denied){throw 'wrong_entropy_accepted'}
Write-Output 'DPAPI_WRONG_ENTROPY_REFUSED=PASS'
Write-Output 'DPAPI_LIMIT: synthetic same-user profile only; physical failure not reproduced or repaired'
