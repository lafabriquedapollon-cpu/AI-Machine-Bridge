$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Import-Module (Join-Path $PSScriptRoot '../src/AimbWorkspaceDispatch.psm1') -Force
$root=Join-Path $env:RUNNER_TEMP ('aimb-contract-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($root)
$utf8=New-Object Text.UTF8Encoding($false,$true)
$created=New-Object 'System.Collections.Generic.List[string]'
$script:checks=0
function Call($Job) { Invoke-AimbWorkspaceLocal -TrustedRoot $root -Job ([pscustomobject]$Job) }
function Assert-True([bool]$Ok,[string]$Label) {
    if (-not $Ok) { throw ('Assertion failed: '+$Label) }
    $script:checks++
    Write-Output ('PASS: '+$Label)
}
function Hash([string]$Name,[string]$Text) {
    $s=[Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($s.ComputeHash($utf8.GetBytes($Name+[char]10+$Text))).Replace('-','').ToLowerInvariant() }
    finally { $s.Dispose() }
}
function Write-Fixture([string]$Name,[byte[]]$Bytes) {
    $p=Join-Path $root $Name
    $created.Add($p)
    [IO.File]::WriteAllBytes($p,$Bytes)
    return $p
}
try {
    $text='AIMB native '+[char]0x00e9
    $name='Notes test.md'
    $path=Write-Fixture $name ($utf8.GetBytes($text))
    $r=Call @{action='read_workspace_text';filename=$name}
    Assert-True ($r.ok -and $r.content -ceq $text -and $r.size_bytes -eq $utf8.GetByteCount($text) -and $r.file_sha256 -ceq (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()) 'legacy markdown contract and raw hash'
    [IO.File]::WriteAllBytes($path,[byte[]](@(239,187,191)+$utf8.GetBytes($text)))
    $r=Call @{action='read_workspace_text';filename=$name}
    Assert-True ($r.ok -and $r.content -ceq $text -and $r.size_bytes -eq ($utf8.GetByteCount($text)+3) -and $r.file_sha256 -ceq (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()) 'BOM compatibility'
    [IO.File]::WriteAllBytes($path,[byte[]](255,255))
    $r=Call @{action='read_workspace_text';filename=$name}
    Assert-True (-not $r.ok -and $r.error -ceq 'not_utf8') 'invalid UTF8 error contract'
    [IO.File]::WriteAllText($path,$text,$utf8)
    $r=Call @{action='read_workspace_text';filename='../note.txt'}
    Assert-True (-not $r.ok -and $r.error -ceq 'not_allowed') 'traversal refused'
    $r=Call @{action='read_workspace_text';filename='missing.txt'}
    Assert-True (-not $r.ok -and $r.error -ceq 'not_found') 'missing file contract'
    $r=Call @{action='read_workspace_text';filename=$name;root='C:\'}
    Assert-True (-not $r.ok -and $r.error -ceq 'not_allowed') 'request cannot select root'
    $before=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash
    foreach ($a in @('modify_workspace_text','delete_workspace_text','reconcile-modify','list_project_files','run_command')) {
        $r=Call @{action=$a;filename=$name}
        Assert-True (-not $r.ok -and $r.error -ceq 'not_allowed') ('closed action '+$a)
    }
    Assert-True ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ceq $before) 'denied actions preserve target'
    $new='created.txt'
    $c='approved local test text'
    $req=@{action='create_workspace_text';filename=$new;content_text=$c;content_sha256=('0'*64)}
    $r=Call $req
    Assert-True (-not $r.ok -and $r.error -ceq 'hash_mismatch' -and -not [IO.File]::Exists((Join-Path $root $new))) 'wrong create hash refused'
    $req.content_sha256=Hash $new $c
    $created.Add((Join-Path $root $new))
    $r=Call $req
    $read=Call @{action='read_workspace_text';filename=$new}
    Assert-True ($r.ok -and $r.created -and $r.sha256 -ceq $req.content_sha256 -and $read.ok -and $read.content -ceq $c) 'create and read through one contract'
    $r=Call $req
    Assert-True (-not $r.ok -and $r.error -ceq 'already_exists') 'create cannot overwrite'
    $req.filename='oversize.txt';$req.content_text='x'*4097;$req.content_sha256=Hash $req.filename $req.content_text
    $r=Call $req
    Assert-True (-not $r.ok -and $r.error -ceq 'too_large' -and -not [IO.File]::Exists((Join-Path $root 'oversize.txt'))) '4096-byte create bound'
    $hidden=Write-Fixture 'hidden.txt' ($utf8.GetBytes('hidden'))
    [IO.File]::SetAttributes($hidden,[IO.FileAttributes]::Hidden)
    $r=Call @{action='read_workspace_text';filename='hidden.txt'}
    Assert-True (-not $r.ok -and $r.error -ceq 'not_allowed') 'hidden file refused'
    $alias=Join-Path $root 'alias.txt'
    $created.Add($alias)
    try {
        [void](New-Item -ItemType HardLink -Path $alias -Target $path -ErrorAction Stop)
        $r=Call @{action='read_workspace_text';filename='alias.txt'}
        Assert-True (-not $r.ok -and $r.error -ceq 'not_allowed') 'hardlink refused through dispatcher'
    } finally { if ([IO.File]::Exists($alias)) { [IO.File]::Delete($alias) } }
    $r=Call @{action='list_workspace_files'}
    Assert-True ($r.ok -and -not $r.truncated -and @($r.files|Where-Object {$_.name -ceq $new}).Count -eq 1 -and @($r.files|Where-Object {$_.name -ceq 'hidden.txt'}).Count -eq 0) 'list contract filters hidden entries'
    for ($i=0;$i -lt 26;$i++) { $null=Write-Fixture ('f{0:00}.txt' -f $i) ([byte[]]@(65)) }
    $r=Call @{action='list_workspace_files'}
    Assert-True ($r.ok -and $r.truncated -and $r.files.Count -eq 25) 'list bound 25 and truncation'
    if ($script:checks -ne 20) { throw 'wrong assertion count' }
    Write-Output '20/20 PASS: public local Workspace dispatcher contract; no transport or new permissions'
} finally {
    foreach ($p in $created) {
        if ([IO.File]::Exists($p)) {
            [IO.File]::SetAttributes($p,[IO.FileAttributes]::Normal)
            [IO.File]::Delete($p)
        }
    }
    [IO.Directory]::Delete($root,$false)
}
