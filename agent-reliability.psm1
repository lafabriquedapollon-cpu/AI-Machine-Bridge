# Owner-local bounded retry and privacy-safe operational events.
Set-StrictMode -Version Latest

function Get-AimbFailureCategory {
    [CmdletBinding()]
    param([Parameter(Mandatory)][object]$ErrorRecord)

    $exception = if ($ErrorRecord -is [Management.Automation.ErrorRecord]) { $ErrorRecord.Exception } else { $ErrorRecord }
    for ($depth = 0; $null -ne $exception -and $depth -lt 5; $depth++) {
        if ($exception -is [UnauthorizedAccessException] -or $exception -is [Security.SecurityException]) { return 'local_access_denied' }
        if ($exception -is [IO.FileNotFoundException] -or $exception -is [IO.DirectoryNotFoundException]) { return 'local_not_found' }
        if ($exception -is [Text.DecoderFallbackException] -or $exception -is [FormatException]) { return 'invalid_data' }

        $status = $null
        try { if ($null -ne $exception.Response -and $null -ne $exception.Response.StatusCode) { $status = [int]$exception.Response.StatusCode } } catch {}
        if ($null -ne $status) {
            if ($status -in @(401,403)) { return 'remote_auth_rejected' }
            if ($status -eq 429) { return 'remote_rate_limited' }
            if ($status -in @(408,504)) { return 'network_timeout' }
            if ($status -ge 500) { return 'remote_unavailable' }
            if ($status -ge 400) { return 'remote_request_rejected' }
        }

        if ($exception -is [TimeoutException]) { return 'network_timeout' }
        if ($exception -is [System.Net.WebException]) {
            if ($exception.Status -eq [System.Net.WebExceptionStatus]::Timeout) { return 'network_timeout' }
            if ($exception.Status -in @([System.Net.WebExceptionStatus]::ConnectFailure,[System.Net.WebExceptionStatus]::NameResolutionFailure,[System.Net.WebExceptionStatus]::ProxyNameResolutionFailure,[System.Net.WebExceptionStatus]::ConnectionClosed)) { return 'network_unavailable' }
        }
        $exception = $exception.InnerException
    }
    return 'unknown_failure'
}

function Get-AimbBackoffSeconds {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][ValidateRange(1,30)][int]$FailureCount,
        [Parameter()][ValidateRange(1,300)][int]$BaseSeconds = 5,
        [Parameter()][ValidateRange(1,900)][int]$MaximumSeconds = 300
    )
    $seconds = [double]$BaseSeconds
    for ($attempt = 1; $attempt -lt $FailureCount -and $seconds -lt $MaximumSeconds; $attempt++) { $seconds = [math]::Min([double]$MaximumSeconds, $seconds * 2) }
    return [int]$seconds
}

function Write-AimbAgentEvent {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][ValidatePattern('^[a-z][a-z0-9_-]{0,31}$')][string]$Agent,
        [Parameter(Mandatory)][ValidatePattern('^[a-z][a-z0-9_-]{0,47}$')][string]$Event,
        [Parameter()][ValidatePattern('^[a-z][a-z0-9_-]{0,47}$')][string]$Category = 'none',
        [Parameter()][ValidateRange(0,30)][int]$FailureCount = 0,
        [Parameter()][ValidateRange(0,900)][int]$RetryAfterSeconds = 0
    )
    $record = [ordered]@{
        timestamp_utc = [DateTime]::UtcNow.ToString('o')
        agent = $Agent
        event = $Event
        category = $Category
        failure_count = $FailureCount
        retry_after_seconds = $RetryAfterSeconds
    }
    $line = (ConvertTo-Json -InputObject $record -Compress -Depth 3) + [Environment]::NewLine
    $utf8 = New-Object Text.UTF8Encoding($false, $true)
    $bytes = $utf8.GetBytes($line)
    $full = [IO.Path]::GetFullPath($Path)
    $parent = [IO.Path]::GetDirectoryName($full)
    if (-not [IO.Directory]::Exists($parent)) { throw 'agent_event_directory_missing' }
    if ([IO.File]::Exists($full) -and (Get-Item -LiteralPath $full -Force).Length -ge 262144) {
        $previous = $full + '.previous'
        if ([IO.File]::Exists($previous)) { [IO.File]::Delete($previous) }
        [IO.File]::Move($full, $previous)
    }
    $stream = [IO.File]::Open($full, [IO.FileMode]::Append, [IO.FileAccess]::Write, [IO.FileShare]::Read)
    try { $stream.Write($bytes, 0, $bytes.Length); $stream.Flush($true) } finally { $stream.Dispose() }
}

Export-ModuleMember -Function Get-AimbFailureCategory, Get-AimbBackoffSeconds, Write-AimbAgentEvent
