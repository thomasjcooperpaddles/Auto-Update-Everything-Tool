# Invoke-AutVmCycle.ps1 - one full test cycle in the throwaway VM (dev only).
#   1. restore "clean" (or -Snapshot), start headless, wait for the guest
#   2. copy the dev tree (minus logs / state / results) to C:\AutoUpdateTool + runner
#   3. -Audit -DevMode -> expect exit 5
#   4. -Auto -DevMode -> 0, or 1 = restart: restart the guest and let the resume task
#      carry on, up to 4 restarts
#   5. copy logs / state back to D:\VMs\results\<vm>\<cycle>\ and summarise
param(
    [string]$Vm = 'AUT-Win11-Test',   # one test VM; the baseline is never tested
    [string]$Snapshot = 'batch',
    [string]$Source = '',   # default: the dev tree two levels up (set below - $MyInvocation is null here under -File)
    [string]$ResultsRoot = 'D:\VMs\results',
    [switch]$SkipAudit, [switch]$SkipAuto,
    [int]$MaxRestarts = 4
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
if ([string]::IsNullOrEmpty($Source)) { $Source = Split-Path -Parent (Split-Path -Parent $here) }
Import-Module (Join-Path $here 'AutVm.psm1') -Force -DisableNameChecking
Assert-AutSingleTestVm -Vm $Vm
$cycle = (Get-Date).ToString('yyyyMMdd-HHmmss')
$res = Join-Path (Join-Path $ResultsRoot $Vm) $cycle
New-Item -ItemType Directory -Path $res -Force | Out-Null
Set-AutVmLog -Path (Join-Path $res 'cycle.log')
$acc = (Get-AutVmAccountFor -Path (Join-Path $here 'accounts.json') -Vm $Vm)
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
Write-AutVmLog ('=== cycle ' + $cycle + ' on ' + $Vm + ' from snapshot ' + $Snapshot + '; source ' + $Source)

# 1. Clean state
if ((Get-AutVmState $Vm) -ne 'poweroff' -and (Get-AutVmState $Vm) -ne 'saved' -and (Get-AutVmState $Vm) -ne 'aborted') { Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null; Start-Sleep 5 }
$r = Invoke-AutVbm -Arguments @('snapshot', $Vm, 'restore', $Snapshot); if ($r.Exit -ne 0) { throw ('snapshot restore failed: ' + $r.Out) }
# One VM at 16 GB. A snapshot taken at 8 GB restores at 8 GB, so a powered-off one gets
# 16 GB here (a running-state snapshot keeps its size until its batch is rebuilt).
$mi = (Invoke-AutVbm -Arguments @('showvminfo', $Vm, '--machinereadable') -Quiet).Out
$mm = [regex]::Match($mi, '(?m)^memory=(\d+)'); $vs = [regex]::Match($mi, '(?m)^VMState="([^"]+)"')
if ($mm.Success -and [int]$mm.Groups[1].Value -ne 16384) {
    if ($vs.Success -and $vs.Groups[1].Value -eq 'poweroff') { $r = Invoke-AutVbm -Arguments @('modifyvm', $Vm, '--memory', '16384'); Write-AutVmLog ('memory ' + $mm.Groups[1].Value + ' MB -> 16384 MB: exit ' + $r.Exit) }
    else { Write-AutVmLog ('memory stays ' + $mm.Groups[1].Value + ' MB: snapshot ' + $Snapshot + ' is a running-state snapshot (rebuild the batch for 16 GB)') }
}
$r = Invoke-AutVbm -Arguments @('startvm', $Vm, '--type', 'headless'); if ($r.Exit -ne 0) { throw ('startvm failed: ' + $r.Out) }
if (-not (Wait-AutVmGuest -Vm $Vm -TimeoutMin 20)) { throw 'guest not ready' }
Start-Sleep -Seconds 30   # let the desktop settle after auto-logon

# 2. Stage + copy the tool
$stage = Join-Path $res 'stage\AutoUpdateTool'
$robo = Join-Path $env:SystemRoot 'System32\robocopy.exe'
# dev\vm is the harness itself (and accounts.json holds the VM password): never copied in.
& $robo $Source $stage /E /NFL /NDL /NJH /NJS /NP /XD (Join-Path $Source 'logs') (Join-Path $Source 'state') (Join-Path $Source 'tests\results') (Join-Path $Source 'dev\vm') | Out-Null
if ($LASTEXITCODE -ge 8) { throw ('robocopy stage failed with exit ' + $LASTEXITCODE + ' (0-7 = success)') }
foreach ($d in 'logs', 'state\machines') { New-Item -ItemType Directory -Path (Join-Path $stage $d) -Force | Out-Null }
if (-not (Test-Path -LiteralPath (Join-Path $stage 'dev\DEV_MODE'))) { throw 'dev\DEV_MODE missing in the stage: dev mode needed off-USB' }
$r = Copy-AutVmTo -Vm $Vm -Account $acc -Source $stage -Dest 'C:\'; if ($r.Exit -ne 0) { throw ('copy tool failed: ' + $r.Out) }
$r = Copy-AutVmTo -Vm $Vm -Account $acc -Source (Join-Path $here 'runner.ps1') -Dest 'C:\aut'; if ($r.Exit -ne 0) { throw ('copy runner failed: ' + $r.Out) }
# With the flag file D:\VMs\results\<vm>\LIVE-ON, start the live sidecar before the
# tool, while AUT-Runner is still free. The sidecar is one more powershell.exe, so the
# resume poll's "ps=0" never fires; the hbdone / complete checks still do.
if (Test-Path -LiteralPath (Join-Path (Join-Path $ResultsRoot $Vm) 'LIVE-ON')) {
    foreach ($f in 'live-sidecar.ps1', 'live-setup.ps1') { $r = Copy-AutVmTo -Vm $Vm -Account $acc -Source (Join-Path $here ('live\' + $f)) -Dest 'C:\aut'; if ($r.Exit -ne 0) { Write-AutVmLog ('LIVE: copy ' + $f + ' failed: ' + $r.Out) } }
    $lv = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id 'live-setup' -Exe 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'C:\aut\live-setup.ps1') -TimeoutMin 5 -HostOut (Join-Path $res 'live-setup')
    Write-AutVmLog ('LIVE: sidecar setup ok=' + $lv.Ok + ' exit=' + $lv.Exit + ' ' + $lv.Console)
}
$sum = [ordered]@{ cycle = $cycle; vm = $Vm; snapshot = $Snapshot; audit = $null; auto = @() }

function Get-GuestRunSummary([string]$Label) {
    $dst = Join-Path $res $Label
    $cp = Copy-AutVmFromChecked -Vm $Vm -Account $acc -Source 'C:\AutoUpdateTool\logs' -Dest $dst   # count-checked (copyfrom lost files silently once)
    Write-AutVmLog ('logs copied: guest ' + $cp.Guest + ' file(s), host ' + $cp.Host + $(if ($cp.Zip) { ' (via zip)' } else { '' }) + $(if ($cp.Guest -gt $cp.Host) { ' - STILL SHORT' } else { '' }))
    Copy-AutVmFrom -Vm $Vm -Account $acc -Source 'C:\AutoUpdateTool\state' -Dest $dst | Out-Null
    Copy-AutVmFrom -Vm $Vm -Account $acc -Source 'C:\aut\out' -Dest $dst | Out-Null
    # ProgramData\AutoUpdateTool only exists while a resume is armed (or a disarm failed).
    $pd = Invoke-AutVmRun -Vm $Vm -Account $acc -Exe 'C:\Windows\System32\cmd.exe' -Arguments @('/c', 'if exist C:\ProgramData\AutoUpdateTool (echo PRESENT) else (echo ABSENT)') -TimeoutSec 60
    if ($pd.Out -match 'PRESENT') { Copy-AutVmFrom -Vm $Vm -Account $acc -Source 'C:\ProgramData\AutoUpdateTool' -Dest $dst | Out-Null } else { Write-AutVmLog 'ProgramData\AutoUpdateTool absent (no resume armed)' }
    $runs = @(Get-ChildItem -LiteralPath (Join-Path $dst 'logs') -Directory -ErrorAction SilentlyContinue)   # presence test
    $out = @()
    foreach ($rd in $runs) {
        $ev = @(Get-Content -LiteralPath (Join-Path $rd.FullName 'events.jsonl') -ErrorAction SilentlyContinue | ForEach-Object { try { $_ | ConvertFrom-Json } catch { } })   # presence test
        $sm = $null; $sp = Join-Path $rd.FullName 'summary.json'; if (Test-Path -LiteralPath $sp) { $sm = [IO.File]::ReadAllText($sp) | ConvertFrom-Json }
        $bad = @($ev | Where-Object { $_.kind -eq 'error' -or $_.kind -eq 'failed' })
        $out += [ordered]@{ run = $rd.Name; events = $ev.Count; exit = $(if ($sm) { $sm.exit_code } else { $null }); errors_failed = $bad.Count; bad = @($bad | ForEach-Object { [string]$_.stage + ' ' + [string]$_.module + ' ' + [string]$_.kind + ' ' + [string]$_.target + ' :: ' + [string]$_.message }) }
    }
    return $out
}

# 3. Audit
if (-not $SkipAudit) {
    Write-AutVmLog '--- audit run'
    $a = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id 'audit' -Exe 'C:\AutoUpdateTool\Start-AutoUpdate.cmd' -Arguments @('-Audit', '-DevMode') -TimeoutMin 60
    Write-AutVmLog ('audit: ok=' + $a.Ok + ' exit=' + $a.Exit + ' ' + $a.Console)
    $sum.audit = [ordered]@{ exit = $a.Exit; ok = $a.Ok; runs = @(Get-GuestRunSummary 'audit') }
}

# 4. Auto + restarts
if (-not $SkipAuto) {
    # A pending restart refuses the write stages (exit 2, "Restart, wait a few minutes,
    # then run again"), and Windows' own updater can leave one during the Audit leg - so
    # the harness restarts first, and once more if Auto gets refused for it.
    $pend = Test-AutVmRestartPending -Vm $Vm -Account $acc
    if ($pend) {
        $sum.pre_auto_restart = $pend
        if (-not (Restart-AutVmGuest -Vm $Vm -Account $acc -Why ('restart pending before Auto: ' + $pend))) { throw 'guest did not come back after the pre-Auto restart' }
    }
    Write-AutVmLog '--- auto run'
    $a = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id 'auto' -Exe 'C:\AutoUpdateTool\Start-AutoUpdate.cmd' -Arguments @('-Auto', '-DevMode') -TimeoutMin 240
    Write-AutVmLog ('auto leg 1: ok=' + $a.Ok + ' exit=' + $a.Exit + ' ' + $a.Console)
    if ($a.Exit -eq 2) {
        $pend = Test-AutVmRestartPending -Vm $Vm -Account $acc
        if ($pend -and (Restart-AutVmGuest -Vm $Vm -Account $acc -Why ('Auto refused (exit 2) with a restart pending: ' + $pend))) {
            $sum.auto += [ordered]@{ leg = 0; exit = 2; ok = $a.Ok; note = ('refused, restart pending (' + $pend + '); restarted and ran again') }
            $a = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id 'auto' -Exe 'C:\AutoUpdateTool\Start-AutoUpdate.cmd' -Arguments @('-Auto', '-DevMode') -TimeoutMin 240
            Write-AutVmLog ('auto leg 1 (after the restart): ok=' + $a.Ok + ' exit=' + $a.Exit + ' ' + $a.Console)
        }
    }
    if ($a.Exit -eq 3) {
        # Exit 3 = writes aborted (e.g. "System Restore did not answer ... Restart, wait a
        # few minutes" while Windows held VSS). The harness does that user step ONCE:
        # restart, wait 10 min, run again. The tool's own rule doesn't change.
        $sum.auto += [ordered]@{ leg = 0; exit = 3; ok = $a.Ok; note = 'aborted (exit 3): restarted, waited 10 min, ran again as the tool tells the operator' }
        if (Restart-AutVmGuest -Vm $Vm -Account $acc -Why 'tool exit 3 (writes aborted): the operator step "restart, wait a few minutes, then run again"') {
            Start-Sleep -Seconds 600
            $a = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id 'auto' -Exe 'C:\AutoUpdateTool\Start-AutoUpdate.cmd' -Arguments @('-Auto', '-DevMode') -TimeoutMin 240
            Write-AutVmLog ('auto leg 1 (after exit 3, restart and 10 min): ok=' + $a.Ok + ' exit=' + $a.Exit + ' ' + $a.Console)
        }
    }
    $sum.auto += [ordered]@{ leg = 1; exit = $a.Exit; ok = $a.Ok }
    $leg = 1
    $exit = $a.Exit
    while ($exit -eq 1 -and $leg -le $MaxRestarts) {
        $leg++
        Write-AutVmLog ('restart requested: restarting the guest (leg ' + $leg + ')')
        Invoke-AutVmRun -Vm $Vm -Account $acc -Exe 'C:\Windows\System32\shutdown.exe' -Arguments @('/r', '/t', '5', '/f') | Out-Null
        Start-Sleep -Seconds 90
        if (-not (Wait-AutVmGuest -Vm $Vm -TimeoutMin 40)) { Write-AutVmLog 'guest did not come back'; break }
        # The resume task runs at logon; wait until the run is complete (or 4 h).
        $deadline = (Get-Date).AddHours(4); $state = 'running'
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Seconds 60
            $q = Invoke-AutVmRun -Vm $Vm -Account $acc -Exe $ps -Arguments @('-NoProfile', '-Command', "`$t = Get-ScheduledTask -TaskName AutoUpdateTool-Resume -ErrorAction SilentlyContinue; `$r = Get-ChildItem C:\AutoUpdateTool\state\machines -Recurse -Filter resume.json -ErrorAction SilentlyContinue | Select-Object -First 1; `$j = if (`$r) { Get-Content -Raw `$r.FullName | ConvertFrom-Json } else { `$null }; `$p = Get-Process powershell -ErrorAction SilentlyContinue | Where-Object { `$_.Id -ne `$PID }; `$h = Get-ChildItem C:\AutoUpdateTool\logs -Recurse -Filter heartbeat.json -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1; `$b = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime; `$hd = [bool](`$h -and `$h.LastWriteTime -gt `$b -and (Get-Content -Raw `$h.FullName | ConvertFrom-Json).done); `$pc = @(Get-CimInstance Win32_Process | Where-Object { `$_.Name -eq 'powershell.exe' -and `$_.ProcessId -ne `$PID } | ForEach-Object { [string]`$_.ProcessId + '<' + [string]`$_.ParentProcessId + '@' + `$(if (`$_.CreationDate) { `$_.CreationDate.ToString('HH:mm') } else { '?' }) }); 'task=' + [bool]`$t + ' complete=' + [bool](`$j -and `$j.complete) + ' next=' + `$(if (`$j) { `$j.next_stage } else { '' }) + ' count=' + `$(if (`$j) { `$j.resume_count } else { '' }) + ' ps=' + @(`$p).Count + ' hbdone=' + `$hd + ' psn=' + (`$pc -join ' | ')") -TimeoutSec 120   # presence test
            Write-AutVmLog ('resume poll: ' + $q.Out.Trim())
            if ($q.Out -match 'complete=True') { $state = 'complete'; break }
            # "ps=0" alone missed a resumed leg that asked for a 2nd restart (other
            # PowerShell processes stayed), and the harness sat out its 4 h. A run that
            # ended in THIS boot (heartbeat done=true) and isn't complete = stopped for
            # another restart. (The guest account can't read an elevated process's
            # command line, hence pid / parent / start time.)
            if ($q.Out -match 'task=True' -and $q.Out -match 'complete=False' -and ($q.Out -match 'ps=0\b' -or $q.Out -match 'hbdone=True')) { $state = 'stopped-again'; break }
        }
        $sum.auto += [ordered]@{ leg = $leg; state = $state }
        if ($state -eq 'complete') { $exit = 0 } elseif ($state -eq 'stopped-again') { $exit = 1 } else { $exit = $null }
    }
    $sum.auto += [ordered]@{ final = $exit; runs = @(Get-GuestRunSummary 'auto') }
}
# 5b. Machine state after the cycle - what the tool's log can't prove (PowerToys not
# starting at logon, leftover startup entries, the planted faults). 3 min after logon.
Start-Sleep -Seconds 180
$r = Copy-AutVmTo -Vm $Vm -Account $acc -Source (Join-Path $here 'post-check.ps1') -Dest 'C:\aut'
$pc = Invoke-AutVmRun -Vm $Vm -Account $acc -Exe $ps -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'C:\aut\post-check.ps1') -TimeoutSec 300
Copy-AutVmFrom -Vm $Vm -Account $acc -Source 'C:\aut\post-check.json' -Dest $res | Out-Null
Write-AutVmLog ('post-check: exit ' + $pc.Exit + '; ' + $(if (Test-Path -LiteralPath (Join-Path $res 'post-check.json')) { 'post-check.json copied' } else { 'post-check.json MISSING' }))
[IO.File]::WriteAllText((Join-Path $res 'cycle-summary.json'), (ConvertTo-Json -InputObject $sum -Depth 8))
Write-AutVmLog ('=== cycle done; results in ' + $res)
$res
exit 0
