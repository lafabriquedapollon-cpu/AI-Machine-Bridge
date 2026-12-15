# Private candidate qualification only. Never start the complete agent or contact production.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
if($env:GITHUB_ACTIONS -cne 'true' -or $env:RUNNER_ENVIRONMENT -cne 'github-hosted' -or $env:RUNNER_OS -cne 'Windows' -or $env:AIMB_PRIVATE_REPO -cne 'true'){throw 'private_hosted_windows_required'}
$zip=Join-Path $env:GITHUB_WORKSPACE 'private-ci/AIMB-R2.1-M3-R9-VM-CANDIDATE.zip'
if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant() -cne 'c66ac130f7dda576c099216003c64d66ea9a2de89f92408a4c35a02d81a9a472'){throw 'candidate_zip_pin'}
$pins=[ordered]@{
'workspace-agent.ps1'='2b73110961d89f5a272ea670d572c660f185237dcf3610c9307980b5ced3a853'
'AimbWorkspaceText.psm1'='5a3a75a5ca58c5376293e1791768135dea8bdf34b4d99e4f035a673e97fb4f47'
'AimbWorkspaceRead.psm1'='320913a687a29a132c8a88b6395e7546dc2fd02ae38f59b4bc6cd9dbc8cdb44d'
'AimbWorkspaceDispatch.psm1'='6b56125b9e723f3fa0a1c4c882049b7d260a099a1966081740c593a580e08c98'
'AimbWorkspaceCycle.psm1'='23d202d3936a52c4178110106745b6faccde76c2b0ff45b626706cd92576d915'
}
$root=Join-Path $env:RUNNER_TEMP ('aimb-exact-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$rsa=$null
try{
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive=[IO.Compression.ZipFile]::OpenRead($zip)
    try{
        foreach($name in $pins.Keys){
            $entries=@($archive.Entries | Where-Object {$_.FullName -ceq ('payload/'+$name)})
            if($entries.Count -ne 1){throw 'payload_entry'}
            $path=Join-Path $root $name
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entries[0],$path,$false)
            if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant() -cne $pins[$name]){throw 'payload_pin'}
            $tokens=$null;$errors=$null
            $parsed=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
            if($errors.Count -ne 0){throw 'payload_parse'}
            if($name -ceq 'workspace-agent.ps1'){$ast=$parsed}
        }
    }finally{$archive.Dispose()}
    Write-Output 'EXACT_CANDIDATE: 5/5 payload pins and native parses PASS'
    $port=0
    if(-not [int]::TryParse($env:AIMB_FIXTURE_PORT,[ref]$port) -or $port -lt 1024 -or $port -gt 65535){throw 'fixture_port'}
    $workspace=$env:AIMB_FIXTURE_ROOT
    $endpoint='http://127.0.0.1:'+$port+'/fixture'
    $config=[pscustomobject]@{device_id='ci-m3-r5-isolated'}
    $log=Join-Path $root 'fixture.log'
    $traceIdleUtc=@{workspace=[DateTime]::MinValue;projects=[DateTime]::MinValue}
    $rsa=New-Object Security.Cryptography.RSACryptoServiceProvider(2048)
    $rsa.PersistKeyInCsp=$false
    $rsa.FromXmlString([IO.File]::ReadAllText($env:AIMB_FIXTURE_KEY))
    foreach($name in @('Post-Signed','Write-AimbTrace')){
        $fn=@($ast.EndBlock.Statements | Where-Object {$_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq $name})
        if($fn.Count -ne 1){throw 'function_shape'}
        . ([scriptblock]::Create($fn[0].Extent.Text))
    }
    # Execute only the bounded Workspace portion of the exact pinned candidate.
    # Never evaluate startup, project branch, perpetual loop or production endpoint assignment.
    $loops=@($ast.EndBlock.Statements | Where-Object {$_ -is [Management.Automation.Language.WhileStatementAst]})
    if($loops.Count -ne 1){throw 'loop_shape'}
    $statements=$loops[0].Body.Statements
    if($statements.Count -ne 5 -or $statements[0] -isnot [Management.Automation.Language.AssignmentStatementAst] -or $statements[1] -isnot [Management.Automation.Language.AssignmentStatementAst] -or $statements[2] -isnot [Management.Automation.Language.TryStatementAst] -or $statements[3] -isnot [Management.Automation.Language.IfStatementAst]){throw 'workspace_shape'}
    $text=$ast.Extent.Text
    $start=$statements[0].Extent.StartOffset
    $end=$statements[2].Extent.EndOffset
    $segment=$text.Substring($start,$end-$start)
    $reviewPath=Join-Path $PSScriptRoot '../r21/workspace-review-block.ps1'
    if((Get-FileHash -LiteralPath $reviewPath -Algorithm SHA256).Hash.ToLowerInvariant() -cne '78f4b05ff9d92051ec474ea346d8bf25f392e472d14f555958e9f041bcf23d21'){throw 'review_pin'}
    function Normalize($s){(($s -split '\r?\n' | ForEach-Object {$_.Trim()}) -join [char]10).Trim()}
    if((Normalize $segment) -cne (Normalize ([IO.File]::ReadAllText($reviewPath)))){throw 'workspace_block_mismatch'}
    $block=[scriptblock]::Create($segment)
    for($i=0;$i -lt 3;$i++){& $block}
    $logs=@(Get-Content -LiteralPath $log)
    if(@($logs | Where-Object {$_ -match 'channel=workspace phase=result event=ack_received '}).Count -ne 3){throw 'ack_trace_count'}
    if(@($logs | Where-Object {$_ -match 'event=(error|blocked|ack_missing) '}).Count -ne 0){throw 'trace_error'}
    if([IO.File]::ReadAllText((Join-Path $workspace 'created.txt')) -cne 'fixture-created'){throw 'created_bytes'}
    Write-Output 'EXACT_CANDIDATE: 3/3 ACK using original Post-Signed and original Workspace block; loopback only'
}finally{
    if($null -ne $rsa){$rsa.Dispose()}
    Remove-Item -LiteralPath $root -Recurse -Force
}
