# Invoke-AutBrokenCycles.ps1 - builds the broken-<n> snapshots and runs a tool cycle on
# each, one after another (dev only).
#   -Build      build the snapshots first (New-AutBrokenSnapshot.ps1)
#   -Variants   which variants, in order
#   -AuditFor   variants that also get an Audit leg first; the rest run -Auto only
#               (S03 inside Auto logs the same findings, and it saves ~10 min a cycle)
# Variant 3 needs the guest clock 2 h off, and Guest Additions would fix that within
# seconds - so host time sync is switched off for that cycle only, then back on.
param(
    [string]$Vm = 'AUT-Win11-Test',
    [int[]]$Variants = @(1, 2, 3, 4),
    [int[]]$AuditFor = @(1),
    [switch]$Build,
    [string]$ResultsRoot = 'D:\VMs\results'
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$vmDir = Split-Path -Parent $here
Import-Module (Join-Path $vmDir 'AutVm.psm1') -Force -DisableNameChecking
$Variants = @($Variants | ForEach-Object { [string]$_ -split ',' } | Where-Object { $_ } | ForEach-Object { [int]$_ })   # -File passes "1,2" as one string
$AuditFor = @($AuditFor | ForEach-Object { [string]$_ -split ',' } | Where-Object { $_ } | ForEach-Object { [int]$_ })
$q = Join-Path (Join-Path $ResultsRoot $Vm) 'broken-queue.log'
function Write-Q([string]$t) { $l = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $t; Write-Host $l; [IO.File]::AppendAllText($q, $l + "`r`n") }
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$timeKey = 'VBoxInternal/Devices/VMMDev/0/Config/GetHostTimeDisabled'
Write-Q ('=== queue: variants ' + ($Variants -join ',') + '; audit for ' + ($AuditFor -join ',') + '; build=' + [bool]$Build)

if ($Build) {
    foreach ($v in $Variants) {
        Write-Q ('build broken-' + $v)
        & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'New-AutBrokenSnapshot.ps1') -Vm $Vm -Variant $v *>&1 | Out-Null
        Write-Q ('build broken-' + $v + ' exit ' + $LASTEXITCODE)
    }
}
foreach ($v in $Variants) {
    $snap = 'batch'   # the test VM's one snapshot; results still land under broken-<n>
    if ($v -eq 3 -or $v -eq 5) { $r = Invoke-AutVbm -Arguments @('setextradata', $Vm, $timeKey, '1'); Write-Q ('time sync off for broken-' + $v + ': exit ' + $r.Exit) }
    $cargs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $vmDir 'Invoke-AutVmCycle.ps1'), '-Vm', $Vm, '-Snapshot', $snap)
    if ($AuditFor -notcontains $v) { $cargs += '-SkipAudit' }
    Write-Q ('cycle ' + $snap + ' start')
    $o = @(& $ps @cargs 2>&1 | ForEach-Object { [string]$_ })
    $res = @($o | Where-Object { $_ -match '^D:\\VMs\\results\\' }) | Select-Object -Last 1
    Write-Q ('cycle ' + $snap + ' exit ' + $LASTEXITCODE + ' results ' + $res)
    if ($v -eq 3 -or $v -eq 5) { $r = Invoke-AutVbm -Arguments @('setextradata', $Vm, $timeKey); Write-Q ('time sync back on: exit ' + $r.Exit) }
    $bj = Join-Path (Join-Path (Join-Path $ResultsRoot $Vm) ('broken-' + $v)) 'broken.json'
    if ($res -and (Test-Path -LiteralPath $bj)) { Copy-Item -LiteralPath $bj -Destination $res -Force }
    if (-not $res) { Write-Q ('  cycle output tail: ' + (($o | Select-Object -Last 5) -join ' | ')) }
}
Write-Q '=== queue done'
exit 0
