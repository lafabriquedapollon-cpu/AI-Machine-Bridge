# Synthetic loopback peer test only; not the private agent.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows'){throw 'hosted_windows_only'}
$root=[IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../src'))
$blockPath=Join-Path $PSScriptRoot '../r21/workspace-review-block.ps1'
if((Get-FileHash -LiteralPath $blockPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne '78f4b05ff9d92051ec474ea346d8bf25f392e472d14f555958e9f041bcf23d21'){throw 'block_pin'}
$block=[scriptblock]::Create([IO.File]::ReadAllText($blockPath))
$port=0
if(-not [int]::TryParse($env:AIMB_FIXTURE_PORT,[ref]$port) -or $port -lt 1024 -or $port -gt 65535){throw 'fixture_port'}
$workspace=$env:AIMB_FIXTURE_ROOT
$config=[pscustomobject]@{device_id='ci-m3-r5-isolated'}
$utf8=New-Object Text.UTF8Encoding($false,$true)
$rsa=New-Object Security.Cryptography.RSACryptoServiceProvider(2048)
$rsa.PersistKeyInCsp=$false
$rsa.FromXmlString([IO.File]::ReadAllText($env:AIMB_FIXTURE_KEY))
$script:ackCount=0
$script:replayCount=0
$script:tamperCount=0
$script:shapeCount=0
function New-Wire($Body){
    $json=ConvertTo-Json -InputObject $Body -Depth 12 -Compress
    $ts=[DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString([Globalization.CultureInfo]::InvariantCulture)
    $nonce=[guid]::NewGuid().ToString('N')
    $sig=$rsa.SignData($utf8.GetBytes($ts+[char]10+$nonce+[char]10+$json),[Security.Cryptography.CryptoConfig]::MapNameToOID('SHA256'))
    $headers=@{'X-Bridge-Timestamp'=$ts;'X-Bridge-Nonce'=$nonce;'X-Bridge-Signature'=[Convert]::ToBase64String($sig).TrimEnd('=').Replace('+','-').Replace('/','_')}
    @{json=$json;headers=$headers}
}
function Send-Wire([string]$Purpose,$Wire,[string]$Json,[int]$Expected){
    if($Purpose -cnotin @('poll','result')){throw 'unexpected_purpose'}
    try{
        $response=Invoke-RestMethod -UseBasicParsing -Method Post -Uri ('http://127.0.0.1:'+ $port +'/fixture/'+$Purpose) -ContentType 'application/json' -Headers $Wire.headers -Body $utf8.GetBytes($Json) -TimeoutSec 8
    }catch{
        if($Expected -eq 200){throw}
        if($null -eq $_.Exception.Response -or [int]$_.Exception.Response.StatusCode -ne $Expected){throw}
        return
    }
    if($Expected -ne 200){throw ('expected_refusal_'+$Expected)}
    return $response
}
function Post-Signed($Purpose,$Body){
    $wire=New-Wire $Body
    if($Purpose -ceq 'poll' -and $script:tamperCount -eq 0){
        Send-Wire $Purpose $wire ($wire.json+' ') 401
        $script:tamperCount++
    }
    if($Purpose -ceq 'result' -and $Body.action -ceq 'read_workspace_text'){
        $wrong=ConvertFrom-Json -InputObject $wire.json
        $wrong.result | Add-Member -NotePropertyName 'file_sha256' -NotePropertyValue ('a'*64)
        $wrongWire=New-Wire $wrong
        Send-Wire $Purpose $wrongWire $wrongWire.json 400
        $script:shapeCount++
    }
    $response=Send-Wire $Purpose $wire $wire.json 200
    if($Purpose -ceq 'result'){
        Send-Wire $Purpose $wire $wire.json 409
        $script:replayCount++
    }
    return $response
}
function Write-AimbTrace([string]$Channel,[string]$Phase,[string]$Event,[string]$JobId='', [System.Exception]$Failure=$null,[string]$Action='',[string]$ResultOk=''){
    if($Event -ceq 'error' -or $Event -ceq 'blocked' -or $Event -ceq 'ack_missing'){throw ('fixture_cycle_'+$Phase+'_'+$Event)}
    if($Event -ceq 'ack_received'){$script:ackCount++}
}
try{
    for($i=0;$i -lt 3;$i++){& $block}
    if($script:ackCount -ne 3 -or $script:replayCount -ne 3 -or $script:tamperCount -ne 1 -or $script:shapeCount -ne 1){throw 'fixture_count_mismatch'}
    if([IO.File]::ReadAllText((Join-Path $workspace 'created.txt'),$utf8) -cne 'fixture-created'){throw 'local_create_mismatch'}
    Write-Output 'SIGNED_HTTP_VM: 3 cycles ACK; 3 replay refusals; 1 tamper refusal; 1 legacy shape refusal'
}finally{$rsa.Dispose()}
