# StoreApps.psm1 - Microsoft Store app updates, plus the Patch My PC run.
#   - winget --source msstore mostly fails on packaged Store apps ("Unknown" version),
#     so it isn't used for those.
#   - the Store scan goes through the MDM bridge (UpdateScanMethod, needs admin). It
#     returns 0 straight away, even with auto-update off, so the Store's install queue
#     and the app versions tell us what really happened. The AutoDownload policy
#     (2 = off) is only read and reported, never changed.
#   - Patch My PC only runs from a carried, hash-checked portable copy (tools\PatchMyPC).

Set-StrictMode -Version 2.0

function Get-AutStoreSnapshot {
    # Main packages signed by the Store: family name -> version.
    $ErrorActionPreference = 'Stop'
    $t = @{}
    foreach ($p in @(Get-AppxPackage -PackageTypeFilter Main)) {
        $names = @(Get-AutPropertyNames $p)
        if ($names -contains 'SignatureKind' -and [string]$p.SignatureKind -ne 'Store') { continue }
        $t[[string]$p.PackageFamilyName] = [string]$p.Version
    }
    return $t
}

function Compare-AutStoreSnapshots {
    # Pure. Families whose version went up.
    param([Parameter(Mandatory = $true)][hashtable]$Before, [Parameter(Mandatory = $true)][hashtable]$After)
    $out = New-Object System.Collections.ArrayList
    foreach ($k in $After.Keys) {
        if (-not $Before.ContainsKey($k)) { continue }
        $b = $null; $a = $null
        if ([version]::TryParse([string]$Before[$k], [ref]$b) -and [version]::TryParse([string]$After[$k], [ref]$a) -and $a -gt $b) {
            [void]$out.Add([pscustomobject]@{ Family = $k; Before = [string]$Before[$k]; After = [string]$After[$k] })
        }
    }
    return $out.ToArray()
}

function Get-AutStoreAutoDownloadPolicy {
    # Read only. 2 = Store auto-update off, 4 = on, $null = not set.
    $k = 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore'
    if (-not (Test-Path -LiteralPath $k)) { return $null }
    $v = Get-ItemProperty -LiteralPath $k
    if (@(Get-AutPropertyNames $v) -contains 'AutoDownload') { return [int]$v.AutoDownload }
    return $null
}

# Knowing when the Store is done (the user asked for this - it used to be a fixed
# 10-min wait every run). The Store's install queue (AppInstallManager.AppInstallItems,
# read-only, works from 5.1 without admin) is watched until nothing is in an ACTIVE
# state. Finished items stay listed (the G16 had an old "Error" one), so an empty queue
# isn't required. If the queue can't be read: wait until app versions stop changing.
$script:StoreActiveStates = @('Pending', 'Starting', 'AcquiringLicense', 'Downloading', 'RestoringData', 'Installing')

function Get-AutStoreQueue {
    # Read only.
    try {
        $null = [Windows.ApplicationModel.Store.Preview.InstallControl.AppInstallManager, Windows.ApplicationModel.Store.Preview, ContentType = WindowsRuntime]
        $m = New-Object Windows.ApplicationModel.Store.Preview.InstallControl.AppInstallManager
        $out = New-Object System.Collections.ArrayList
        foreach ($i in @($m.AppInstallItems)) {
            $st = $i.GetCurrentStatus()
            [void]$out.Add([pscustomobject]@{ Family = [string]$i.PackageFamilyName; State = [string]$st.InstallState; Percent = [double]$st.PercentComplete })
        }
        return [pscustomobject]@{ Ok = $true; Items = $out.ToArray(); Error = $null }
    } catch {
        return [pscustomobject]@{ Ok = $false; Items = @(); Error = ($_.Exception.GetType().Name + ': ' + $_.Exception.Message) }
    }
}

function Test-AutAppInstallerQueued {
    # Pure. App Installer (winget's own package) queued and active? Updating it kills
    # running winget processes (0x80004004) and its alias can't start until it's done.
    param([object[]]$Items = @())
    return (@($Items | Where-Object { $null -ne $_ -and ([string]$_.Family) -like 'Microsoft.DesktopAppInstaller_*' -and $script:StoreActiveStates -contains [string]$_.State }).Count -gt 0)
}

function Get-AutStoreWaitAction {
    # Pure. One poll -> wait / done-queue / done-idle / timeout. Never past MaxSec.
    param([int]$ElapsedSec, [int]$SettleSec, [int]$MaxSec, [bool]$QueueOk, [int]$ActiveCount, [int]$SinceLastChangeSec, [int]$IdleSec)
    if ($ElapsedSec -ge $MaxSec) { return 'timeout' }
    if ($ElapsedSec -lt $SettleSec) { return 'wait' }
    if ($QueueOk) { if ($ActiveCount -eq 0) { return 'done-queue' } else { return 'wait' } }
    if ($SinceLastChangeSec -ge $IdleSec) { return 'done-idle' }
    return 'wait'
}

function Start-AutStoreUpdate {
    # Kicks off the Store scan and returns straight away. The Store installs through its
    # own AppX service, not Windows Installer, so S10 starts it FIRST and runs the
    # winget / Patch My PC installs while it works.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'Microsoft Store update scan'
    $ErrorActionPreference = 'Stop'
    $policy = Get-AutStoreAutoDownloadPolicy
    $before = Get-AutStoreSnapshot
    $q0 = Get-AutStoreQueue
    $preActive = @($q0.Items | Where-Object { $script:StoreActiveStates -contains $_.State }).Count
    # The scan call itself blocked for 52-553 s on the VM (getting worse over the week)
    # before S10 could do anything else - so it runs in a background job now.
    try {
        $job = Start-Job -ScriptBlock { $r = Get-CimInstance -Namespace 'root\cimv2\mdm\dmmap' -ClassName MDM_EnterpriseModernAppManagement_AppManagement01 -ErrorAction Stop | Invoke-CimMethod -MethodName UpdateScanMethod -ErrorAction Stop; [int]$r.ReturnValue }
        return [pscustomobject]@{ Ok = $true; ReturnValue = $null; Job = $job; Policy = $policy; Before = $before; Q0 = $q0; PreActive = $preActive; Sw = [Diagnostics.Stopwatch]::StartNew(); Error = $null }
    } catch {
        return [pscustomobject]@{ Ok = $false; ReturnValue = $null; Job = $null; Policy = $policy; Before = $before; Q0 = $q0; PreActive = $preActive; Sw = $null; Error = $_.Exception.Message }
    }
}

function Receive-AutStoreScanJob {
    # Read only. The scan job's result once it's done. With WaitSec, waits that long and
    # then stops a job that's still going.
    param($Job, [int]$WaitSec = 0)
    if ($null -eq $Job) { return [pscustomobject]@{ Done = $true; ReturnValue = $null; Error = $null } }
    if ($WaitSec -gt 0 -and $Job.State -eq 'Running') { $null = Wait-Job -Job $Job -Timeout $WaitSec }
    if ($Job.State -eq 'Running') {
        if ($WaitSec -gt 0) { Stop-Job -Job $Job; Remove-Job -Job $Job -Force; return [pscustomobject]@{ Done = $true; ReturnValue = $null; Error = ('Store scan call still running after the wait: stopped') } }
        return [pscustomobject]@{ Done = $false; ReturnValue = $null; Error = $null }
    }
    $err = $null; $rv = $null
    $out = @(Receive-Job -Job $Job -ErrorAction SilentlyContinue -ErrorVariable jerr)   # presence test: errors go back in Error
    if ($Job.State -eq 'Failed' -or @($jerr).Count -gt 0) { $err = (@($jerr | ForEach-Object { [string]$_ }) + @($(if ($Job.ChildJobs.Count -gt 0 -and $Job.ChildJobs[0].JobStateInfo.Reason) { [string]$Job.ChildJobs[0].JobStateInfo.Reason.Message } else { @() }))) -join ' | ' }
    if ($out.Count -gt 0) { $rv = [int]$out[-1] }
    Remove-Job -Job $Job -Force
    return [pscustomobject]@{ Done = $true; ReturnValue = $rv; Error = $err }
}

function Invoke-AutStoreUpdate {
    # Scan + wait in one call.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [int]$SettleSec = 90, [int]$MaxMinutes = 15, [int]$IdleMinutes = 3, [int]$PollSeconds = 15)
    $st = Start-AutStoreUpdate -Context $Context
    return (Wait-AutStoreUpdate -State $st -SettleSec $SettleSec -MaxMinutes $MaxMinutes -IdleMinutes $IdleMinutes -PollSeconds $PollSeconds)
}

function Wait-AutStoreUpdate {
    # Polls the Store queue from when the scan was kicked off.
    param([Parameter(Mandatory = $true)]$State, [int]$SettleSec = 90, [int]$MaxMinutes = 15, [int]$IdleMinutes = 3, [int]$PollSeconds = 15)
    $ErrorActionPreference = 'Stop'
    $policy = $State.Policy; $before = $State.Before; $q0 = $State.Q0; $preActive = $State.PreActive; $rv = $State.ReturnValue
    if (-not $State.Ok) { return [pscustomobject]@{ Triggered = $false; ReturnValue = $null; Updated = @(); Policy = $policy; Error = $State.Error; Signal = $null; Outcome = 'not triggered'; ElapsedSec = 0; MaxActive = 0; Stalled = @(); Timeline = @(); QueueFamilies = @() } }
    $sw = $State.Sw
    $job = $(if ($State.PSObject.Properties['Job']) { $State.Job } else { $null }); $scanErr = $null
    $timeline = New-Object System.Collections.ArrayList
    $updated = @(); $lastCount = 0; $lastChange = 0; $maxActive = 0; $action = 'wait'; $q = $q0
    # Every family the Store queue listed during the scan - S10 uses it to tell new
    # programs Windows delivered itself (the default Copilot app) from unexplained ones.
    $seen = @{}
    if ($null -ne $q0) { foreach ($it in @($q0.Items)) { if ($it.Family) { $seen[[string]$it.Family] = $true } } }
    while ($true) {
        Start-Sleep -Seconds $PollSeconds
        $el = [int]$sw.Elapsed.TotalSeconds
        $q = Get-AutStoreQueue
        foreach ($it in @($q.Items)) { if ($it.Family) { $seen[[string]$it.Family] = $true } }
        if ($null -ne $job) { $jr = Receive-AutStoreScanJob -Job $job; if ($jr.Done) { $rv = $jr.ReturnValue; $scanErr = $jr.Error; $job = $null } }
        $active = @($q.Items | Where-Object { $script:StoreActiveStates -contains $_.State })
        if ($active.Count -gt $maxActive) { $maxActive = $active.Count }
        $updated = @(Compare-AutStoreSnapshots -Before $before -After (Get-AutStoreSnapshot))
        if ($updated.Count -ne $lastCount) { $lastCount = $updated.Count; $lastChange = $el }
        [void]$timeline.Add([pscustomobject]@{ Sec = $el; QueueOk = $q.Ok; Active = @($active | ForEach-Object { $_.Family + ' ' + $_.State + ' ' + [int]$_.Percent + '%' }); VersionsChanged = $updated.Count })
        $action = Get-AutStoreWaitAction -ElapsedSec $el -SettleSec $SettleSec -MaxSec ($MaxMinutes * 60) -QueueOk $q.Ok -ActiveCount $active.Count -SinceLastChangeSec ($el - $lastChange) -IdleSec ($IdleMinutes * 60)
        if ($action -ne 'wait') { break }
    }
    if ($null -ne $job) { $jr = Receive-AutStoreScanJob -Job $job -WaitSec 120; $rv = $jr.ReturnValue; $scanErr = $jr.Error }
    $outcome = $(switch ($action) { 'done-queue' { $(if ($maxActive -eq 0 -and $updated.Count -eq 0) { 'nothing to update (no Store install queued)' } else { 'finished: Store queue idle' }) } 'done-idle' { 'finished: app versions unchanged for ' + $IdleMinutes + ' min (queue not readable)' } default { 'stopped at the ' + $MaxMinutes + '-min limit with Store work still active' } })
    $stalled = @($q.Items | Where-Object { $_.State -match '^(Error|Paused|ReadyToDownload)' } | ForEach-Object { $_.Family + ' ' + $_.State })
    return [pscustomobject]@{ Triggered = ($rv -eq 0); ReturnValue = $rv; Updated = $updated; Policy = $policy; Error = $scanErr; Signal = $(if ($q.Ok) { 'Store install queue' } else { 'app versions (queue: ' + $q.Error + ')' }); Outcome = $outcome; ElapsedSec = [int]$sw.Elapsed.TotalSeconds; MaxActive = $maxActive; PreActive = $preActive; Stalled = $stalled; Timeline = $timeline.ToArray(); QueueFamilies = @($seen.Keys | Sort-Object) }
}

function Test-AutPatchMyPcAvailable {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $d = Join-Path $ToolRoot 'tools\PatchMyPC'
    return ((Test-Path -LiteralPath (Join-Path $d 'SOURCE.json')) -and @(Get-ChildItem -LiteralPath $d -Filter '*.exe' -File -ErrorAction SilentlyContinue).Count -gt 0)   # presence test
}

# Patch My PC: runs only when tools\PatchMyPC passed its SOURCE.json hash check in S01,
# with settings.json patchmypc.args. Judged by installed versions before vs after,
# never by its exit code alone (same as winget - exit 0 isn't proof).

function Get-AutPatchMyPcExe {
    # Pure, on S01's bundled-tool results: the checked exe, or $null + why.
    param([object[]]$Bundled = @(), [Parameter(Mandatory = $true)][string]$ToolRoot)
    $b = @($Bundled | Where-Object { [string]$_.Name -ieq 'PatchMyPC' })
    if ($b.Count -eq 0) { return [pscustomobject]@{ Path = $null; Reason = 'not on the stick (operator-approved download pending, D-06)' } }
    if (-not $b[0].Ok) { return [pscustomobject]@{ Path = $null; Reason = ('carried but failed its SOURCE.json check: ' + $b[0].Reason) } }
    $f = [string]$b[0].File
    if (-not [IO.Path]::IsPathRooted($f)) { $f = Join-Path (Join-Path $ToolRoot 'tools\PatchMyPC') $f }
    return [pscustomobject]@{ Path = $f; Reason = $null }
}

function Compare-AutArpSnapshots {
    # Pure. Uninstall entries before/after -> version changes + new names.
    param([object[]]$Before = @(), [object[]]$After = @())
    $b = @{}
    foreach ($x in $Before) { $b[[string]$x.Key] = $x }
    $changed = New-Object System.Collections.ArrayList
    $added = New-Object System.Collections.ArrayList
    foreach ($a in $After) {
        $k = [string]$a.Key
        if (-not $b.ContainsKey($k)) { [void]$added.Add([string]$a.DisplayName); continue }
        if ([string]$b[$k].DisplayVersion -ne [string]$a.DisplayVersion) {
            [void]$changed.Add([pscustomobject]@{ Name = [string]$a.DisplayName; Before = [string]$b[$k].DisplayVersion; After = [string]$a.DisplayVersion; OldLocation = [string]$b[$k].InstallLocation; InstallLocation = [string]$a.InstallLocation })
        }
    }
    return [pscustomobject]@{ Changed = $changed.ToArray(); Added = $added.ToArray() }
}

function Get-AutWindowsDeliveredReason {
    # Pure. A new program Windows delivered itself -> the reason; anything else -> $null
    # (stays "failed"). That's the Copilot default apps, or anything the Store queue
    # listed this run. Compared on letters and digits only, so a family
    # "Publisher.Name_hash" matches "Name" or "Publisher Name".
    param([string]$Name, [string[]]$StoreFamilies = @())
    $norm = { param([string]$t) ($t -replace '[^A-Za-z0-9]', '').ToLowerInvariant() }
    $n = & $norm $Name
    if ($n.Length -lt 3) { return $null }
    $known = @('copilot', 'microsoftcopilot', 'microsoft365copilot', 'm365copilot')
    if ($known -contains $n) { return 'Windows-delivered default app (Microsoft Copilot / Microsoft 365 Copilot are installed and kept by Windows and the Microsoft Store, not by this tool)' }
    foreach ($f in @($StoreFamilies)) {
        if ([string]::IsNullOrEmpty($f)) { continue }
        $full = ([string]$f -split '_')[0]
        $last = ($full -split '\.')[-1]
        if ($n -eq (& $norm $full) -or $n -eq (& $norm $last)) { return ('installed by the Microsoft Store queue this run (package ' + $f + '), not by this tool') }
    }
    return $null
}

function Invoke-AutPatchMyPc {
    # Runs Patch My PC and compares installed versions around it.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$ExePath, [string[]]$Arguments = @('/silent'), [int]$TimeoutSec = 3600, [string]$ArtifactDir)
    Assert-AutWriteAllowed -Context $Context -What 'Patch My PC silent update'
    $ErrorActionPreference = 'Stop'
    $before = @(Get-AutArpEntries)
    $r = Invoke-AutTool -FilePath $ExePath -ArgumentList $Arguments -Name 'patchmypc' -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir
    $cmp = Compare-AutArpSnapshots -Before $before -After @(Get-AutArpEntries)
    return [pscustomobject]@{ ExitCode = $r.ExitCode; TimedOut = $r.TimedOut; Changed = @($cmp.Changed); Added = @($cmp.Added); Evidence = $r.StdOutFile; Args = ($Arguments -join ' ') }
}

Export-ModuleMember -Function Start-AutStoreUpdate, Wait-AutStoreUpdate, Get-AutStoreSnapshot, Compare-AutStoreSnapshots, Get-AutStoreAutoDownloadPolicy, Get-AutStoreQueue, Get-AutStoreWaitAction, Invoke-AutStoreUpdate, Test-AutPatchMyPcAvailable, Get-AutPatchMyPcExe, Compare-AutArpSnapshots, Invoke-AutPatchMyPc, Get-AutWindowsDeliveredReason, Test-AutAppInstallerQueued, Receive-AutStoreScanJob
