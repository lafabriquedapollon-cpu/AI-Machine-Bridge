# Ephemeral certificate for isolated hosted Windows VM only.
param([Parameter(Mandatory)][ValidateSet('Create','Remove')][string]$Action,[Parameter(Mandatory)][string]$FixtureRoot)
$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows'){throw 'hosted_windows_only'}
$full=[IO.Path]::GetFullPath($FixtureRoot)
$parent=[IO.Path]::GetDirectoryName($full)
if([IO.Path]::GetFileName($full) -cne 'agent' -or [IO.Path]::GetFileName($parent) -notmatch '^aimb-r5-http-[A-Za-z0-9]+$' -or [IO.Path]::GetDirectoryName($parent) -ine [IO.Path]::GetFullPath($env:RUNNER_TEMP).TrimEnd('\')){throw 'fixture_root_guard'}
$configPath=Join-Path $full 'config.json'
if($Action -eq 'Create'){
    if(-not [IO.Directory]::Exists($full) -or [IO.File]::Exists($configPath)){throw 'fixture_config_guard'}
    $subject='CN=AIMB-VM-'+[guid]::NewGuid().ToString('N')
    $cert=New-SelfSignedCertificate -Subject $subject -CertStoreLocation 'Cert:\CurrentUser\My' -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -KeyUsage DigitalSignature -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddHours(1)
    try{
        [IO.File]::WriteAllText($configPath,(ConvertTo-Json -InputObject @{device_id='ci-m3-r5-isolated';certificate_thumbprint=$cert.Thumbprint;fixture_subject=$subject} -Compress),(New-Object Text.UTF8Encoding($false)))
        [void](Export-Certificate -Cert $cert -FilePath (Join-Path $full 'public.cer') -Type CERT)
    }catch{
        Remove-Item -LiteralPath ('Cert:\CurrentUser\My\'+$cert.Thumbprint) -DeleteKey -Force
        throw
    }
}else{
    if(-not [IO.File]::Exists($configPath)){return}
    $c=ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($configPath))
    if($c.certificate_thumbprint -cnotmatch '^[A-Fa-f0-9]{40}$' -or $c.fixture_subject -cnotmatch '^CN=AIMB-VM-[a-f0-9]{32}$'){throw 'fixture_cert_guard'}
    $path='Cert:\CurrentUser\My\'+$c.certificate_thumbprint
    $cert=Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if($null -ne $cert){
        if($cert.Subject -cne $c.fixture_subject){throw 'fixture_subject_mismatch'}
        Remove-Item -LiteralPath $path -DeleteKey -Force -ErrorAction Stop
    }
    if(Test-Path -LiteralPath $path){throw 'fixture_cert_cleanup'}
    Write-Output 'VM_FIXTURE_CERT_CLEANUP=PASS'
}
