# S12.psm1 - verify, read only (the winget export goes in the run folder). Collects
# what S03 saw again, reruns the rules and sorts every finding into FIXED / UNCHANGED /
# NEW / REGRESSED. Then privacy read-back, DNS, what's still offered, after-numbers.
# Things that are history only (S02 health records, flags not re-measured) carry over
# from S03, minus any flag S08 fixed this run. Fails SAFE: if anything couldn't be
# collected, verify isn't "clean", and S13 keeps deep cleanup off.

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $days = [int]$Context.Config.event_window_days
    $art = Join-Path $Context.RunFolder 'artifacts'
    $chk = @{ Stage = 'S12'; Context = $Context }
    $incomplete = New-Object System.Collections.ArrayList
    $since = Invoke-AutCheck @chk -Module 'Verify' -Name 'run start time' -Default ([DateTime]::UtcNow.AddHours(-24)) -Block { (Get-Item -LiteralPath $Context.RunFolder).CreationTimeUtc }

    # The run carry file survives a restart between S08/S10 and here.
    $fixed = @(Invoke-AutCheck @chk -Module 'Verify' -Name 'run carry FixedThisRun' -Default @() -Block { @(Get-AutRunCarryItems -Context $Context -Name 'FixedThisRun' | Where-Object { $_ } | ForEach-Object { [string]$_ }) } | Where-Object { $_ })
    $loaded = Invoke-AutCheck @chk -Module 'Verify' -Name 'rules' -Block { Import-AutRules -ToolRoot $Context.ToolRoot }
    if ($null -eq $loaded) { $loaded = [pscustomobject]@{ Rules = @(); Errors = @() }; [void]$incomplete.Add('rules could not be loaded') }

    # Collect S07's background Defender scan first. After a restart the job is gone, so
    # Defender's own records since the carried start time confirm it instead.
    $dsStart = @(Get-AutRunCarryItems -Context $Context -Name 'DefenderScanStartUtc')
    if ($dsStart.Count -gt 0) {
        Invoke-AutCheck @chk -Module 'Defender' -Name 'quick scan result' -Block {
            $scan = $(if ($Context.ContainsKey('DefenderScan') -and $null -ne $Context['DefenderScan']) { $Context['DefenderScan'] } else { [pscustomobject]@{ Job = $null; StartUtc = [DateTime]::Parse([string]$dsStart[0], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime(); Error = $null } })
            $dsTimeout = Get-AutToolTimeout -Config $Context.Config -Tool 'defender_scan'
            $s = Complete-AutDefenderScan -Scan $scan -TimeoutSec $dsTimeout
            $Context['DefenderScan'] = $null; Set-AutRunCarry -Context $Context -Name 'DefenderScanStartUtc' -Value @()
            $dsMethod = 'Start-MpScan -ScanType QuickScan -AsJob (started in S07)'
            # The S07 scan job died with the update restarts (JobState Lost, no event
            # 1001), so the scan never finished. Took two VM runs to spot.
            $verdict = $null
            if (-not $s.Completed -and -not $s.TimedOut -and $s.JobState -eq 'Lost') {
                # Defender's events by Scan ID say what happened: finished, stopped,
                # cut off by a restart, or still going. A running scan gets waited for
                # (Defender can refuse a second one), and only an unfinished one reruns.
                $verdict = Wait-AutDefenderScanEnd -SinceUtc ([datetime]$s.StartUtc).ToUniversalTime().AddMinutes(-1) -TimeoutSec $dsTimeout
                if ($verdict.Outcome -eq 'completed') {
                    $s.Completed = $true; $s.ConfirmedBy = $verdict.Detail
                } elseif ($verdict.Outcome -ne 'running') {
                    Write-AutEvent -Stage 'S12' -Module 'Defender' -Kind 'info' -Target 'quick scan' -After $verdict -Message ('the quick scan started in S07 did not finish (' + $verdict.Outcome + ': ' + $verdict.Detail + '): running it again now') | Out-Null
                    $s = Start-AutDefenderQuickScan -Context $Context -TimeoutSec $dsTimeout
                    $dsMethod = 'Start-MpScan -ScanType QuickScan (S07 scan ' + $verdict.Outcome + '; run again in S12)'
                }
                Add-Member -InputObject $s -NotePropertyName 'S07ScanVerdict' -NotePropertyValue $verdict -Force
            }
            Write-AutEvent -Stage 'S12' -Module 'Defender' -Kind $(if ($s.Completed) { 'info' } else { 'failed' }) -Target 'quick scan' -After $s -Method $dsMethod -Message ('quick scan completed=' + $s.Completed + ', ' + @($s.Threats).Count + ' detection(s) in this run (Defender''s own action recorded; the tool adds none)' + $(if ($s.Error) { '; ' + $s.Error } else { '' })) | Out-Null
        } | Out-Null
    }
    # Collect again. Each one is separate; a failure gives an empty result and marks
    # verify incomplete.
    $re = { param($name, $default, $sb) $r = Invoke-AutCheck @chk -Module 'Verify' -Name $name -Default 'FAILED' -Block $sb; if ($r -is [string] -and $r -eq 'FAILED') { [void]$incomplete.Add($name + ' could not be re-collected'); return $default }; return $r }
    $ev = & $re 'error events since the run started' ([pscustomobject]@{ Groups = @(); Errors = @() }) { Get-AutErrorEventSummary -Since $since }
    $dev = @(& $re 'device problems' @() { , @(Get-AutDeviceProblems) } | Where-Object { $null -ne $_ })
    $wu = & $re 'Windows Update history' ([pscustomobject]@{ Ok = $false; Total = 0; Entries = @(); Error = 'check failed' }) { Get-AutWuHistory -Days $days }
    $svc = & $re 'stopped services' ([pscustomobject]@{ Reported = @(); Ignored = @(); UptimeMinutes = $null }) { Get-AutStoppedServices -ToolRoot $Context.ToolRoot }
    $bc = & $re 'bugchecks' ([pscustomobject]@{ Events1001 = @(); KernelPower41 = @(); Dumps = @() }) { Get-AutBugchecks -Days $days }
    $bcRun = & $re 'bugchecks since the run started' ([pscustomobject]@{ Events1001 = @(); KernelPower41 = @(); Dumps = @() }) { Get-AutBugchecks -Since $since }
    $net = Invoke-AutCheck @chk -Module 'Verify' -Name 'internet' -Default ([pscustomobject]@{ Online = $false }) -Block { Test-AutInternet }
    # These two have to be measured again here: without it a still-Disabled update
    # service read as FIXED, and a clock S08 corrected read as UNCHANGED.
    $svcNames = @(foreach ($r in @($loaded.Rules)) { if ([string]$r.detect.type -eq 'service_disabled') { @(Get-AutParam $r.detect.params 'names' @()) } })
    $disabledAfter = @(& $re 'update service start types' @() { , @(Get-AutDisabledServices -Names $svcNames | Where-Object { $_.StartMode -eq 'Disabled' }) } | Where-Object { $null -ne $_ })
    $clockAfter = $Context.ClockOffsetSec
    # Time servers are tried by IP too, so this works even with broken DNS.
    $c = Invoke-AutCheck @chk -Module 'Verify' -Name 'clock offset' -Default $null -Block { Get-AutClockOffset -ArtifactDir (Join-Path $Context.RunFolder 'artifacts') -Servers @(Get-AutTimeServers -Config $Context.Config) }; if ($null -ne $c -and $null -ne $c.OffsetSec) { $clockAfter = $c.OffsetSec }
    # Who moved the clock during the run (Kernel-General 1) - shows when Windows fixed
    # the time, not the tool.
    Invoke-AutCheck @chk -Module 'Verify' -Name 'clock changes during the run' -Block {
        $since = Get-AutRunStartUtc -RunFolder $Context.RunFolder
        # The run folder is named with the clock as it was at the start - in one VM run
        # it was 2 days AHEAD, so every change looked "before the run". A start in the
        # future (or none) falls back to the last 24 h.
        if ($null -eq $since -or $since -gt [DateTime]::UtcNow) { $since = [DateTime]::UtcNow.AddHours(-24) }
        $big = @(Select-AutClockChanges -Changes @(Get-AutClockChanges -SinceUtc $since))
        if ($big.Count -gt 0) { Write-AutEvent -Stage 'S12' -Module 'Verify' -Kind 'info' -Target 'clock changes' -After ([ordered]@{ since_utc = $since.ToString('o'); changes = $big }) -Message ('clock moved ' + $big.Count + ' time(s) by 60 s or more during the run: ' + ((@($big) | ForEach-Object { [string][math]::Round($_.DeltaMs / 1000) + ' s by ' + $(if ($_.Process) { $_.Process } else { 'unknown' }) + ' at ' + $_.TimeUtc.ToString('HH:mm:ss') + 'Z' }) -join '; ')) | Out-Null }
    } | Out-Null
    $timeSyncAfter = & $re 'time sync settings' $null { Get-AutTimeConfig }
    $flags = @{}
    if ($null -ne $Context.Flags) { foreach ($k in @($Context.Flags.Keys)) { $flags[$k] = $Context.Flags[$k] } }
    foreach ($r in @($loaded.Rules | Where-Object { [string]$_.detect.type -eq 'flag' })) {
        $fl = [string](Get-AutParam $r.detect.params 'flag' '')
        if ($fixed -contains ([string]$r.id + '|' + $fl)) { $flags.Remove($fl) }
    }
    $healthRecords = @()
    if ($null -ne $Context.HealthEvents) { $healthRecords = @($Context.HealthEvents) }
    $prev = $Context.Findings
    $unexpected = 0
    if ($null -ne $prev -and $prev.ContainsKey('UnexpectedShutdowns')) { $unexpected = [int]$prev['UnexpectedShutdowns'] }
    $unexpected += @($bcRun.KernelPower41).Count
    $after = @{
        Services = @($svc.Reported); DisabledServices = $disabledAfter; Devices = $dev; WuEntries = @($wu.Entries); Events = $healthRecords
        TimeSync = $timeSyncAfter
        ClockOffsetSec = $clockAfter; Offline = (-not $net.Online); LowSystemSpace = $Context.LowSystemSpace
        Bugchecks = (@($bc.Events1001).Count + @($bc.KernelPower41 | Where-Object { $_.BugcheckHex -and $_.BugcheckHex -ne '0x0' }).Count)
        UnexpectedShutdowns = [int]$unexpected; Flags = $flags
    }

    $verifyOk = Invoke-AutCheck @chk -Module 'Verify' -Name 'classification and verdict' -Default $false -Block {
        $matchAfter = @(Invoke-AutRuleMatch -Rules $loaded.Rules -Findings $after)
        $before = @()
        if ($Context.ContainsKey('RuleMatchesBefore') -and $null -ne $Context['RuleMatchesBefore']) { $before = @($Context['RuleMatchesBefore']) }
        $cls = @(Compare-AutFindingSets -Before $before -After $matchAfter -FixedThisRun $fixed)
        $evBefore = @()
        if ($Context.ContainsKey('ErrorGroupsBefore') -and $null -ne $Context['ErrorGroupsBefore']) { $evBefore = @($Context['ErrorGroupsBefore']) }
        $evCls = @(Compare-AutEventGroups -Before $evBefore -After @($ev.Groups) -Benign @(Get-AutBenignEvents -ToolRoot $Context.ToolRoot))
        foreach ($g in @($evCls | Where-Object { $_.Class -eq 'BENIGN' })) {
            Write-AutEvent -Stage 'S12' -Module 'Verify' -Kind 'info' -Target ($g.Provider + '/' + $g.Id) -After $g -Message ('BENIGN: error event ' + $g.Provider + ' ' + $g.Id + ' x' + $g.Count + ' during the run; Microsoft documents it as harmless (config\event-benign.json), not counted') | Out-Null
        }
        foreach ($c in $cls) {
            $k = $(if ($c.Class -eq 'FIXED') { 'fixed' } elseif ($c.Class -eq 'UNCHANGED') { 'info' } else { 'found' })
            Write-AutEvent -Stage 'S12' -Module 'Verify' -Kind $k -Target $c.Instance -RuleId $c.RuleId -After $c -Message ($c.Class + ': ' + $c.Detail) | Out-Null
        }
        foreach ($g in @($evCls | Where-Object { $_.Class -eq 'NEW' })) {
            Write-AutEvent -Stage 'S12' -Module 'Verify' -Kind 'found' -Target ($g.Provider + '/' + $g.Id) -After $g -Message ('NEW: error event ' + $g.Provider + ' ' + $g.Id + ' x' + $g.Count + ' during the run (not seen in the S03 window)') | Out-Null
        }
        $v = Get-AutVerifyVerdict -Classified $cls -EventClasses $evCls -Rules @($loaded.Rules)
        $Context['Verify'] = [pscustomobject]@{ Verdict = $v; Classified = $cls; EventClasses = $evCls }
        $true
    }
    if (-not $verifyOk) {
        [void]$incomplete.Add('classification / verdict could not be computed')
        $Context['Verify'] = [pscustomobject]@{ Verdict = [pscustomobject]@{ Clean = $false; Reasons = @() }; Classified = @(); EventClasses = @() }
    }
    if ($incomplete.Count -gt 0) {
        # Fail safe: an incomplete verify is never "clean".
        $v = $Context['Verify'].Verdict
        $reasons = @(@($v.Reasons) + @($incomplete | ForEach-Object { 'verify incomplete: ' + $_ }))
        $Context['Verify'] = [pscustomobject]@{ Verdict = [pscustomobject]@{ Clean = $false; Reasons = $reasons }; Classified = $Context['Verify'].Classified; EventClasses = $Context['Verify'].EventClasses }
    }
    $verdict = $Context['Verify'].Verdict
    Write-AutEvent -Stage 'S12' -Module 'Verify' -Kind 'info' -Target 'verify' -After $verdict -Message ($(if ($verdict.Clean) { 'no NEW or REGRESSED findings, no unresolved critical findings' } else { (@($verdict.Reasons) -join ' | ') })) | Out-Null

    # Privacy read-back, one entry at a time - but only what S09 really applied this run.
    # (If guardrail 7 stopped the write stages, S09 never ran and this used to report
    # all 34 settings as "not set".)
    $s09Ran = @(Get-AutRunCarryItems -Context $Context -Name 'PrivacyApplied').Count -gt 0
    if (-not $s09Ran -and $Context.ContainsKey('PrivacyPlan') -and $null -ne $Context['PrivacyPlan']) {
        Write-AutEvent -Stage 'S12' -Module 'Privacy' -Kind 'info' -Target 'privacy read-back' -Message 'S09 did not apply privacy settings in this run: nothing to read back' | Out-Null
    }
    if ($s09Ran -and $Context.ContainsKey('PrivacyPlan') -and $null -ne $Context['PrivacyPlan']) {
        foreach ($r in @($Context['PrivacyPlan'] | Where-Object { $_.Apply })) {
            Invoke-AutCheck @chk -Module 'Privacy' -Name ('privacy read-back ' + $r.Id) -Quiet -Block {
                $cur = Get-AutPrivacyCurrent -Entry $r.Entry
                if (-not (Test-AutPrivacyCompliant -Entry $r.Entry -Current $cur)) { Write-AutEvent -Stage 'S12' -Module 'Privacy' -Kind 'found' -Target $r.Id -After $cur -Message ($r.Id + ': not set after the run (S09 failed or something reverted it)') | Out-Null }
            } | Out-Null
        }
    }
    # DNS
    $dnsOk = $false
    try { $null = Resolve-DnsName -Name 'www.microsoft.com' -DnsOnly -QuickTimeout -ErrorAction Stop; $dnsOk = $true } catch { $dnsOk = $false }
    Write-AutEvent -Stage 'S12' -Module 'Dns' -Kind $(if ($dnsOk) { 'info' } else { 'found' }) -Target 'DNS' -Message ($(if ($dnsOk) { 'name resolution works' } else { 'name resolution FAILED after the run' })) | Out-Null
    # What's still offered (counts only).
    $wg = $null
    if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Tooling')) { $wg = $Context.Preflight.Tooling.winget_path }
    if (-not [string]::IsNullOrEmpty($wg) -and $net.Online) {
        Invoke-AutCheck @chk -Module 'Winget' -Name 'winget upgrades after the run' -Block {
            $l = Get-AutWingetUpgrades -ToolRoot $Context.ToolRoot -WingetPath $wg -ArtifactDir $art
            Write-AutEvent -Stage 'S12' -Module 'Winget' -Kind 'info' -Target 'winget upgrades' -ExitCode $l.ExitCode -Evidence $l.Evidence -Message ($(if ($l.Ok) { '' + @($l.Packages).Count + ' upgrade(s) still listed after the run' } else { 'listing failed: ' + $l.Error })) | Out-Null
        } | Out-Null
        Invoke-AutCheck @chk -Module 'Winget' -Name 'winget export after the run' -Block {
            # After an S04 abort the snapshot folder doesn't exist yet.
            $snapDir = Join-Path $Context.RunFolder 'snapshot'
            if (-not (Test-Path -LiteralPath $snapDir)) { New-Item -ItemType Directory -Path $snapDir -Force | Out-Null }
            $p = Join-Path $Context.RunFolder 'snapshot\apps_after.json'
            $r = Invoke-AutWingetCall -WingetPath $wg -ArgumentList @('export', '-o', $p, '--include-versions', '--accept-source-agreements', '--disable-interactivity') -Name 'winget-export-after' -TimeoutSec 600 -ArtifactDir $art   # retries 0x80071130 once
            $msg = 'winget export after the run: exit ' + $r.ExitCodeHex
            if ($r.ExitCode -ne 0) {
                # winget can fail with 0x80071130 "Fast Cache data not found" while the
                # Store updates App Installer. Same fallback as S04 (uninstall registry),
                # so before/after still compare.
                $p = Join-Path $Context.RunFolder 'snapshot\apps_after_registry.json'
                $arp = @(Get-AutArpEntries)
                [IO.File]::WriteAllText($p, (ConvertTo-Json -InputObject $arp -Depth 3), (New-Object Text.UTF8Encoding($false)))
                $msg = $msg + '; ' + $arp.Count + ' installed program(s) saved from the uninstall registry instead'
            }
            Write-AutEvent -Stage 'S12' -Module 'Winget' -Kind 'info' -Target 'apps_after.json' -ExitCode $r.ExitCode -Evidence $p -Message $msg | Out-Null
        } | Out-Null
    }
    if ($net.Online) {
        $mu = $false; try { $mu = Test-AutMicrosoftUpdateRegistered } catch { $mu = $false }
        # One search with a time limit, split by type, same as S03 (the two separate
        # searches here had no limit and took 400 + 49 s on the VM).
        $wuT = [int](Get-AutToolTimeout -Config $Context.Config -Tool 'wu_search')
        $ts = Invoke-AutTimedBlock -Name 'Windows Update search after the run' -TimeoutSec $wuT -ArgumentList @($Context.ToolRoot, [bool]$mu) -Block {
            param($toolRoot, $useMu)
            Import-Module (Join-Path $toolRoot 'src\Modules\WindowsUpdate.psm1') -Force -DisableNameChecking
            $r = Search-AutUpdates -Type All -MicrosoftUpdate:$useMu
            [pscustomobject]@{ Ok = $r.Ok; Records = @($r.Records); Error = $r.Error }
        }
        $all = @($ts.Output | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Records'] }) | Select-Object -Last 1
        if ($null -eq $all) { $all = [pscustomobject]@{ Ok = $false; Records = @(); Error = $(if ($ts.TimedOut) { $ts.Error } else { 'search returned nothing: ' + $ts.Error }) } }
        foreach ($t in 'Software', 'Driver') {
            Invoke-AutCheck @chk -Module 'WindowsUpdate' -Name ('Windows Update ' + $t + ' search after the run') -Block {
                $want = $(if ($t -eq 'Driver') { 2 } else { 1 })
                $s = [pscustomobject]@{ Ok = $all.Ok; Error = $all.Error; Records = @($all.Records | Where-Object { $null -ne $_ -and [int]$_.Type -eq $want }) }
                $left = @($s.Records | Where-Object { (Get-AutUpdateDecision -Record $_).Include })
                Write-AutEvent -Stage 'S12' -Module 'WindowsUpdate' -Kind 'info' -Target ('Windows Update ' + $t) -Message ($(if ($s.Ok) { '' + $left.Count + ' included update(s) still offered' } else { 'search failed: ' + $s.Error })) | Out-Null
            } | Out-Null
        }
    }
    # After-numbers.
    Invoke-AutCheck @chk -Module 'Verify' -Name 'measurements (after)' -Block {
        $ev30 = Get-AutErrorEventSummary -Days $days   # same window as S03's before-numbers
        $meas = Get-AutMeasurements -ErrorGroups @($ev30.Groups) -DeviceProblems @($dev | Where-Object { $_.Severity -eq 'Problem' }).Count -FailedServices @($svc.Reported).Count
        $Context['MeasurementsAfter'] = $meas
        Write-AutEvent -Stage 'S12' -Module 'Verify' -Kind 'found' -Target 'measurements (after)' -Before $Context.MeasurementsBefore -After $meas -Message 'after-measurements recorded (deltas in the summary)' | Out-Null
    } | Out-Null
}

Export-ModuleMember -Function Invoke-Stage
