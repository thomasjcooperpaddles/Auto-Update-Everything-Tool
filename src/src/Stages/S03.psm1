# S03.psm1 - diagnose, read only. Builds Context.Findings and Context.FixPlan; in
# -Audit the run then goes straight to S15. Every section runs in Invoke-AutCheck, so
# one failure logs and the rest still runs.

Set-StrictMode -Version 2.0

function Invoke-AutUpdateListing {
    # Read only: what winget would upgrade (split by the S10 plan) + a WU search.
    param([hashtable]$Context, [string]$ArtifactDir)
    # After a restart S10 searches for itself, and this was reported before the restart.
    if ($null -ne $Context['ResumeFrom']) { Write-AutEvent -Stage 'S03' -Module 'WindowsUpdate' -Kind 'info' -Target 'update listing' -Message 'resumed run: the read-only update listing was reported before the restart (S10 searches for itself)' | Out-Null; return }
    $wg = $null
    if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Tooling')) { $wg = $Context.Preflight.Tooling.winget_path }
    if ($null -ne (Get-Command -Name Get-AutWingetUpgrades -ErrorAction SilentlyContinue) -and -not [string]::IsNullOrEmpty($wg) -and -not $Context.Offline) {   # presence test
        Invoke-AutCheck -Stage 'S03' -Module 'Winget' -Name 'winget upgrade listing' -Context $Context -Block {
            $l = Get-AutWingetUpgrades -ToolRoot $Context.ToolRoot -WingetPath $wg -ArtifactDir $ArtifactDir
            $pins = Get-AutPins -ToolRoot $Context.ToolRoot
            $plan = Get-AutWingetPlan -Packages @($l.Packages) -Pins @($pins.pins)
            $Context.WingetPlan = $plan
            Write-AutEvent -Stage 'S03' -Module 'Winget' -Kind 'found' -Target 'winget upgrades' -Method $l.Method -ExitCode $l.ExitCode -Evidence $l.Evidence -After ([ordered]@{ would_upgrade = @($plan.Upgrade); pinned = @($plan.Pinned); unknown_version = @($plan.Unknown); explicit_only = @($plan.Explicit); truncated = @($plan.Truncated) }) -Message ('winget: ' + @($plan.Upgrade).Count + ' would upgrade, ' + @($plan.Pinned).Count + ' pinned, ' + @($plan.Unknown).Count + ' unknown version (Patch My PC), ' + @($plan.Explicit).Count + ' explicit-only' + $(if (-not $l.Ok) { '; listing failed: ' + $l.Error } else { '' })) | Out-Null
        } | Out-Null
    }
    if ($null -ne (Get-Command -Name Search-AutUpdates -ErrorAction SilentlyContinue) -and -not $Context.Offline) {   # presence test
        $mu = $false; try { $mu = Test-AutMicrosoftUpdateRegistered } catch { $mu = $false }   # read only: registering is S10's (write) job
        # One search for software AND drivers (used to be two), in a background job
        # with a time limit - the WUA COM search has none of its own and can hang.
        $wuT = [int](Get-AutToolTimeout -Config $Context.Config -Tool 'wu_search')
        $ts = Invoke-AutTimedBlock -Name 'Windows Update search' -TimeoutSec $wuT -ArgumentList @($Context.ToolRoot, [bool]$mu) -Block {
            param($toolRoot, $useMu)
            Import-Module (Join-Path $toolRoot 'src\Modules\WindowsUpdate.psm1') -Force -DisableNameChecking
            $r = Search-AutUpdates -Type All -MicrosoftUpdate:$useMu
            [pscustomobject]@{ Ok = $r.Ok; Records = @($r.Records); Error = $r.Error; DurationMs = $r.DurationMs }
        }
        $s = @($ts.Output | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Records'] }) | Select-Object -Last 1
        if ($null -eq $s) { $s = [pscustomobject]@{ Ok = $false; Records = @(); Error = $(if ($ts.TimedOut) { $ts.Error } else { 'search returned nothing: ' + $ts.Error }); DurationMs = [int64]($ts.Seconds * 1000) } }
        foreach ($t in 'Software', 'Driver') {
            Invoke-AutCheck -Stage 'S03' -Module 'WindowsUpdate' -Name ('Windows Update ' + $t + ' listing') -Context $Context -Block {
                $want = $(if ($t -eq 'Driver') { 2 } else { 1 })
                $dec = @($s.Records | Where-Object { $null -ne $_ -and [int]$_.Type -eq $want } | ForEach-Object { $d = Get-AutUpdateDecision -Record $_; [ordered]@{ title = $_.Title; include = $d.Include; reason = $d.Reason; categories = @($_.Categories); driver_class = $_.DriverClass } })
                Write-AutEvent -Stage 'S03' -Module 'WindowsUpdate' -Kind 'found' -Target ('Windows Update ' + $t) -Method 'WUA search IsInstalled=0 and IsHidden=0 (one search, split by Type)' -DurationMs $s.DurationMs -After $dec -Message ($(if ($s.Ok) { '' + @($dec | Where-Object { $_.include }).Count + ' would install, ' + @($dec | Where-Object { -not $_.include }).Count + ' excluded' } else { 'search failed: ' + $s.Error })) | Out-Null
            } | Out-Null
        }
    }
}

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $days = [int]$Context.Config.event_window_days
    $art = Join-Path $Context.RunFolder 'artifacts'
    $chk = @{ Stage = 'S03'; Context = $Context }
    # The long integrity scan starts first in the background; everything below runs while it works.
    if ($null -ne (Get-Command -Name Start-AutIntegrityPhase -ErrorAction SilentlyContinue)) {   # presence test
        Invoke-AutCheck @chk -Module 'Integrity' -Name 'integrity scan start' -Block { Start-AutIntegrityPhase -Context $Context } | Out-Null
    }

    # Error events
    $ev = Invoke-AutCheck @chk -Module 'Diagnose' -Name 'error event summary' -Default ([pscustomobject]@{ Groups = @(); Errors = @() }) -Block {
        $e = Get-AutErrorEventSummary -Days $days
        Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'found' -Target 'event logs' -Method ('Get-WinEvent System+Application Level 1,2, ' + $days + ' days') -After @($e.Groups | Select-Object -First 40) -Message ('' + @($e.Groups).Count + ' provider/id groups; top 40 in "after"') | Out-Null
        foreach ($x in $e.Errors) { Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'error' -Target 'Get-WinEvent' -Message $x | Out-Null }
        $e
    }

    # Reliability records
    Invoke-AutCheck @chk -Module 'Diagnose' -Name 'reliability records' -Block {
        $rel = Get-AutReliabilitySummary -Days $days -TimeoutSec (Get-AutToolTimeout -Config $Context.Config -Tool 'reliability')
        Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'found' -Target 'Win32_ReliabilityRecords' -DurationMs $rel.DurationMs -After $rel -Message ($(if ($rel.Ok) { '' + $rel.Rows + ' reliability records' } else { 'reliability records unavailable: ' + $rel.Error })) | Out-Null
    } | Out-Null

    # Devices
    $dev = @(Invoke-AutCheck @chk -Module 'Diagnose' -Name 'device problems' -Default @() -Block {
        $d = @(Get-AutDeviceProblems)
        Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'found' -Target 'Device Manager' -Method 'Win32_PnPEntity ConfigManagerErrorCode (45 phantom excluded)' -After $d -Message ('' + @($d | Where-Object { $_.Severity -eq 'Problem' }).Count + ' device problem(s), ' + @($d | Where-Object { $_.Severity -eq 'Info' }).Count + ' disabled') | Out-Null
        , $d
    } | Where-Object { $null -ne $_ })

    # Windows Update history
    $wu = Invoke-AutCheck @chk -Module 'Diagnose' -Name 'Windows Update history' -Default ([pscustomobject]@{ Ok = $false; Total = 0; Entries = @(); Error = 'check failed' }) -Block {
        $w = Get-AutWuHistory -Days $days
        $wf = @($w.Entries | Where-Object { $_.ResultCode -ge 4 })
        Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'found' -Target 'Windows Update history' -Method 'IUpdateSearcher.QueryHistory' -After ([ordered]@{ ok = $w.Ok; total = $w.Total; in_window = @($w.Entries).Count; failed = $wf; error = $w.Error }) -Message ('' + @($w.Entries).Count + ' entries in window, ' + $wf.Count + ' failed/aborted') | Out-Null
        $w
    }

    # Services
    $svc = Invoke-AutCheck @chk -Module 'Diagnose' -Name 'stopped services' -Default ([pscustomobject]@{ Reported = @(); Ignored = @(); UptimeMinutes = $null }) -Block {
        $s = Get-AutStoppedServices -ToolRoot $Context.ToolRoot
        Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'found' -Target 'services' -Method 'Win32_Service StartMode=Auto, State<>Running, minus ignore list/trigger/delayed' -After ([ordered]@{ reported = @($s.Reported); ignored = @($s.Ignored); uptime_min = $s.UptimeMinutes }) -Message ('' + @($s.Reported).Count + ' Auto service(s) not running, ' + @($s.Ignored).Count + ' legitimately stopped') | Out-Null
        $s
    }

    # Blue screens
    $bc = Invoke-AutCheck @chk -Module 'Diagnose' -Name 'bugchecks' -Default ([pscustomobject]@{ Events1001 = @(); KernelPower41 = @(); Dumps = @(); DumpDir = $null; DumpDirError = 'check failed'; CrashDumpEnabled = $null }) -Block {
        $b = Get-AutBugchecks -Days $days
        Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'found' -Target 'bugchecks' -After $b -Message ('event 1001: ' + @($b.Events1001).Count + ', Kernel-Power 41: ' + @($b.KernelPower41).Count + ', dumps: ' + @($b.Dumps).Count + $(if ($b.DumpDirError) { ' (dump folder: ' + $b.DumpDirError + ')' } else { '' })) | Out-Null
        $b
    }
    # Each analysed dump's faulting driver gets linked to its devices, so S10 updates
    # those drivers first.
    $crashLinks = New-Object System.Collections.ArrayList
    $drvCache = @{}   # read once; a hashtable so the check's child scope can fill it
    foreach ($d in @($bc.Dumps)) {
        Invoke-AutCheck -Stage 'S03' -Module 'BugCheck' -Name ('dump analysis ' + $d.Path) -Context $Context -Block {
            $a = Invoke-AutDumpAnalysis -ToolRoot $Context.ToolRoot -DumpPath $d.Path -ArtifactDir $art -TimeoutSec (Get-AutToolTimeout -Config $Context.Config -Tool 'cdb')
            Write-AutEvent -Stage 'S03' -Module 'BugCheck' -Kind 'found' -Target $d.Path -Evidence $a.Evidence -After $a -Message ($(if ($a.Ran) { 'dump analysed' } else { $a.Reason })) | Out-Null
            if ($a.Ran -and $null -ne $a.Fields) {
                $fn = @(Get-AutPropertyNames $a.Fields)
                $img = $(if ($fn -contains 'IMAGE_NAME') { [string]$a.Fields.IMAGE_NAME } elseif ($fn -contains 'MODULE_NAME') { [string]$a.Fields.MODULE_NAME } else { $null })
                if (-not [string]::IsNullOrEmpty($img)) {
                    if (-not $drvCache.ContainsKey('in')) { $drvCache['in'] = Get-AutBugcheckDriverInputs }
                    $drvIn = $drvCache['in']
                    $link = Resolve-AutBugcheckDriver -Image $img -SystemDrivers @($drvIn.SystemDrivers) -PnpEntities @($drvIn.PnpEntities)
                    if ($null -eq $link) {
                        Write-AutEvent -Stage 'S03' -Module 'BugCheck' -Kind 'found' -Target $img -Message ('blue screen in ' + $img + ': not a loaded kernel driver (no device to update; report only)') | Out-Null
                    } else {
                        [void]$crashLinks.Add($link)
                        Write-AutEvent -Stage 'S03' -Module 'BugCheck' -Kind 'found' -Target $img -After $link -Message ('blue screen in ' + $img + ' -> driver service ' + $link.Service + ', ' + @($link.Devices).Count + ' device(s): ' + ((@($link.Devices) | ForEach-Object { $_.Name }) -join '; ') + ' (S10 updates their drivers first)') | Out-Null
                    }
                }
            }
        } | Out-Null
    }
    $Context['CrashDriverLinks'] = $crashLinks.ToArray()
    if ($Context.Mode -eq 'Auto' -and $crashLinks.Count -gt 0 -and $null -ne (Get-Command -Name Set-AutRunCarry -ErrorAction SilentlyContinue)) {   # presence test
        Set-AutRunCarry -Context $Context -Name 'CrashDriverLinks' -Value $crashLinks.ToArray()
    }

    # Before-measurements (scope 10.3).
    $meas = Invoke-AutCheck @chk -Module 'Diagnose' -Name 'measurements (before)' -Block {
        $m = Get-AutMeasurements -ErrorGroups @($ev.Groups) -DeviceProblems @($dev | Where-Object { $_.Severity -eq 'Problem' }).Count -FailedServices @($svc.Reported).Count
        Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'found' -Target 'measurements (before)' -After $m -Message ('boot time ' + $(if ($m.boot_time_available) { '' + $m.boot_time_ms + ' ms' } else { 'unavailable' }) + ', ' + $m.startup_entries + ' startup entries') | Out-Null
        $m
    }
    $Context.MeasurementsBefore = $meas

    # Start types of the update services ("debloat" tools disable wuauserv, BITS etc
    # and Windows Update then dies with 0x80070422).
    $disabledSvc = Invoke-AutCheck @chk -Module 'Diagnose' -Name 'update service start types' -Default @() -Block {
        $names = @(foreach ($r in @((Import-AutRules -ToolRoot $Context.ToolRoot).Rules)) { if ($r.detect.type -eq 'service_disabled') { @(Get-AutParam $r.detect.params 'names' @()) } })
        $all = @(Get-AutDisabledServices -Names $names)
        $dis = @($all | Where-Object { $_.StartMode -eq 'Disabled' })
        Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'found' -Target 'update service start types' -Method 'Win32_Service StartMode' -After ([ordered]@{ services = $all }) -Message ('' + $dis.Count + ' of ' + $all.Count + ' update-related service(s) Disabled' + $(if ($dis.Count -gt 0) { ': ' + (($dis | ForEach-Object { $_.Name }) -join ', ') } else { '' })) | Out-Null
        , @($dis)
    }

    # Findings for the rule engine.
    if ($null -eq $Context.Flags) { $Context.Flags = @{} }
    $healthRecords = @()
    if ($null -ne $Context.HealthEvents) { $healthRecords = @($Context.HealthEvents) }
    $unexpected = @($bc.KernelPower41).Count + @($ev.Groups | Where-Object { $_.Provider -eq 'EventLog' -and $_.Id -eq 6008 } | ForEach-Object { $_.Count } | Measure-Object -Sum).Sum
    $timeSync = Invoke-AutCheck @chk -Module 'Diagnose' -Name 'time sync settings' -Default $null -Block {
        $t = Get-AutTimeConfig
        $why = @(Get-AutTimeSyncProblems -TimeSync $t)
        Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'found' -Target 'time sync' -Method 'W32Time service + HKLM\SYSTEM\CurrentControlSet\Services\W32Time' -After $t -Message $(if ($why.Count -gt 0) { 'time sync broken: ' + ($why -join '; ') } else { 'time sync set up (Type ' + $t.Type + ', ' + $t.NtpServer + ', W32Time ' + $t.StartType + ')' }) | Out-Null
        $t
    }
    $Context.Findings = @{
        Services = @($svc.Reported); DisabledServices = @($disabledSvc | Where-Object { $_ }); Devices = $dev; WuEntries = @($wu.Entries); Events = $healthRecords
        TimeSync = $timeSync
        ClockOffsetSec = $Context.ClockOffsetSec; Offline = $Context.Offline; LowSystemSpace = $Context.LowSystemSpace
        Bugchecks = (@($bc.Events1001).Count + @($bc.KernelPower41 | Where-Object { $_.BugcheckHex -and $_.BugcheckHex -ne '0x0' }).Count)
        UnexpectedShutdowns = [int]$unexpected; Flags = $Context.Flags
    }

    # Security audits (integrity, signatures, persistence, tamper). Each one inside is
    # isolated too; this outer check only catches setup failures.
    if ($null -ne (Get-Command -Name Invoke-AutSecurityAudits -ErrorAction SilentlyContinue)) {   # presence test
        Invoke-AutCheck @chk -Module 'SecurityAudits' -Name 'security audits' -Block { Invoke-AutSecurityAudits -Context $Context } | Out-Null
    }

    # What S10 would update (read only).
    Invoke-AutUpdateListing -Context $Context -ArtifactDir $art

    # Rule engine + guardrails -> Fix Plan.
    $Context.FixPlan = @()
    Invoke-AutCheck @chk -Module 'Rules' -Name 'rule engine / Fix Plan' -Block {
        $loaded = Import-AutRules -ToolRoot $Context.ToolRoot
        foreach ($x in $loaded.Errors) { Write-AutEvent -Stage 'S03' -Module 'Rules' -Kind 'error' -Target 'rules' -Message ('invalid rule dropped: ' + $x) | Out-Null }
        $matched = @(Invoke-AutRuleMatch -Rules $loaded.Rules -Findings $Context.Findings)
        # S12 compares against these. After a restart the FIRST leg's values (the real
        # before-state) come back from the run carry file.
        $Context['RuleMatchesBefore'] = $matched
        $Context['ErrorGroupsBefore'] = @($ev.Groups)
        if ($Context.Mode -eq 'Auto' -and $null -ne (Get-Command -Name Get-AutRunCarry -ErrorAction SilentlyContinue)) {   # presence test
            $cm = Get-AutRunCarry -Context $Context -Name 'RuleMatchesBefore'
            if ($null -ne $cm) { $Context['RuleMatchesBefore'] = @($cm); $Context['ErrorGroupsBefore'] = @(Get-AutRunCarryItems -Context $Context -Name 'ErrorGroupsBefore') }
            else { Set-AutRunCarry -Context $Context -Name 'RuleMatchesBefore' -Value $matched; Set-AutRunCarry -Context $Context -Name 'ErrorGroupsBefore' -Value @($ev.Groups) }
        }
        $pending = $false
        $acOk = $true
        if ($null -ne $Context.Preflight) {
            if ($Context.Preflight.Contains('PendingReboot')) { $pending = [bool]$Context.Preflight.PendingReboot.Pending }
            if ($Context.Preflight.Contains('Power') -and $Context.Preflight.Contains('Identity')) { $acOk = (-not $Context.Preflight.Identity.IsLaptop) -or ($Context.Preflight.Power.AcLine -eq 'Online') }
        }
        $state = @{ Mode = $Context.Mode; Offline = $Context.Offline; ReportOnly = $Context.ReportOnly; WriteBlocked = $Context.WriteBlocked; PendingReboot = $pending; AcPowerOk = $acOk; WuWorking = -not (@($matched | Where-Object { $_.RuleId -like 'wu-*' }).Count -gt 0) }
        $plan = @(Get-AutFixPlan -Rules $loaded.Rules -RuleMatches $matched -State $state -History @(Get-AutFixHistory -StateDir $Context.StateDir))
        $Context.FixPlan = $plan
        # Kept for S04: a PC that was offline only because of DNS gets its "online"
        # repairs back once DNS works.
        $Context['FixPlanState'] = $state; $Context['FixPlanMatches'] = $matched
        foreach ($e in $plan) {
            Write-AutEvent -Stage 'S03' -Module 'Rules' -Kind 'found' -Target $e.Instance -RuleId $e.RuleId -After $e -Message ($e.Title + ': ' + $e.Status) | Out-Null
        }
        Write-AutEvent -Stage 'S03' -Module 'Rules' -Kind 'info' -Target 'Fix Plan' -Message ('' + @($loaded.Rules).Count + ' rules loaded, ' + $matched.Count + ' matched, ' + @($plan | Where-Object { $_.WillRun }).Count + ' would run') | Out-Null
    } | Out-Null

    # Privacy plan (read only). S04 backs up the keys S09 will touch.
    if ($null -ne (Get-Command -Name Get-AutPrivacyPlan -ErrorAction SilentlyContinue) -and $null -ne $Context.Preflight -and $Context.Preflight.Contains('Identity')) {   # presence test
        Invoke-AutCheck @chk -Module 'Privacy' -Name 'privacy plan' -Block {
            $id = $Context.Preflight.Identity
            $pp = @(Get-AutPrivacyPlan -Entries @(Get-AutPrivacyEntries -ToolRoot $Context.ToolRoot) -EditionClass $id.EditionClass -Build ([int]$id.Build) -Ubr ([int]$id.Ubr) -Answers (Get-AutOperatorAnswers -ToolRoot $Context.ToolRoot) -IsLaptop ([bool]$id.IsLaptop))
            $Context['PrivacyPlan'] = $pp
            $keys = New-Object System.Collections.ArrayList
            if ($Context.ContainsKey('SnapshotRegistryKeys')) { foreach ($k in @($Context['SnapshotRegistryKeys'] | Where-Object { $_ })) { [void]$keys.Add($k) } }
            foreach ($r in @($pp | Where-Object { $_.Apply -and -not $_.Compliant -and [string]$_.Entry.kind -eq 'reg' })) {
                $k = ConvertTo-AutRegExePath -Hive $r.Entry.hive -Path $r.Entry.path
                if (-not $keys.Contains($k)) { [void]$keys.Add($k) }
            }
            $Context['SnapshotRegistryKeys'] = $keys.ToArray()
            $todo = @($pp | Where-Object { $_.Apply -and -not $_.Compliant })
            foreach ($r in $pp) {
                Write-AutEvent -Stage 'S03' -Module 'Privacy' -Kind 'found' -Target $r.Id -Before $r.Current -Message ($r.Id + ': ' + $r.Status + $(if ($r.Compliant) { ' (already set)' } elseif ($r.Apply) { ' (S09 will set it)' } else { '' })) | Out-Null
            }
            Write-AutEvent -Stage 'S03' -Module 'Privacy' -Kind 'info' -Target 'privacy plan' -Message ('' + $pp.Count + ' privacy settings checked; ' + $todo.Count + ' to apply in S09') | Out-Null
        } | Out-Null
    }

    $nf = 0
    if ($Context.ContainsKey('CheckFailures') -and $null -ne $Context['CheckFailures']) { $nf = @($Context['CheckFailures']).Count }
    if ($nf -gt 0) { Write-AutEvent -Stage 'S03' -Module 'Diagnose' -Kind 'info' -Target 'check failures' -After @($Context['CheckFailures']) -Message ('' + $nf + ' check(s) failed and were skipped; every other check ran') | Out-Null }
}

Export-ModuleMember -Function Invoke-Stage
