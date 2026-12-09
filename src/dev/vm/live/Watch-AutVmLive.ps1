# Watch-AutVmLive.ps1 - HOST side of the live loop (dev only). Every PollSec it mirrors
# new lines of the guest's C:\aut\live\live.log into D:\VMs\results\<vm>\live\live.log
# ("G " prefix), plus host notes ("H "): VM state changes, new queue lines, the guest
# clock vs the host. Stops when D:\VMs\results\<vm>\live\STOP-WATCH exists.
param([string]$Vm = 'AUT-Win11-Test', [int]$PollSec = 60)
$ErrorActionPreference = 'Continue'
$vmDir = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $vmDir 'AutVm.psm1') -Force -DisableNameChecking
$acc = (Get-AutVmAccountFor -Path (Join-Path $vmDir 'accounts.json') -Vm $Vm)
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$liveDir = Join-Path "D:\VMs\results\$Vm" 'live'
if (-not (Test-Path -LiteralPath $liveDir)) { New-Item -ItemType Directory -Path $liveDir -Force | Out-Null }
$out = Join-Path $liveDir 'live.log'
$queueLog = Join-Path "D:\VMs\results\$Vm" 'night-queue.log'
function Add-HostLine([string]$t) { [IO.File]::AppendAllText($out, ('H ' + [DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $t + "`r`n")) }
$seen = 0; $lastState = ''; $qLines = $(if (Test-Path -LiteralPath $queueLog) { @(Get-Content -LiteralPath $queueLog).Count } else { 0 }); $lastOff = $null
Add-HostLine ('WATCH start (poll ' + $PollSec + ' s)')
$diskSince = Get-Date
while (-not (Test-Path -LiteralPath (Join-Path $liveDir 'STOP-WATCH'))) {
    # Host storage errors (stornvme / disk / Ntfs) stop the VM and the loop at once -
    # the VM's disk and all the results live on D:.
    if (Stop-AutOnHostDiskError -Since $diskSince -Vm $Vm) { Add-HostLine 'ALERT HOST DISK ERROR: VM powered off, STOP-QUEUE set (see the System log)'; break }
    if (Test-Path -LiteralPath $queueLog) {
        $q = @(Get-Content -LiteralPath $queueLog)
        if ($q.Count -gt $qLines) { foreach ($l in $q[$qLines..($q.Count - 1)]) { Add-HostLine ('QUEUE ' + $l) }; $qLines = $q.Count }
    }
    $st = Get-AutVmState $Vm
    if ($st -ne $lastState) { Add-HostLine ('VM ' + $st); $lastState = $st }
    if ($st -eq 'running') {
        $cmd = "`$l = @(Get-Content -LiteralPath 'C:\aut\live\live.log' -ErrorAction SilentlyContinue); 'N=' + `$l.Count; 'UTC=' + [DateTime]::UtcNow.ToString('o'); `$l | Select-Object -Skip " + $seen   # presence test (no sidecar yet = 0 lines)
        $t0 = [DateTime]::UtcNow
        $r = Invoke-AutVmRun -Vm $Vm -Account $acc -Exe $ps -Arguments @('-NoProfile', '-Command', $cmd) -TimeoutSec 90
        if ($r.Exit -eq 0) {
            $lines = @(([string]$r.Out) -split "`r?`n")
            $m = [regex]::Match([string]$r.Out, 'N=(\d+)')
            if ($m.Success) {
                $n = [int]$m.Groups[1].Value
                if ($n -lt $seen) {
                    Add-HostLine ('NEW GUEST LOG (' + $n + ' lines, was ' + $seen + '): snapshot restored or a new cycle')
                    $seen = 0
                    $r = Invoke-AutVmRun -Vm $Vm -Account $acc -Exe $ps -Arguments @('-NoProfile', '-Command', ("`$l = @(Get-Content -LiteralPath 'C:\aut\live\live.log' -ErrorAction SilentlyContinue); 'N=' + `$l.Count; 'UTC=' + [DateTime]::UtcNow.ToString('o'); `$l")) -TimeoutSec 90   # presence test
                    $lines = @(([string]$r.Out) -split "`r?`n")
                }
                $body = @($lines | Where-Object { $_ -and $_ -notmatch '^N=\d+$' -and $_ -notmatch '^UTC=' })
                foreach ($l in $body) { [IO.File]::AppendAllText($out, ('G ' + $l + "`r`n")) }
                $seen = $seen + $body.Count
            }
            $u = [regex]::Match([string]$r.Out, 'UTC=(\S+)')
            if ($u.Success) {
                try { $g = [DateTime]::Parse($u.Groups[1].Value).ToUniversalTime(); $off = [int](($g - $t0).TotalSeconds); if ($null -eq $lastOff -or [math]::Abs($off - $lastOff) -gt 60) { Add-HostLine ('CLOCK guest minus host = ' + $off + ' s'); $lastOff = $off } } catch { }
            }
        }
    }
    Start-Sleep -Seconds $PollSec
}
Add-HostLine 'WATCH stop (STOP-WATCH)'
