$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT') { throw 'hosted_windows_only' }
$name = 'AIMB-R14-CNR-Fixture-' + [Guid]::NewGuid().ToString('N')
$marker = 'AIMB synthetic disabled XML roundtrip ' + $name
$utf8 = [System.Text.UTF8Encoding]::new($false,$true)
$created = $false
function Assert-Fixture {
    $t = Get-ScheduledTask -TaskName $name -TaskPath '\'
    if ($t.Description -ne $marker -or [string]$t.State -ne 'Disabled' -or @($t.Triggers | Where-Object { $_ -ne $null }).Count -ne 0) { throw 'fixture_guard_failed' }
    return $t
}
try {
    if (Get-ScheduledTask -TaskName $name -TaskPath '\' -ErrorAction SilentlyContinue) { throw 'fixture_collision' }
    $a = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\cmd.exe" -Argument '/d /c exit 0'
    $s = New-ScheduledTaskSettingsSet -Disable
    $p = New-ScheduledTaskPrincipal -UserId ([System.Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
    $definition = New-ScheduledTask -Action $a -Settings $s -Principal $p -Description $marker
    Register-ScheduledTask -TaskName $name -TaskPath '\' -InputObject $definition | Out-Null
    $created = $true
    $null = Assert-Fixture
    $text = [string](Export-ScheduledTask -TaskName $name -TaskPath '\')
    $bytes = $utf8.GetBytes($text)
    $readback = $utf8.GetString($bytes)
    if ($readback -cne $text) { throw 'utf8_transport_changed' }
    $null = Assert-Fixture
    Unregister-ScheduledTask -TaskName $name -TaskPath '\' -Confirm:$false
    $created = $false
    if (Get-ScheduledTask -TaskName $name -TaskPath '\' -ErrorAction SilentlyContinue) { throw 'fixture_not_removed' }
    Register-ScheduledTask -TaskName $name -TaskPath '\' -Xml $readback | Out-Null
    $created = $true
    $null = Assert-Fixture
    $after = $utf8.GetBytes([string](Export-ScheduledTask -TaskName $name -TaskPath '\'))
    if ([Convert]::ToBase64String($bytes) -cne [Convert]::ToBase64String($after)) { throw 'scheduler_export_roundtrip_not_byte_exact' }
    Write-Host 'PASS: disabled no-trigger synthetic task re-registered; official UTF-8 export byte-exact; never started'
} finally {
    if ($created) {
        $null = Assert-Fixture
        Unregister-ScheduledTask -TaskName $name -TaskPath '\' -Confirm:$false
    }
    if (Get-ScheduledTask -TaskName $name -TaskPath '\' -ErrorAction SilentlyContinue) { throw 'fixture_cleanup_failed' }
    Write-Host 'PASS: exact temporary task removed'
}
Write-Host 'R14B5CNR_SCHEDULER: 2/2 PASS; synthetic task only; no physical task file or SACL restoration proof'
