# Static and object-level check only; this test never registers a task.
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$scriptPath=Join-Path $PSScriptRoot '../install-aimb-task.ps1'
$source=[IO.File]::ReadAllText((Resolve-Path $scriptPath))
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Resolve-Path $scriptPath),[ref]$tokens,[ref]$errors)
if(@($errors).Count){throw 'installer_parse_failed'}
$commands=$ast.FindAll({param($node) $node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -ieq 'New-ScheduledTaskTrigger'},$true)
if(@($commands).Count -ne 2){throw 'expected_two_task_triggers'}
foreach($command in $commands){
    $arguments=@($command.CommandElements | ForEach-Object { $_.Extent.Text })
    if($arguments -contains '-RepetitionDuration'){throw 'repetition_must_be_indefinite'}
}
if(-not $source.Contains('-RepetitionInterval')){throw 'repetition_interval_missing'}
foreach($name in @('AI-Machine-Bridge-Commands','AI-Machine-Bridge-Files','AI-Machine-Bridge-Workspace','AI-Machine-Bridge-Presence')){
    if(-not $source.Contains($name)){throw ('task_configuration_missing: '+$name)}
}
if($source -notmatch ([regex]::Escape("'AI-Machine-Bridge-Presence'")+'\s*=\s*@\{[^}]*AtLogOn\s*=\s*'+'\$false')){throw 'presence_logon_trigger_mismatch'}
foreach($name in @('AI-Machine-Bridge-Commands','AI-Machine-Bridge-Files','AI-Machine-Bridge-Workspace')){
    if($source -notmatch ([regex]::Escape("'$name'")+'\s*=\s*@\{[^}]*AtLogOn\s*=\s*'+'\$true')){throw ('logon_trigger_missing: '+$name)}
}
$trigger=New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1)
if($null -ne $trigger.Repetition.Duration){throw 'Windows repetition duration should remain unset'}
Write-Output 'PASS: installer parses, preserves four trigger patterns, and creates an indefinite repeat trigger; no task registered'
