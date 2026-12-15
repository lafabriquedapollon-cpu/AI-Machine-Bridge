param([Parameter(Mandatory=$true)][string]$Root,[Parameter(Mandatory=$true)][string]$ExpectedSid,[ValidateSet('install','rollback')][string]$Phase)
$ErrorActionPreference='Stop'
if((Split-Path -Leaf $Root) -notmatch '^aimb-r16p-[a-f0-9]{32}$'){throw 'fixture_root_guard'}
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if($identity.User.Value -ne $ExpectedSid -or (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'wrong_fixture_identity'}
if((whoami /priv | Out-String) -match 'SeSecurityPrivilege'){throw 'unexpected_security_privilege'}
$target=Join-Path $Root 'live\workspace.fixture'
$backup=Join-Path $Root 'input\baseline.fixture'
$old=[Text.Encoding]::UTF8.GetBytes('synthetic baseline workspace')
$new=[Text.Encoding]::UTF8.GetBytes('synthetic candidate workspace')
$sha=[Security.Cryptography.SHA256]::Create()
function Digest([byte[]]$bytes){[BitConverter]::ToString($sha.ComputeHash($bytes))}
if((Digest ([IO.File]::ReadAllBytes($backup))) -cne (Digest $old)){throw 'backup_pin_mismatch'}
if(([IO.File]::GetAttributes($target) -band [IO.FileAttributes]::ReparsePoint) -ne 0){throw 'reparse_target'}
$before=$old;$after=$new
if($Phase -eq 'rollback'){$before=$new;$after=$old}
$f=[IO.File]::Open($target,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
try{
 $actual=$sha.ComputeHash($f)
 if([BitConverter]::ToString($actual) -cne (Digest $before)){throw 'preimage_mismatch'}
 $f.Position=0
 $f.Write($after,0,$after.Length)
 $f.SetLength($after.Length)
 $f.Flush($true)
 $f.Position=0
 if([BitConverter]::ToString($sha.ComputeHash($f)) -cne (Digest $after)){throw 'write_pin_mismatch'}
}finally{$f.Dispose();$sha.Dispose()}
