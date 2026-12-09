# Invoke-AutPlanLoop.ps1 - runs a test VM round after round from a plan file (dev only),
# most common faults first, until stopped.
#
# Plan:  D:\VMs\results\<vm>\test-plan.json
#        { "rounds": [ { "name": "r6-wu-stuck", "steps": ["b6","c6"], "why": "..." }, ... ] }
#        optional: "once": true (pass 1 only), "later": true (pass 2+ only). Read again
#        before every round, so rounds added while it runs get picked up.
# State: D:\VMs\results\<vm>\test-plan-state.json { pass; done }. When every round is
#        done, the next pass runs them all again with the latest code.
# Steps: bN = build broken variant N, cN = cycle it, aN = build the normal machine with
#        older apps (a0) plus scenario N, ca = cycle the normal machine, g1 = the start
#        gates + a real launch from a virtual USB stick. A failed build skips the rest
#        of its round.
# Stop:  D:\VMs\results\<vm>\STOP-QUEUE (checked before every step).
# Handover: -WaitForPids = the old loop's processes; once they've ended, the STOP-QUEUE
#        they were stopped with is removed once and this loop takes over.
param(
    [Parameter(Mandatory = $true)][string]$Vm,
    [double]$MinFreeGb = 18,   # one VM at 16 GB + 2 GB host margin
    [string]$WaitForPids = ''   # "123,456"
)
# As [int[]], "-File ... -WaitForPids 16488,4760" bound as ONE number (164884760): the
# handover didn't wait and started a build on a VM whose cycle was still running. So
# it's a string, split here; anything that isn't a number stops the script.
$waitIds = @(([string]$WaitForPids) -split '[,; ]+' | Where-Object { $_ } | ForEach-Object { [int]$_ })   # own variable - the [string] parameter would turn the array back into text
$ErrorActionPreference = 'Continue'
$here = $PSScriptRoot
# One VM only, and stop on any host disk error.
Import-Module (Join-Path $here 'AutVm.psm1') -Force -DisableNameChecking
Assert-AutSingleTestVm -Vm $Vm
$diskSince = Get-Date
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$vbm = 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe'
$dir = Join-Path 'D:\VMs\results' $Vm
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$log = Join-Path $dir 'night-queue.log'
$stop = Join-Path $dir 'STOP-QUEUE'
$planFile = Join-Path $dir 'test-plan.json'
$stateFile = Join-Path $dir 'test-plan-state.json'
function Write-L([string]$t) { $l = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $t; Write-Host $l; [IO.File]::AppendAllText($log, $l + "`r`n") }
function Read-State {
    if (Test-Path -LiteralPath $stateFile) { try { $s = [IO.File]::ReadAllText($stateFile) | ConvertFrom-Json; return [pscustomobject]@{ pass = [int]$s.pass; done = @($s.done | Where-Object { $_ }) } } catch { } }
    return [pscustomobject]@{ pass = 1; done = @() }
}
function Save-State($s) { [IO.File]::WriteAllText($stateFile, (ConvertTo-Json -InputObject ([ordered]@{ pass = $s.pass; done = @($s.done) }) -Depth 3)) }
function Invoke-Step([string]$s) {
    $m = [regex]::Match($s, '^([bcag])(\d+|a)$')
    if (-not $m.Success) { Write-L ('unknown step ' + $s); return 99 }
    $k = $m.Groups[1].Value; $n = $m.Groups[2].Value
    if ($k -eq 'b') { & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'broken\New-AutBrokenSnapshot.ps1') -Vm $Vm -Variant $n *>&1 | Out-Null }
    elseif ($k -eq 'c' -and $n -eq 'a') { & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'Invoke-AutVmCycle.ps1') -Vm $Vm -Snapshot 'batch' -SkipAudit *>&1 | Out-Null }
    elseif ($k -eq 'c') { $au = $(if ($n -eq '1') { '1' } else { '0' }); & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'broken\Invoke-AutBrokenCycles.ps1') -Vm $Vm -Variants $n -AuditFor $au *>&1 | Out-Null }
    elseif ($k -eq 'g') { & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'gates\Invoke-AutGateTests.ps1') -Vm $Vm *>&1 | Out-Null }   # start gates + real USB launch (gN: N unused)
    elseif ($k -eq 'a' -and $n -ne 'a') { & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'apps\New-AutAppsSnapshot.ps1') -Vm $Vm -Scenario $n *>&1 | Out-Null }
    else { Write-L ('unknown step ' + $s); return 99 }
    return $LASTEXITCODE
}

# Handover from the old loop.
if ($waitIds.Count -gt 0) {
    Write-L ('plan loop waits for the old loop to finish its current step (pids ' + ($waitIds -join ',') + ')')
    while (@($waitIds | Where-Object { $null -ne (Get-Process -Id $_ -ErrorAction SilentlyContinue) }).Count -gt 0) { Start-Sleep -Seconds 30 }   # presence test (ended = gone)
    if (Test-Path -LiteralPath $stop) { Remove-Item -LiteralPath $stop -Force; Write-L 'handover: STOP-QUEUE that stopped the old loop removed' }
}
Write-L ('plan loop starts: ' + $planFile)
while ($true) {
    if (Test-Path -LiteralPath $stop) { Write-L 'STOP-QUEUE found: plan loop ends'; break }
    $plan = $null
    try { $plan = [IO.File]::ReadAllText($planFile) | ConvertFrom-Json } catch { Write-L ('plan unreadable: ' + $_.Exception.Message + ' (retry in 5 min)'); Start-Sleep -Seconds 300; continue }
    $rounds = @($plan.rounds | Where-Object { $_ -and $_.name })
    if ($rounds.Count -eq 0) { Write-L 'plan has no rounds (retry in 5 min)'; Start-Sleep -Seconds 300; continue }
    $st = Read-State
    # "once": pass 1 only; "later": pass 2 and after only.
    $cur = $st.pass
    $rounds = @($rounds | Where-Object { -not (($_.PSObject.Properties['once'] -and [bool]$_.once -and $cur -gt 1) -or ($_.PSObject.Properties['later'] -and [bool]$_.later -and $cur -lt 2)) })
    $next = @($rounds | Where-Object { @($st.done) -notcontains [string]$_.name }) | Select-Object -First 1
    if ($null -eq $next) { $st.pass++; $st.done = @(); Save-State $st; Write-L ('pass ' + $st.pass + ' starts: every round again with the latest code'); continue }
    # Memory gate (skipped while this VM itself is still running).
    $waited = 0
    while ($true) {
        $info = & $vbm showvminfo $Vm --machinereadable 2>&1 | Out-String
        if ($info -match '(?m)^VMState="(running|paused|starting|restoring)"') { break }
        $free = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB
        if ($free -ge $MinFreeGb -or (Test-Path -LiteralPath $stop)) { break }
        if ($waited % 600 -eq 0) { Write-L ('waiting for host memory: ' + [Math]::Round($free, 1) + ' GB free, need ' + $MinFreeGb) }
        Start-Sleep -Seconds 60; $waited += 60
    }
    Write-L ('round ' + $next.name + ' (pass ' + $st.pass + ') starts: ' + (@($next.steps) -join ',') + ' - ' + [string]$next.why)
    $stopped = $false; $roundSw = [Diagnostics.Stopwatch]::StartNew()
    foreach ($s in @($next.steps)) {
        if (Stop-AutOnHostDiskError -Since $diskSince -Vm $Vm) { Write-L ('HOST DISK ERROR in the System log: VM powered off, STOP-QUEUE set, plan loop ends before ' + $s); exit 3 }
        if (Test-Path -LiteralPath $stop) { Write-L ('STOP-QUEUE found: stopping before ' + $s); $stopped = $true; break }
        Write-L ('step ' + $s + ' start')
        $code = Invoke-Step ([string]$s)
        Write-L ('step ' + $s + ' done, exit ' + $code)
        if ($s -match '^[ba]\d+$' -and $code -ne 0) { Write-L ('build ' + $s + ' failed: rest of round ' + $next.name + ' skipped'); break }
    }
    if ($stopped) { continue }
    $st = Read-State; $st.done = @($st.done) + @([string]$next.name); Save-State $st
    Write-L ('round ' + $next.name + ' done')
    # A round that ends within 2 min ran nothing real (all steps failed at once, e.g.
    # VirtualBox down): pause 10 min instead of spinning.
    if ($roundSw.Elapsed.TotalSeconds -lt 120) {
        Write-L ('round ' + $next.name + ' ended in ' + [int]$roundSw.Elapsed.TotalSeconds + ' s (nothing ran?): pausing 10 min')
        for ($i = 0; $i -lt 20 -and -not (Test-Path -LiteralPath $stop); $i++) { Start-Sleep -Seconds 30 }
    }
}
exit 0
