Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot 'AimbWorkspaceDispatch.psm1') -ErrorAction Stop

# One local Workspace cycle using the existing agent's command/result envelope.
# The caller is the already-admitted agent, not an untrusted remote client.
# It must authenticate the poll, enforce admission and supply local config.
# No HTTP, signing, credential access, retry, new action or project dispatch.
function Get-ExactField($Object,[string]$Name) {
    if ($null -eq $Object -or $Object -isnot [pscustomobject]) { return $null }
    foreach ($p in $Object.PSObject.Properties) {
        if ($p.Name -ceq $Name) { return ,$p.Value }
    }
    return $null
}
function New-CycleState([string]$State,$Reply=$null) {
    [ordered]@{state=$State;reply=$Reply}
}
function Invoke-AimbWorkspaceCycle {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string]$TrustedRoot,
        [Parameter(Mandatory)][string]$TrustedDeviceId,
        [Parameter(Mandatory)][pscustomobject]$PollResponse
    )
    if ([string]::IsNullOrWhiteSpace($TrustedDeviceId) -or $TrustedDeviceId.Length -gt 128 -or $TrustedDeviceId -match '[\x00-\x1f]') {
        throw 'invalid_local_device'
    }
    $commandProperty=@($PollResponse.PSObject.Properties | Where-Object {$_.Name -ceq 'command'})
    if ($commandProperty.Count -ne 1) { return (New-CycleState 'blocked') }
    $job=Get-ExactField $PollResponse 'command'
    if ($null -eq $job) { return (New-CycleState 'idle') }
    if ($job -isnot [pscustomobject]) { return (New-CycleState 'blocked') }
    $id=Get-ExactField $job 'id'
    $action=Get-ExactField $job 'action'
    if ($id -isnot [string] -or $id -cnotmatch '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$' -or
        $action -isnot [string] -or $action -cnotin @('list_workspace_files','read_workspace_text','create_workspace_text')) {
        return (New-CycleState 'blocked')
    }
    # Project only the known operation fields. Unknown command metadata is
    # blocked, not forwarded to the dispatcher. Null unused legacy columns
    # are tolerated. This is deliberately narrower than arbitrary JSON jobs.
    $operation=[ordered]@{action=$action}
    $allowed=switch -CaseSensitive ($action) {
        'list_workspace_files' { @('action') }
        'read_workspace_text' { @('action','filename') }
        'create_workspace_text' { @('action','filename','content_text','content_sha256') }
    }
    foreach ($p in $job.PSObject.Properties) {
        if ($p.Name -ceq 'id' -or $p.Name -ceq 'action') { continue }
        if ($p.Name -cin $allowed) { $operation[$p.Name]=$p.Value; continue }
        if ($p.Name -cin @('filename','content_text','content_sha256') -and $null -eq $p.Value) { continue }
        return (New-CycleState 'blocked')
    }
    $result=Invoke-AimbWorkspaceLocal -TrustedRoot $TrustedRoot -Job ([pscustomobject]$operation)
    # Local read snapshots include a raw-byte hash. The existing v0.5.0 wire
    # validator accepts exactly four fields on a successful read. Keep the
    # richer local result unchanged and project only the legacy wire fields.
    if ($action -ceq 'read_workspace_text' -and $result.ok -eq $true) {
        $result=[ordered]@{ok=$result.ok;filename=$result.filename;content=$result.content;size_bytes=$result.size_bytes}
    }
    $reply=[ordered]@{device_id=$TrustedDeviceId;purpose='result';agent_version='0.5.0';job_id=$id;action=$action;result=$result}
    # The server caps the UTF-8 JSON request body, not the raw file bytes.
    # A valid local snapshot can expand past this cap when JSON escapes it.
    # Return the admitted business refusal instead of sending an oversized read.
    if ($action -ceq 'read_workspace_text' -and $result.ok -eq $true) {
        $body=ConvertTo-Json -InputObject $reply -Compress -Depth 12
        if ([Text.Encoding]::UTF8.GetByteCount($body) -gt 14000) {
            $reply.result=[ordered]@{ok=$false;error='too_large'}
        }
    }
    New-CycleState 'result_ready' $reply
}
function Get-AimbWorkspaceAckState {
    [CmdletBinding()]
    param([AllowNull()]$Ack)
    $received=Get-ExactField $Ack 'received'
    if ($received -is [bool] -and $received) { return 'ack_received' }
    return 'ack_missing'
}
Export-ModuleMember -Function Invoke-AimbWorkspaceCycle,Get-AimbWorkspaceAckState
