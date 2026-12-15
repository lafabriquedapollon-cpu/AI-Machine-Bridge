param([Parameter(Mandatory=$true)][string]$Root,[Parameter(Mandatory=$true)][string]$ExpectedSid,[ValidateSet('install','partial-script','partial-module','rollback')][string]$Phase)
$ErrorActionPreference='Stop'
if((Split-Path -Leaf $Root) -notmatch '^aimb-r16q-[a-f0-9]{32}$'){throw 'fixture_root_guard'}
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if($identity.User.Value -ne $ExpectedSid -or (New-Object Security.Principal.WindowsPrincipal($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'wrong_fixture_identity'}
if((whoami /priv | Out-String) -match 'SeSecurityPrivilege'){throw 'unexpected_security_privilege'}
$live=Join-Path $Root 'live'
$target=Join-Path $live 'workspace.fixture'
$backup=Join-Path $Root 'input\baseline.fixture'
$old=[Text.Encoding]::UTF8.GetBytes('synthetic baseline workspace')
$new=[Text.Encoding]::UTF8.GetBytes('synthetic candidate workspace')
$partial=[byte[]]($new[0..17]+$old[18..($old.Length-1)])
$names=@('module-a.fixture','module-b.fixture','module-c.fixture','module-d.fixture')
$sha=[Security.Cryptography.SHA256]::Create()
function Digest([byte[]]$b){[BitConverter]::ToString($sha.ComputeHash($b))}
function Bytes($p){[IO.File]::ReadAllBytes($p)}
function CheckRegular($p){
 if(([IO.File]::GetAttributes($p) -band ([IO.FileAttributes]::Directory -bor [IO.FileAttributes]::ReparsePoint)) -ne 0){throw 'non_regular_fixture'}
}
function ModuleBytes($n){[Text.Encoding]::UTF8.GetBytes('synthetic candidate '+$n)}
function WriteExisting([byte[]]$expected,[byte[]]$desired,[bool]$interrupt){
 $f=[IO.File]::Open($target,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
 try{
  if([BitConverter]::ToString($sha.ComputeHash($f)) -cne (Digest $expected)){throw 'preimage_mismatch'}
  $f.Position=0
  if($interrupt){$f.Write($desired,0,18);$f.Flush($true);return}
  $f.Write($desired,0,$desired.Length);$f.SetLength($desired.Length);$f.Flush($true);$f.Position=0
  if([BitConverter]::ToString($sha.ComputeHash($f)) -cne (Digest $desired)){throw 'write_pin_mismatch'}
 }finally{$f.Dispose()}
}
function CreateModule($n,[bool]$interrupt){
 $b=ModuleBytes $n;$p=Join-Path $live $n
 $f=[IO.File]::Open($p,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
 try{if($interrupt){$f.Write($b,0,5)}else{$f.Write($b,0,$b.Length)};$f.Flush($true)}
 finally{$f.Dispose()}
}
try{
 CheckRegular $backup;CheckRegular $target
 if((Digest (Bytes $backup)) -cne (Digest $old)){throw 'backup_pin_mismatch'}
 # This fixture recognizes only precomputed synthetic interruption states.
 # It is not a production crash journal or a general rollback tool.
 if($Phase -ne 'rollback'){
  if((Digest (Bytes $target)) -cne (Digest $old)){throw 'preimage_mismatch'}
  foreach($n in $names){if(Test-Path -LiteralPath (Join-Path $live $n)){throw 'collision'}}
  WriteExisting $old $new ($Phase -eq 'partial-script')
  if($Phase -eq 'partial-script'){exit 77}
  foreach($n in $names){
   $stop=($Phase -eq 'partial-module' -and $n -eq 'module-b.fixture')
   CreateModule $n $stop
   if($stop){exit 77}
  }
 }else{
  $state=Bytes $target;$pin=Digest $state
  if($pin -cne (Digest $new) -and $pin -cne (Digest $partial) -and $pin -cne (Digest $old)){throw 'unknown_script_state'}
  $present=@()
  foreach($n in $names){
   $p=Join-Path $live $n
   if(Test-Path -LiteralPath $p){
    CheckRegular $p;$b=ModuleBytes $n;$h=Digest (Bytes $p)
    if($h -cne (Digest $b) -and -not ($n -eq 'module-b.fixture' -and $h -ceq (Digest ([byte[]]$b[0..4])))){throw 'unknown_module_state'}
    $present+= $n
   }
  }
  # Entire fixture preflight completed before any rollback write.
  if($pin -cne (Digest $old)){WriteExisting $state $old $false}
  foreach($n in $present){[IO.File]::Delete((Join-Path $live $n))}
 }
}finally{$sha.Dispose()}
