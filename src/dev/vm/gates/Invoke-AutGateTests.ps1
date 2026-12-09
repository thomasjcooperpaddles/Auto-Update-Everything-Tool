# Invoke-AutGateTests.ps1 - proves the start gates in the test VM (dev only). Every
# other VM run uses -DevMode from C:\AutoUpdateTool, so the refusals and the real launch
# from a stick were only unit-tested until this.
#
# A fresh linked clone gets a 4 GB virtual disk on a USB controller (the guest sees
# BusType USB, like a stick), formatted exFAT "AUTSTICK", holding the tool WITHOUT
# dev\DEV_MODE (like a release stick). Each gate with its expected exit code:
#   G1 not on USB: C:\AutoUpdateTool -Auto, no -DevMode          -> 2
#   G3 not elevated (as the user, nobody answers UAC)            -> 2
#   G4 restart pending (WU RebootRequired key set), stick -Auto  -> 2
#   G5 the real launch: stick -Audit -DevMode with NO DEV_MODE file
#      (the switch alone must not turn dev mode on)              -> 5
#   G6 BitLocker on C: (TPM 2.0, encryption started)             -> 2
# Results: D:\VMs\results\<vm>\gates-<time>\gates.json. The VM is powered off at the end
# (G6 leaves C: encrypting; the next round re-clones it).
param(
    [string]$Vm = 'AUT-Win11-Test',
    [string]$Source = '',
    [string]$ResultsRoot = 'D:\VMs\results',
    [string]$Only = ''   # e.g. "G1,G5" for a partial run
)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $PSScriptRoot   # dev\vm
if ([string]::IsNullOrEmpty($Source)) { $Source = Split-Path -Parent (Split-Path -Parent $here) }
Import-Module (Join-Path $here 'AutVm.psm1') -Force -DisableNameChecking
Assert-AutSingleTestVm -Vm $Vm
$stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
$res = Join-Path (Join-Path $ResultsRoot $Vm) ('gates-' + $stamp)
New-Item -ItemType Directory -Path $res -Force | Out-Null
Set-AutVmLog -Path (Join-Path $res 'gates.log')
$acc = Get-AutVmAccountFor -Path (Join-Path $here 'accounts.json') -Vm $Vm
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$want = @(([string]$Only) -split '[,; ]+' | Where-Object { $_ })
function Test-Want([string]$g) { return ($want.Count -eq 0 -or $want -contains $g) }
$results = New-Object System.Collections.ArrayList
function Add-Gate([string]$Id, [string]$What, $Expected, $Actual, [string]$Note) {
    $ok = ($null -ne $Actual -and @($Expected) -contains [int]$Actual)
    [void]$results.Add([ordered]@{ gate = $Id; what = $What; expected = @($Expected); exit = $Actual; result = $(if ($ok) { 'PASS' } else { 'FAIL' }); note = $Note })
    Write-AutVmLog ('GATE ' + $Id + ' ' + $(if ($ok) { 'PASS' } else { 'FAIL' }) + ': ' + $What + ' expected ' + (@($Expected) -join '/') + ', got ' + $Actual + $(if ($Note) { ' - ' + $Note } else { '' }))
}
function Invoke-Guest([string]$Id, [string[]]$Arguments, [int]$TimeoutMin = 30) {
    # Elevated (AUT-Runner) run of a command line.
    $r = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id $Id -Exe ($Arguments[0]) -Arguments @($Arguments | Select-Object -Skip 1) -TimeoutMin $TimeoutMin
    $con = ''
    $d = Join-Path $res 'out'
    Copy-AutVmFrom -Vm $Vm -Account $acc -Source ('C:\aut\out\' + $Id + '.console.txt') -Dest $d | Out-Null
    $f = Join-Path $d ($Id + '.console.txt'); if (Test-Path -LiteralPath $f) { $con = [IO.File]::ReadAllText($f) }
    return [pscustomobject]@{ Exit = $r.Exit; Ok = $r.Ok; Console = $con; Why = $r.Console }
}
function Get-RefuseLine([string]$Text) {
    $m = [regex]::Matches([string]$Text, '(?im)^.*(refus|declin|not on USB|pending|BitLocker|elevat).*$')
    return (@($m | Select-Object -Last 2 | ForEach-Object { $_.Value.Trim() }) -join ' | ')
}

# 1. Fresh clone + stick + TPM (powered off)
Write-AutVmLog ('=== gates ' + $stamp + ' on ' + $Vm + '; source ' + $Source)
Reset-AutTestVm -Vm $Vm | Out-Null
$info = (Invoke-AutVbm -Arguments @('showvminfo', $Vm, '--machinereadable') -Quiet).Out
$vmDir = Split-Path -Parent ([regex]::Match($info, '(?m)^CfgFile="([^"]+)"').Groups[1].Value)
$tpm = [regex]::Match($info, '(?m)^tpm_type="?([^"\r\n]+)"?').Groups[1].Value
Write-AutVmLog ('VM folder ' + $vmDir + '; TPM ' + $tpm)
if ($tpm -ne '2.0' -and (Test-Want 'G6')) { $r = Invoke-AutVbm -Arguments @('modifyvm', $Vm, '--tpm-type', '2.0'); Write-AutVmLog ('TPM 2.0 for G6: exit ' + $r.Exit + ' ' + $r.Out) }
$stick = Join-Path $vmDir 'aut-stick.vdi'
if (-not (Test-Path -LiteralPath $stick)) { $r = Invoke-AutVbm -Arguments @('createmedium', 'disk', '--filename', $stick, '--size', '4096', '--format', 'VDI'); if ($r.Exit -ne 0) { throw ('stick create failed: ' + $r.Out) } }
if ($info -notmatch 'storagecontrollername\d+="USB"') { $r = Invoke-AutVbm -Arguments @('storagectl', $Vm, '--name', 'USB', '--add', 'usb', '--controller', 'USB'); if ($r.Exit -ne 0) { throw ('USB controller failed: ' + $r.Out) } }
$r = Invoke-AutVbm -Arguments @('storageattach', $Vm, '--storagectl', 'USB', '--port', '0', '--device', '0', '--type', 'hdd', '--medium', $stick); if ($r.Exit -ne 0) { throw ('stick attach failed: ' + $r.Out) }
$r = Invoke-AutVbm -Arguments @('startvm', $Vm, '--type', 'headless'); if ($r.Exit -ne 0) { throw ('startvm failed: ' + $r.Out) }
if (-not (Wait-AutVmGuest -Vm $Vm -TimeoutMin 20)) { throw 'guest not ready' }
Start-Sleep -Seconds 30

# 2. The tool to C:\AutoUpdateTool (dev-mode copy for G1) and to the stick (release-like)
$stage = Join-Path $res 'stage\AutoUpdateTool'
$robo = Join-Path $env:SystemRoot 'System32\robocopy.exe'
& $robo $Source $stage /E /NFL /NDL /NJH /NJS /NP /XD (Join-Path $Source 'logs') (Join-Path $Source 'state') (Join-Path $Source 'tests\results') (Join-Path $Source 'dev\vm') | Out-Null
if ($LASTEXITCODE -ge 8) { throw ('robocopy stage failed: ' + $LASTEXITCODE) }
foreach ($d in 'logs', 'state\machines') { New-Item -ItemType Directory -Path (Join-Path $stage $d) -Force | Out-Null }
$r = Copy-AutVmTo -Vm $Vm -Account $acc -Source $stage -Dest 'C:\'; if ($r.Exit -ne 0) { throw ('copy tool failed: ' + $r.Out) }
$r = Copy-AutVmTo -Vm $Vm -Account $acc -Source (Join-Path $here 'runner.ps1') -Dest 'C:\aut'; if ($r.Exit -ne 0) { throw ('copy runner failed: ' + $r.Out) }
$prep = @'
$ErrorActionPreference = 'Stop'
$d = @(Get-Disk | Where-Object { $_.BusType -eq 'USB' }) | Select-Object -First 1
if ($null -eq $d) { 'STICK=none'; exit 1 }
if ($d.PartitionStyle -eq 'RAW') { Initialize-Disk -Number $d.Number -PartitionStyle MBR }
$p = @(Get-Partition -DiskNumber $d.Number -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter }) | Select-Object -First 1   # presence test: an unpartitioned stick has none
if ($null -eq $p) { $p = New-Partition -DiskNumber $d.Number -UseMaximumSize -AssignDriveLetter; Format-Volume -Partition $p -FileSystem exFAT -NewFileSystemLabel AUTSTICK -Confirm:$false | Out-Null; $p = Get-Partition -DiskNumber $d.Number -PartitionNumber $p.PartitionNumber }
$L = [string]$p.DriveLetter
& robocopy.exe C:\AutoUpdateTool ($L + ':\AutoUpdateTool') /E /NFL /NDL /NJH /NJS /NP | Out-Null
Remove-Item -LiteralPath ($L + ':\AutoUpdateTool\dev\DEV_MODE') -Force -ErrorAction SilentlyContinue   # presence test: absent on a release-like copy
'STICK=' + $L + ' BUS=' + $d.BusType + ' FILES=' + @(Get-ChildItem -LiteralPath ($L + ':\AutoUpdateTool') -Recurse -File).Count
'@
$pf = Join-Path $res 'prep-stick.ps1'; [IO.File]::WriteAllText($pf, $prep, [Text.Encoding]::ASCII)
Copy-AutVmTo -Vm $Vm -Account $acc -Source $pf -Dest 'C:\aut' | Out-Null
$pr = Invoke-Guest 'prep' @($ps, '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'C:\aut\prep-stick.ps1') 20
$m = [regex]::Match($pr.Console, 'STICK=([A-Z]) BUS=(\S+) FILES=(\d+)')
if (-not $m.Success) { Write-AutVmLog ('stick prep FAILED: ' + $pr.Console + ' ' + $pr.Why); throw 'stick prep failed' }
$L = $m.Groups[1].Value
Write-AutVmLog ('stick ' + $L + ': bus ' + $m.Groups[2].Value + ', ' + $m.Groups[3].Value + ' files, no dev\DEV_MODE')
$stickCmd = $L + ':\AutoUpdateTool\Start-AutoUpdate.cmd'

# Windows' own updater may leave a restart pending on an old clean snapshot: restart first.
$pend = Test-AutVmRestartPending -Vm $Vm -Account $acc
if ($pend) { if (-not (Restart-AutVmGuest -Vm $Vm -Account $acc -Why ('restart pending before the gates: ' + $pend))) { throw 'guest did not come back' } }

# 3. Gates
if (Test-Want 'G1') { $g = Invoke-Guest 'g1' @('C:\AutoUpdateTool\Start-AutoUpdate.cmd', '-Auto') 30; Add-Gate 'G1' 'not on USB (C:\, no -DevMode), -Auto' @(2) $g.Exit (Get-RefuseLine $g.Console) }
if (Test-Want 'G3') {
    # Plain user process: AutoUpdate.ps1 asks for elevation and nobody can answer.
    # guestcontrol strips double quotes, so there are none in this command line.
    $r = Invoke-AutVmRun -Vm $Vm -Account $acc -Exe $ps -Arguments @('-NoProfile', '-Command', ('& ' + $stickCmd + " -Audit; 'EXITCODE=' + `$LASTEXITCODE")) -TimeoutSec 600
    $em = [regex]::Match([string]$r.Out, 'EXITCODE=(-?\d+)')
    $code = $(if ($em.Success) { [int]$em.Groups[1].Value } else { $null })
    Add-Gate 'G3' 'not elevated (user process, nobody can answer UAC)' @(2) $code ((Get-RefuseLine $r.Out) + ' [guestcontrol exit ' + $r.Exit + ']')
}
if (Test-Want 'G4') {
    $set = Invoke-Guest 'g4set' @($ps, '-NoProfile', '-Command', "New-Item -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' -Force | Out-Null; 'SET'") 5
    $g = Invoke-Guest 'g4' @($stickCmd, '-Auto') 60
    Add-Gate 'G4' 'restart pending (WU RebootRequired), stick -Auto' @(2) $g.Exit (Get-RefuseLine $g.Console)
    Invoke-Guest 'g4clear' @($ps, '-NoProfile', '-Command', "Remove-Item -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' -Force -ErrorAction SilentlyContinue; 'CLEARED'") 5 | Out-Null   # presence test: already gone is fine
}
if (Test-Want 'G5') {
    $g = Invoke-Guest 'g5' @($stickCmd, '-Audit', '-DevMode') 90
    Add-Gate 'G5' 'real launch from the USB stick, -Audit; -DevMode without dev\DEV_MODE stays off' @(5) $g.Exit ($(if ($g.Console -match 'DEV_MODE is absent') { 'dev mode off (file absent): ' } else { 'DEV_MODE line not in the console: ' }) + (Get-RefuseLine $g.Console))
}
if (Test-Want 'G6') {
    $bl = Invoke-Guest 'g6on' @($ps, '-NoProfile', '-Command', "manage-bde -on C: -UsedSpaceOnly -SkipHardwareTest -RecoveryPassword | Out-Null; Start-Sleep 20; (manage-bde -status C:) -join ' '") 10
    Write-AutVmLog ('BitLocker on: ' + (([string]$bl.Console) -replace '\s+', ' '))
    $g = Invoke-Guest 'g6' @($stickCmd, '-Auto') 60
    Add-Gate 'G6' 'BitLocker / Device Encryption on C:, stick -Auto' @(2) $g.Exit (Get-RefuseLine $g.Console)
}

# 4. Results (tool logs from the stick and C:), power off
foreach ($p in @(($L + ':\AutoUpdateTool\logs'), 'C:\AutoUpdateTool\logs')) { Copy-AutVmFromChecked -Vm $Vm -Account $acc -Source $p -Dest (Join-Path $res ($p.Substring(0, 1) + '-logs')) | Out-Null }
[IO.File]::WriteAllText((Join-Path $res 'gates.json'), (ConvertTo-Json -InputObject ([ordered]@{ stamp = $stamp; stick = $L; gates = $results.ToArray() }) -Depth 6))
Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null
$fail = @($results | Where-Object { $_.result -ne 'PASS' }).Count
Write-AutVmLog ('=== gates done: ' + ($results.Count - $fail) + ' PASS, ' + $fail + ' FAIL; results in ' + $res)
exit $(if ($fail -gt 0) { 1 } else { 0 })
