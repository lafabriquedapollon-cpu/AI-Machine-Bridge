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

if ($Action -eq 'Create') {
    if (-not [IO.Directory]::Exists($full) -or [IO.File]::Exists($configPath)) { throw 'fixture_config_guard' }
    $subject = 'CN=AIMB-R17-' + [guid]::NewGuid().ToString('N')
    $keyContainer = 'AIMBR17' + [guid]::NewGuid().ToString('N')
    $csp = New-Object Security.Cryptography.CspParameters
    $csp.KeyContainerName = $keyContainer
    $rsa = [Security.Cryptography.RSACryptoServiceProvider]::new(2048, $csp)
    $rsa.PersistKeyInCsp = $true
    $store = New-Object Security.Cryptography.X509Certificates.X509Store('My', 'CurrentUser')
    $storeOpen = $false
    $certificate = $null
    $stored = $false
    try {
        $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new(
            $subject,
            $rsa,
            [Security.Cryptography.HashAlgorithmName]::SHA256,
            [Security.Cryptography.RSASignaturePadding]::Pkcs1
        )
        $usage = New-Object Security.Cryptography.X509Certificates.X509KeyUsageExtension(
            [Security.Cryptography.X509Certificates.X509KeyUsageFlags]::DigitalSignature,
            $true
        )
        $request.CertificateExtensions.Add($usage)
        $certificate = $request.CreateSelfSigned([DateTimeOffset]::Now.AddMinutes(-1), [DateTimeOffset]::Now.AddHours(1))
        $store.Open([Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite)
        $storeOpen = $true
        $store.Add($certificate)
        $stored = $true
        $store.Close()
        $storeOpen = $false
        $config = ConvertTo-Json -InputObject @{
            device_id = 'ci-m3-r17-isolated'
            certificate_thumbprint = $certificate.Thumbprint
            fixture_subject = $subject
            key_container_name = $keyContainer
        } -Compress
        [IO.File]::WriteAllText($configPath, $config, (New-Object Text.UTF8Encoding($false)))
        [IO.File]::WriteAllBytes((Join-Path $full 'public.cer'), $certificate.Export([Security.Cryptography.X509Certificates.X509ContentType]::Cert))
    } catch {
        try {
            if (-not $storeOpen) { $store.Open([Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite); $storeOpen = $true }
            if ($stored -and $null -ne $certificate) { $store.Remove($certificate) }
        } finally {
            if ($null -ne $rsa) { $rsa.PersistKeyInCsp = $false; $rsa.Clear() }
        }
        throw
    } finally {
        if ($storeOpen) { $store.Close() }
        if ($null -ne $certificate) { $certificate.Dispose() }
        if ($null -ne $rsa) { $rsa.Dispose() }
    }
} else {
    if (-not [IO.File]::Exists($configPath)) { return }
    $config = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($configPath)) -ErrorAction Stop
    if ($config.certificate_thumbprint -cnotmatch '^[A-Fa-f0-9]{40}$' -or
        $config.fixture_subject -cnotmatch '^CN=AIMB-R17-[a-f0-9]{32}$' -or
        $config.key_container_name -cnotmatch '^AIMBR17[a-f0-9]{32}$') { throw 'fixture_cert_guard' }
    $store = New-Object Security.Cryptography.X509Certificates.X509Store('My', 'CurrentUser')
    try {
        $store.Open([Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite)
        $matches = @($store.Certificates | Where-Object { $_.Thumbprint -ieq $config.certificate_thumbprint })
        if ($matches.Count -gt 1) { throw 'fixture_cert_duplicate' }
        if ($matches.Count -eq 1) {
            if ($matches[0].Subject -cne $config.fixture_subject) { throw 'fixture_subject_mismatch' }
            $store.Remove($matches[0])
        }
    } finally { $store.Close() }
    $csp = New-Object Security.Cryptography.CspParameters
    $csp.KeyContainerName = $config.key_container_name
    $key = [Security.Cryptography.RSACryptoServiceProvider]::new($csp)
    $key.PersistKeyInCsp = $false
    $key.Clear()
    Write-Output 'R17_FIXTURE_CERT_CLEANUP=PASS'
}
