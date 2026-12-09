# Invoke-AutNightQueue.ps1 - an unattended VM queue (dev only): cycles and snapshot
# builds, one step after another (-Steps). Each step logs to
# D:\VMs\results\<vm>\night-queue.log; a failed step is logged and the queue moves on.
param([string]$Vm = 'AUT-Win11-Test', [string]$Steps = 'c4,b3,c3,bapps,capps')   # default = the last planned queue it is in now, then broken-3 (F29 DISM), then apps (hbdone restart fix), longest last); one test VM (operator 2026-11-28): build a batch (bN), cycle it (cN) until it passes, then the next
$ErrorActionPreference = 'Continue'
$here = $PSScriptRoot
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$log = Join-Path "D:\VMs\results\$Vm" 'night-queue.log'
function Write-N([string]$t) { $l = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $t; Write-Host $l; [IO.File]::AppendAllText($log, $l + "`r`n") }
$stop = Join-Path "D:\VMs\results\$Vm" 'STOP-QUEUE'   # create this file to stop after the current step
foreach ($s in ($Steps -split ',')) {
    if (Test-Path -LiteralPath $stop) { Write-N ('STOP-QUEUE found: stopping before ' + $s); break }
    Write-N ('step ' + $s + ' start')
    switch -regex ($s) {
        '^b(\d)$' { & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'broken\New-AutBrokenSnapshot.ps1') -Vm $Vm -Variant $Matches[1] *>&1 | Out-Null }
        '^c(\d)$' { $a = $(if ($Matches[1] -eq '1') { '1' } else { '0' }); & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'broken\Invoke-AutBrokenCycles.ps1') -Vm $Vm -Variants $Matches[1] -AuditFor $a *>&1 | Out-Null }
        '^bapps$' { & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'apps\New-AutAppsSnapshot.ps1') -Vm $Vm *>&1 | Out-Null }
        '^capps$' { & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'Invoke-AutVmCycle.ps1') -Vm $Vm -Snapshot 'batch' -SkipAudit *>&1 | Out-Null }
        default { Write-N ('unknown step ' + $s) }
    }
    Write-N ('step ' + $s + ' done, exit ' + $LASTEXITCODE)
}
Write-N 'queue finished'
exit 0
