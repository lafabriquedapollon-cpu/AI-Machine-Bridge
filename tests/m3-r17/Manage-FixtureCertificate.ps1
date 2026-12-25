param(
    [Parameter(Mandatory)][ValidateSet('Create', 'Remove')][string]$Action,
    [Parameter(Mandatory)][string]$FixtureRoot
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$full = [IO.Path]::GetFullPath($FixtureRoot)
$parent = [IO.Path]::GetDirectoryName($full)
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
if ([IO.Path]::GetFileName($full) -cne 'agent' -or
    [IO.Path]::GetDirectoryName($parent) -ine $tempRoot -or
    [IO.Path]::GetFileName($parent) -cnotmatch '^aimb-r17-[a-f0-9]{16}$') { throw 'fixture_root_guard' }
$configPath = Join-Path $full 'config.json'
if (-not (Get-PSDrive -Name Cert -ErrorAction SilentlyContinue)) {
    $null = New-PSDrive -Name Cert -PSProvider 'Microsoft.PowerShell.Security\Certificate' -Root '\' -ErrorAction Stop
}
if ($Action -eq 'Create') {
    if (-not [IO.Directory]::Exists($full) -or [IO.File]::Exists($configPath)) { throw 'fixture_config_guard' }
    $subject = 'CN=AIMB-R17-' + [guid]::NewGuid().ToString('N')
    $cert = New-SelfSignedCertificate -Subject $subject -CertStoreLocation 'Cert:\CurrentUser\My' `
        -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 -KeyUsage DigitalSignature `
        -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddHours(1)
    try {
        $config = ConvertTo-Json -InputObject @{
            device_id = 'ci-m3-r17-isolated'
            certificate_thumbprint = $cert.Thumbprint
            fixture_subject = $subject
        } -Compress
        [IO.File]::WriteAllText($configPath, $config, (New-Object Text.UTF8Encoding($false)))
        [void](Export-Certificate -Cert $cert -FilePath (Join-Path $full 'public.cer') -Type CERT)
    } catch {
        Remove-Item -LiteralPath ('Cert:\CurrentUser\My\' + $cert.Thumbprint) -DeleteKey -Force -ErrorAction SilentlyContinue
        throw
    }
} else {
    if (-not [IO.File]::Exists($configPath)) { return }
    $config = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($configPath)) -ErrorAction Stop
    if ($config.certificate_thumbprint -cnotmatch '^[A-Fa-f0-9]{40}$' -or
        $config.fixture_subject -cnotmatch '^CN=AIMB-R17-[a-f0-9]{32}$') { throw 'fixture_cert_guard' }
    $certPath = 'Cert:\CurrentUser\My\' + $config.certificate_thumbprint
    $cert = Get-Item -LiteralPath $certPath -ErrorAction SilentlyContinue
    if ($null -ne $cert) {
        if ($cert.Subject -cne $config.fixture_subject) { throw 'fixture_subject_mismatch' }
        Remove-Item -LiteralPath $certPath -DeleteKey -Force -ErrorAction Stop
    }
    if (Test-Path -LiteralPath $certPath) { throw 'fixture_cert_cleanup' }
    Write-Output 'R17_FIXTURE_CERT_CLEANUP=PASS'
}
