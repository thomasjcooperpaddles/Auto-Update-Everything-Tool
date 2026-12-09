# AutVm.psm1 - host-side helpers for the throwaway test VM (dev only): VBoxManage
# start / snapshot / poweroff, and guestcontrol for files and processes. Every call is
# logged with its command line, exit code and output.
Set-StrictMode -Version 2.0

$script:Vbm = Join-Path $env:ProgramFiles 'Oracle\VirtualBox\VBoxManage.exe'
$script:HarnessLog = $null

function Set-AutVmLog { param([string]$Path) $script:HarnessLog = $Path; $d = Split-Path -Parent $Path; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }
function Write-AutVmLog { param([string]$Text) $line = ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $Text); Write-Host $line; if ($script:HarnessLog) { [IO.File]::AppendAllText($script:HarnessLog, $line + "`r`n") } }

function Invoke-AutVbm {
    # Runs VBoxManage with an argument array. Never throws.
    param([Parameter(Mandatory = $true)][string[]]$Arguments, [switch]$Quiet, [string]$Redact)
    $shown = ($Arguments -join ' '); if ($Redact) { $shown = $shown.Replace($Redact, '********') }
    # VBoxManage writes progress ("0%...100%") to stderr, and with Stop that becomes a
    # terminating NativeCommandError in 5.1 - so the exit code is the result here.
    $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try { $o = & $script:Vbm @Arguments 2>&1 | ForEach-Object { [string]$_ }; $code = $LASTEXITCODE } finally { $ErrorActionPreference = $eap }
    $text = ($o -join "`n")
    if (-not $Quiet -or $code -ne 0) {
        $t = $text; if ($Redact) { $t = $t.Replace($Redact, '********') }
        Write-AutVmLog ('VBoxManage ' + $shown + ' -> exit ' + $code + $(if ($t) { "`n    " + ($t -replace "`n", "`n    ") } else { '' }))
    }
    return [pscustomobject]@{ Exit = $code; Out = $text }
}

function Get-AutVmAccount {
    param([Parameter(Mandatory = $true)][string]$Path)
    return ([IO.File]::ReadAllText($Path) | ConvertFrom-Json)
}

function Get-AutVmAccountFor {
    # The guest account for one VM. Every test VM is a linked clone of the baseline's
    # "clean", so a clone with no entry of its own uses AUT-Win11-Test's. Values are
    # never printed.
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][string]$Vm)
    $all = Get-AutVmAccount -Path $Path
    $own = $all.PSObject.Properties[$Vm]
    if ($null -ne $own) { return $own.Value }
    if ($Vm -like ($script:TestVm + '*') -and $null -ne $all.PSObject.Properties[$script:TestVm]) { return $all.PSObject.Properties[$script:TestVm].Value }
    throw ('no account entry for ' + $Vm + ' in accounts.json')
}

function Get-AutVmState { param([string]$Vm) $r = Invoke-AutVbm -Arguments @('showvminfo', $Vm, '--machinereadable') -Quiet; $m = [regex]::Match($r.Out, '(?m)^VMState="([^"]+)"'); if ($m.Success) { return $m.Groups[1].Value } return 'unknown' }

function Wait-AutVmGuest {
    # Waits until Guest Additions run AND the test user is signed in (AUT-Runner needs
    # the interactive session).
    param([string]$Vm, [int]$TimeoutMin = 30)
    $deadline = (Get-Date).AddMinutes($TimeoutMin)
    while ((Get-Date) -lt $deadline) {
        $ga = Invoke-AutVbm -Arguments @('guestproperty', 'get', $Vm, '/VirtualBox/GuestAdd/Version') -Quiet
        $lu = Invoke-AutVbm -Arguments @('guestproperty', 'get', $Vm, '/VirtualBox/GuestInfo/OS/LoggedInUsers') -Quiet
        if ($ga.Out -match '^Value:' -and $lu.Out -match 'Value:\s*([1-9])') { Write-AutVmLog ('guest ready: ' + $ga.Out.Trim() + '; ' + $lu.Out.Trim()); return $true }
        Start-Sleep -Seconds 15
    }
    Write-AutVmLog ('guest NOT ready after ' + $TimeoutMin + ' min (state ' + (Get-AutVmState $Vm) + ')')
    return $false
}

function Invoke-AutVmRun {
    # Runs a NON-elevated process in the guest.
    param([string]$Vm, $Account, [string]$Exe, [string[]]$Arguments = @(), [int]$TimeoutSec = 600)
    $a = @('guestcontrol', $Vm, 'run', '--username', [string]$Account.user, '--password', [string]$Account.password, '--exe', $Exe, '--timeout', [string]($TimeoutSec * 1000), '--wait-stdout', '--wait-stderr', '--')
    $a += @([IO.Path]::GetFileName($Exe)) + $Arguments
    return Invoke-AutVbm -Arguments $a -Redact ([string]$Account.password)
}

function Copy-AutVmTo {
    param([string]$Vm, $Account, [string]$Source, [string]$Dest)
    return Invoke-AutVbm -Arguments @('guestcontrol', $Vm, 'copyto', '--username', [string]$Account.user, '--password', [string]$Account.password, '--recursive', '--target-directory', $Dest, $Source) -Redact ([string]$Account.password)
}

function Copy-AutVmFrom {
    param([string]$Vm, $Account, [string]$Source, [string]$Dest)
    if (-not (Test-Path -LiteralPath $Dest)) { New-Item -ItemType Directory -Path $Dest -Force | Out-Null }
    return Invoke-AutVbm -Arguments @('guestcontrol', $Vm, 'copyfrom', '--username', [string]$Account.user, '--password', [string]$Account.password, '--recursive', '--target-directory', $Dest, $Source) -Redact ([string]$Account.password)
}

function Copy-AutVmFromChecked {
    # copyfrom --recursive once returned exit 0 but stopped after 40 files - and lost
    # the DISM output and log tails of the one run that needed them. So the counts get
    # compared; on a shortfall the folder is zipped in the guest, copied as one file and
    # expanded here. Returns { Guest; Host; Zip } (Guest -1 = no count from the guest).
    param([string]$Vm, $Account, [string]$Source, [string]$Dest)
    $ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
    $r = Copy-AutVmFrom -Vm $Vm -Account $Account -Source $Source -Dest $Dest
    $leaf = Join-Path $Dest (Split-Path -Leaf $Source)
    $c = Invoke-AutVmRun -Vm $Vm -Account $Account -Exe $ps -Arguments @('-NoProfile', '-Command', ("if (Test-Path -LiteralPath '" + $Source + "' -PathType Container) { 'FILES=' + @(Get-ChildItem -LiteralPath '" + $Source + "' -Recurse -File -Force).Count } else { 'FILES=1' }")) -TimeoutSec 120
    $m = [regex]::Match([string]$c.Out, 'FILES=(\d+)')
    $guest = $(if ($m.Success) { [int]$m.Groups[1].Value } else { -1 })
    $hostN = $(if (Test-Path -LiteralPath $leaf -PathType Container) { @(Get-ChildItem -LiteralPath $leaf -Recurse -File -Force).Count } elseif (Test-Path -LiteralPath $leaf) { 1 } else { 0 })
    $zip = $false
    if ($guest -gt $hostN) {
        Write-AutVmLog ('COPY SHORT: ' + $Source + ' guest ' + $guest + ' file(s), host ' + $hostN + ' (copyfrom exit ' + $r.Exit + '); retrying as one zip')
        $z = Invoke-AutVmRun -Vm $Vm -Account $Account -Exe $ps -Arguments @('-NoProfile', '-Command', ("Remove-Item -Force -ErrorAction SilentlyContinue C:\aut\copy.zip; Compress-Archive -LiteralPath '" + $Source + "' -DestinationPath C:\aut\copy.zip -CompressionLevel Fastest; 'ZIP=' + (Get-Item C:\aut\copy.zip).Length")) -TimeoutSec 900   # presence test: no old zip is fine
        $tmp = Join-Path $Dest ('_zip_' + [guid]::NewGuid().ToString('N'))
        Copy-AutVmFrom -Vm $Vm -Account $Account -Source 'C:\aut\copy.zip' -Dest $tmp | Out-Null
        $zf = Join-Path $tmp 'copy.zip'
        if ($z.Out -match 'ZIP=\d+' -and (Test-Path -LiteralPath $zf)) {
            Expand-Archive -LiteralPath $zf -DestinationPath $Dest -Force
            $zip = $true
            $hostN = $(if (Test-Path -LiteralPath $leaf -PathType Container) { @(Get-ChildItem -LiteralPath $leaf -Recurse -File -Force).Count } else { 1 })
        }
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue   # presence test
        Write-AutVmLog ('after the zip retry: ' + $Source + ' guest ' + $guest + ', host ' + $hostN + $(if ($zip) { '' } else { ' (zip FAILED: ' + $z.Out + ')' }))
    }
    return [pscustomobject]@{ Guest = $guest; Host = $hostN; Zip = $zip }
}

function Invoke-AutVmElevated {
    # Runs exe + args ELEVATED in the guest via the AUT-Runner task and waits for
    # C:\aut\out\<id>.done.
    param([string]$Vm, $Account, [string]$Id, [string]$Exe, [string[]]$Arguments = @(), [int]$TimeoutMin = 120, [string]$HostOut)
    $ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
    $json = (ConvertTo-Json -Compress -InputObject ([ordered]@{ id = $Id; exe = $Exe; args = @($Arguments) })).Replace('"', '\"')
    # Write cmd.json, clear an old marker, start the task (no admin needed for that).
    $r = Invoke-AutVmRun -Vm $Vm -Account $Account -Exe $ps -Arguments @('-NoProfile', '-Command', ("New-Item -ItemType Directory -Force C:\aut\out | Out-Null; Remove-Item -Force -ErrorAction SilentlyContinue C:\aut\out\" + $Id + ".done; [IO.File]::WriteAllText('C:\aut\cmd.json', '" + $json.Replace("'", "''") + "'); schtasks /run /tn AUT-Runner"))   # presence test: an absent old marker is fine
    if ($r.Exit -ne 0) { return [pscustomobject]@{ Ok = $false; Exit = $null; Done = $null; Console = ('could not start AUT-Runner: ' + $r.Out) } }
    $deadline = (Get-Date).AddMinutes($TimeoutMin)
    $done = $null
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 20
        $c = Invoke-AutVmRun -Vm $Vm -Account $Account -Exe $ps -Arguments @('-NoProfile', '-Command', ("if (Test-Path C:\aut\out\" + $Id + ".done) { Get-Content -Raw C:\aut\out\" + $Id + ".done } else { 'PENDING' }")) -TimeoutSec 120
        if ($c.Exit -eq 0 -and $c.Out -notmatch 'PENDING' -and $c.Out -match '\{') { $done = $c.Out.Substring($c.Out.IndexOf('{')); break }
        if ((Get-AutVmState $Vm) -ne 'running') { Write-AutVmLog ('VM state is ' + (Get-AutVmState $Vm) + ' while waiting for ' + $Id); break }
    }
    if ($HostOut) { Copy-AutVmFrom -Vm $Vm -Account $Account -Source 'C:\aut\out' -Dest $HostOut | Out-Null }
    if ($null -eq $done) { return [pscustomobject]@{ Ok = $false; Exit = $null; Done = $null; Console = 'timed out waiting for the done marker' } }
    $d = $done | ConvertFrom-Json
    return [pscustomobject]@{ Ok = $true; Exit = $d.exit; Done = $d; Console = $null }
}

function Test-AutVmRestartPending {
    # The same blocking keys as the tool's S01, read in the guest. '' = none. (Windows'
    # own updater once left a restart pending during the Audit leg, so Auto got refused.)
    param([string]$Vm, $Account)
    $k = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion'
    $cmd = "`$p = @(); if (Test-Path '$k\Component Based Servicing\RebootPending') { `$p += 'CBS RebootPending' }; if (Test-Path '$k\Component Based Servicing\PackagesPending') { `$p += 'CBS PackagesPending' }; if (Test-Path '$k\WindowsUpdate\Auto Update\RebootRequired') { `$p += 'WU RebootRequired' }; 'PENDING=' + (`$p -join ',')"
    $r = Invoke-AutVmRun -Vm $Vm -Account $Account -Exe 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -Arguments @('-NoProfile', '-Command', $cmd) -TimeoutSec 120
    $m = [regex]::Match([string]$r.Out, 'PENDING=([^\r\n]*)')
    if (-not $m.Success) { Write-AutVmLog ('restart-pending check gave no answer: ' + $r.Out); return '' }
    return $m.Groups[1].Value.Trim()
}

function Restart-AutVmGuest {
    # Plays the user's restart (the tool never restarts the PC itself).
    param([string]$Vm, $Account, [string]$Why)
    Write-AutVmLog ('restarting the guest: ' + $Why)
    Invoke-AutVmRun -Vm $Vm -Account $Account -Exe 'C:\Windows\System32\shutdown.exe' -Arguments @('/r', '/t', '5', '/f') | Out-Null
    Start-Sleep -Seconds 90
    $ok = Wait-AutVmGuest -Vm $Vm -TimeoutMin 40
    if ($ok) { Start-Sleep -Seconds 120 }   # "wait a few minutes" (the tool's own advice): servicing finishes after logon
    return $ok
}

# One baseline + ONE test VM. Two VMs at 8 GB put heavy parallel I/O on D: and hit the
# SN770 firmware bug (docs\DECISIONS.md), so it's one VM at 16 GB now, and
# Assert-AutSingleTestVm enforces it.
#   AUT-Win11-Home = the BASELINE. Only its snapshot "clean" is used; it's never
#                    started or broken (Assert-AutNotBaseline).
#   AUT-Win11-Test = the ONE test VM: a LINKED clone of Home/clean (shares the 25 GB
#                    base disk; its own disk only holds changes). Remade for every new
#                    batch of problems, with at most ONE snapshot, "batch" = the
#                    broken state, so a cycle can be re-run after a fix.
$script:BaselineVm = 'AUT-Win11-Home'
$script:BaselineSnapshot = 'clean'
$script:TestVm = 'AUT-Win11-Test'
function Get-AutTestVmNames { return [pscustomobject]@{ Baseline = $script:BaselineVm; BaselineSnapshot = $script:BaselineSnapshot; Test = $script:TestVm } }
function Assert-AutNotBaseline {
    param([Parameter(Mandatory = $true)][string]$Vm)
    if ([string]::Equals($Vm, $script:BaselineVm, [StringComparison]::OrdinalIgnoreCase)) { throw ($Vm + ' is the clean BASELINE: never started, broken or tested (operator 2026-11-28). Use ' + $script:TestVm + '.') }
}
function Assert-AutSingleTestVm {
    # Only the test VM, and nothing else running (the baseline is never started).
    param([Parameter(Mandatory = $true)][string]$Vm)
    Assert-AutNotBaseline -Vm $Vm
    if (-not [string]::Equals($Vm, $script:TestVm, [StringComparison]::OrdinalIgnoreCase)) { throw ($Vm + ' refused: only ONE test VM, ' + $script:TestVm + ' (operator 2026-12-06)') }
    $running = (Invoke-AutVbm -Arguments @('list', 'runningvms') -Quiet).Out
    foreach ($m in [regex]::Matches([string]$running, '"([^"]+)"')) {
        $n = $m.Groups[1].Value
        if ($n -like 'AUT-Win11-*' -and -not [string]::Equals($n, $script:TestVm, [StringComparison]::OrdinalIgnoreCase)) { throw ('another AUT VM is running (' + $n + '): only one at a time (operator 2026-12-06)') }
    }
}
function Get-AutHostDiskErrors {
    # Read only. Host storage errors since $Since (stornvme 11 / 129, disk 51 / 153,
    # Ntfs 50 / 140 - what the D: fault looked like). -> { Count; First }.
    param([Parameter(Mandatory = $true)][datetime]$Since)
    $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; StartTime = $Since } -ErrorAction SilentlyContinue | Where-Object { ($_.ProviderName -eq 'stornvme' -and $_.Id -in 11, 129) -or ($_.ProviderName -eq 'disk' -and $_.Id -in 51, 153) -or ($_.ProviderName -match 'Ntfs' -and $_.Id -in 50, 140) })   # presence test (no events = no error)
    if ($ev.Count -eq 0) { return [pscustomobject]@{ Count = 0; First = $null } }
    $f = $ev | Sort-Object TimeCreated | Select-Object -First 1
    return [pscustomobject]@{ Count = $ev.Count; First = ($f.TimeCreated.ToString('HH:mm:ss') + ' ' + $f.ProviderName + ' ' + $f.Id + ': ' + (([string]$f.Message -split "`n")[0]).Trim()) }
}
function Stop-AutOnHostDiskError {
    # Powers off the test VM and writes STOP-QUEUE if the host logged a storage error
    # since $Since (its disk is on D:).
    param([Parameter(Mandatory = $true)][datetime]$Since, [string]$Vm = $script:TestVm)
    $e = Get-AutHostDiskErrors -Since $Since
    if ($e.Count -eq 0) { return $false }
    $stop = Join-Path (Join-Path 'D:\VMs\results' $Vm) 'STOP-QUEUE'
    try { [IO.File]::WriteAllText($stop, ('host disk error: ' + $e.First)) } catch { }
    if ((Get-AutVmState $Vm) -in @('running', 'paused')) { Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null }
    Write-AutVmLog ('HOST DISK ERROR (' + $e.Count + ' events, first ' + $e.First + '): ' + $Vm + ' powered off, STOP-QUEUE set')
    return $true
}
function Reset-AutTestVm {
    # Deletes the test VM (only its own changes disk - a linked clone never owns the
    # baseline disk) and clones it again from "clean" at 16 GB, so every snapshot built
    # from it has that too.
    param([string]$Vm = $script:TestVm, [int]$MemoryMb = 16384)
    Assert-AutSingleTestVm -Vm $Vm
    $list = (Invoke-AutVbm -Arguments @('list', 'vms') -Quiet).Out
    if ($list -match ('"' + [regex]::Escape($Vm) + '"')) {
        if ((Get-AutVmState $Vm) -notin @('poweroff', 'saved', 'aborted')) { Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null; Start-Sleep 5 }
        $r = Invoke-AutVbm -Arguments @('unregistervm', $Vm, '--delete')
        if ($r.Exit -ne 0) {
            # The disk delete failed (D: fault) AFTER the VM was unregistered and every
            # later build died in 7 s. Carry on when the VM is gone; a leftover folder
            # is removed before the clone.
            $after = (Invoke-AutVbm -Arguments @('list', 'vms') -Quiet).Out
            if ($after -match ('"' + [regex]::Escape($Vm) + '"')) { throw ('could not delete the old test VM: ' + $r.Out) }
            Write-AutVmLog ('unregistervm --delete exit ' + $r.Exit + ' but the VM is unregistered: continuing (' + $r.Out + ')')
        }
        Write-AutVmLog ('test VM ' + $Vm + ' deleted (its changes disk only)')
    }
    # A leftover folder of THIS VM (failed delete) would make clonevm fail.
    $left = Join-Path 'D:\VMs' $Vm
    $stillRegistered = ((Invoke-AutVbm -Arguments @('list', 'vms') -Quiet).Out -match ('"' + [regex]::Escape($Vm) + '"'))
    if ((Test-Path -LiteralPath $left) -and -not $stillRegistered) {
        Remove-Item -LiteralPath $left -Recurse -Force
        Write-AutVmLog ('leftover folder ' + $left + ' removed')
    }
    $r = $null
    for ($try = 1; $try -le 3; $try++) {
        $r = Invoke-AutVbm -Arguments @('clonevm', $script:BaselineVm, '--snapshot', $script:BaselineSnapshot, '--options', 'link', '--name', $Vm, '--basefolder', 'D:\VMs', '--register')
        if ($r.Exit -eq 0) { break }
        Write-AutVmLog ('clone try ' + $try + ' failed: ' + $r.Out)
        Start-Sleep -Seconds 30
    }
    if ($r.Exit -ne 0) { throw ('clone from ' + $script:BaselineVm + '/' + $script:BaselineSnapshot + ' failed: ' + $r.Out) }
    $m = Invoke-AutVbm -Arguments @('modifyvm', $Vm, '--memory', [string]$MemoryMb)
    if ($m.Exit -ne 0) { throw ('could not set ' + $MemoryMb + ' MB on ' + $Vm + ': ' + $m.Out) }
    Write-AutVmLog ('test VM ' + $Vm + ' remade: linked clone of ' + $script:BaselineVm + '/' + $script:BaselineSnapshot + ', ' + $MemoryMb + ' MB')
}
function Save-AutBatchSnapshot {
    # The test VM's one snapshot, "batch" (replaced each time).
    param([string]$Vm = $script:TestVm, [string]$Description = '')
    Assert-AutNotBaseline -Vm $Vm
    $list = (Invoke-AutVbm -Arguments @('snapshot', $Vm, 'list', '--machinereadable') -Quiet).Out
    if ($list -match '="batch"') { Invoke-AutVbm -Arguments @('snapshot', $Vm, 'delete', 'batch') | Out-Null }
    return Invoke-AutVbm -Arguments @('snapshot', $Vm, 'take', 'batch', '--description', $Description)
}

Export-ModuleMember -Function Get-AutTestVmNames, Assert-AutNotBaseline, Assert-AutSingleTestVm, Get-AutHostDiskErrors, Stop-AutOnHostDiskError, Reset-AutTestVm, Save-AutBatchSnapshot, Set-AutVmLog, Write-AutVmLog, Invoke-AutVbm, Get-AutVmAccount, Get-AutVmAccountFor, Get-AutVmState, Wait-AutVmGuest, Invoke-AutVmRun, Copy-AutVmTo, Copy-AutVmFrom, Copy-AutVmFromChecked, Invoke-AutVmElevated, Test-AutVmRestartPending, Restart-AutVmGuest
