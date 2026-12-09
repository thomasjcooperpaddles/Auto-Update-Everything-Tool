# S10.psm1 - updates (-Auto only, after S04). Order: baseline apps -> winget -> Patch
# My PC -> Store -> Windows Update software -> maker drivers -> Windows Update drivers.
# Every write goes through a module function that calls Assert-AutWriteAllowed. Restart
# needs pile up in Context.RebootReasons - the tool itself never restarts the PC.

Set-StrictMode -Version 2.0

function Add-AutRebootReason {
    param([hashtable]$Context, [string]$Reason)
    if (-not $Context.ContainsKey('RebootReasons') -or $null -eq $Context['RebootReasons']) { $Context['RebootReasons'] = New-Object System.Collections.ArrayList }
    [void]$Context['RebootReasons'].Add($Reason)
}

function Invoke-AutWingetSection {
    param([hashtable]$Context, [string]$Art)
    $wg = $null
    if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Tooling')) { $wg = $Context.Preflight.Tooling.winget_path }
    if ([string]::IsNullOrEmpty($wg)) { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'skipped' -Target 'winget' -Message 'winget not found in preflight' | Out-Null; return }
    # winget fails offline (0x8A15004B), same as every other source - so skip it.
    if ($Context.Offline) { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'skipped' -Target 'winget' -Message 'offline' | Out-Null; return }
    $timeout = Get-AutToolTimeout -Config $Context.Config -Tool 'winget'
    $list = Get-AutWingetUpgrades -ToolRoot $Context.ToolRoot -WingetPath $wg -ArtifactDir $Art
    if (-not $list.Ok) { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'failed' -Target 'winget upgrade' -ExitCode $list.ExitCode -Evidence $list.Evidence -Message ('could not list upgrades: ' + $list.Error) | Out-Null; return }
    $pins = Get-AutPins -ToolRoot $Context.ToolRoot
    $plan = Get-AutWingetPlan -Packages $list.Packages -Pins @($pins.pins)
    foreach ($x in $plan.Pinned) { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'skipped' -Target $x.Package.Id -Message ('pinned: ' + $x.Reason) | Out-Null }
    foreach ($x in $plan.ExpiredPins) { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'info' -Target $x.Id -Message 'pin expired: package is upgraded normally' | Out-Null }
    foreach ($x in $plan.Unknown) { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'skipped' -Target $x.Id -Message 'installed version unknown to winget: left for Patch My PC' | Out-Null }
    foreach ($x in $plan.Explicit) { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'skipped' -Target $x.Id -Message 'winget requires explicit targeting (pinned in winget or similar): not upgraded' | Out-Null }
    foreach ($x in $plan.Truncated) { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'skipped' -Target $x.Id -Message 'truncated id in winget output: not upgraded (cannot target exactly)' | Out-Null }
    $codes = Get-AutWingetCodeTable -ToolRoot $Context.ToolRoot
    $arp = @(Get-AutArpEntries)
    $deferred = New-Object System.Collections.ArrayList
    $policy = [string]$pins.unknown_location_policy
    foreach ($p in $plan.Upgrade) {
        $loc = Get-AutPackageLocation -Name $p.Name -Arp $arp
        if ($null -eq $loc -and $policy -ne 'upgrade') { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'skipped' -Target $p.Id -Message 'install folder unknown, so the app cannot be confirmed closed (B11): skipped (pins.json unknown_location_policy)' | Out-Null; continue }
        if ($null -ne $loc -and @(Get-AutRunningUnder -Folder $loc).Count -gt 0) { [void]$deferred.Add([pscustomobject]@{ Package = $p; Location = $loc }); Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'info' -Target $p.Id -Message ('running from ' + $loc + ': deferred to the end') | Out-Null; continue }
        # One package throwing doesn't stop the rest.
        Invoke-AutCheck -Stage 'S10' -Module 'Winget' -Name ('winget upgrade ' + $p.Id) -Context $Context -Quiet -Block { Invoke-AutWingetOne -Context $Context -Wg $wg -Package $p -Codes $codes -Art $Art -Timeout $timeout -OldLocation $loc } | Out-Null
    }
    foreach ($d in $deferred) {
        if (@(Get-AutRunningUnder -Folder $d.Location).Count -gt 0) { Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind 'skipped' -Target $d.Package.Id -Message ('still running: close ' + $d.Package.Name + ' and re-run (never force-closed, B11)') | Out-Null; continue }
        Invoke-AutCheck -Stage 'S10' -Module 'Winget' -Name ('winget upgrade ' + $d.Package.Id) -Context $Context -Quiet -Block { Invoke-AutWingetOne -Context $Context -Wg $wg -Package $d.Package -Codes $codes -Art $Art -Timeout $timeout -OldLocation $d.Location } | Out-Null
    }
}

function Invoke-AutWingetOne {
    param([hashtable]$Context, [string]$Wg, $Package, [hashtable]$Codes, [string]$Art, [int]$Timeout, [string]$OldLocation)
    $r = Invoke-AutWingetUpgradeOne -Context $Context -WingetPath $Wg -Package $Package -CodeTable $Codes -ArtifactDir $Art -TimeoutSec $Timeout
    # Old -> new install folder, for S11's firewall rules.
    $newLoc = Get-AutPackageLocation -Name $Package.Name -Arp @(Get-AutArpEntries)
    if (-not $Context.ContainsKey('AppChanges') -or $null -eq $Context['AppChanges']) { $Context['AppChanges'] = New-Object System.Collections.ArrayList }
    if ($r.Verified) { [void]$Context['AppChanges'].Add([pscustomobject]@{ Id = $Package.Id; Name = $Package.Name; OldLocation = $OldLocation; NewLocation = $newLoc; IsNew = $false }) }
    $kind = 'failed'
    if ($r.Outcome -eq 'success' -or $r.Outcome -eq 'success_reboot') { $kind = 'fixed' } elseif ($r.Outcome -eq 'not_applicable' -or $r.Outcome -eq 'skipped_in_use') { $kind = 'skipped' }
    Write-AutEvent -Stage 'S10' -Module 'Winget' -Kind $kind -Target $Package.Id -Before $r.Before -After $r.After -Method ('winget upgrade --id ' + $Package.Id + ' --exact --silent ...') -ExitCode $r.ExitCode -Evidence $r.Evidence -Message ($r.Name + ' -> ' + $r.Outcome + '; verified=' + $r.Verified + $(if ($r.PSObject.Properties['Note'] -and $r.Note) { '; ' + $r.Note } else { '' })) | Out-Null
    if ($r.RebootLikely) { Add-AutRebootReason -Context $Context -Reason ('winget ' + $Package.Id) }
}

function Invoke-AutPatchMyPcSection {
    # Second source for apps winget can't track. Only runs a carried, hash-checked
    # portable copy.
    param([hashtable]$Context, [string]$Art)
    if ($Context.Offline) { Write-AutEvent -Stage 'S10' -Module 'PatchMyPC' -Kind 'skipped' -Target 'Patch My PC' -Message 'offline' | Out-Null; return }
    $bundled = @()
    if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Tooling')) { $bundled = @($Context.Preflight.Tooling.bundled) }
    $exe = Get-AutPatchMyPcExe -Bundled $bundled -ToolRoot $Context.ToolRoot
    if ($null -eq $exe.Path) { Write-AutEvent -Stage 'S10' -Module 'PatchMyPC' -Kind 'skipped' -Target 'Patch My PC' -Message $exe.Reason | Out-Null; return }
    $cfg = $Context.Config
    $pa = @('/silent'); $pt = 3600
    if (@(Get-AutPropertyNames $cfg) -contains 'patchmypc') {
        if (@(Get-AutPropertyNames $cfg.patchmypc) -contains 'args') { $pa = @($cfg.patchmypc.args | ForEach-Object { [string]$_ }) }
        if (@(Get-AutPropertyNames $cfg.patchmypc) -contains 'timeout_sec') { $pt = [int]$cfg.patchmypc.timeout_sec }
    }
    $r = Invoke-AutPatchMyPc -Context $Context -ExePath $exe.Path -Arguments $pa -TimeoutSec $pt -ArtifactDir $Art
    foreach ($c in $r.Changed) {
        Write-AutEvent -Stage 'S10' -Module 'PatchMyPC' -Kind 'fixed' -Target $c.Name -Before $c.Before -After $c.After -Method ('Patch My PC ' + $r.Args) -Message ($c.Name + ' ' + $c.Before + ' -> ' + $c.After + ' (verified in the uninstall registry)') | Out-Null
        if (-not $Context.ContainsKey('AppChanges') -or $null -eq $Context['AppChanges']) { $Context['AppChanges'] = New-Object System.Collections.ArrayList }
        [void]$Context['AppChanges'].Add([pscustomobject]@{ Id = ('pmpc:' + $c.Name); Name = $c.Name; OldLocation = $c.OldLocation; NewLocation = $c.InstallLocation; IsNew = $false })   # for S11's firewall rules
    }
    foreach ($n in $r.Added) { Write-AutEvent -Stage 'S10' -Module 'PatchMyPC' -Kind 'found' -Target $n -Message ('new uninstall entry after Patch My PC: ' + $n + ' (check it is wanted)') | Out-Null }
    $kind = $(if ($r.TimedOut) { 'failed' } elseif ($null -ne $r.ExitCode -and [int]$r.ExitCode -ne 0 -and @($r.Changed).Count -eq 0) { 'failed' } else { 'info' })
    $msg = 'Patch My PC ' + $r.Args + ': exit ' + $r.ExitCode + $(if ($r.TimedOut) { ' (TIMED OUT after ' + $pt + ' s)' } else { '' }) + ', ' + @($r.Changed).Count + ' app version(s) changed'
    if (-not $r.TimedOut -and @($r.Changed).Count -eq 0) { $msg += '; nothing changed (no updates, or the switch did nothing: see its log in C:\ProgramData\PatchMyPC)' }
    Write-AutEvent -Stage 'S10' -Module 'PatchMyPC' -Kind $kind -Target 'Patch My PC' -ExitCode $r.ExitCode -Evidence $r.Evidence -After ([ordered]@{ changed = @($r.Changed); added = @($r.Added) }) -Message $msg | Out-Null
}

function Invoke-AutWuSection {
    param([hashtable]$Context, [ValidateSet('Software', 'Driver')][string]$Type)
    if ($Context.Offline) { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'skipped' -Target $Type -Message 'offline' | Out-Null; return }
    if ($Type -eq 'Software' -and $Context.LowSystemSpace) { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'skipped' -Target $Type -Message 'system drive below the free-space minimum' | Out-Null; return }
    # Opt in to Microsoft Update so Office, .NET etc get updated too.
    $useMu = Test-AutMicrosoftUpdateRegistered
    if ($Type -eq 'Software' -and -not $useMu) {
        try {
            $mr = Register-AutMicrosoftUpdate -Context $Context
            $useMu = Test-AutMicrosoftUpdateRegistered
            Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind $(if ($useMu) { 'touched' } else { 'failed' }) -Target 'Microsoft Update' -Method "IUpdateServiceManager.AddService2('7971f918-a847-4430-9279-4a52d1efe18d', 7, '')" -Revert 'Settings > Windows Update > Advanced options > "Receive updates for other Microsoft products" off' -Message ('Microsoft Update opt-in: ' + $mr + '; registered=' + $useMu) | Out-Null
        } catch {
            Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'failed' -Target 'Microsoft Update' -After (ConvertTo-AutErrorDetail -ErrorRecord $_) -Message ('Microsoft Update opt-in failed (Windows Update only this run): ' + $_.Exception.Message) | Out-Null
        }
    }
    $s = Search-AutUpdates -Type $Type -MicrosoftUpdate:$useMu
    if (-not $s.Ok -and $useMu) {
        Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'info' -Target $Type -Message ('Microsoft Update search failed (' + $s.Error + '); retrying with the default service') | Out-Null
        $s = Search-AutUpdates -Type $Type
    }
    if (-not $s.Ok) { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'failed' -Target $Type -Message ('search failed: ' + $s.Error) | Out-Null; return }
    Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'info' -Target $Type -DurationMs $s.DurationMs -After @($s.Records) -Message ('search via ' + $s.Source + ': ' + @($s.Records).Count + ' update(s) offered') | Out-Null
    $ids = New-Object System.Collections.ArrayList
    $oemIds = @()
    if ($Context.ContainsKey('OemUpdatedHardwareIds') -and $null -ne $Context['OemUpdatedHardwareIds']) { $oemIds = @($Context['OemUpdatedHardwareIds']) }
    $records = @($s.Records)
    if ($Type -eq 'Driver') {
        # Drivers for devices that caused a blue screen go first (S03 found them; carried over a restart).
        $links = @()
        if ($Context.ContainsKey('CrashDriverLinks') -and $null -ne $Context['CrashDriverLinks']) { $links = @($Context['CrashDriverLinks']) }
        if ($links.Count -eq 0) { $links = @(Get-AutRunCarryItems -Context $Context -Name 'CrashDriverLinks' | Where-Object { $_ }) }
        if ($links.Count -gt 0) {
            $first = New-Object System.Collections.ArrayList; $rest = New-Object System.Collections.ArrayList
            $matchedSvc = @{}
            foreach ($rec in $records) {
                $l = Test-AutUpdateLinkedToCrash -Record $rec -Links $links
                if ($null -ne $l) { [void]$first.Add($rec); $matchedSvc[[string]$l.Service] = $true; Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'info' -Target $rec.Title -After $rec -Message ('prioritised: driver for a device whose driver ' + $l.Image + ' caused a blue screen') | Out-Null }
                else { [void]$rest.Add($rec) }
            }
            foreach ($l in $links) { if (-not $matchedSvc.ContainsKey([string]$l.Service)) { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'found' -Target $l.Image -After $l -Message ('blue screen in ' + $l.Image + ': Windows Update offers no newer driver for its device(s); check the maker''s site (report only)') | Out-Null } }
            $records = @($first.ToArray()) + @($rest.ToArray())
        }
    }
    foreach ($rec in $records) {
        if ($Type -eq 'Driver' -and (Test-AutWuDriverAlreadyUpdated -Record $rec -UpdatedHardwareIds $oemIds)) { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'skipped' -Target $rec.Title -After $rec -Message 'device already updated by the OEM tool this run (P15.5)' | Out-Null; continue }
        $d = Get-AutUpdateDecision -Record $rec
        if ($d.Include) { [void]$ids.Add($rec.UpdateId) } else { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'skipped' -Target $rec.Title -After $rec -Message $d.Reason | Out-Null }
    }
    if ($ids.Count -eq 0) { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'info' -Target $Type -Message 'nothing to install' | Out-Null; return }
    # Check for a pending restart first - installs fail with 0x80240016 while one is
    # pending (the Software pass may have just staged a CU, or Windows did). If so,
    # nothing installs now and S10 runs again after the restart.
    $pre = $null
    try { $pre = Get-AutPendingReboot } catch { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'error' -Target 'pending restart check' -After (ConvertTo-AutErrorDetail -ErrorRecord $_) -Message ('pending restart check before install failed (install attempted anyway): ' + $_.Exception.Message) | Out-Null }
    if (Test-AutServicingPending -PendingReboot $pre) {
        $why = (@($pre.Blocking) -join ', ')
        $sel = @($records | Where-Object { $ids -contains $_.UpdateId })
        # S13 still needs to see a feature update / CU that the restart will install.
        Add-AutRunCarry -Context $Context -Name 'WuDeferred' -Items @($sel | ForEach-Object { [pscustomobject]@{ Title = [string]$_.Title; KBs = @($_.KBs); Deferred = 'restart already pending before install' } })
        foreach ($rec in $sel) { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'info' -Target $rec.Title -After $rec -Message ('deferred before install: a restart is already pending (' + $why + '); installed by S10 after the restart') | Out-Null }
        Add-AutRebootReason -Context $Context -Reason ('Windows Update ' + $Type + ': ' + $ids.Count + ' update(s) wait for a restart already pending (' + $why + ')')
        $Context['RepeatStageAfterRestart'] = 'S10'
        Set-AutRunCarry -Context $Context -Name 'S10RepeatWuOnly' -Value @('yes')   # only WU runs again
        return
    }
    $installStart = Get-Date
    $i = Install-AutUpdates -Context $Context -ComUpdates $s.Raw -UpdateIds @($ids.ToArray())
    if (-not $i.Ok) { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'failed' -Target $Type -Message ('install failed: ' + $i.Error) | Out-Null; return }
    Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'info' -Target $Type -After ([ordered]@{ batches = @($i.Batches); overall = $i.OverallResult; reboot = $i.RebootRequired; waits = @($i.Waits) }) -Message ('installed in batch(es): ' + (@($i.Batches) -join ', ') + '; overall ' + $i.OverallResult) | Out-Null
    if ($i.NeedsRerun) {
        # 0x8024200D (needs another download): Microsoft's own sample just reruns. Once.
        Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'info' -Target $Type -Message 'an update needs another download (0x8024200D): searching and installing once more' | Out-Null
        $s2 = Search-AutUpdates -Type $Type -MicrosoftUpdate:$useMu
        if ($s2.Ok) {
            $ids2 = @($s2.Records | Where-Object { (Get-AutUpdateDecision -Record $_).Include -and -not ($Type -eq 'Driver' -and (Test-AutWuDriverAlreadyUpdated -Record $_ -UpdatedHardwareIds $oemIds)) } | ForEach-Object { $_.UpdateId })
            if ($ids2.Count -gt 0) {
                $i2 = Install-AutUpdates -Context $Context -ComUpdates $s2.Raw -UpdateIds $ids2
                if ($i2.Ok) { $i = [pscustomobject]@{ Ok = $true; RebootRequired = ($i.RebootRequired -or $i2.RebootRequired); Results = @(@($i.Results) + @($i2.Results)); OverallResult = ($i.OverallResult + ' | rerun ' + $i2.OverallResult) } }
                else { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'failed' -Target $Type -Message ('rerun install failed: ' + $i2.Error) | Out-Null }
            }
        }
    }
    if (-not $Context.ContainsKey('WuInstalled') -or $null -eq $Context['WuInstalled']) { $Context['WuInstalled'] = New-Object System.Collections.ArrayList }
    # Windows' own updater may already be mid-servicing (CU staged, restart pending).
    # Then "not processed / not started" results are deferred, not failed: S10 checks
    # them again after the restart. They go to WuDeferred, not WuInstalled, so S13
    # counts them for the restart conditions but not as failures. Found on the VM.
    $pend = $null
    try { $pend = Get-AutPendingReboot } catch { Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'error' -Target 'pending restart check' -After (ConvertTo-AutErrorDetail -ErrorRecord $_) -Message ('pending restart check failed: ' + $_.Exception.Message) | Out-Null }
    $servicing = Test-AutServicingPending -PendingReboot $pend
    $deferred = New-Object System.Collections.ArrayList
    $recorded = New-Object System.Collections.ArrayList
    $wuEv = $null
    foreach ($x in $i.Results) {
        $cls = Get-AutWuResultClass -Result $x -ServicingPending $servicing
        # Pull what Windows itself logged for an update that didn't install.
        $why = ''
        if ($cls -ne 'installed') {
            if ($null -eq $wuEv) { $wuEv = @(Get-AutWuClientEvents -Since $installStart.AddMinutes(-1)) }
            $mine = @(Select-AutWuEventsForUpdate -Events $wuEv -KBs @($x.KBs))
            Add-Member -InputObject $x -NotePropertyName 'WindowsEvents' -NotePropertyValue $mine -Force
            $last = @($mine | Where-Object { $_.Id -eq 20 }) | Select-Object -Last 1
            if ($null -ne $last) { $why = '; Windows logged: ' + $(if ($last.Message.Length -gt 300) { $last.Message.Substring(0, 300) + '...' } else { $last.Message }) }
            elseif ($mine.Count -eq 0) { $why = '; Windows logged no install event for it (WindowsUpdateClient, System log)' }
        }
        if ($cls -eq 'deferred') {
            [void]$deferred.Add($x)
            Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind 'info' -Target $x.Title -After $x -Method 'WUA IUpdateInstaller.Install' -Message ('deferred: ' + $x.ResultName + ' ' + $x.HResult + ' while Windows servicing waits for a restart (' + (@($(if ($pend) { $pend.Blocking } else { @() })) -join ', ') + '); re-checked by S10 after the restart' + $why) | Out-Null
            continue
        }
        [void]$Context['WuInstalled'].Add($x)   # S13 uses these
        [void]$recorded.Add($x)
        $k = $(if ($cls -eq 'installed') { 'fixed' } else { 'failed' })
        Write-AutEvent -Stage 'S10' -Module 'WindowsUpdate' -Kind $k -Target $x.Title -After $x -Method 'WUA IUpdateInstaller.Install' -Message ($x.ResultName + ' ' + $x.HResult + $(if ($x.PSObject.Properties['DownloadResult'] -and $k -eq 'failed') { ' (download ' + $x.DownloadResult + ')' } else { '' }) + $why) | Out-Null
    }
    if ($recorded.Count -gt 0) { Add-AutRunCarry -Context $Context -Name 'WuInstalled' -Items $recorded.ToArray() }
    if ($i.RebootRequired) { Add-AutRebootReason -Context $Context -Reason ('Windows Update ' + $Type) }
    if ($deferred.Count -gt 0) {
        Add-AutRunCarry -Context $Context -Name 'WuDeferred' -Items $deferred.ToArray()   # S13 uses these
        Add-AutRebootReason -Context $Context -Reason ('Windows Update ' + $Type + ': ' + $deferred.Count + ' update(s) wait for a restart Windows already needs')
        $Context['RepeatStageAfterRestart'] = 'S10'
        Set-AutRunCarry -Context $Context -Name 'S10RepeatWuOnly' -Value @('yes')   # only WU runs again
    } elseif ($servicing -and -not $i.RebootRequired) {
        Add-AutRebootReason -Context $Context -Reason ('Windows servicing restart pending (' + (@($pend.Blocking) -join ', ') + ')')
    }
}

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $art = Join-Path $Context.RunFolder 'artifacts'
    # Each update source is its own check, so one that throws doesn't stop the next.
    $chk = @{ Stage = 'S10'; Context = $Context }
    # The tool installs no apps except the baseline list, so installed programs are
    # listed before and after the whole stage and anything else new gets reported
    # (never removed automatically).
    $arpStage = Invoke-AutCheck @chk -Module 'Baseline' -Name 'installed programs before updates' -Default $null -Block { , @(Get-AutArpEntries) }
    $Context['BaselineArpAdded'] = @()
    # S10 repeated after a restart ONLY because Windows Update was deferred: the other
    # sources already ran (15-25 min of them), so just WU this time.
    $wuOnly = ($Context['ResumeFrom'] -eq 'S10') -and (@(Get-AutRunCarryItems -Context $Context -Name 'S10RepeatWuOnly').Count -gt 0)
    if ($wuOnly) {
        Set-AutRunCarry -Context $Context -Name 'S10RepeatWuOnly' -Value @()
        Write-AutEvent -Stage 'S10' -Module 'Orchestrator' -Kind 'info' -Target 'S10 repeat' -Message 'repeat after the restart: only Windows Update runs again (baseline, winget, Patch My PC, Store and the OEM tool ran before the restart)' | Out-Null
    }
    # The Store updates through its own service, so kick it off first and collect it
    # after the installer-based sources.
    $storeState = $null
    if (-not $wuOnly) {
        if ($Context.Offline) { Write-AutEvent -Stage 'S10' -Module 'StoreApps' -Kind 'skipped' -Target 'Store' -Message 'offline' | Out-Null }
        else { $storeState = Invoke-AutCheck @chk -Module 'StoreApps' -Name 'Store scan start' -Default $null -Block { Start-AutStoreUpdate -Context $Context } }
        Invoke-AutCheck @chk -Module 'Baseline' -Name 'baseline apps' -Block { Invoke-AutBaselineSection -Context $Context -Art $art } | Out-Null
        Invoke-AutCheck @chk -Module 'Winget' -Name 'winget updates' -Block { Invoke-AutWingetSection -Context $Context -Art $art } | Out-Null
        Invoke-AutCheck @chk -Module 'PatchMyPC' -Name 'Patch My PC updates' -Block { Invoke-AutPatchMyPcSection -Context $Context -Art $art } | Out-Null
    }
    if ($null -ne $storeState) { Invoke-AutCheck @chk -Module 'StoreApps' -Name 'Store app updates' -Block {
        $sc = $Context.Config.store   # settings.json store
        $st = Wait-AutStoreUpdate -State $storeState -SettleSec ([int]$sc.settle_sec) -MaxMinutes ([int]$sc.max_minutes) -IdleMinutes ([int]$sc.idle_minutes)
        $Context['StoreQueueFamilies'] = @($st.QueueFamilies)   # for the new-programs check
        Write-AutEvent -Stage 'S10' -Module 'StoreApps' -Kind $(if ($st.Error) { 'failed' } else { 'info' }) -Target 'Store' -After $st -Message ($(if ($st.Error) { 'Store scan failed: ' + $st.Error } else { 'Store scan return ' + $st.ReturnValue + ', ' + @($st.Updated).Count + ' app(s) updated; ' + $st.Outcome + ' after ' + $st.ElapsedSec + ' s (signal: ' + $st.Signal + ')' + $(if (@($st.Stalled).Count -gt 0) { '; not progressing: ' + (@($st.Stalled) -join ', ') } else { '' }) + $(if ($st.Policy -eq 2) { '; NOTE: Store auto-update is off by policy' } else { '' }) })) | Out-Null
    } | Out-Null }
    Invoke-AutCheck @chk -Module 'WindowsUpdate' -Name 'Windows Update software' -Block { Invoke-AutWuSection -Context $Context -Type 'Software' } | Out-Null
    # Device driver baseline. Without it the driver passes still run, but the
    # "did a driver break a device" re-check can't.
    $devBefore = Invoke-AutCheck @chk -Module 'Drivers' -Name 'device driver baseline' -Default $null -Block { , @(Get-AutDeviceDrivers) }
    if (-not $wuOnly) { Invoke-AutCheck @chk -Module 'OEM' -Name 'OEM driver tool' -Block { Invoke-AutOemSection -Context $Context -Art $art } | Out-Null }
    # Devices the maker drivers already changed get skipped by the WU driver pass.
    if ($null -ne $devBefore) {
        Invoke-AutCheck @chk -Module 'Drivers' -Name 'OEM-changed devices' -Block { $Context['OemUpdatedHardwareIds'] = @((Compare-AutDeviceDrivers -Before @($devBefore) -After @(Get-AutDeviceDrivers)).Changed | ForEach-Object { [string]$_.HardwareId } | Where-Object { $_ }) } | Out-Null
    }
    Invoke-AutCheck @chk -Module 'WindowsUpdate' -Name 'Windows Update drivers' -Block { Invoke-AutWuSection -Context $Context -Type 'Driver' } | Out-Null
    if ($null -ne $devBefore) {
        Invoke-AutCheck @chk -Module 'Drivers' -Name 'driver regression re-check' -Block { Invoke-AutDriverRecheck -Context $Context -Art $art -Before @($devBefore) } | Out-Null
    } else {
        Write-AutEvent -Stage 'S10' -Module 'Drivers' -Kind 'failed' -Target 'driver regression re-check' -Message 'no device baseline: a driver that breaks a device cannot be reverted automatically this run (check Device Manager)' | Out-Null
    }
    if ($null -ne $arpStage) {
        Invoke-AutCheck @chk -Module 'Baseline' -Name 'no new programs check' -Block {
            $cmp = Compare-AutArpSnapshots -Before @($arpStage) -After @(Get-AutArpEntries)
            $ok = @($Context['BaselineArpAdded'])
            $extra = @($cmp.Added | Where-Object { $ok -notcontains $_ })
            # Windows / the Store queue installs some programs on its own (the default
            # Copilot app): reported as info with the source named, still not removed.
            $fams = @($(if ($Context.ContainsKey('StoreQueueFamilies')) { @($Context['StoreQueueFamilies']) } else { @() }))
            $byWin = New-Object System.Collections.ArrayList
            foreach ($n in @($extra)) {
                $why = Get-AutWindowsDeliveredReason -Name $n -StoreFamilies $fams
                if ($why) { [void]$byWin.Add($n); Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind 'info' -Target $n -Message ('new program appeared during the update stage: ' + $n + ' - ' + $why + '. Reported only; not removed (remove it in Apps if unwanted)') | Out-Null }
            }
            $extra = @($extra | Where-Object { $byWin -notcontains $_ })
            foreach ($n in $extra) { Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind 'failed' -Target $n -Message ('new program appeared during the update stage although the tool installs only the baseline list [OP 2026-11-27]: ' + $n + '. Not removed automatically: check its source (winget dependency, Patch My PC, Windows Update) and remove it in Apps if unwanted') | Out-Null }
            Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind 'info' -Target 'installed programs' -After ([ordered]@{ added_by_baseline = $ok; added_by_windows = @($byWin.ToArray()); added_other = $extra; versions_changed = @($cmp.Changed).Count }) -Message ('programs added this stage: ' + $ok.Count + ' baseline, ' + $byWin.Count + ' by Windows / Store, ' + $extra.Count + ' other; ' + @($cmp.Changed).Count + ' version change(s)') | Out-Null
        } | Out-Null
    }
}

function Invoke-AutBaselineSection {
    # config\baseline-apps.json: install each missing app silently, then remove any new
    # desktop shortcuts and switch off new startup entries.
    param([hashtable]$Context, [string]$Art)
    $wg = $null
    if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Tooling')) { $wg = $Context.Preflight.Tooling.winget_path }
    if ([string]::IsNullOrEmpty($wg)) { Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind 'failed' -Target 'baseline apps' -Message 'winget not found in preflight: baseline apps cannot be installed' | Out-Null; return }
    if ($Context.Offline) { Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind 'skipped' -Target 'baseline apps' -Message 'offline' | Out-Null; return }
    $cfg = Get-AutBaselineConfig -ToolRoot $Context.ToolRoot
    $arch = Get-AutOsArch
    $resolved = @{}
    foreach ($a in @($cfg.apps | Where-Object { @($_.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'family' })) {
        $track = $(if (@($a.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'track') { [string]$a.track } else { 'latest' })
        $r = Resolve-AutFamilyId -WingetPath $wg -Family ([string]$a.family) -Track $track -ArtifactDir $Art
        if ($r.Id) { $resolved[[string]$a.key] = $r.Id }
        Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind $(if ($r.Id) { 'info' } else { 'failed' }) -Target $a.name -After ([ordered]@{ family = $a.family; track = $track; arch = $arch; chosen = $r.Id; candidates = @($r.Candidates) }) -Message ($(if ($r.Id) { 'resolved to ' + $r.Id + ' (' + $track + ', ' + $arch + ')' } else { 'could not resolve: ' + $r.Error })) | Out-Null
    }
    $arp = @(Get-AutArpEntries)
    $present = @{}
    foreach ($a in @($cfg.apps)) {
        $id = $(if (@($a.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'winget_id') { [string]$a.winget_id } else { [string]$resolved[[string]$a.key] })
        $why = Test-AutBaselinePresent -App $a -Id $id -Arp $arp -WingetPath $wg -ArtifactDir $Art
        if ($why) { $present[[string]$a.key] = $why }
    }
    $plan = @(Get-AutBaselinePlan -Apps @($cfg.apps) -ResolvedIds $resolved -Present $present)
    foreach ($p in @($plan | Where-Object { $_.Action -ne 'install' })) { Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind $(if ($p.Action -eq 'present') { 'info' } else { 'failed' }) -Target $p.Name -Message ($p.Action + ': ' + $p.Reason) | Out-Null }
    $todo = @($plan | Where-Object { $_.Action -eq 'install' })
    if ($todo.Count -eq 0) { Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind 'info' -Target 'baseline apps' -Message 'all baseline apps already present' | Out-Null; return }
    $codes = Get-AutWingetCodeTable -ToolRoot $Context.ToolRoot
    $autoBefore = @(Get-AutAutostartSnapshot)
    foreach ($p in $todo) {
        $ir = Install-AutBaselineApp -Context $Context -WingetPath $wg -Id $p.Id -Scope $p.Scope -Arch $(if ($resolved.ContainsKey($p.Key)) { $arch } else { $null }) -CodeTable $codes -ArtifactDir $Art -TimeoutSec (Get-AutToolTimeout -Config $Context.Config -Tool 'winget')
        $a = @($cfg.apps | Where-Object { $_.key -eq $p.Key })[0]
        $now = Test-AutBaselinePresent -App $a -Id $p.Id -Arp @(Get-AutArpEntries) -WingetPath $wg -ArtifactDir $Art
        $ok = ($ir.Outcome -like 'success*' -and [bool]$now)
        Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind $(if ($ok) { 'fixed' } else { 'failed' }) -Target $p.Name -ExitCode $ir.ExitCode -Evidence $ir.Evidence -Method ('winget install --id ' + $p.Id + ' --exact --silent --scope ' + $p.Scope) -Revert ('uninstall ' + $p.Name + ' in Apps (or winget uninstall --id ' + $p.Id + ')') -After $ir -Message ($(if ($ok) { 'installed: ' + $now } else { 'NOT installed: ' + $ir.Name + ' (' + $ir.Hex + ')' + $(if (-not $now) { '; not found afterwards' } else { '' }) }) + $(if ($ir.Note) { '; ' + $ir.Note } else { '' })) | Out-Null
        if ($ir.Outcome -eq 'success_reboot') { Add-AutRebootReason -Context $Context -Reason ('baseline app ' + $p.Name) }
    }
    $bk = Join-Path $Art 'baseline_removed'
    # Some apps (PowerToys) start once right after install and only THEN register their
    # startup entry, so give them a moment before taking the after-list.
    Start-Sleep -Seconds 45
    foreach ($p in @($todo | Where-Object { $_.Post -eq 'powertoys-startup-off' })) {
        foreach ($x in @(Set-AutPowerToysStartupOff -Context $Context -BackupDir $bk)) { Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind $(if ($x.Ok) { 'touched' } else { 'info' }) -Target 'PowerToys run at startup' -Evidence $x.Path -Revert 'PowerToys Settings > General > Run at startup' -Message $x.Detail | Out-Null }
    }
    $new = @(Compare-AutAutostart -Before $autoBefore -After @(Get-AutAutostartSnapshot))
    foreach ($n in $new) {
        $want = $(if ($n.Kind -eq 'desktop') { [bool]$cfg.remove_new_desktop_shortcuts } else { [bool]$cfg.disable_new_startup_entries })
        if (-not $want) { Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind 'found' -Target $n.Name -After $n -Message ('new ' + $n.Kind + ' entry after the baseline installs (kept: switched off in baseline-apps.json)') | Out-Null; continue }
        $rm = Remove-AutNewAutostart -Context $Context -Item $n -BackupDir $bk
        Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind $(if ($rm.Ok) { 'touched' } else { 'failed' }) -Target $n.Name -Before $n -Revert $rm.Revert -Message ($(if ($n.Kind -eq 'desktop') { 'desktop shortcut: ' } else { 'startup entry (' + $n.Kind + '): ' }) + $rm.Action + $(if (-not $rm.Ok) { ' - ' + $rm.Detail } else { '' })) | Out-Null
    }
    if ($new.Count -eq 0) { Write-AutEvent -Stage 'S10' -Module 'Baseline' -Kind 'info' -Target 'shortcuts and startup' -Message 'no new desktop shortcut or startup entry after the baseline installs' | Out-Null }
    $Context['BaselineArpAdded'] = @((Compare-AutArpSnapshots -Before $arp -After @(Get-AutArpEntries)).Added)
}

function Invoke-AutOemSection {
    # Maker drivers: catalog driver pack first, an already-installed maker tool as fallback.
    param([hashtable]$Context, [string]$Art)
    $maker = $null
    if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Identity')) { $maker = [string]$Context.Preflight.Identity.Manufacturer }
    # Dell, HP and Lenovo publish driver-pack catalogs, so drivers come straight from the
    # maker with no vendor app (OemPacks.psm1). ASUS and Acer have no catalog and no
    # silent tool, so theirs come through Windows Update.
    $packRoute = Get-AutOemPackRoute -Manufacturer $maker
    if ($packRoute -eq 'ASUS' -or $packRoute -eq 'Acer') { Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind 'info' -Target $packRoute -Message ($packRoute + ' publishes no driver catalog and no silent update tool (MyASUS / Acer Care Center are apps): its drivers come through Windows Update, which runs next (P15.5)') | Out-Null; return }
    if ($packRoute -eq 'Other') { Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind 'info' -Target ([string]$maker) -Message 'no maker driver catalog for this maker: Windows Update drivers only (P15.5)' | Out-Null; return }
    if ($Context.Offline) { Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind 'skipped' -Target $packRoute -Message 'offline' | Out-Null; return }
    $usePacks = $true
    if (@($Context.Config.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'oem' -and @($Context.Config.oem.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'driver_packs') { $usePacks = [bool]$Context.Config.oem.driver_packs }
    if ($usePacks) {
        $idt = Get-AutOemPackIdentity
        $build = $(if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Identity')) { [int]$Context.Preflight.Identity.Build } else { [int][Environment]::OSVersion.Version.Build })
        $pu = Invoke-AutOemPackUpdate -Context $Context -Route $packRoute -Identity $idt -Build $build -ArtifactDir $Art
        $pk = $(switch ($pu.Status) { 'applied' { 'fixed' } 'not_listed' { 'info' } 'skipped' { 'skipped' } default { 'failed' } })
        Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind $pk -Target ($packRoute + ' driver pack') -After $pu -Method ($packRoute + ' driver-pack catalog -> pnputil /add-driver <inf> /install (present hardware only, no firmware)') -Revert 'per device: pnputil /delete-driver <oemN.inf> /uninstall (S10 driver regression re-check)' -Message $pu.Detail | Out-Null
        if ($pu.Reboot) { Add-AutRebootReason -Context $Context -Reason ('maker driver pack (' + $packRoute + ')') }
        if ($pu.Status -eq 'applied' -or $pu.Status -eq 'refused') { return }
    }
    # Fallback for a model the catalog doesn't list: a maker tool that's ALREADY there
    # (or carried portable on the stick).
    $route = Get-AutOemRoute -Manufacturer $maker
    if ($route -eq 'Other') { return }
    $tool = Get-AutOemTool -ToolRoot $Context.ToolRoot -Route $route
    # A missing Dell Command | Update is only installed if settings.json
    # oem.install_missing_tool is true (it's false - the tool adds no apps).
    $allowOem = $false
    if (@($Context.Config.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'oem') { $allowOem = [bool]$Context.Config.oem.install_missing_tool }
    if (-not $tool.Present -and $route -eq 'Dell' -and $tool.Installer -and -not $allowOem) {
        Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind 'skipped' -Target 'Dell Command | Update' -Message 'not installed on this machine and the tool installs no new apps [OP 2026-11-27] (settings.json oem.install_missing_tool = false): Windows Update drivers only' | Out-Null
        return
    }
    if (-not $tool.Present -and $route -eq 'Dell' -and $tool.Installer) {
        $ir = Install-AutDellCommandUpdate -Context $Context -Installer $tool.Installer -ArtifactDir $Art
        Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind $(if ($ir.ExitCode -eq 0) { 'touched' } else { 'failed' }) -Target 'Dell Command | Update' -ExitCode $ir.ExitCode -Evidence $ir.StdOutFile -Revert 'uninstall Dell Command | Update in Apps' -Message ('silent install exit ' + $ir.ExitCode) | Out-Null
        $tool = Get-AutOemTool -ToolRoot $Context.ToolRoot -Route $route
    }
    if (-not $tool.Present) { Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind 'skipped' -Target $route -Message ($tool.Note + ': Windows Update drivers only') | Out-Null; return }
    $work = Join-Path $Context.RunFolder ('artifacts\oem_' + $route.ToLowerInvariant())
    $timeout = Get-AutToolTimeout -Config $Context.Config -Tool 'oem'
    $reboot = $false
    $cycles = $(if ($route -eq 'Dell') { 3 } else { 1 })   # some Dell updates need a few scan/apply rounds
    for ($c = 1; $c -le $cycles; $c++) {
        $scan = Invoke-AutOemRun -Context $Context -Route $route -ToolPath $tool.Path -Phase 'Scan' -WorkDir $work -ArtifactDir $Art -TimeoutSec $timeout
        Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind 'info' -Target $route -ExitCode $scan.Exit -Evidence $scan.Evidence -Message ('scan ' + $c + ': ' + $scan.Outcome.Meaning) | Out-Null
        if ($scan.Outcome.Outcome -eq 'none') { break }
        if ($scan.Outcome.Outcome -ne 'updated') {
            Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind 'skipped' -Target $route -ExitCode $scan.Exit -Message ($route + ' tool cannot be used here (' + $scan.Outcome.Meaning + '): Windows Update drivers only') | Out-Null
            break
        }
        $ap = Invoke-AutOemRun -Context $Context -Route $route -ToolPath $tool.Path -Phase 'Apply' -WorkDir $work -ArtifactDir $Art -TimeoutSec $timeout
        $k = $(if ($ap.Outcome.Outcome -eq 'updated') { 'fixed' } elseif ($ap.Outcome.Outcome -eq 'none') { 'info' } else { 'failed' })
        Write-AutEvent -Stage 'S10' -Module 'OEM' -Kind $k -Target $route -ExitCode $ap.Exit -Evidence $ap.Evidence -Method (($route + ' ') + (@(Get-AutOemArguments -Route $route -Phase 'Apply' -WorkDir $work) -join ' ')) -Revert 'per device: pnputil /delete-driver <new>.inf /uninstall; S04 driver export' -Message ('apply ' + $c + ': ' + $ap.Outcome.Meaning) | Out-Null
        if ($ap.Outcome.Reboot) { $reboot = $true }
        if ($ap.Outcome.Outcome -ne 'updated') { break }
    }
    if ($reboot) { Add-AutRebootReason -Context $Context -Reason ('OEM drivers (' + $route + ')') }
}

function Invoke-AutDriverRecheck {
    # After the driver passes: a device that picked up a new problem code gets its driver rolled back.
    param([hashtable]$Context, [string]$Art, [object[]]$Before)
    $cmp = Compare-AutDeviceDrivers -Before $Before -After @(Get-AutDeviceDrivers)
    foreach ($c in $cmp.Changed) { Write-AutEvent -Stage 'S10' -Module 'Drivers' -Kind 'info' -Target $c.DeviceName -Before ([ordered]@{ inf = $c.OldInf; version = $c.OldVersion }) -After ([ordered]@{ inf = $c.NewInf; version = $c.NewVersion }) -Message ('driver changed ' + $c.OldVersion + ' -> ' + $c.NewVersion) | Out-Null }
    foreach ($r in $cmp.Regressed) {
        $u = Undo-AutDriverUpdate -Context $Context -Row $r -ArtifactDir $Art
        Write-AutEvent -Stage 'S10' -Module 'Drivers' -Kind $(if ($u.Ok) { 'touched' } else { 'failed' }) -Target $r.DeviceName -Before $r -Method 'pnputil /delete-driver /uninstall + /scan-devices' -Message ('device problem code ' + $r.NewProblem + ' after the driver update: reverted. ' + $u.Detail) | Out-Null
    }
}

Export-ModuleMember -Function Invoke-Stage
