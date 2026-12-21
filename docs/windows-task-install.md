# Windows task installer

`install-aimb-task.ps1` registers one scheduled task from an owner-local agent
directory. It does not copy agent files. The directory must contain the named
agent script and `run-hidden-agent.vbs`; this allows private file/workspace
agents to remain outside the public source tree.

Examples:

```powershell
# Preview a task registration without changing Task Scheduler.
.\install-aimb-task.ps1 -TaskName AI-Machine-Bridge-Commands `
  -AgentRoot "$env:USERPROFILE\AI_Machine_Bridge_Agent" -WhatIf

# Register a missing task. Registration prompts for confirmation.
.\install-aimb-task.ps1 -TaskName AI-Machine-Bridge-Commands `
  -AgentRoot "$env:USERPROFILE\AI_Machine_Bridge_Agent"

# Replace an existing task and start it after registration.
.\install-aimb-task.ps1 -TaskName AI-Machine-Bridge-Commands `
  -AgentRoot "$env:USERPROFILE\AI_Machine_Bridge_Agent" `
  -ReplaceExisting -Start
```

The installer uses `wscript.exe` to invoke the hidden launcher, limits the
principal to the current interactive user, sets `MultipleInstances` to
`IgnoreNew`, and allows a periodic trigger to recover a stopped task. It
checks that the supplied launcher hides PowerShell and waits for the agent. It
registers without starting by default. `-ReplaceExisting` is required to
replace an existing task; `-Start` requests an immediate start. `-WhatIf`
previews registration and does not change a task.

The repetition duration is omitted, which makes the scheduler repeat
indefinitely according to the [Task Scheduler repetition schema](https://learn.microsoft.com/en-us/windows/win32/taskschd/taskschedulerschema-duration-repetitiontype-element).
The current installed schedule was updated in place, preserving its action and
running process. Stopping a running WScript task can leave its hidden PowerShell
child alive, so verify the process tree before and after any stop/restart. This
script is task registration plumbing; it does not provision agent credentials,
copy private agents, or establish full-system recovery.
