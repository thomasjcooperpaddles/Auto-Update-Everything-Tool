# Cleanup.psm1 - S13's gate and S14's deep cleanup.
#   - DISM /Get-OSUninstallWindow gives the window LENGTH (default 10, 2-60), not the
#     days left. Open = Windows.old exists AND DISM worked AND days since < window.
#   - cleanmgr: StateFlags<NNNN> (2 = run, 0 = skip) under VolumeCaches. Wait for
#     cleanmgr AND dismhost; only a hung cleanmgr may be stopped, never dismhost.
#   - DISM /StartComponentCleanup without the base-reset switch (that would make every
#     installed update permanent), and not in a run that installed a CU.
#   - defrag: HDDs only (MediaType 3), never USB / RAID / virtual / Storage Spaces /
#     the stick, NTFS fixed only, and only when the analysis says so.

Set-StrictMode -Version 2.0

$script:VolumeCaches = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
$script:BadDefragBus = @(0, 7, 8, 12, 13, 15, 16)   # unknown, USB, RAID, SD, MMC, file-backed virtual, Storage Spaces

function Get-AutCleanmgrProfile {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    return ([IO.File]::ReadAllText((Join-Path $ToolRoot 'config\cleanmgr-profile.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json)
}

# S13 gate
function ConvertFrom-AutUninstallWindow {
    # Pure. DISM output -> window days or $null. Labels are translated, so it takes the
    # last "<label> : <number>" line. With no rollback DISM prints "Error: 1168" and that
    # read as a 1168-day window - so anything outside 2-60, or a non-zero exit, = none.
    param([AllowEmptyString()][string]$Text, $ExitCode = $null)
    if ($null -ne $ExitCode -and [int]$ExitCode -ne 0) { return $null }
    $m = [regex]::Matches([string]$Text, '(?m)^[^\r\n:]*:\s*(\d+)\s*$')
    for ($i = $m.Count - 1; $i -ge 0; $i--) {
        $v = [int64]$m[$i].Groups[1].Value
        if ($v -ge 2 -and $v -le 60) { return [int]$v }
    }
    return $null
}

function Get-AutWindowsOldState {
    # Read only.
    param([Parameter(Mandatory = $true)][string]$ArtifactDir, [datetime]$NowUtc = [datetime]::UtcNow)
    $p = Join-Path $env:SystemDrive 'Windows.old'
    $exists = Test-Path -LiteralPath $p
    $created = $null; $days = $null
    if ($exists) { $created = (Get-Item -LiteralPath $p -Force).CreationTimeUtc; $days = [math]::Floor(($NowUtc - $created).TotalDays) }
    $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\Dism.exe') -ArgumentList @('/Online', '/English', '/Get-OSUninstallWindow') -Name 'dism-uninstall-window' -TimeoutSec 300 -ArtifactDir $ArtifactDir
    $win = ConvertFrom-AutUninstallWindow -Text $r.StdOut -ExitCode $r.ExitCode
    $open = ($exists -and $null -ne $win -and $null -ne $days -and $days -lt $win)
    return [pscustomobject]@{ Exists = $exists; CreatedUtc = $(if ($created) { $created.ToString('yyyy-MM-ddTHH:mm:ssZ') } else { $null }); DaysSince = $days; DismExit = $r.ExitCode; WindowDays = $win; Open = $open; Evidence = $r.StdOutFile }
}

function Test-AutFeatureUpdateTitle { param([string]$Title) return ($Title -match '(?i)feature update|enablement package|Windows 11, version \d\dH\d|Windows 10, version \d\dH\d') }
# Cumulative update. Old titles say "Cumulative Update"; the newer short ones just
# name the build ("2026-11 Security Update (KB5132061) (26300.9974)" was the LCU on
# the VM and matched neither word).
function Test-AutCumulativeTitle { param([string]$Title) return ($Title -match '(?i)cumulative update|checkpoint|\(\d{5}\.\d+\)') }

function Get-AutCleanupGate {
    # Pure. S13 conditions 1-5. Deferred = updates S10 left for Windows + the restart:
    # they still go in this run, so they count for 2 (feature update -> keep
    # Windows.old) and 5 (CU -> skip component cleanup), but not 3 - S10 checks them
    # again after the restart and records any real failure then.
    param($Verdict, [object[]]$Installed = @(), [bool]$HealthPassed = $true, $WindowsOld = $null, [object[]]$Deferred = @())
    $cond = [ordered]@{}
    $reasons = New-Object System.Collections.ArrayList
    $c1 = ($null -ne $Verdict -and [bool]$Verdict.Clean)
    $cond['1_verify_clean'] = $c1
    if (-not $c1) { if ($null -eq $Verdict) { [void]$reasons.Add('S12 verify did not run') } else { foreach ($x in @($Verdict.Reasons)) { [void]$reasons.Add($x) } } }
    $feat = @(@($Installed) + @($Deferred) | Where-Object { $null -ne $_ -and (Test-AutFeatureUpdateTitle -Title ([string]$_.Title)) })
    $cond['2_no_feature_update_this_run'] = ($feat.Count -eq 0)
    if ($feat.Count -gt 0) { [void]$reasons.Add('feature update installed this run: ' + (@($feat | ForEach-Object { $_.Title }) -join '; ')) }
    $bad = @($Installed | Where-Object { [int]$_.ResultCode -ne 2 -and [int]$_.ResultCode -ne 3 })
    $cond['3_no_failed_update_this_run'] = ($bad.Count -eq 0)
    if ($bad.Count -gt 0) { [void]$reasons.Add('update(s) failed this run: ' + (@($bad | ForEach-Object { $_.Title + ' (' + $_.ResultName + ' ' + $_.HResult + ')' }) -join '; ')) }
    $cond['4_health_gate_passed'] = $HealthPassed
    if (-not $HealthPassed) { [void]$reasons.Add('S02 health gate did not pass') }
    $cu = @(@($Installed | Where-Object { ([int]$_.ResultCode -eq 2 -or [int]$_.ResultCode -eq 3) -and (Test-AutCumulativeTitle -Title ([string]$_.Title)) }) + @($Deferred | Where-Object { $null -ne $_ -and (Test-AutCumulativeTitle -Title ([string]$_.Title)) }))
    $cond['5_cu_installed_this_run'] = ($cu.Count -gt 0)
    $allowed = ($reasons.Count -eq 0)
    $note = 'no Windows.old'
    if ($null -ne $WindowsOld -and $WindowsOld.Exists) {
        $state = $(if ($WindowsOld.Open) { 'rollback window open (' + $WindowsOld.DaysSince + ' of ' + $WindowsOld.WindowDays + ' days)' } elseif ($null -eq $WindowsOld.WindowDays) { 'no rollback (DISM exit ' + $WindowsOld.DismExit + '): leftover' } else { 'rollback window closed (' + $WindowsOld.DaysSince + ' days >= ' + $WindowsOld.WindowDays + ')' })
        $note = 'Windows.old: ' + $state + '; ' + $(if ($allowed) { 'removed by the gate' } else { 'KEPT (gate failed)' })
    }
    return [pscustomobject]@{ Allowed = $allowed; Reasons = $reasons.ToArray(); Conditions = $cond; IncludePreviousInstallations = $allowed; SkipComponentCleanup = ($cu.Count -gt 0); WindowsOldNote = $note }
}

# S14 cleanmgr
function Get-AutCleanmgrPlan {
    # Pure. Handler names -> 2 / 0, or $null = don't write it. Default deny.
    param([string[]]$Handlers = @(), [Parameter(Mandatory = $true)]$CleanProfile, [bool]$IncludeGateOnly = $false)
    $out = New-Object System.Collections.ArrayList
    foreach ($h in $Handlers) {
        $v = 0
        if (@($CleanProfile.no_stateflags) -contains $h) { $v = $null }
        elseif (@($CleanProfile.never) -contains $h) { $v = 0 }
        elseif (@($CleanProfile.include) -contains $h) { $v = 2 }
        elseif (@($CleanProfile.gate_only) -contains $h) { $v = $(if ($IncludeGateOnly) { 2 } else { 0 }) }
        [void]$out.Add([pscustomobject]@{ Name = $h; Value = $v })
    }
    return $out.ToArray()
}

function Get-AutCleanmgrHandlers {
    # Read only. VolumeCaches handlers + whether StateFlags<N> is already there.
    param([Parameter(Mandatory = $true)][int]$ProfileNumber)
    $name = 'StateFlags' + $ProfileNumber.ToString('0000')
    $out = New-Object System.Collections.ArrayList
    foreach ($k in @(Get-ChildItem -LiteralPath $script:VolumeCaches)) {
        $has = @($k.GetValueNames()) -contains $name
        [void]$out.Add([pscustomobject]@{ Name = [string]$k.PSChildName; HasProfile = $has })
    }
    return $out.ToArray()
}

function Set-AutCleanmgrProfile {
    # Writes StateFlags<N> per the plan.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][object[]]$Plan, [Parameter(Mandatory = $true)][int]$ProfileNumber)
    Assert-AutWriteAllowed -Context $Context -What 'cleanmgr profile'
    $name = 'StateFlags' + $ProfileNumber.ToString('0000')
    $done = New-Object System.Collections.ArrayList
    foreach ($p in $Plan) {
        if ($null -eq $p.Value) { continue }
        New-ItemProperty -LiteralPath (Join-Path $script:VolumeCaches $p.Name) -Name $name -PropertyType DWord -Value ([int]$p.Value) -Force | Out-Null
        [void]$done.Add($p.Name)
    }
    return $done.ToArray()
}

function Remove-AutCleanmgrProfile {
    # Removes StateFlags<N> everywhere; returns any it couldn't (should be none).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][int]$ProfileNumber)
    Assert-AutWriteAllowed -Context $Context -What 'cleanmgr profile removal'
    $name = 'StateFlags' + $ProfileNumber.ToString('0000')
    foreach ($h in @(Get-AutCleanmgrHandlers -ProfileNumber $ProfileNumber | Where-Object { $_.HasProfile })) {
        Remove-ItemProperty -LiteralPath (Join-Path $script:VolumeCaches $h.Name) -Name $name
    }
    return @(Get-AutCleanmgrHandlers -ProfileNumber $ProfileNumber | Where-Object { $_.HasProfile } | ForEach-Object { $_.Name })
}

function Get-AutCleanmgrWaitAction {
    # Pure. One poll -> Done / Wait / StopHungCleanmgr / Timeout.
    param([bool]$CleanmgrRunning, [bool]$DismhostRunning, [int]$IdleSec, [int]$ElapsedSec, [int]$IdleKillSec = 300, [int]$TimeoutSec = 3600)
    if (-not $CleanmgrRunning -and -not $DismhostRunning) { return 'Done' }
    if ($ElapsedSec -ge $TimeoutSec) { return 'Timeout' }
    if ($CleanmgrRunning -and -not $DismhostRunning -and $IdleSec -ge $IdleKillSec) { return 'StopHungCleanmgr' }
    return 'Wait'
}

function Invoke-AutCleanmgr {
    # cleanmgr /sagerun:N, waiting for cleanmgr AND dismhost.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][int]$ProfileNumber, [int]$TimeoutSec = 3600, [int]$IdleKillSec = 300)
    Assert-AutWriteAllowed -Context $Context -What 'cleanmgr /sagerun'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\cleanmgr.exe') -ArgumentList ('/sagerun:' + $ProfileNumber) -WindowStyle Hidden -PassThru
    $lastCpu = -1.0; $idle = 0; $act = 'Wait'; $stopped = $false
    while ($true) {
        Start-Sleep -Seconds 15
        $cm = @(Get-Process -Name 'cleanmgr' -ErrorAction SilentlyContinue)   # presence test
        $dh = @(Get-Process -Name 'dismhost' -ErrorAction SilentlyContinue)   # presence test
        $cpu = [double](@($cm | ForEach-Object { $_.TotalProcessorTime.TotalSeconds } | Measure-Object -Sum).Sum)
        if ($cm.Count -gt 0 -and [math]::Abs($cpu - $lastCpu) -lt 0.5) { $idle += 15 } else { $idle = 0 }
        $lastCpu = $cpu
        $act = Get-AutCleanmgrWaitAction -CleanmgrRunning ($cm.Count -gt 0) -DismhostRunning ($dh.Count -gt 0) -IdleSec $idle -ElapsedSec ([int]$sw.Elapsed.TotalSeconds) -IdleKillSec $IdleKillSec -TimeoutSec $TimeoutSec
        if ($act -eq 'Done' -or $act -eq 'Timeout') { break }
        if ($act -eq 'StopHungCleanmgr') { $cm | Stop-Process -Force; $stopped = $true }
    }
    return [pscustomobject]@{ Result = $act; StoppedHungCleanmgr = $stopped; ExitCode = $(if ($p.HasExited) { $p.ExitCode } else { $null }); DurationSec = [int]$sw.Elapsed.TotalSeconds }
}

# S14 component store
function ConvertFrom-AutComponentAnalysis {
    # Pure. AnalyzeComponentStore output -> recommended + reclaimable. DISM runs with
    # /English, but it still takes the last Yes/No and number lines in case it's translated.
    param([AllowEmptyString()][string]$Text)
    $yn = [regex]::Matches([string]$Text, '(?im)^[^\r\n:]*:\s*(Yes|No)\s*$')
    $num = [regex]::Matches([string]$Text, '(?m)^[^\r\n:]*:\s*(\d+)\s*$')
    return [pscustomobject]@{ Recommended = $(if ($yn.Count -gt 0) { $yn[$yn.Count - 1].Groups[1].Value -eq 'Yes' } else { $null }); Reclaimable = $(if ($num.Count -gt 0) { [int]$num[$num.Count - 1].Groups[1].Value } else { $null }) }
}

function Invoke-AutComponentCleanup {
    # Analyze -> StartComponentCleanup (no base reset) -> Analyze.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$ArtifactDir, [int]$TimeoutSec = 3600)
    Assert-AutWriteAllowed -Context $Context -What 'DISM StartComponentCleanup'
    $dism = Join-Path $env:SystemRoot 'System32\Dism.exe'
    $a1 = Invoke-AutTool -FilePath $dism -ArgumentList @('/Online', '/English', '/Cleanup-Image', '/AnalyzeComponentStore') -Name 'dism-analyze-before' -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir
    $b = ConvertFrom-AutComponentAnalysis -Text $a1.StdOut
    if ($b.Recommended -eq $false -and $b.Reclaimable -eq 0) { return [pscustomobject]@{ Ran = $false; Before = $b; After = $b; ExitCode = $null; Detail = 'DISM: cleanup not recommended, 0 reclaimable packages' } }
    $r = Invoke-AutTool -FilePath $dism -ArgumentList @('/Online', '/Cleanup-Image', '/StartComponentCleanup') -Name 'dism-startcomponentcleanup' -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir
    $a2 = Invoke-AutTool -FilePath $dism -ArgumentList @('/Online', '/English', '/Cleanup-Image', '/AnalyzeComponentStore') -Name 'dism-analyze-after' -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir
    return [pscustomobject]@{ Ran = $true; Before = $b; After = (ConvertFrom-AutComponentAnalysis -Text $a2.StdOut); ExitCode = $r.ExitCode; Detail = ('exit ' + $r.ExitCode) }
}

# S14 defrag
function Test-AutDefragEligible {
    # Pure. One volume row -> eligible or not, and why.
    param([Parameter(Mandatory = $true)]$Row, [int]$StickDiskNumber = -1)
    if ([int]$Row.DiskNumber -eq $StickDiskNumber) { return [pscustomobject]@{ Eligible = $false; Reason = 'the tool''s own stick' } }
    if ([int]$Row.MediaType -ne 3) { return [pscustomobject]@{ Eligible = $false; Reason = ('media type ' + $Row.MediaType + ' is not HDD (0 Unspecified is skipped)') } }
    if ($script:BadDefragBus -contains [int]$Row.BusType) { return [pscustomobject]@{ Eligible = $false; Reason = ('bus type ' + $Row.BusType + ' (external/RAID/virtual/pooled)') } }
    if ([int64]$Row.SpindleSpeed -eq 0) { return [pscustomobject]@{ Eligible = $false; Reason = 'spindle speed 0 (SSD)' } }
    if ([string]$Row.FileSystem -ne 'NTFS') { return [pscustomobject]@{ Eligible = $false; Reason = ('file system ' + $Row.FileSystem) } }
    if ([string]$Row.DriveType -ne 'Fixed') { return [pscustomobject]@{ Eligible = $false; Reason = ('drive type ' + $Row.DriveType) } }
    return [pscustomobject]@{ Eligible = $true; Reason = 'internal HDD, NTFS, fixed' }
}

function Get-AutDefragInputs {
    # Read only. One row per lettered volume. MediaType / BusType are read as the raw
    # CIM numbers - the Storage module's formatter turns them into names.
    $ErrorActionPreference = 'Stop'
    $pd = @{}
    foreach ($p in @(Get-PhysicalDisk)) { $pd[[string]$p.DeviceId] = $p }
    $out = New-Object System.Collections.ArrayList
    foreach ($part in @(Get-Partition | Where-Object { $_.DriveLetter -and [string]$_.DriveLetter -match '^[A-Za-z]$' })) {
        $v = $null
        try { $v = Get-Volume -DriveLetter $part.DriveLetter } catch { $v = $null }   # locked BitLocker or offline volume
        if ($null -eq $v) { [void]$out.Add([pscustomobject]@{ DriveLetter = [string]$part.DriveLetter; DiskNumber = [int]$part.DiskNumber; MediaType = 0; BusType = 0; SpindleSpeed = 0; FileSystem = 'unreadable'; DriveType = 'unknown' }); continue }
        $p = $(if ($pd.ContainsKey([string]$part.DiskNumber)) { $pd[[string]$part.DiskNumber] } else { $null })
        [void]$out.Add([pscustomobject]@{ DriveLetter = [string]$part.DriveLetter; DiskNumber = [int]$part.DiskNumber; MediaType = $(if ($p) { [int]$p.CimInstanceProperties['MediaType'].Value } else { 0 }); BusType = $(if ($p) { [int]$p.CimInstanceProperties['BusType'].Value } else { 0 }); SpindleSpeed = $(if ($p) { [int64]$p.SpindleSpeed } else { 0 }); FileSystem = [string]$v.FileSystem; DriveType = [string]$v.DriveType })
    }
    return $out.ToArray()
}

function Invoke-AutDefrag {
    # Analyse first; only defrag if it says to.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$DriveLetter, [Parameter(Mandatory = $true)][string]$ArtifactDir)
    Assert-AutWriteAllowed -Context $Context -What ('defrag ' + $DriveLetter + ':')
    $df = Join-Path $env:SystemRoot 'System32\Defrag.exe'
    $a = Invoke-AutTool -FilePath $df -ArgumentList @(($DriveLetter + ':'), '/A', '/V') -Name ('defrag-analyze-' + $DriveLetter) -TimeoutSec 1800 -ArtifactDir $ArtifactDir
    # Only English text is recognised ("should defragment"); otherwise it skips the defrag.
    $needs = ([string]$a.StdOut -match '(?i)should defragment')
    if (-not $needs) { return [pscustomobject]@{ Ran = $false; Detail = ('analysis exit ' + $a.ExitCode + ': defrag not recommended (or analysis text not recognised)'); Evidence = $a.StdOutFile } }
    $r = Invoke-AutTool -FilePath $df -ArgumentList @(($DriveLetter + ':'), '/D', '/U', '/V') -Name ('defrag-' + $DriveLetter) -TimeoutSec 14400 -ArtifactDir $ArtifactDir
    return [pscustomobject]@{ Ran = $true; Detail = ('defrag exit ' + $r.ExitCode); Evidence = $r.StdOutFile }
}

function Get-AutFreeBytes {
    param([string]$DriveLetter = $env:SystemDrive.TrimEnd(':'))
    return [int64](Get-Volume -DriveLetter $DriveLetter).SizeRemaining
}

Export-ModuleMember -Function Get-AutCleanmgrProfile, ConvertFrom-AutUninstallWindow, Get-AutWindowsOldState, Test-AutFeatureUpdateTitle, Test-AutCumulativeTitle, Get-AutCleanupGate, Get-AutCleanmgrPlan, Get-AutCleanmgrHandlers, Set-AutCleanmgrProfile, Remove-AutCleanmgrProfile, Get-AutCleanmgrWaitAction, Invoke-AutCleanmgr, ConvertFrom-AutComponentAnalysis, Invoke-AutComponentCleanup, Test-AutDefragEligible, Get-AutDefragInputs, Invoke-AutDefrag, Get-AutFreeBytes
