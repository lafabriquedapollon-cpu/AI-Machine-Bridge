$ErrorActionPreference='Stop'
if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT'){throw 'hosted_windows_only'}
$tag=[Guid]::NewGuid().ToString('N')
$old=$null;$new=$null
function New-FixtureCert([string]$suffix){
 New-SelfSignedCertificate -Subject ('CN=AIMB-REC-'+$tag+'-'+$suffix) -CertStoreLocation 'Cert:\CurrentUser\My' -KeyAlgorithm RSA -KeyLength 2048 -KeyExportPolicy NonExportable -NotAfter (Get-Date).AddDays(1)
}
function Sign-Fixture($cert,[byte[]]$bytes){
 $rsa=[Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert)
 try{ return ,$rsa.SignData($bytes,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1) }finally{$rsa.Dispose()}
}
function Verify-Fixture($cert,[byte[]]$bytes,[byte[]]$signature){
 $rsa=[Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPublicKey($cert)
 try{return $rsa.VerifyData($bytes,$signature,[Security.Cryptography.HashAlgorithmName]::SHA256,[Security.Cryptography.RSASignaturePadding]::Pkcs1)}finally{$rsa.Dispose()}
}
try{
 $old=New-FixtureCert 'old'
 $new=New-FixtureCert 'new'
 if($old.Thumbprint -eq $new.Thumbprint){throw 'same_certificate'}
 $challenge=[Text.Encoding]::UTF8.GetBytes('synthetic explicit admission '+$tag)
 $oldSig=Sign-Fixture $old $challenge
 $newSig=Sign-Fixture $new $challenge
 if(-not (Verify-Fixture $old $challenge $oldSig)){throw 'old_signature_invalid'}
 if(Verify-Fixture $old $challenge $newSig){throw 'new_identity_accepted_before_admission'}
 # Local fixture verifier replaces its trust pin explicitly; no production enrollment.
 $fixtureTrust=$new
 if(-not (Verify-Fixture $fixtureTrust $challenge $newSig)){throw 'new_signature_invalid'}
 if(Verify-Fixture $fixtureTrust $challenge $oldSig){throw 'old_identity_accepted_after_admission'}
 Write-Host 'PASS: independent non-exportable synthetic key; old/new pin transition; prior signature rejected'
}finally{
 foreach($c in @($old,$new)){if($null -ne $c){$p='Cert:\CurrentUser\My\'+$c.Thumbprint;if(Test-Path -LiteralPath $p){Remove-Item -LiteralPath $p -DeleteKey -Force};if(Test-Path -LiteralPath $p){throw 'certificate_cleanup_failed'}}}
}
Write-Host 'PASS: exact temporary certificates removed'
Write-Host 'R14_REC_READY_CERT: 2/2 PASS; fixture trust only; real reenrollment not certified'
