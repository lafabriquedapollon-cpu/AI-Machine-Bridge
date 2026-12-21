Option Explicit
Dim shell, fso, powershell, agentScript, command
Set shell = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
If WScript.Arguments.Count <> 1 Then WScript.Quit 2
agentScript = WScript.Arguments(0)
If Not fso.FileExists(agentScript) Then WScript.Quit 3
powershell = shell.ExpandEnvironmentStrings("%SystemRoot%") & "\System32\WindowsPowerShell\v1.0\powershell.exe"
command = Chr(34) & powershell & Chr(34) & " -NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File " & Chr(34) & agentScript & Chr(34)
shell.Run command, 0, True
