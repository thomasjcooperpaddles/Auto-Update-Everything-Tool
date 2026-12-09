# Repair.psm1 - the fixers, verifiers and undos for S08 (and S04's time/DNS step).
#   - DISM RestoreHealth pulls repair files from Windows Update. 0x800F0906 = WU is
#     broken, 0x800F081F = no matching source (needs an in-place repair install).
#     No undo of its own - the restore point covers it. DISM first, then sfc.
#   - WU reset (Microsoft's procedure): stop bits / wuauserv / cryptsvc, delete
#     qmgr*.dat, RENAME DataStore, Download and catroot2, start again, check a search
#     works. WU history gets saved first.
#   - WU drivers are matched on a HARDWARE id only.
#   - netsh int ip reset wipes static IP settings, so it's never used; winsock reset
#     is only S08's last resort.
#   - Driver Store: keep the newest per INF + provider + class, anything in use or bound
#     to an unplugged device, boot-critical, and printer / net / AV classes. Delete
#     WITHOUT /force and go by the exit code.
# Every fixer calls Assert-AutWriteAllowed first and returns { Ok; Detail; RevertData }.

Set-StrictMode -Version 2.0

function Invoke-AutDismRestore {
    # This took several VM runs. RestoreHealth stalled at 63-64% twice and got killed at
    # the 60-min limit while Windows' own servicing was busy. So now:
    #   1. wait (bounded) for Windows' servicing to go quiet - only one servicing
    #      session works on the component store at a time;
    #   2. the time limit follows progress: past timeouts_sec.dism it keeps going while
    #      CBS.log / dism.log are being written or the servicing processes use CPU (no
    #      change for dism_idle = stuck), up to dism_restore_max;
    #   3. if it fails, the log tails and last error lines go to the artifacts.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [switch]$ThenSfc)
    Assert-AutWriteAllowed -Context $Context -What 'DISM RestoreHealth'
    $art = Join-Path $Context.RunFolder 'artifacts'
    $notes = New-Object System.Collections.ArrayList
    if ($null -ne (Get-Command -Name Wait-AutServicingQuiet -ErrorAction SilentlyContinue)) {   # presence test (some unit tests don't load Snapshot)
        # No CPU sampling here: that was added for the restore point, and DISM was fine
        # next to a busy WU agent.
        $q = Wait-AutServicingQuiet -MaxMinutes 20 -CpuWindowSec 0 -Stage 'S08' -Purpose 'DISM repair'
        # Only mention it if it really waited for something (the busy check alone takes ~12 s).
        if ($q.WaitedSec -gt 0 -and $q.Why) { [void]$notes.Add($(if ($q.Quiet) { 'waited ' + $q.WaitedSec + ' s for Windows servicing to finish (' + $q.Why + ')' } else { 'Windows servicing still busy after ' + $q.WaitedSec + ' s (' + $q.Why + '): started anyway' })) }
    }
    $logs = @((Join-Path $env:SystemRoot 'Logs\CBS\CBS.log'), (Join-Path $env:SystemRoot 'Logs\DISM\dism.log'))
    $base = Get-AutToolTimeout -Config $Context.Config -Tool 'dism'
    $max = [math]::Max($base, (Get-AutToolTimeout -Config $Context.Config -Tool 'dism_restore_max'))
    $idle = Get-AutToolTimeout -Config $Context.Config -Tool 'dism_idle'
    # CPU counts as progress, not just log lines: the servicing worker unpacks the
    # repair payload without logging, then the WU agent (svchost wuauserv) did the work
    # once the download hit 100% (1406 CPU-s in 5 min) and DISM got killed waiting.
    # Delivery Optimization (DoSvc) does the download itself, so it counts too.
    $procs = @('TiWorker', 'TrustedInstaller', 'DismHost', 'svc:wuauserv', 'svc:DoSvc')
    $cpu0 = Get-AutServicingCpuSnapshot
    $d = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\dism.exe') -ArgumentList @('/Online', '/Cleanup-Image', '/RestoreHealth') -Name 'dism-restorehealth' -TimeoutSec $base -MaxTimeoutSec $max -IdleSec $idle -ActivityPaths $logs -ActivityProcesses $procs -ArtifactDir $art
    $hex = $d.ExitCodeHex
    $detail = 'DISM RestoreHealth exit ' + $hex
    if ($hex -eq '0x800F0906') { $detail = $detail + ' (could not download repair files: Windows Update not working)' }
    if ($hex -eq '0x800F081F') { $detail = $detail + ' (no matching repair source: in-place repair install needed)' }
    if ($d.TimedOut) { $detail = $detail + ' (stopped: no progress (log writes, servicing CPU) for ' + $idle + ' s or over ' + $max + ' s in total)' }
    elseif ($d.ExtendedSec -gt 0) { [void]$notes.Add('ran ' + $d.ExtendedSec + ' s past the ' + $base + '-s limit while it was still working') }
    $ok = ($d.ExitCode -eq 0 -and -not $d.TimedOut)
    if (-not $ok) {
        $t = Save-AutServicingLogTails -ArtifactDir $art
        if ($t.Errors.Count -gt 0) { [void]$notes.Add('last log error(s): ' + (@($t.Errors) -join ' | ')) }
        # Once it got killed 925 s after the download hit 100% with NO log line and
        # hardly any servicing CPU - so record who IS busy, for next time.
        $g = Save-AutServicingStallDiag -ArtifactDir $art -Before $cpu0
        if ($g.Summary) { [void]$notes.Add($g.Summary) }
    }
    if ($ok -and $ThenSfc) {
        $s = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\sfc.exe') -ArgumentList @('/scannow') -Name 'sfc-scannow' -TimeoutSec (Get-AutToolTimeout -Config $Context.Config -Tool 'sfc') -ArtifactDir $art -Encoding Unicode
        $detail = $detail + '; sfc /scannow exit ' + $s.ExitCode
    }
    if ($notes.Count -gt 0) { $detail = $detail + '; ' + (@($notes) -join '; ') }
    return [pscustomobject]@{ Ok = $ok; Detail = $detail; RevertData = $null }
}

function Select-AutServicingErrorLines {
    # Pure. The last few error lines of a DISM / CBS log, shortened.
    param([AllowEmptyString()][string]$Text, [int]$Max = 3)
    $hits = @(($Text -split "`r?`n") | Where-Object { $_ -match ',\s*Error\s' -or $_ -match 'HRESULT\s*=\s*0x8' -or $_ -match 'hr:0x8' })
    $last = @($hits | Select-Object -Last $Max)
    return @($last | ForEach-Object { $l = ([string]$_).Trim(); if ($l.Length -gt 220) { $l.Substring(0, 220) } else { $l } })
}

function Save-AutServicingLogTails {
    # Read only (copies). Last 256 KB of dism.log and CBS.log into the artifacts.
    param([Parameter(Mandatory = $true)][string]$ArtifactDir)
    $files = New-Object System.Collections.ArrayList; $errs = New-Object System.Collections.ArrayList
    foreach ($src in @((Join-Path $env:SystemRoot 'Logs\DISM\dism.log'), (Join-Path $env:SystemRoot 'Logs\CBS\CBS.log'))) {
        try {
            if (-not (Test-Path -LiteralPath $src)) { continue }
            if (-not (Test-Path -LiteralPath $ArtifactDir)) { New-Item -ItemType Directory -Path $ArtifactDir | Out-Null }
            $fs = New-Object IO.FileStream($src, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try { $n = [int][math]::Min($fs.Length, 262144); [void]$fs.Seek(-$n, [IO.SeekOrigin]::End); $buf = New-Object byte[] $n; $r = 0; while ($r -lt $n) { $k = $fs.Read($buf, $r, $n - $r); if ($k -le 0) { break }; $r += $k } } finally { $fs.Dispose() }
            $text = [Text.Encoding]::UTF8.GetString($buf, 0, $r)
            $dst = Join-Path $ArtifactDir ('tail_' + [IO.Path]::GetFileName($src))
            [IO.File]::WriteAllText($dst, $text, (New-Object Text.UTF8Encoding($false)))
            [void]$files.Add($dst)
            foreach ($l in @(Select-AutServicingErrorLines -Text $text -Max 2)) { [void]$errs.Add([IO.Path]::GetFileName($src) + ': ' + $l) }
        } catch { [void]$errs.Add([IO.Path]::GetFileName($src) + ' tail not saved: ' + $_.Exception.Message) }
    }
    return [pscustomobject]@{ Files = @($files); Errors = @($errs) }
}

function Get-AutServicingCpuSnapshot {
    # Read only. CPU time (ms) of the servicing / WU processes. svchost processes are
    # labelled by the update services they host (svchost:wuauserv,BITS).
    $snap = @{}
    foreach ($n in @('TiWorker', 'TrustedInstaller', 'DismHost', 'Dism', 'wuaucltcore', 'MoUsoCoreWorker', 'MsMpEng')) {
        foreach ($p in @(Get-Process -Name $n -ErrorAction SilentlyContinue)) {   # presence test (not running = absent)
            try { $snap[$n] = [int64]$(if ($snap.ContainsKey($n)) { $snap[$n] } else { 0 }) + [int64]$p.TotalProcessorTime.TotalMilliseconds } catch { }
        }
    }
    try {
        $byPid = @{}
        foreach ($s in @(Get-CimInstance -ClassName Win32_Service -Filter "Name='wuauserv' OR Name='UsoSvc' OR Name='BITS' OR Name='DoSvc' OR Name='TrustedInstaller'" -OperationTimeoutSec 20)) {
            if ([int]$s.ProcessId -gt 0 -and [string]$s.PathName -match 'svchost') { $k = [int]$s.ProcessId; if (-not $byPid.ContainsKey($k)) { $byPid[$k] = New-Object System.Collections.ArrayList }; [void]$byPid[$k].Add([string]$s.Name) }
        }
        foreach ($k in @($byPid.Keys)) {
            $p = Get-Process -Id $k -ErrorAction SilentlyContinue   # presence test (service stopped meanwhile)
            if ($null -ne $p) { try { $snap['svchost:' + (@($byPid[$k] | Sort-Object) -join ',')] = [int64]$p.TotalProcessorTime.TotalMilliseconds } catch { } }
        }
    } catch { }
    return $snap
}

function Format-AutCpuDelta {
    # Pure. CPU used between two snapshots, biggest first. A label new in After counts
    # from 0; a smaller After value (restarted) counts as itself.
    param([hashtable]$Before = @{}, [hashtable]$After = @{}, [int]$Top = 4, [int64]$MinMs = 100)
    $rows = foreach ($k in @($After.Keys)) {
        $a = [int64]$After[$k]; $b = $(if ($Before.ContainsKey($k)) { [int64]$Before[$k] } else { [int64]0 })
        $d = $(if ($a -ge $b) { $a - $b } else { $a })
        if ($d -ge $MinMs) { [pscustomobject]@{ Name = [string]$k; Ms = $d } }
    }
    $sel = @(@($rows) | Where-Object { $_ } | Sort-Object -Property @{ Expression = 'Ms'; Descending = $true }, @{ Expression = 'Name'; Descending = $false } | Select-Object -First $Top)
    return (@($sel | ForEach-Object { $_.Name + ' ' + $_.Ms + ' ms' }) -join ', ')
}

function Save-AutServicingStallDiag {
    # After a failed RestoreHealth: servicing / WU CPU over the DISM run and right now,
    # the update services' state, pending-restart flags and the last WU client events
    # -> artifacts\dism-stall-diag.txt.
    param([Parameter(Mandatory = $true)][string]$ArtifactDir, [hashtable]$Before = @{}, [int]$SampleSec = 30)
    $lines = New-Object System.Collections.ArrayList
    $s1 = Get-AutServicingCpuSnapshot
    Start-Sleep -Seconds ([math]::Max(0, $SampleSec))
    $s2 = Get-AutServicingCpuSnapshot
    $run = Format-AutCpuDelta -Before $Before -After $s1 -Top 8
    $now = Format-AutCpuDelta -Before $s1 -After $s2 -Top 8 -MinMs 50
    [void]$lines.Add('cpu during the DISM run: ' + $(if ($run) { $run } else { '(none >= 100 ms)' }))
    [void]$lines.Add('cpu in ' + $SampleSec + ' s after it stopped: ' + $(if ($now) { $now } else { '(none >= 50 ms)' }))
    try { foreach ($sv in @(Get-Service -Name 'wuauserv', 'UsoSvc', 'BITS', 'DoSvc', 'TrustedInstaller', 'W32Time' -ErrorAction SilentlyContinue)) { [void]$lines.Add('service ' + $sv.Name + ': ' + $sv.Status) } } catch { }   # presence test (a service may not exist)
    $flags = @()
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $flags += 'CBS RebootPending' }
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $flags += 'WU RebootRequired' }
    [void]$lines.Add('restart pending: ' + $(if ($flags.Count -gt 0) { $flags -join ', ' } else { 'no' }))
    $ev = Invoke-AutTimedBlock -Name 'WU client events' -TimeoutSec 30 -Block {
        try { @(Get-WinEvent -LogName 'Microsoft-Windows-WindowsUpdateClient/Operational' -MaxEvents 30 -ErrorAction Stop | ForEach-Object { $_.TimeCreated.ToString('yyyy-MM-dd HH:mm:ss') + ' id ' + $_.Id + ' ' + ([string]$_.Message -replace '\s+', ' ') }) } catch { @('WU client events not read: ' + $_.Exception.Message) }
    }
    if ($ev.TimedOut) { [void]$lines.Add('WU client events: no answer in 30 s') }
    else { foreach ($l in @($ev.Output)) { $t = [string]$l; [void]$lines.Add($(if ($t.Length -gt 300) { $t.Substring(0, 300) } else { $t })) } }
    $file = Join-Path $ArtifactDir 'dism-stall-diag.txt'
    try {
        if (-not (Test-Path -LiteralPath $ArtifactDir)) { New-Item -ItemType Directory -Path $ArtifactDir | Out-Null }
        [IO.File]::WriteAllText($file, ((@($lines) -join "`r`n") + "`r`n"), (New-Object Text.UTF8Encoding($false)))
    } catch { $file = $null }
    $sum = 'busy after the stop (' + $SampleSec + ' s): ' + $(if ($now) { $now } else { 'nothing' }) + $(if ($flags.Count -gt 0) { '; ' + ($flags -join ', ') } else { '' })
    return [pscustomobject]@{ File = $file; Summary = $sum }
}

function Test-AutIntegrityClean {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $h = Invoke-AutDismHealthCheck -TimeoutSec (Get-AutToolTimeout -Config $Context.Config -Tool 'dism')
    $s = Invoke-AutSfcVerify -ArtifactDir (Join-Path $Context.RunFolder 'artifacts') -TimeoutSec (Get-AutToolTimeout -Config $Context.Config -Tool 'sfc')
    return ($h.Ok -and $h.Scan -eq 'Healthy' -and @($s.Parsed.Violations).Count -eq 0)
}

# Windows' default start type for the services our fixes and updates need.
# Start-Service THROWS on a Disabled service, and "debloat" tools disable exactly these
# (wuauserv, BITS ...) - so the fixes failed on the PCs that needed them most. A Disabled
# one gets set back to its Windows default first. Defaults read from Win32_Service on
# the G16 (build 26300, same as the VM). BITS: Microsoft says never Disabled. W32Time:
# Manual (trigger start) on a workgroup PC is the safe choice; time_resync starts it.
$script:ServiceDefaultStart = @{
    wuauserv = 'Manual'; BITS = 'Manual'; WaaSMedicSvc = 'Manual'; TrustedInstaller = 'Manual'; msiserver = 'Manual'; DoSvc = 'Manual'
    UsoSvc = 'AutoDelayed'; CryptSvc = 'Automatic'; W32Time = 'Manual'
}

function Get-AutServiceDefaultStart {
    # Pure. Windows' default start type of a known service, or $null.
    param([Parameter(Mandatory = $true)][string]$Name)
    foreach ($k in $script:ServiceDefaultStart.Keys) { if ([string]::Equals($k, $Name, [StringComparison]::OrdinalIgnoreCase)) { return $script:ServiceDefaultStart[$k] } }
    return $null
}

function Enable-AutDisabledService {
    # A Disabled service with a known default goes back to that default.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Name)
    $s = Get-Service -Name $Name -ErrorAction SilentlyContinue   # presence test (absent service = nothing to do)
    if ($null -eq $s -or [string]$s.StartType -ne 'Disabled') { return [pscustomobject]@{ Changed = $false; Before = $(if ($s) { [string]$s.StartType } else { $null }); After = $null; Error = $null } }
    $def = Get-AutServiceDefaultStart -Name $Name
    if ($null -eq $def) { return [pscustomobject]@{ Changed = $false; Before = 'Disabled'; After = $null; Error = 'Disabled, and its Windows default start type is not known to the tool: left Disabled' } }
    Assert-AutWriteAllowed -Context $Context -What ('enable service ' + $Name + ' (' + $def + ')')
    if ($def -eq 'AutoDelayed') {
        $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\sc.exe') -ArgumentList @('config', $Name, 'start=', 'delayed-auto') -Name ('sc-config-' + $Name) -TimeoutSec 60 -ArtifactDir (Join-Path $Context.RunFolder 'artifacts')
        if ($r.ExitCode -ne 0) { return [pscustomobject]@{ Changed = $false; Before = 'Disabled'; After = $null; Error = ('sc config start= delayed-auto exit ' + $r.ExitCode) } }
    } else { Set-Service -Name $Name -StartupType $def }
    return [pscustomobject]@{ Changed = $true; Before = 'Disabled'; After = $def; Error = $null }
}

function Invoke-AutServiceStart {
    # RevertData: what each service's status was, and which ones were Disabled.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string[]]$Names)
    Assert-AutWriteAllowed -Context $Context -What ('start ' + ($Names -join ','))
    $before = @{}; $types = @{}; $notes = New-Object System.Collections.ArrayList; $ok = $true
    foreach ($n in $Names) {
        $s = Get-Service -Name $n -ErrorAction SilentlyContinue   # presence test (absent service = skipped)
        if ($null -eq $s) { continue }
        $before[$n] = [string]$s.Status
        $en = Enable-AutDisabledService -Context $Context -Name $n
        if ($en.Changed) { $types[$n] = 'Disabled'; [void]$notes.Add($n + ' Disabled -> ' + $en.After) }
        elseif ($en.Error) { $ok = $false; [void]$notes.Add($n + ': ' + $en.Error); continue }
        # A Manual service isn't kept running by Windows: starting it proves it can
        # run, and it stops again by itself when idle.
        if ($s.Status -ne 'Running') { Start-Service -Name $n }
    }
    $detail = 'started: ' + ($Names -join ','); if ($notes.Count -gt 0) { $detail += '; ' + ($notes -join '; ') }
    return [pscustomobject]@{ Ok = $ok; Detail = $detail; RevertData = [ordered]@{ status = $before; start_type = $types } }
}

function Test-AutServicesRunning {
    param([Parameter(Mandatory = $true)][string[]]$Names, [int]$AfterSec = 60)
    Start-Sleep -Seconds $AfterSec
    foreach ($n in $Names) { $s = Get-Service -Name $n -ErrorAction SilentlyContinue; if ($null -eq $s -or $s.Status -ne 'Running') { return $false } }   # presence test
    return $true
}

function Test-AutServicesNotDisabled {
    # Verifier for svc-update-disabled: present and not Disabled (a Manual service is
    # normally stopped, so "running" would be the wrong test).
    param([Parameter(Mandatory = $true)][string[]]$Names)
    foreach ($n in $Names) { $s = Get-Service -Name $n -ErrorAction SilentlyContinue; if ($null -eq $s -or [string]$s.StartType -eq 'Disabled') { return $false } }   # presence test
    return $true
}

function Restore-AutServiceStates {
    param([Parameter(Mandatory = $true)][hashtable]$Context, $Before)
    Assert-AutWriteAllowed -Context $Context -What 'service state revert'
    # The old shape was a flat name -> status table.
    $status = $Before; $types = @{}
    if ($Before -is [Collections.IDictionary] -and $Before.Contains('status') -and $Before.Contains('start_type')) { $status = $Before['status']; $types = $Before['start_type'] }
    foreach ($k in @($status.Keys)) { if ($status[$k] -eq 'Stopped') { Stop-Service -Name $k -Force -ErrorAction SilentlyContinue } }   # presence test: best-effort undo
    foreach ($k in @($types.Keys)) { if ($types[$k] -eq 'Disabled') { Set-Service -Name $k -StartupType Disabled -ErrorAction SilentlyContinue } }   # presence test: best-effort undo
}

function Invoke-AutWuReset {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'Windows Update component reset'
    $ErrorActionPreference = 'Stop'
    # Save the WU history first: the reset empties it.
    $h = Get-AutWuHistory -Days 3650
    Write-AutStateFile -Path (Join-Path $Context.StateDir ('wu_history_before_reset_' + $Context.RunId + '.json')) -Data @($h.Entries) | Out-Null
    $suffix = '.aut-' + $Context.RunId.Substring(0, 8)
    $svc = @('bits', 'wuauserv', 'cryptsvc')
    $renamed = New-Object System.Collections.ArrayList
    $qmCount = 0
    $err = $null
    $startErr = New-Object System.Collections.ArrayList
    # A throw half-way used to leave BITS / WU / cryptsvc STOPPED and the folders renamed
    # (Windows Update broken by the fix meant to repair it). Now the services ALWAYS get
    # started again, and a failure returns the undo data for what was already renamed.
    try {
        foreach ($s in $svc) { Stop-Service -Name $s -Force }
        $sd = Join-Path $env:SystemRoot 'SoftwareDistribution'
        foreach ($p in @((Join-Path $sd 'DataStore'), (Join-Path $sd 'Download'), (Join-Path $env:SystemRoot 'System32\catroot2'))) {
            if (Test-Path -LiteralPath $p) { Rename-Item -LiteralPath $p -NewName ((Split-Path -Leaf $p) + $suffix); [void]$renamed.Add($p) }
        }
        $q = Join-Path $env:ProgramData 'Microsoft\Network\Downloader'
        $qm = @(Get-ChildItem -LiteralPath $q -Filter 'qmgr*.dat' -File -ErrorAction SilentlyContinue)   # presence test
        foreach ($f in $qm) { Remove-Item -LiteralPath $f.FullName -Force; $qmCount++ }
    } catch {
        $err = ($_.Exception.GetType().Name + ': ' + ([string]$_.Exception.Message).Trim() + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')')
    } finally {
        foreach ($s in $svc) { try { Start-Service -Name $s -ErrorAction Stop } catch { [void]$startErr.Add($s + ': ' + $_.Exception.Message) } }
    }
    $rd = [ordered]@{ suffix = $suffix; renamed = @($renamed.ToArray()) }
    $detail = 'renamed ' + $renamed.Count + ' folder(s) to *' + $suffix + ', removed ' + $qmCount + ' qmgr file(s)'
    if ($startErr.Count -gt 0) { $detail += '; SERVICE START FAILED: ' + ($startErr -join '; ') }
    if ($null -ne $err) { return [pscustomobject]@{ Ok = $false; Detail = ('reset stopped part-way (' + $err + '); ' + $detail); RevertData = $rd } }
    return [pscustomobject]@{ Ok = ($startErr.Count -eq 0); Detail = $detail; RevertData = $rd }
}

function Restore-AutWuReset {
    param([Parameter(Mandatory = $true)][hashtable]$Context, $Data)
    Assert-AutWriteAllowed -Context $Context -What 'Windows Update reset revert'
    # Errors have to stop it: before, a service that wouldn't stop made the renames fail
    # quietly and the undo still said "restored". The services always get started again.
    $errs = New-Object System.Collections.ArrayList
    try {
        foreach ($s in 'bits', 'wuauserv', 'cryptsvc') { Stop-Service -Name $s -Force -ErrorAction Stop }
        foreach ($p in @($Data.renamed)) {
            $bak = [string]$p + [string]$Data.suffix
            if (Test-Path -LiteralPath $bak) { if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction Stop }; Rename-Item -LiteralPath $bak -NewName (Split-Path -Leaf $p) -ErrorAction Stop }
        }
    } catch { [void]$errs.Add($_.Exception.Message) }
    finally { foreach ($s in 'bits', 'wuauserv', 'cryptsvc') { try { Start-Service -Name $s -ErrorAction Stop } catch { [void]$errs.Add($s + ': ' + $_.Exception.Message) } } }
    if ($errs.Count -gt 0) { throw ('Windows Update reset undo incomplete: ' + (@($errs) -join '; ')) }
}

function Test-AutWuaSearchOk {
    return (Search-AutUpdates -Type Software).Ok
}

function Find-AutDriverForDevice {
    # Pure. Hardware-id match only (DriverHardwareID can be a compatible id).
    param([object[]]$DriverRecords = @(), [string[]]$HardwareIds = @())
    $ids = @($HardwareIds | ForEach-Object { ([string]$_).ToUpperInvariant() })
    return @($DriverRecords | Where-Object { $_.DriverHardwareID -and $ids -contains ([string]$_.DriverHardwareID).ToUpperInvariant() -and (Get-AutUpdateDecision -Record $_).Include })
}

function Invoke-AutDeviceFix {
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$PnpDeviceId)
    Assert-AutWriteAllowed -Context $Context -What ('device fix ' + $PnpDeviceId)
    $art = Join-Path $Context.RunFolder 'artifacts'
    $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\pnputil.exe') -ArgumentList @('/scan-devices') -Name 'pnputil-scan' -TimeoutSec 600 -ArtifactDir $art
    $dev = @(Get-AutDeviceProblems | Where-Object { $_.PnpDeviceId -eq $PnpDeviceId }) | Select-Object -First 1
    if ($null -eq $dev) { return [pscustomobject]@{ Ok = $true; Detail = ('cleared by rescan (pnputil exit ' + $r.ExitCode + ')'); RevertData = $null } }
    $s = Search-AutUpdates -Type Driver
    $m = @(Find-AutDriverForDevice -DriverRecords @($s.Records) -HardwareIds @($dev.HardwareIds))
    if ($m.Count -eq 0) { return [pscustomobject]@{ Ok = $false; Detail = 'no Windows Update driver matches this device by hardware id'; RevertData = $null } }
    $i = Install-AutUpdates -Context $Context -ComUpdates $s.Raw -UpdateIds @($m[0].UpdateId)
    if ($i.RebootRequired) {
        # The list may not exist yet.
        if (-not $Context.ContainsKey('RebootReasons') -or $null -eq $Context['RebootReasons']) { $Context['RebootReasons'] = New-Object System.Collections.ArrayList }
        [void]$Context['RebootReasons'].Add('driver for ' + $dev.Name)
    }
    return [pscustomobject]@{ Ok = $i.Ok; Detail = ('installed ' + $m[0].Title); RevertData = [ordered]@{ driver = $m[0].Title } }
}

function Test-AutDeviceCleared {
    param([Parameter(Mandatory = $true)][string]$PnpDeviceId)
    return (@(Get-AutDeviceProblems | Where-Object { $_.PnpDeviceId -eq $PnpDeviceId }).Count -eq 0)
}

# Time. Windows Time on a workgroup PC: Parameters\Type NTP + NtpServer. The Config
# MaxPos / MaxNegPhaseCorrection values (seconds) cap how far a sync may move the clock
# (default 54000 = 15 h) - a bigger offset is just never corrected. w32tm /resync has no
# /force and needs the service running.
$script:W32TimeKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time'

function Get-AutW32TimeValue {
    param([string]$Sub, [string]$Name)
    try { return (Get-Item -LiteralPath ($script:W32TimeKey + '\' + $Sub) -ErrorAction Stop).GetValue($Name, $null) } catch { return $null }
}

function Get-AutTimeConfig {
    # Read only. MaxPos / MaxNeg as unsigned seconds, $null when absent.
    $s = Get-Service -Name W32Time -ErrorAction SilentlyContinue   # presence test (missing service is reported, not thrown)
    $pos = Get-AutW32TimeValue -Sub 'Config' -Name 'MaxPosPhaseCorrection'
    $neg = Get-AutW32TimeValue -Sub 'Config' -Name 'MaxNegPhaseCorrection'
    return [pscustomobject]@{
        StartType = $(if ($null -ne $s) { [string]$s.StartType } else { 'Missing' }); Status = $(if ($null -ne $s) { [string]$s.Status } else { 'Missing' })
        Type = [string](Get-AutW32TimeValue -Sub 'Parameters' -Name 'Type'); NtpServer = [string](Get-AutW32TimeValue -Sub 'Parameters' -Name 'NtpServer')
        MaxPos = $(if ($null -ne $pos) { [uint32]([int64]$pos -band 0xFFFFFFFFL) } else { $null }); MaxNeg = $(if ($null -ne $neg) { [uint32]([int64]$neg -band 0xFFFFFFFFL) } else { $null })
    }
}

function Get-AutTimeRepairPlan {
    # Pure. SetPeers: our servers (IP first, ",0x9" = Windows' own client-mode flag),
    # unless they're already set or the PC is in a domain (never replace the domain's
    # time). WidenLimits: the offset is unknown or bigger than the correction limit.
    param($TimeSync, $OffsetSec, [string[]]$Servers = @(), [bool]$DomainJoined = $false)
    $peer = (@($Servers | Where-Object { $_ } | ForEach-Object { [string]$_ + ',0x9' }) -join ' ')
    $why = New-Object System.Collections.ArrayList
    $ty = ''; $ns = ''; $pos = $null; $neg = $null
    if ($null -ne $TimeSync) { $n = @(Get-AutPropertyNames $TimeSync); if ($n -contains 'Type') { $ty = [string]$TimeSync.Type }; if ($n -contains 'NtpServer') { $ns = [string]$TimeSync.NtpServer }; if ($n -contains 'MaxPos') { $pos = $TimeSync.MaxPos }; if ($n -contains 'MaxNeg') { $neg = $TimeSync.MaxNeg } }
    $setPeers = $false
    if ($DomainJoined) { [void]$why.Add('domain member: time servers left to the domain') }
    elseif ($peer -and -not ($ty -eq 'NTP' -and $ns.Trim() -eq $peer)) { $setPeers = $true; [void]$why.Add('time servers ' + $peer + ' (were: Type ' + $(if ($ty) { $ty } else { 'unset' }) + ', ' + $(if ($ns) { $ns } else { 'no server' }) + ')') }
    $lim = [double]54000
    foreach ($v in @($pos, $neg)) { if ($null -ne $v -and [double]$v -lt $lim) { $lim = [double]$v } }
    $widen = ($null -eq $OffsetSec) -or ([math]::Abs([double]$OffsetSec) -ge $lim)
    if ($widen) { [void]$why.Add($(if ($null -eq $OffsetSec) { 'offset unknown' } else { 'offset ' + [math]::Round([double]$OffsetSec) + ' s >= limit ' + $lim + ' s' }) + ': correction limit widened for the resync, put back after') }
    return [pscustomobject]@{ PeerList = $peer; SetPeers = $setPeers; WidenLimits = $widen; Why = $why.ToArray() }
}

function ConvertTo-AutSyncFromFlags {
    # Pure. Parameters\Type -> w32tm /syncfromflags value.
    param([string]$Type)
    switch ($Type) { 'NTP' { return 'manual' } 'NT5DS' { return 'domhier' } 'AllSync' { return 'all' } 'NoSync' { return 'no' } default { return 'manual' } }
}

function Set-AutPhaseLimits {
    # Values as uint32, or $null = delete.
    param($MaxPos, $MaxNeg)
    $k = $script:W32TimeKey + '\Config'
    foreach ($pair in @(@('MaxPosPhaseCorrection', $MaxPos), @('MaxNegPhaseCorrection', $MaxNeg))) {
        # -ErrorAction Stop: a failed write used to pass quietly, and "put back" could
        # leave the clock-correction limit wide open.
        if ($null -eq $pair[1]) { if ($null -ne (Get-Item -LiteralPath $k -ErrorAction Stop).GetValue($pair[0], $null)) { Remove-ItemProperty -LiteralPath $k -Name $pair[0] -ErrorAction Stop } }
        else { Set-ItemProperty -LiteralPath $k -Name $pair[0] -Type DWord -Value ([int32]([int64]$pair[1] - $(if ([int64]$pair[1] -gt 2147483647) { 4294967296 } else { 0 }))) -ErrorAction Stop }
    }
}

function Invoke-AutTimeResync {
    # Fixer time_resync: service on, our time servers, widen the limit if the offset
    # is too big for it, resync, then put the limit back.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'time sync repair'
    $art = Join-Path $Context.RunFolder 'artifacts'
    $w = Join-Path $env:SystemRoot 'System32\w32tm.exe'
    $notes = New-Object System.Collections.ArrayList
    $before = Get-AutTimeConfig
    $en = Enable-AutDisabledService -Context $Context -Name 'W32Time'
    if ($en.Changed) { [void]$notes.Add('W32Time Disabled -> ' + $en.After) }
    elseif ($en.Error) { return [pscustomobject]@{ Ok = $false; Detail = ('W32Time: ' + $en.Error); RevertData = $null } }
    $s = Get-Service -Name W32Time
    $wasStatus = [string]$s.Status
    if ($s.Status -ne 'Running') { Start-Service -Name W32Time; [void]$notes.Add('W32Time started') }
    $dom = $false
    try { $dom = [bool](Get-CimInstance -ClassName Win32_ComputerSystem -OperationTimeoutSec 20 -ErrorAction Stop).PartOfDomain } catch { [void]$notes.Add('domain membership not readable: treated as workgroup') }
    $plan = Get-AutTimeRepairPlan -TimeSync $before -OffsetSec $Context.ClockOffsetSec -Servers @(Get-AutTimeServers -Config $Context.Config) -DomainJoined $dom
    $rd = [ordered]@{ status = @{ W32Time = $wasStatus }; start_type = $(if ($en.Changed) { @{ W32Time = 'Disabled' } } else { @{} }); type = $before.Type; ntp_server = $before.NtpServer; peers_changed = $false }
    if ($plan.SetPeers) {
        $r = Invoke-AutTool -FilePath $w -ArgumentList @('/config', ('/manualpeerlist:' + $plan.PeerList), '/syncfromflags:manual', '/update') -Name 'w32tm-config-peers' -TimeoutSec 60 -ArtifactDir $art
        if ($r.ExitCode -eq 0) { $rd.peers_changed = $true; [void]$notes.Add('time servers set: ' + $plan.PeerList) } else { [void]$notes.Add('w32tm /config /manualpeerlist exit ' + $r.ExitCode) }
    }
    $widened = $false
    if ($plan.WidenLimits) {
        try { Set-AutPhaseLimits -MaxPos 4294967295 -MaxNeg 4294967295; $widened = $true; $null = Invoke-AutTool -FilePath $w -ArgumentList @('/config', '/update') -Name 'w32tm-config-update-widen' -TimeoutSec 60 -ArtifactDir $art }
        catch { [void]$notes.Add('correction limit not widened: ' + $_.Exception.Message) }
    }
    $ok = $false; $codes = New-Object System.Collections.ArrayList
    try {
        # Right after a server change the first resync often says "no time data was
        # available": up to 3 tries, /rediscover from the second.
        for ($i = 1; $i -le 3 -and -not $ok; $i++) {
            if ($i -gt 1) { Start-Sleep -Seconds 10 }
            $a = $(if ($i -eq 1) { @('/resync') } else { @('/resync', '/rediscover') })
            $r = Invoke-AutTool -FilePath $w -ArgumentList $a -Name ('w32tm-resync-' + $i) -TimeoutSec 120 -ArtifactDir $art
            [void]$codes.Add($r.ExitCode); $ok = ($r.ExitCode -eq 0)
        }
    } finally {
        if ($widened) {
            try { Set-AutPhaseLimits -MaxPos $before.MaxPos -MaxNeg $before.MaxNeg; $null = Invoke-AutTool -FilePath $w -ArgumentList @('/config', '/update') -Name 'w32tm-config-update-restore' -TimeoutSec 60 -ArtifactDir $art; [void]$notes.Add('correction limit widened for the resync and put back') }
            catch { [void]$notes.Add('CORRECTION LIMIT NOT PUT BACK: ' + $_.Exception.Message) }
        }
    }
    $detail = 'w32tm /resync exit ' + (@($codes) -join ',')
    if ($notes.Count -gt 0) { $detail += '; ' + ($notes -join '; ') }
    if (@($plan.Why).Count -gt 0) { $detail += ' (' + (@($plan.Why) -join '; ') + ')' }
    return [pscustomobject]@{ Ok = $ok; Detail = $detail; RevertData = $rd }
}

function Test-AutTimeSyncOk {
    # Verifier time_sync_ok: nothing wrong with the setup AND the clock within Seconds.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [double]$Seconds = 5)
    if (@(Get-AutTimeSyncProblems -TimeSync (Get-AutTimeConfig)).Count -gt 0) { return $false }
    return (Test-AutClockClose -Context $Context -Seconds $Seconds)
}

function Test-AutClockClose {
    # Verifier clock_offset_under.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [double]$Seconds = 5)
    $c = Get-AutClockOffset -ArtifactDir (Join-Path $Context.RunFolder 'artifacts') -Servers @(Get-AutTimeServers -Config $Context.Config)
    if ($null -eq $c.OffsetSec) { return $false }
    $Context.ClockOffsetSec = $c.OffsetSec
    return ([math]::Abs([double]$c.OffsetSec) -lt $Seconds)
}

function Restore-AutTimeConfig {
    # Undo time_config: the old servers / sync type and W32Time's start type.
    param([Parameter(Mandatory = $true)][hashtable]$Context, $Data)
    Assert-AutWriteAllowed -Context $Context -What 'time config revert'
    if ($null -eq $Data) { return 'nothing to revert' }
    $done = New-Object System.Collections.ArrayList
    if ($Data['peers_changed']) {
        $a = @('/config', ('/syncfromflags:' + (ConvertTo-AutSyncFromFlags -Type ([string]$Data['type']))), '/update')
        if ([string]$Data['ntp_server']) { $a = @('/config', ('/manualpeerlist:' + [string]$Data['ntp_server'])) + @($a | Select-Object -Skip 1) }
        $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\w32tm.exe') -ArgumentList $a -Name 'w32tm-config-revert' -TimeoutSec 60 -ArtifactDir (Join-Path $Context.RunFolder 'artifacts')
        [void]$done.Add('time servers back to "' + [string]$Data['ntp_server'] + '" / Type ' + [string]$Data['type'] + ' (exit ' + $r.ExitCode + ')')
    }
    Restore-AutServiceStates -Context $Context -Before ([ordered]@{ status = $Data['status']; start_type = $Data['start_type'] })
    [void]$done.Add('W32Time state put back')
    return ($done -join '; ')
}

function Invoke-AutDnsFlush {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'DNS cache flush'
    $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\ipconfig.exe') -ArgumentList @('/flushdns') -Name 'ipconfig-flushdns' -TimeoutSec 60
    return [pscustomobject]@{ Ok = ($r.ExitCode -eq 0); Detail = ('ipconfig /flushdns exit ' + $r.ExitCode); RevertData = $null }
}

# Network reset - S08's last resort, only when the no-internet rule's DNS flush didn't
# bring the connection back. `netsh winsock reset` only; `int ip reset` stays OUT (it
# wipes static IP / gateway). Report only when there's a static IPv4, a VPN or a
# virtual switch. Needs a restart; S12 checks it after the resume.

$script:VirtualAdapterPattern = '(?i)vpn|wireguard|wintun|tap-windows|\btap\b|openvpn|tailscale|zerotier|proton|nordlynx|cisco anyconnect|fortinet|forticlient|globalprotect|pangp|hyper-v virtual|vethernet|virtualbox|vmware|vmnet|npcap loopback'

function Test-AutNetworkResetSafe {
    # Pure. Safe to reset, or why not.
    param([object[]]$Adapters = @())
    $why = New-Object System.Collections.ArrayList
    foreach ($a in $Adapters) {
        $label = [string]$a.Name + ' (' + [string]$a.Description + ')'
        if (([string]$a.Description + ' ' + [string]$a.Name) -match $script:VirtualAdapterPattern) { [void]$why.Add('VPN / virtual adapter: ' + $label); continue }
        if ($a.Up -and $a.HasIPv4 -and -not $a.DhcpV4) { [void]$why.Add('static IPv4 on ' + $label) }
    }
    return [pscustomobject]@{ Safe = ($why.Count -eq 0); Reasons = $why.ToArray() }
}

function Get-AutNetworkResetInputs {
    # Read only. Every adapter (hidden / virtual too) with its IPv4 DHCP state.
    $ErrorActionPreference = 'Stop'
    $out = New-Object System.Collections.ArrayList
    $ipIf = @{}
    foreach ($i in @(Get-NetIPInterface -AddressFamily IPv4)) { $ipIf[[int]$i.InterfaceIndex] = $i }
    $hasV4 = @{}
    foreach ($ip in @(Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' })) { $hasV4[[int]$ip.InterfaceIndex] = $true }
    foreach ($n in @(Get-NetAdapter -IncludeHidden)) {
        $idx = [int]$n.ifIndex
        $dhcp = $true
        if ($ipIf.ContainsKey($idx)) { $dhcp = ([string]$ipIf[$idx].Dhcp -eq 'Enabled') }
        [void]$out.Add([pscustomobject]@{ Name = [string]$n.Name; Description = [string]$n.InterfaceDescription; Up = ([string]$n.Status -eq 'Up'); DhcpV4 = $dhcp; HasIPv4 = $hasV4.ContainsKey($idx) })
    }
    return $out.ToArray()
}

function Invoke-AutWinsockReset {
    # Takes effect after a restart.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'winsock reset'
    $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\netsh.exe') -ArgumentList @('winsock', 'reset') -Name 'netsh-winsock-reset' -TimeoutSec 120 -ArtifactDir (Join-Path $Context.RunFolder 'artifacts')
    return [pscustomobject]@{ Ok = ($r.ExitCode -eq 0); Detail = ('netsh winsock reset exit ' + $r.ExitCode); RevertData = $null; NeedsRestart = $true; Evidence = $r.StdOutFile }
}

# Driver Store cleanup. Printer, network and antivirus classes are always kept.
$script:KeepClasses = @('Printer', 'Net', 'AntiVirus')

function Get-AutDriverStoreDeletions {
    # Pure. InUse / Bound = oem names used by present / any (unplugged too) devices.
    param([object[]]$Packages = @(), [string[]]$InUse = @(), [string[]]$Bound = @())
    $del = New-Object System.Collections.ArrayList
    $keep = New-Object System.Collections.ArrayList
    $groups = @($Packages | Group-Object { ([string]$_.OriginalFileName + '|' + [string]$_.ProviderName + '|' + [string]$_.ClassName).ToLowerInvariant() })
    foreach ($g in $groups) {
        $sorted = @($g.Group | Sort-Object @{ Expression = { $v = $null; if ([version]::TryParse([string]$_.Version, [ref]$v)) { $v } else { [version]'0.0' } } }, @{ Expression = { $_.Date } } -Descending)
        for ($i = 0; $i -lt $sorted.Count; $i++) {
            $p = $sorted[$i]; $n = ([string]$p.Driver).ToLowerInvariant()
            $why = $null
            if ($i -eq 0) { $why = 'newest version' }
            elseif ($InUse -contains $n) { $why = 'in use by a present device' }
            elseif ($Bound -contains $n) { $why = 'bound to a device that is not connected now (dock/printer?)' }
            elseif ([bool]$p.BootCritical) { $why = 'boot critical' }
            elseif ($script:KeepClasses -contains [string]$p.ClassName) { $why = ('class ' + $p.ClassName + ' is always kept') }
            if ($null -ne $why) { [void]$keep.Add([pscustomobject]@{ Driver = $n; Why = $why }) } else { [void]$del.Add([pscustomobject]@{ Driver = $n; Original = $p.OriginalFileName; Version = $p.Version; Class = $p.ClassName }) }
        }
    }
    return [pscustomobject]@{ Delete = $del.ToArray(); Keep = $keep.ToArray() }
}

function Get-AutDriverStoreInputs {
    # Read only (needs admin).
    $ErrorActionPreference = 'Stop'
    $pk = @(Get-WindowsDriver -Online | Where-Object { ([string]$_.Driver) -like 'oem*.inf' } | ForEach-Object { [pscustomobject]@{ Driver = [string]$_.Driver; OriginalFileName = [IO.Path]::GetFileName([string]$_.OriginalFileName); ProviderName = [string]$_.ProviderName; ClassName = [string]$_.ClassName; Version = [string]$_.Version; Date = $_.Date; BootCritical = [bool]$_.BootCritical } })
    $inUse = @(Get-CimInstance -ClassName Win32_PnPSignedDriver | Where-Object { $_.InfName } | ForEach-Object { ([string]$_.InfName).ToLowerInvariant() } | Select-Object -Unique)
    $bound = @(Get-PnpDevice | ForEach-Object { try { (Get-PnpDeviceProperty -InstanceId $_.InstanceId -KeyName 'DEVPKEY_Device_DriverInfPath' -ErrorAction Stop).Data } catch { $null } } | Where-Object { $_ } | ForEach-Object { ([string]$_).ToLowerInvariant() } | Select-Object -Unique)
    return [pscustomobject]@{ Packages = $pk; InUse = $inUse; Bound = $bound }
}

function Remove-AutDriverPackage {
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Driver)
    Assert-AutWriteAllowed -Context $Context -What ('delete driver package ' + $Driver)
    $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\pnputil.exe') -ArgumentList @('/delete-driver', $Driver) -Name ('pnputil-delete-' + $Driver) -TimeoutSec 300 -ArtifactDir (Join-Path $Context.RunFolder 'artifacts')
    return [pscustomobject]@{ Ok = ($r.ExitCode -eq 0); ExitCode = $r.ExitCode; Evidence = $r.StdOutFile }
}

# Fix Plan runner (shared by S08 and S04's time/DNS step)
function Invoke-AutFixEntry {
    # Runs the rule's fixer (the fixed list in rules\schema.json).
    param([hashtable]$Context, $Entry, $Rule)
    $p = $Rule.fix.params
    switch ([string]$Rule.fix.type) {
        'dism_restorehealth' { return Invoke-AutDismRestore -Context $Context -ThenSfc:([bool](Get-AutParam $p 'then_sfc' $false)) }
        'service_start' { $names = @(Get-AutParam $p 'names' @()); if ($names.Count -eq 0) { $names = @($Entry.Instance) }; return Invoke-AutServiceStart -Context $Context -Names $names }
        'wu_component_reset' { return Invoke-AutWuReset -Context $Context }
        'device_rescan_wu_driver' { return Invoke-AutDeviceFix -Context $Context -PnpDeviceId $Entry.Instance }
        'time_resync' { return Invoke-AutTimeResync -Context $Context }
        'dns_flush' { return Invoke-AutDnsFlush -Context $Context }
        'defender_update' { return [pscustomobject]@{ Ok = $true; Detail = 'handled by S07'; RevertData = $null; Deferred = $true } }
        default { return [pscustomobject]@{ Ok = $false; Detail = ('fixer ' + $Rule.fix.type + ' is not run automatically'); RevertData = $null } }
    }
}

function Test-AutFixVerified {
    param([hashtable]$Context, $Entry, $Rule, $Fix)
    if ($null -eq $Rule) { return $false }
    $p = $Rule.verify.params
    switch ([string]$Rule.verify.type) {
        'integrity_clean' { return Test-AutIntegrityClean -Context $Context }
        'service_running' { $names = @(Get-AutParam $Rule.fix.params 'names' @()); if ($names.Count -eq 0) { $names = @($Entry.Instance) }; return Test-AutServicesRunning -Names $names -AfterSec ([int](Get-AutParam $p 'after_sec' 60)) }
        'service_not_disabled' { $names = @(Get-AutParam $Rule.fix.params 'names' @()); if ($names.Count -eq 0) { $names = @($Entry.Instance) }; return Test-AutServicesNotDisabled -Names $names }
        'wua_search_ok' { return Test-AutWuaSearchOk }
        'device_code_cleared' { return Test-AutDeviceCleared -PnpDeviceId $Entry.Instance }
        'clock_offset_under' { return Test-AutClockClose -Context $Context -Seconds ([double](Get-AutParam $p 'seconds' 5)) }
        'time_sync_ok' { return Test-AutTimeSyncOk -Context $Context -Seconds ([double](Get-AutParam $p 'seconds' 5)) }
        'internet_online' { return (Test-AutInternet).Online }
        'defender_signature_fresh' { return $true }
        default { return $false }
    }
}

function Invoke-AutRevert {
    param([hashtable]$Context, $Rule, $Fix)
    switch ([string]$Rule.revert.type) {
        'service_restore' { if ($null -ne $Fix.RevertData) { Restore-AutServiceStates -Context $Context -Before $Fix.RevertData }; return 'service states restored' }
        'snapshot_item' { if ($Rule.fix.type -eq 'wu_component_reset' -and $null -ne $Fix.RevertData) { Restore-AutWuReset -Context $Context -Data $Fix.RevertData; return 'renamed folders restored' }; return 'no automatic item revert: restore point / S04 snapshot available' }
        'restore_point' { return 'no command-level undo: use the restore point created in S04' }
        'time_config' { return Restore-AutTimeConfig -Context $Context -Data $Fix.RevertData }
        default { return 'nothing to revert' }
    }
}

function Invoke-AutFixPlanEntry {
    # One Fix Plan entry: fix -> verify -> undo if it failed -> history on the stick.
    # -SoftFail: a failed verify isn't final yet ('retry' - the time fix while DNS is
    # still broken, tried again after the DNS repair). FirstRevertData = the first
    # attempt's undo data (the real before-state; the retry only sees the half-fixed one).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$Entry, [Parameter(Mandatory = $true)]$Rule, [string]$Stage = 'S08', [switch]$SoftFail, $FirstRevertData = $null)
    $e = $Entry; $rule = $Rule
    if (-not $Context.ContainsKey('RepairFailedLayers') -or $null -eq $Context['RepairFailedLayers']) { $Context['RepairFailedLayers'] = New-Object System.Collections.ArrayList }
    # A fixer or verifier that THROWS is one failed fix (counts for the kill switch, undo
    # tried, full error logged), not a crash of the whole stage.
    $fixErr = $null
    try { $fix = Invoke-AutFixEntry -Context $Context -Entry $e -Rule $rule }
    catch { $fixErr = ConvertTo-AutErrorDetail -ErrorRecord $_; $fix = [pscustomobject]@{ Ok = $false; Detail = ('fixer threw: ' + $_.Exception.Message); RevertData = $null } }
    if ((@(Get-AutPropertyNames $fix) -contains 'Deferred') -and $fix.Deferred) { Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'skipped' -Target $e.Instance -RuleId $e.RuleId -Message $fix.Detail | Out-Null; return 'deferred' }
    $ok = $false
    if ($fix.Ok) {
        try { $ok = [bool](Test-AutFixVerified -Context $Context -Entry $e -Rule $rule -Fix $fix) }
        catch { $fixErr = ConvertTo-AutErrorDetail -ErrorRecord $_; $fix = [pscustomobject]@{ Ok = $false; Detail = ($fix.Detail + '; verifier threw: ' + $_.Exception.Message); RevertData = $fix.RevertData }; $ok = $false }
    }
    if ($null -ne $fixErr) { Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'error' -Target $e.Instance -RuleId $e.RuleId -After $fixErr -Message ($e.Title + ': ' + $fix.Detail) | Out-Null }
    if ($ok) {
        Add-AutFixHistory -StateDir $Context.StateDir -RunId $Context.RunId -RuleId $e.RuleId -Instance $e.Instance -Result 'fixed'
        if (-not $Context.ContainsKey('FixedThisRun') -or $null -eq $Context['FixedThisRun']) { $Context['FixedThisRun'] = New-Object System.Collections.ArrayList }
        [void]$Context['FixedThisRun'].Add([string]$e.RuleId + '|' + [string]$e.Instance)   # for S12's REGRESSED check
        Set-AutRunCarry -Context $Context -Name 'FixedThisRun' -Value @(@(Get-AutRunCarryItems -Context $Context -Name 'FixedThisRun') + @([string]$e.RuleId + '|' + [string]$e.Instance) | Where-Object { $_ } | ForEach-Object { [string]$_ } | Select-Object -Unique)
        Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'fixed' -Target $e.Instance -RuleId $e.RuleId -Method $rule.fix.type -Revert $rule.revert.type -Message ($e.Title + ': fixed and verified (' + $fix.Detail + ')') | Out-Null
        return 'fixed'
    }
    if ($SoftFail) {
        Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'info' -Target $e.Instance -RuleId $e.RuleId -Method $rule.fix.type -Message ($e.Title + ': not verified yet (' + $fix.Detail + '); no working DNS / internet yet: tried again right after the DNS repair') | Out-Null
        if (-not $Context.ContainsKey('SoftFailRevertData') -or $null -eq $Context['SoftFailRevertData']) { $Context['SoftFailRevertData'] = @{} }
        $Context['SoftFailRevertData'][[string]$e.RuleId + '|' + [string]$e.Instance] = $fix.RevertData
        return 'retry'
    }
    if ($null -ne $FirstRevertData) { $fix = [pscustomobject]@{ Ok = $fix.Ok; Detail = $fix.Detail; RevertData = $FirstRevertData } }
    $rv = $null
    try { $rv = Invoke-AutRevert -Context $Context -Rule $rule -Fix $fix } catch { $rv = ('REVERT FAILED (' + $_.Exception.GetType().Name + ': ' + $_.Exception.Message + '): use the restore point created in S04'); Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'error' -Target $e.Instance -RuleId $e.RuleId -After (ConvertTo-AutErrorDetail -ErrorRecord $_) -Message $rv | Out-Null }
    Add-AutFixHistory -StateDir $Context.StateDir -RunId $Context.RunId -RuleId $e.RuleId -Instance $e.Instance -Result 'failed'
    [void]$Context['RepairFailedLayers'].Add($rule.layer)
    if ([string]$rule.fix.type -eq 'dns_flush' -and [bool](Get-AutParam $rule.fix.params 'escalate_winsock' $false)) { $Context['NetStillOffline'] = $rule.id }
    Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'failed' -Target $e.Instance -RuleId $e.RuleId -Method $rule.fix.type -Revert $rv -Message ($e.Title + ': fix did not verify (' + $fix.Detail + '); ' + $rv) | Out-Null
    return 'failed'
}

function Get-AutFoundationDone {
    # What S04's time/DNS step already handled this run (carried over a restart).
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    if ($null -eq (Get-Command -Name Get-AutRunCarryItems -ErrorAction SilentlyContinue)) { return @() }   # presence test (some unit tests don't load Verify)
    return @(Get-AutRunCarryItems -Context $Context -Name 'FoundationDone' | Where-Object { $_ } | ForEach-Object { [string]$_ })
}

function Add-AutFoundationDone {
    param([Parameter(Mandatory = $true)][hashtable]$Context, [string[]]$Keys = @())
    if ($null -eq (Get-Command -Name Set-AutRunCarry -ErrorAction SilentlyContinue)) { return }   # presence test
    Set-AutRunCarry -Context $Context -Name 'FoundationDone' -Value @(@(Get-AutFoundationDone -Context $Context) + @($Keys) | Where-Object { $_ } | ForEach-Object { [string]$_ } | Select-Object -Unique)
}

function Invoke-AutHostsRepair {
    # Hosts lines blocking Microsoft's update hosts get switched off: DISM RestoreHealth,
    # Defender and Windows Update all download from them.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [string]$Stage = 'S04')
    $hf = @()
    if ($null -ne $Context.Security -and $null -ne $Context.Security.Tamper -and $Context.Security.Tamper.Contains('Hosts') -and $null -ne $Context.Security.Tamper['Hosts']) { $hf = @($Context.Security.Tamper['Hosts'].Findings | Where-Object { $_.Kind -eq 'blocks_updates' }) }
    if ($hf.Count -eq 0) { return }
    $hr = Disable-AutHostsUpdateBlocks -Context $Context
    Write-AutEvent -Stage $Stage -Module 'Repair' -Kind $(if ($hr.Ok) { 'fixed' } else { 'failed' }) -Target 'hosts file' -Before @($hr.Lines) -Evidence $hr.Backup -Method 'comment out hosts lines of kind blocks_updates' -Revert $hr.Revert -Message ($(if ($hr.Ok) { '' + $hr.Changed + ' hosts line(s) that blocked Windows Update switched off (' + (@($hr.Lines) -join '; ') + '); the rest of the file is unchanged' } else { 'hosts file not changed: ' + $hr.Error })) | Out-Null
}

function Invoke-AutFoundationRepairs {
    # The user's call: "fix the time sync first because a lot of other things depend on
    # an accurate clock. fix the dns after the time sync because all web services depend
    # on DNS." Runs right after S04's restore point and snapshot, before Norton (S05),
    # Defender (S07) and DISM (S08), which all need both.
    #   1. time entries - while offline, a failed verify isn't final yet
    #   2. DNS: hosts lines, dead DNS, dead proxy, then the dns entries
    #   3. check the internet again, and rerun a time fix that was waiting on DNS
    # Same guardrails as S08 (the kill switch is shared). S08 / S09 skip what's done here.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [string]$Stage = 'S04')
    $rules = @{}
    foreach ($r in @((Import-AutRules -ToolRoot $Context.ToolRoot).Rules)) { $rules[$r.id] = $r }
    $limit = [int]$Context.Config.kill_switch_failures
    $failures = [int]$(if ($Context.ContainsKey('RepairFailures') -and $null -ne $Context['RepairFailures']) { $Context['RepairFailures'] } else { 0 })
    $plan = @($Context.FixPlan | Where-Object { $null -ne $_ -and $_.WillRun })
    $wasOffline = [bool]$Context.Offline
    $doneKeys = New-Object System.Collections.ArrayList
    Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'info' -Target 'time and DNS first' -After ([ordered]@{ time = @($plan | Where-Object { $_.Layer -eq 'time' } | ForEach-Object { $_.RuleId }); dns = @($plan | Where-Object { $_.Layer -eq 'dns' } | ForEach-Object { $_.RuleId }); offline = [bool]$Context.Offline }) -Message 'time sync first, then DNS (operator 2026-12-04), right after the restore point' | Out-Null
    # 1. Time
    $retry = New-Object System.Collections.ArrayList
    foreach ($e in @($plan | Where-Object { $_.Layer -eq 'time' })) {
        if (Test-AutKillSwitch -Failures $failures -Limit $limit) { break }
        $rule = $rules[$e.RuleId]; if ($null -eq $rule) { continue }
        $res = Invoke-AutFixPlanEntry -Context $Context -Entry $e -Rule $rule -Stage $Stage -SoftFail:([bool]$Context.Offline)
        if ($res -eq 'failed') { $failures++ }
        if ($res -eq 'retry') { [void]$retry.Add($e) }
        [void]$doneKeys.Add([string]$e.RuleId + '|' + [string]$e.Instance)
    }
    # 2. DNS
    Invoke-AutCheck -Stage $Stage -Module 'Repair' -Name 'hosts lines that block updates' -Context $Context -Block { Invoke-AutHostsRepair -Context $Context -Stage $Stage } | Out-Null
    [void]$doneKeys.Add('hosts')
    Invoke-AutDnsRepair -Context $Context -Stage $Stage
    [void]$doneKeys.Add('dns')
    foreach ($e in @($plan | Where-Object { $_.Layer -eq 'dns' })) {
        if (Test-AutKillSwitch -Failures $failures -Limit $limit) { break }
        $rule = $rules[$e.RuleId]; if ($null -eq $rule) { continue }
        if ($Context.ContainsKey('DnsRepaired') -and $Context['DnsRepaired'] -and [string]$rule.fix.type -eq 'dns_flush') {
            # The DNS / proxy repair already brought the PC back: just verify.
            $net = Test-AutInternet
            if ($net.Online) { $Context.Offline = $false; Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'fixed' -Target $e.Instance -RuleId $e.RuleId -After $net -Message ($e.Title + ': online again after the DNS repair') | Out-Null; Add-AutFixHistory -StateDir $Context.StateDir -RunId $Context.RunId -RuleId $e.RuleId -Instance $e.Instance -Result 'fixed'; [void]$doneKeys.Add([string]$e.RuleId + '|' + [string]$e.Instance); continue }
        }
        $res = Invoke-AutFixPlanEntry -Context $Context -Entry $e -Rule $rule -Stage $Stage
        if ($res -eq 'failed') { $failures++ }
        if ($res -eq 'fixed' -and [string]$rule.fix.type -eq 'dns_flush') { $Context.Offline = $false }
        [void]$doneKeys.Add([string]$e.RuleId + '|' + [string]$e.Instance)
    }
    # 3. Online now? Then the time fix that was waiting for DNS.
    if ($Context.Offline -or $retry.Count -gt 0) {
        $net = Test-AutInternet
        if ($net.Online) { $Context.Offline = $false }
        Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'info' -Target 'internet' -After $net -Message $(if ($net.Online) { 'online after the DNS step' } else { 'still offline after the DNS step' }) | Out-Null
    }
    foreach ($e in $retry) {
        if (Test-AutKillSwitch -Failures $failures -Limit $limit) { break }
        $first = $null
        if ($Context.ContainsKey('SoftFailRevertData') -and $null -ne $Context['SoftFailRevertData']) { $first = $Context['SoftFailRevertData'][[string]$e.RuleId + '|' + [string]$e.Instance] }
        $res = Invoke-AutFixPlanEntry -Context $Context -Entry $e -Rule $rules[$e.RuleId] -Stage $Stage -FirstRevertData $first
        if ($res -eq 'failed') { $failures++ }
    }
    $Context['RepairFailures'] = $failures
    Add-AutFoundationDone -Context $Context -Keys @($doneKeys.ToArray())
    # If S03 was offline only because of DNS, repairs that needed the internet can
    # run in S08 now.
    if ($wasOffline -and -not $Context.Offline -and $Context.ContainsKey('FixPlanState') -and $null -ne $Context['FixPlanState']) {
        $st = $Context['FixPlanState'].Clone(); $st.Offline = $false
        $again = @(Get-AutFixPlan -Rules @($rules.Values) -RuleMatches @($Context['FixPlanMatches']) -State $st -History @(Get-AutFixHistory -StateDir $Context.StateDir))
        $n = Update-AutPlanOnline -Plan @($Context.FixPlan) -Replanned $again
        if ($n -gt 0) { Write-AutEvent -Stage $Stage -Module 'Repair' -Kind 'info' -Target 'Fix Plan' -Message ('' + $n + ' repair(s) that waited for the internet will run in S08 (online after the DNS repair)') | Out-Null }
    }
}

function Update-AutPlanOnline {
    # Pure (changes the entries it's given). An entry skipped only for "online" whose
    # re-planned twin would run gets switched on. Returns how many.
    param([object[]]$Plan = @(), [object[]]$Replanned = @())
    $n = 0
    foreach ($e in $Plan) {
        if ($null -eq $e -or $e.WillRun -or [string]$e.Status -notmatch 'precondition online') { continue }
        $twin = @($Replanned | Where-Object { $_.RuleId -eq $e.RuleId -and [string]$_.Instance -eq [string]$e.Instance -and $_.WillRun }) | Select-Object -First 1
        if ($null -ne $twin) { $e.WillRun = $true; $e.Status = 'will run (online after the DNS repair)'; $n++ }
    }
    return $n
}

Export-ModuleMember -Function Update-AutPlanOnline, Invoke-AutFixEntry,Test-AutFixVerified, Invoke-AutRevert, Invoke-AutFixPlanEntry, Get-AutFoundationDone, Add-AutFoundationDone, Invoke-AutHostsRepair, Invoke-AutFoundationRepairs, Get-AutTimeConfig, Get-AutTimeRepairPlan, ConvertTo-AutSyncFromFlags, Set-AutPhaseLimits, Test-AutTimeSyncOk, Test-AutClockClose, Restore-AutTimeConfig, Invoke-AutDismRestore, Select-AutServicingErrorLines, Save-AutServicingLogTails, Get-AutServicingCpuSnapshot, Format-AutCpuDelta, Save-AutServicingStallDiag,Test-AutIntegrityClean, Get-AutServiceDefaultStart, Enable-AutDisabledService, Invoke-AutServiceStart, Test-AutServicesRunning, Test-AutServicesNotDisabled, Restore-AutServiceStates, Invoke-AutWuReset, Restore-AutWuReset, Test-AutWuaSearchOk, Find-AutDriverForDevice, Invoke-AutDeviceFix, Test-AutDeviceCleared, Invoke-AutTimeResync, Invoke-AutDnsFlush, Test-AutNetworkResetSafe, Get-AutNetworkResetInputs, Invoke-AutWinsockReset, Get-AutDriverStoreDeletions, Get-AutDriverStoreInputs, Remove-AutDriverPackage
