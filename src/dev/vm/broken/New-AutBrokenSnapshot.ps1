# New-AutBrokenSnapshot.ps1 - remakes the test VM from the baseline's "clean", breaks it
# with variant <n> (break.ps1, elevated in the guest), copies C:\aut\broken.json (the
# faults + what the tool should do) to the results, and saves the VM's one snapshot
# "batch" (dev only).
#   variants 1-3: faults that survive a restart -> clean shutdown, then snapshot
#   variant 4: faults that only exist while running (stopped services) -> snapshot of
#     the RUNNING VM after 12 min uptime, so the "just booted" filter doesn't hide them
# Variant 3 also sets the VM's BIOS clock to -2 h; its cycle must run with Guest
# Additions time sync off (Invoke-AutBrokenCycles.ps1 handles that).
param(
    [string]$Vm = 'AUT-Win11-Test',
    [Parameter(Mandatory = $true)][int]$Variant,   # 1-12: see break.ps1
    [string]$ResultsRoot = 'D:\VMs\results'
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$vmDir = Split-Path -Parent $here
Import-Module (Join-Path $vmDir 'AutVm.psm1') -Force -DisableNameChecking
Assert-AutSingleTestVm -Vm $Vm
$name = 'broken-' + $Variant
$out = Join-Path (Join-Path $ResultsRoot $Vm) $name
New-Item -ItemType Directory -Path $out -Force | Out-Null
Set-AutVmLog -Path (Join-Path $out 'build.log')
$acc = (Get-AutVmAccountFor -Path (Join-Path $vmDir 'accounts.json') -Vm $Vm)
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
Write-AutVmLog ('=== build ' + $name + ' on ' + $Vm)

if ((Get-AutVmState $Vm) -notin @('poweroff', 'saved', 'aborted')) { Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null; Start-Sleep 5 }
# One test VM, remade from the baseline's clean for every new batch.
Reset-AutTestVm -Vm $Vm
if ($Variant -eq 3) { $r = Invoke-AutVbm -Arguments @('modifyvm', $Vm, '--biossystemtimeoffset', '-7200000'); Write-AutVmLog ('BIOS time offset -2 h: exit ' + $r.Exit) }
# Variant 5: 2 days ahead = over the 15 h correction limit of a stand-alone PC.
if ($Variant -eq 5) { $r = Invoke-AutVbm -Arguments @('modifyvm', $Vm, '--biossystemtimeoffset', '172800000'); Write-AutVmLog ('BIOS time offset +2 days: exit ' + $r.Exit) }
# Variant 12 needs an audio device and the test VMs have none: an Intel HD Audio
# controller with the null host driver (no sound on the host).
if ($Variant -eq 12) { $r = Invoke-AutVbm -Arguments @('modifyvm', $Vm, '--audio-driver', 'null', '--audio-controller', 'hda', '--audio-enabled', 'on'); Write-AutVmLog ('HD Audio controller added: exit ' + $r.Exit + ' ' + $r.Out) }
$r = Invoke-AutVbm -Arguments @('startvm', $Vm, '--type', 'headless'); if ($r.Exit -ne 0) { throw ('startvm failed: ' + $r.Out) }
if (-not (Wait-AutVmGuest -Vm $Vm -TimeoutMin 20)) { throw 'guest not ready' }
$boot = Get-Date
Start-Sleep -Seconds 60
$r = Copy-AutVmTo -Vm $Vm -Account $acc -Source (Join-Path $here 'break.ps1') -Dest 'C:\aut'; if ($r.Exit -ne 0) { throw ('copy break.ps1 failed: ' + $r.Out) }
if ($Variant -eq 4) { $wait = 720 - [int]((Get-Date) - $boot).TotalSeconds; if ($wait -gt 0) { Write-AutVmLog ('waiting ' + $wait + ' s for 12 min of uptime'); Start-Sleep -Seconds $wait } }
$b = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id ('break' + $Variant) -Exe $ps -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'C:\aut\break.ps1', '-Variant', [string]$Variant) -TimeoutMin 30 -HostOut $out
Write-AutVmLog ('break.ps1: ok=' + $b.Ok + ' exit=' + $b.Exit + ' ' + $b.Console)
Copy-AutVmFrom -Vm $Vm -Account $acc -Source 'C:\aut\broken.json' -Dest $out | Out-Null
$bj = Join-Path $out 'broken.json'
if (Test-Path -LiteralPath $bj) { foreach ($f in ([IO.File]::ReadAllText($bj) | ConvertFrom-Json).faults) { Write-AutVmLog ('  ' + $f.id + ' applied=' + $f.applied + ' seen=' + $f.seen + $(if ($f.error) { ' error=' + $f.error } else { '' })) } }
else { Write-AutVmLog 'broken.json missing' }
if (-not $b.Ok -or $b.Exit -ne 0) { Write-AutVmLog 'WARNING: not every fault applied (see broken.json); snapshot taken anyway, the analysis uses broken.json' }
# Variant 11: one blue screen (killing wininit = CRITICAL_PROCESS_DIED; the guest writes
# a dump and restarts itself) and two power cuts, so the logs hold a bugcheck and
# unexpected shutdowns.
if ($Variant -eq 11) {
    $k = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id 'crash11' -Exe 'C:\Windows\System32\taskkill.exe' -Arguments @('/f', '/im', 'wininit.exe') -TimeoutMin 3 -HostOut $out
    Write-AutVmLog ('blue screen requested (taskkill wininit): ok=' + $k.Ok + ' (no answer is expected: the guest crashed)')
    Start-Sleep -Seconds 120
    if (-not (Wait-AutVmGuest -Vm $Vm -TimeoutMin 20)) { Write-AutVmLog 'guest not back after the blue screen: forcing a power cycle'; Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null; Start-Sleep 5; Invoke-AutVbm -Arguments @('startvm', $Vm, '--type', 'headless') | Out-Null; [void](Wait-AutVmGuest -Vm $Vm -TimeoutMin 20) }
    Start-Sleep -Seconds 90
    for ($cut = 1; $cut -le 2; $cut++) {
        $r = Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff'); Write-AutVmLog ('power cut ' + $cut + ': exit ' + $r.Exit); Start-Sleep 5
        $r = Invoke-AutVbm -Arguments @('startvm', $Vm, '--type', 'headless'); if ($r.Exit -ne 0) { throw ('startvm after power cut failed: ' + $r.Out) }
        if (-not (Wait-AutVmGuest -Vm $Vm -TimeoutMin 20)) { throw ('guest not ready after power cut ' + $cut) }
        Start-Sleep -Seconds 90
    }
}

# The test VM keeps ONE snapshot, "batch".
$desc = 'broken variant ' + $Variant + ' (dev\vm\broken\break.ps1), built ' + (Get-Date).ToString('yyyy-MM-dd HH:mm')
if ($Variant -eq 4) {
    $r = Save-AutBatchSnapshot -Vm $Vm -Description ($desc + '; RUNNING state')
    Write-AutVmLog ('snapshot batch (running): exit ' + $r.Exit)
    Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null
} else {
    Invoke-AutVmRun -Vm $Vm -Account $acc -Exe 'C:\Windows\System32\shutdown.exe' -Arguments @('/s', '/t', '0', '/f') | Out-Null
    $deadline = (Get-Date).AddMinutes(10)
    while ((Get-Date) -lt $deadline -and (Get-AutVmState $Vm) -ne 'poweroff') { Start-Sleep -Seconds 10 }
    if ((Get-AutVmState $Vm) -ne 'poweroff') { Write-AutVmLog 'guest did not power off: forcing'; Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null; Start-Sleep 5 }
    $r = Save-AutBatchSnapshot -Vm $Vm -Description $desc
    Write-AutVmLog ('snapshot batch: exit ' + $r.Exit)
}
if ($r.Exit -ne 0) { throw ('snapshot take failed: ' + $r.Out) }
Write-AutVmLog ('=== ' + $name + ' ready')
exit 0
