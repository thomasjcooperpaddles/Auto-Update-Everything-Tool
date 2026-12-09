# Invoke-AutTestLoop.ps1 - runs a VM queue round after round (dev only), one loop per
# test VM. Each round = Invoke-AutNightQueue.ps1. Stop it by creating
# D:\VMs\results\<vm>\STOP-QUEUE (checked before every step and round). MaxRounds 0 =
# until stopped. Waits if the host is short on memory instead of paging.
param(
    [Parameter(Mandatory = $true)][string]$Vm,
    [Parameter(Mandatory = $true)][string]$Steps,
    [int]$MaxRounds = 0,
    [double]$MinFreeGb = 9
)
$ErrorActionPreference = 'Continue'
$here = $PSScriptRoot
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$dir = Join-Path 'D:\VMs\results' $Vm
New-Item -ItemType Directory -Path $dir -Force | Out-Null
$log = Join-Path $dir 'night-queue.log'
$stop = Join-Path $dir 'STOP-QUEUE'
function Write-L([string]$t) { $l = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $t; Write-Host $l; [IO.File]::AppendAllText($log, $l + "`r`n") }
$round = 0
while ($MaxRounds -le 0 -or $round -lt $MaxRounds) {
    if (Test-Path -LiteralPath $stop) { Write-L ('STOP-QUEUE found: loop ends after ' + $round + ' round(s)'); break }
    # Memory gate: the next VM needs 8 GB; keep the host out of paging. Skipped while
    # this VM is still running (its memory's already taken).
    $waited = 0
    while ($true) {
        $info = & 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe' showvminfo $Vm --machinereadable 2>&1 | Out-String
        if ($info -match '(?m)^VMState="(running|paused|starting|restoring)"') { break }
        $free = (Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory / 1MB
        if ($free -ge $MinFreeGb -or (Test-Path -LiteralPath $stop)) { break }
        if ($waited % 600 -eq 0) { Write-L ('waiting for host memory: ' + [Math]::Round($free, 1) + ' GB free, need ' + $MinFreeGb) }
        Start-Sleep -Seconds 60; $waited += 60
    }
    if (Test-Path -LiteralPath $stop) { continue }
    $round++
    Write-L ('loop round ' + $round + ' starts: ' + $Steps)
    & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'Invoke-AutNightQueue.ps1') -Vm $Vm -Steps $Steps *>&1 | Out-Null
    Write-L ('loop round ' + $round + ' done')
}
exit 0
