"""Qualification of the exact transaction/Win32 primitives on a disposable Windows runner.
Never uses the live agent directory, the real Workspace task or the R12 private ZIP.
"""
import os, sys, tempfile, uuid, json, subprocess, time
from pathlib import Path
from transaction import Transaction, Journal, Hold, digest, require


def run():
    require(os.name=='nt' and os.environ.get('GITHUB_ACTIONS')=='true' and os.environ.get('RUNNER_ENVIRONMENT')=='github-hosted' and os.environ.get('RUNNER_OS')=='Windows','HOLD: disposable GitHub-hosted Windows runner only')
    from windows_backend import WindowsBackend, Handle, plain_path, normalize_task, PS
    runner=plain_path(Path(os.environ['RUNNER_TEMP']))
    name='AIMB-J2A-FIXTURE-'+uuid.uuid4().hex
    require(name.startswith('AIMB-J2A-FIXTURE-') and name!='AI-Machine-Bridge-Workspace','fixture name')
    root=Path(tempfile.mkdtemp(prefix='aimb-j2a-',dir=runner)); live=root/'live';live.mkdir()
    old=b'J2A inert baseline'; dep=b'J2A inert dependency'
    script='workspace-agent.ps1'; names=('AimbWorkspaceText.psm1','AimbWorkspaceRead.psm1','AimbWorkspaceDispatch.psm1','AimbWorkspaceCycle.psm1')
    payload={script:b'J2A inert candidate content',**{n:('J2A inert '+n).encode() for n in names}}
    (live/script).write_bytes(old);(live/'project-read.ps1').write_bytes(dep);(live/'config.json').write_bytes(b'{}');backup=root/'baseline.fixture';backup.write_bytes(old)
    def ps(code):
        return subprocess.run([str(PS),'-NoProfile','-NonInteractive','-Command',"$ErrorActionPreference='Stop'; [Console]::OutputEncoding=[Text.UTF8Encoding]::new($false);"+code],capture_output=True,encoding='utf-8',timeout=50,check=True).stdout.strip()
    # Only the random task name enters these commands; the action never reads the fixture files.
    base=f"$s=New-Object -ComObject Schedule.Service; $s.Connect(); $t=$s.GetFolder('\\').GetTask('{name}');"
    class FixtureBackend(WindowsBackend):
        def __init__(self):
            self.root=plain_path(live);self.backup=plain_path(backup);self.root_handle=Handle(self.root,dir=True,share=3)
            self.proof={'protected':{'project-read.ps1':{},'config.json':{}}}
        def status(self):
            return json.loads(ps(base+"[pscustomobject]@{enabled=[bool]$t.Enabled;instances=$t.GetInstances(0).Count;xml=$t.Xml}|ConvertTo-Json -Compress"))
        def is_quiet(self):
            s=self.status();return not s['enabled'] and s['instances']==0
        def disable_and_stop(self):
            ps(base+"$t.Enabled=$false;if($t.Enabled){throw 'disable failed'};if($t.GetInstances(0).Count -gt 0){$t.Stop(0)}")
            for _ in range(20):
                if self.is_quiet():return
                time.sleep(1)
            raise Hold('fixture not quiet')
        def restore_enabled(self,enabled):
            require(enabled and self.is_quiet(),'fixture not quiet');ps(base+"$t.Enabled=$true;if(-not $t.Enabled){throw 'enable failed'}")
    registered=False
    try:
        # Registration is for this one disposable task, not an existing task. No elevation.
        ps(f"$a=New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile -NonInteractive -Command Start-Sleep -Seconds 120'; $p=New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited; $g=New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 1) -RepetitionDuration (New-TimeSpan -Minutes 5); Register-ScheduledTask -TaskName '{name}' -Action $a -Principal $p -Trigger $g -Settings (New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 3)) | Out-Null")
        registered=True
        with FixtureBackend() as b:
            # Prove actual task activity before the suspension, not just an idle task.
            ps(f"Start-ScheduledTask -TaskName '{name}'")
            for _ in range(20):
                if b.status()['instances']>0: break
                time.sleep(1)
            require(b.status()['instances']>0,'fixture task did not start')
            baseline=b.observe(script);task=b.task_definition();protected=b.protected_snapshot();j=root/'journal.jsonl'
            t=Transaction(b,Journal(j,True),old,payload,digest(dep));t.apply()
            require(b.is_quiet() and b.task_definition()==task,'native scheduler drift')
            require(b.observe(script)['id']==baseline['id'],'native identity drift')
            require(b.protected_snapshot()==protected,'protected drift')
            print('PASS native apply and task quiescence',flush=True)
            # Reopen the journal before invoking rollback (not a simulated power failure).
            t=Transaction(b,Journal(j),old,payload,digest(dep));t.rollback();t.release_baseline()
            require(b.observe(script)==baseline and b.task_definition()==task and b.enabled(),'native rollback mismatch')
            require(all(b.absent(n) for n in names),'modules remain')
            print('PASS native rollback, exact same file object, task enabled restored',flush=True)
            # Verify the actual Win32 collision guard without changing the existing file.
            (live/names[0]).write_bytes(b'inert collision')
            t=Transaction(b,Journal(root/'collision.jsonl',True),old,payload,digest(dep))
            try:t.apply()
            except Hold:pass
            else:raise AssertionError('collision allowed')
            require(b.enabled() and (live/names[0]).read_bytes()==b'inert collision','collision caused change')
            print('PASS native collision refusal',flush=True)
    finally:
        if registered:
            ps(f"if((Get-ScheduledTask -TaskName '{name}').State -eq 'Running'){{Stop-ScheduledTask -TaskName '{name}'}};Unregister-ScheduledTask -TaskName '{name}' -Confirm:$false")
        # Only a freshly created fixture directory, never the live agent.
        import shutil
        shutil.rmtree(root)
    print('J2A_NATIVE_FIXTURE 3/3 PASS; fixture only; no production admission',flush=True)

if __name__=='__main__':run()
