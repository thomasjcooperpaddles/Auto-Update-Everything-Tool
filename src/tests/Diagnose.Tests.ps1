# Diagnose.psm1 / Rules.psm1 / S03 tests. Real values from the G16 probe
# (2026-11-26) where available; documented formats otherwise. Read-only.
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Diagnose.psm1') -Force -DisableNameChecking
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Repair.psm1') -Force -DisableNameChecking

# --- rules ------------------------------------------------------------------------
Invoke-AutTest 'P8 rules: every rule in rules\ validates against the schema' {
    $l = Import-AutRules -ToolRoot $global:AutTestRoot
    Assert-Equal 0 @($l.Errors).Count ($l.Errors -join ' | ')
    Assert-True (@($l.Rules).Count -ge 18) ('rules loaded: ' + @($l.Rules).Count)
}
Invoke-AutTest 'P8 rules: validator rejects an auto rule without a fixer and unknown types' {
    $schema = Get-AutRuleSchema -ToolRoot $global:AutTestRoot
    $bad = '{"id":"x","title":"x","layer":"services","tier":"auto","detect":{"type":"nope","params":{}},"preconditions":[],"touches":[],"fix":{"type":"none","params":{}},"verify":{"type":"none","params":{}},"revert":{"type":"none"},"sources":["s"]}' | ConvertFrom-Json
    $e = @(Test-AutRuleValid -Rule $bad -Schema $schema)
    Assert-True (@($e | Where-Object { $_ -match 'unknown detector' }).Count -eq 1) ($e -join ' | ')
    Assert-True (@($e | Where-Object { $_ -match 'auto tier needs a fixer' }).Count -eq 1) ($e -join ' | ')
}

function New-AutTestRule($Id, $Tier, $Touches, $Layer = 'services', $Pre = @()) {
    return ('{"id":"' + $Id + '","title":"' + $Id + '","layer":"' + $Layer + '","tier":"' + $Tier + '","detect":{"type":"flag","params":{"flag":"' + $Id + '"}},"preconditions":' + (ConvertTo-Json -InputObject @($Pre) -Compress) + ',"touches":' + (ConvertTo-Json -InputObject @($Touches) -Compress) + ',"fix":{"type":"service_start","params":{}},"verify":{"type":"service_running","params":{}},"revert":{"type":"none"},"sources":["t"]}') | ConvertFrom-Json
}
$baseState = @{ Mode = 'Auto'; Offline = $false; ReportOnly = $false; WriteBlocked = $false; PendingReboot = $false; AcPowerOk = $true; WuWorking = $true }

Invoke-AutTest 'P8 A8.2 guardrail 2: two faults touching one component -> both report-only' {
    $r = @((New-AutTestRule 'a' 'auto' @('services')), (New-AutTestRule 'b' 'auto' @('services')))
    $m = @([pscustomobject]@{ RuleId = 'a'; Instance = 'i'; Detail = '' }, [pscustomobject]@{ RuleId = 'b'; Instance = 'j'; Detail = '' })
    $p = @(Get-AutFixPlan -Rules $r -RuleMatches $m -State $baseState)
    Assert-Equal 2 $p.Count
    foreach ($e in $p) { Assert-True (-not $e.WillRun) ($e.RuleId + ' would run'); Assert-True ($e.Status -match '^overlap') $e.Status }
}
Invoke-AutTest 'P8 A8.2 guardrail 6: a fault fixed in an earlier run is RECURRING' {
    $r = @(New-AutTestRule 'a' 'auto' @('x'))
    $m = @([pscustomobject]@{ RuleId = 'a'; Instance = 'i'; Detail = '' })
    $p = @(Get-AutFixPlan -Rules $r -RuleMatches $m -State $baseState -History @([pscustomobject]@{ rule_id = 'a'; instance = 'i'; result = 'fixed' }))
    Assert-True (-not $p[0].WillRun) 'recurring fault would run'
    Assert-True ($p[0].Status -match '^RECURRING') $p[0].Status
}
Invoke-AutTest 'P8 A8.2 guardrail 7: two failures trip the kill switch' {
    Assert-True (-not (Test-AutKillSwitch -Failures 1 -Limit 2)) 'tripped at 1'
    Assert-True (Test-AutKillSwitch -Failures 2 -Limit 2) 'not tripped at 2'
}
Invoke-AutTest 'P8 guardrail 1/8: preconditions and report tier' {
    $r = @((New-AutTestRule 'a' 'auto' @('x') 'services' @('online')), (New-AutTestRule 'b' 'report' @('y')))
    $r[1].fix.type = 'none'
    $m = @([pscustomobject]@{ RuleId = 'a'; Instance = 'i'; Detail = '' }, [pscustomobject]@{ RuleId = 'b'; Instance = 'j'; Detail = '' })
    $st = $baseState.Clone(); $st.Offline = $true
    $p = @(Get-AutFixPlan -Rules $r -RuleMatches $m -State $st)
    Assert-True ((@($p | Where-Object { $_.RuleId -eq 'a' })[0].Status) -match 'precondition online') 'precondition not applied'
    Assert-True ((@($p | Where-Object { $_.RuleId -eq 'b' })[0].Status) -match 'report only') 'report tier ran'
}
Invoke-AutTest 'P8 guardrail 3: plan is ordered bottom-up by layer' {
    $r = @((New-AutTestRule 'net' 'auto' @('n') 'network'), (New-AutTestRule 'os' 'auto' @('o') 'os_integrity'), (New-AutTestRule 'hw' 'report' @('h') 'hardware'))
    $r[2].fix.type = 'none'
    $m = @('net', 'os', 'hw' | ForEach-Object { [pscustomobject]@{ RuleId = $_; Instance = $_; Detail = '' } })
    $p = @(Get-AutFixPlan -Rules $r -RuleMatches $m -State $baseState)
    Assert-Equal 'hw' $p[0].RuleId; Assert-Equal 'os' $p[1].RuleId; Assert-Equal 'net' $p[2].RuleId
}
Invoke-AutTest 'P8 guardrail 3 [OP 2026-12-04]: time first, then DNS, then bottom-up' {
    $r = @((New-AutTestRule 'os' 'auto' @('o') 'os_integrity'), (New-AutTestRule 'dns' 'auto' @('d') 'dns'), (New-AutTestRule 'time' 'auto' @('t') 'time'), (New-AutTestRule 'hw' 'report' @('h') 'hardware'))
    $r[3].fix.type = 'none'
    $m = @('os', 'dns', 'time', 'hw' | ForEach-Object { [pscustomobject]@{ RuleId = $_; Instance = $_; Detail = '' } })
    $p = @(Get-AutFixPlan -Rules $r -RuleMatches $m -State $baseState)
    Assert-Equal 'time' $p[0].RuleId; Assert-Equal 'dns' $p[1].RuleId; Assert-Equal 'hw' $p[2].RuleId; Assert-Equal 'os' $p[3].RuleId
    $l = Import-AutRules -ToolRoot $global:AutTestRoot
    $byId = @{}; foreach ($x in $l.Rules) { $byId[$x.id] = $x }
    Assert-Equal 'time' $byId['net-clock-offset'].layer; Assert-Equal 'time' $byId['time-sync-broken'].layer; Assert-Equal 'dns' $byId['net-offline-dns'].layer
    Assert-True (@($byId['svc-update-disabled'].detect.params.names) -notcontains 'W32Time') 'W32Time belongs to the time rule now'
}
Invoke-AutTest 'P12 time sync [2026-12-04]: detector, merge with the clock rule, repair plan (IP servers, 15 h limit, domain)' {
    Assert-Equal 0 @(Get-AutTimeSyncProblems -TimeSync ([pscustomobject]@{ StartType = 'Manual'; Type = 'NTP'; NtpServer = 'time.windows.com,0x9' })).Count
    Assert-Equal 1 @(Get-AutTimeSyncProblems -TimeSync ([pscustomobject]@{ StartType = 'Disabled'; Type = 'NTP'; NtpServer = 'time.windows.com,0x9' })).Count
    Assert-Equal 1 @(Get-AutTimeSyncProblems -TimeSync ([pscustomobject]@{ StartType = 'Manual'; Type = 'NoSync'; NtpServer = 'time.windows.com,0x9' })).Count
    Assert-Equal 1 @(Get-AutTimeSyncProblems -TimeSync ([pscustomobject]@{ StartType = 'Manual'; Type = 'NTP'; NtpServer = ' ' })).Count
    Assert-Equal 0 @(Get-AutTimeSyncProblems -TimeSync $null).Count
    $l = Import-AutRules -ToolRoot $global:AutTestRoot
    $f = @{ TimeSync = [pscustomobject]@{ StartType = 'Disabled'; Type = 'NoSync'; NtpServer = '' }; ClockOffsetSec = 10800; Services = @(); WuEntries = @(); Events = @(); Flags = @{} }
    $m = @(Invoke-AutRuleMatch -Rules $l.Rules -Findings $f)
    Assert-True (@($m | Where-Object { $_.RuleId -eq 'time-sync-broken' }).Count -eq 1) 'time-sync-broken matched'
    $p = @(Get-AutFixPlan -Rules $l.Rules -RuleMatches $m -State $baseState)
    $t = @($p | Where-Object { $_.Layer -eq 'time' })
    Assert-Equal 2 $t.Count; Assert-Equal 1 @($t | Where-Object { $_.WillRun }).Count 'one time repair (the other is covered)'
    Assert-Equal 'time' $p[0].Layer 'time is first in the plan'
    $sv = @('129.6.15.28', '129.6.15.29', 'time.windows.com')
    $tp = Get-AutTimeRepairPlan -TimeSync ([pscustomobject]@{ Type = 'NoSync'; NtpServer = ''; MaxPos = $null; MaxNeg = $null }) -OffsetSec 10800 -Servers $sv
    Assert-True $tp.SetPeers 'peers set'; Assert-Equal '129.6.15.28,0x9 129.6.15.29,0x9 time.windows.com,0x9' $tp.PeerList
    Assert-True (-not $tp.WidenLimits) '3 h is inside the 15 h limit'
    Assert-True (Get-AutTimeRepairPlan -TimeSync ([pscustomobject]@{ Type = 'NTP'; NtpServer = 'x'; MaxPos = $null; MaxNeg = $null }) -OffsetSec 172800 -Servers $sv).WidenLimits '2 days: widen'
    Assert-True (Get-AutTimeRepairPlan -TimeSync ([pscustomobject]@{ Type = 'NTP'; NtpServer = 'x'; MaxPos = [uint32]3600; MaxNeg = [uint32]3600 }) -OffsetSec 7200 -Servers $sv).WidenLimits 'custom 1 h limit'
    Assert-True (Get-AutTimeRepairPlan -TimeSync $null -OffsetSec $null -Servers $sv).WidenLimits 'unknown offset: widen (temporary)'
    $same = Get-AutTimeRepairPlan -TimeSync ([pscustomobject]@{ Type = 'NTP'; NtpServer = '129.6.15.28,0x9 129.6.15.29,0x9 time.windows.com,0x9' }) -OffsetSec 120 -Servers $sv
    Assert-True (-not $same.SetPeers) 'already set: unchanged'
    Assert-True (-not (Get-AutTimeRepairPlan -TimeSync ([pscustomobject]@{ Type = 'NT5DS'; NtpServer = '' }) -OffsetSec 120 -Servers $sv -DomainJoined $true).SetPeers) 'domain: never replaced'
    Assert-Equal 'manual' (ConvertTo-AutSyncFromFlags -Type 'NTP'); Assert-Equal 'no' (ConvertTo-AutSyncFromFlags -Type 'NoSync'); Assert-Equal 'domhier' (ConvertTo-AutSyncFromFlags -Type 'NT5DS')
}
Invoke-AutTest 'P12 time/DNS first [OP 2026-12-04]: S04 runs the foundation step after the snapshot; S08/S09 skip what it did; config lists' {
    $s4 = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S04.psm1'))
    Assert-True ($s4.IndexOf('Invoke-AutFoundationRepairs') -gt $s4.IndexOf('$Context.SnapshotOk = $true')) 'after the snapshot only'
    $rp = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\Repair.psm1'))
    $i = $rp.IndexOf('function Invoke-AutFoundationRepairs'); $body = $rp.Substring($i)
    Assert-True ($body.IndexOf("Layer -eq 'time'") -lt $body.IndexOf('Invoke-AutDnsRepair')) 'time before DNS'
    Assert-True ($body.IndexOf('Invoke-AutDnsRepair') -lt $body.IndexOf('foreach ($e in $retry)')) 'time retried after DNS'
    Assert-True ([IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S08.psm1')) -match '\$done -contains') 'S08 skips foundation entries'
    Assert-True ([IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S09.psm1')) -match "notcontains 'dns'") 'S09 dead-DNS fallback only'
    $cfg = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'config\settings.json')) | ConvertFrom-Json
    Assert-Equal '129.6.15.28' @(Get-AutTimeServers -Config $cfg)[0] 'IP first (operator: use the actual IP)'
    Assert-True (@(Get-AutTimeServers -Config $cfg) -contains 'time.windows.com') 'time.windows.com kept'
    Assert-Equal '129.6.15.28' @(Get-AutTimeServers -Config $null)[0] 'default without settings'
}
Invoke-AutTest 'P12 offline only because of DNS [2026-12-04]: repairs that waited for "online" are switched on after the DNS repair' {
    $r = @((New-AutTestRule 'needsnet' 'auto' @('x') 'drivers' @('online')), (New-AutTestRule 'other' 'auto' @('y') 'drivers' @('no_pending_reboot')))
    $m = @([pscustomobject]@{ RuleId = 'needsnet'; Instance = 'i'; Detail = '' }, [pscustomobject]@{ RuleId = 'other'; Instance = 'j'; Detail = '' })
    $off = $baseState.Clone(); $off.Offline = $true; $off.PendingReboot = $true
    $p = @(Get-AutFixPlan -Rules $r -RuleMatches $m -State $off)
    Assert-True (-not ($p | Where-Object { $_.RuleId -eq 'needsnet' }).WillRun) 'skipped while offline'
    $on = $off.Clone(); $on.Offline = $false
    $n = Update-AutPlanOnline -Plan $p -Replanned @(Get-AutFixPlan -Rules $r -RuleMatches $m -State $on)
    Assert-Equal 1 $n
    Assert-True ($p | Where-Object { $_.RuleId -eq 'needsnet' }).WillRun 'switched on'
    Assert-True (-not ($p | Where-Object { $_.RuleId -eq 'other' }).WillRun) 'a different precondition stays skipped'
}
Invoke-AutTest 'P12 time live (read only): W32Time settings read without errors' {
    $t = Get-AutTimeConfig
    Assert-True ($null -ne $t -and $t.StartType) 'start type read'
}
Invoke-AutTest 'P8 audit mode: passing rules say "would run"' {
    $r = @(New-AutTestRule 'a' 'auto' @('x'))
    $st = $baseState.Clone(); $st.Mode = 'Audit'
    $p = @(Get-AutFixPlan -Rules $r -RuleMatches @([pscustomobject]@{ RuleId = 'a'; Instance = 'i'; Detail = '' }) -State $st)
    Assert-True ($p[0].Status -match 'would run') $p[0].Status
}
Invoke-AutTest 'P8 matching: device {pnp} touches keep different devices apart' {
    $l = Import-AutRules -ToolRoot $global:AutTestRoot
    $f = @{ Devices = @(
        [pscustomobject]@{ Name = 'A'; Code = 10; CodeName = 'FAILED_START'; Severity = 'Problem'; PnpDeviceId = 'PCI\A' },
        [pscustomobject]@{ Name = 'B'; Code = 28; CodeName = 'FAILED_INSTALL'; Severity = 'Problem'; PnpDeviceId = 'PCI\B' },
        [pscustomobject]@{ Name = 'C'; Code = 52; CodeName = 'UNSIGNED_DRIVER'; Severity = 'Problem'; PnpDeviceId = 'PCI\C' }); Services = @(); WuEntries = @(); Events = @(); Flags = @{} }
    $m = @(Invoke-AutRuleMatch -Rules $l.Rules -Findings $f)
    Assert-True (@($m | Where-Object { $_.RuleId -eq 'dev-failed-start' }).Count -eq 1) 'code 10 not matched'
    Assert-True (@($m | Where-Object { $_.RuleId -eq 'dev-other-problem' -and $_.Instance -eq 'PCI\C' }).Count -eq 1) 'code 52 not matched by the catch-all'
    Assert-True (@($m | Where-Object { $_.RuleId -eq 'dev-other-problem' -and $_.Instance -eq 'PCI\A' }).Count -eq 0) 'catch-all double-matched code 10'
    $p = @(Get-AutFixPlan -Rules $l.Rules -RuleMatches $m -State $baseState)
    Assert-True (@($p | Where-Object { $_.Status -match '^overlap' }).Count -eq 0) 'separate devices overlapped'
}
Invoke-AutTest 'P8 matching: WU HResult families from REAL G16 failures' {
    $l = Import-AutRules -ToolRoot $global:AutTestRoot
    $wu = @('0x8024000B', '0x80240016', '0x80240034', '0x80240017') | ForEach-Object { [pscustomobject]@{ ResultCode = 4; HResultHex = $_; Family = (Get-AutHResultFamily -HResult ([uint32]([int64]('0x' + $_.Substring(2))))) } }
    Assert-True (@($wu | Where-Object { $_.Family -ne 'general' }).Count -eq 0) ('families: ' + (($wu | ForEach-Object Family) -join ','))
    $m = @(Invoke-AutRuleMatch -Rules $l.Rules -Findings @{ WuEntries = $wu; Services = @(); Devices = @(); Events = @(); Flags = @{} })
    Assert-Equal 0 @($m | Where-Object { $_.RuleId -like 'wu-*' }).Count 'general-family Defender failures must not trigger a WU reset'
}
Invoke-AutTest 'P8 matching (VM broken-1): Disabled update services match svc-update-disabled, one entry each, no overlap' {
    $l = Import-AutRules -ToolRoot $global:AutTestRoot
    $f = @{ DisabledServices = @(
        [pscustomobject]@{ Name = 'wuauserv'; StartMode = 'Disabled'; State = 'Stopped' },
        [pscustomobject]@{ Name = 'BITS'; StartMode = 'Disabled'; State = 'Stopped' },
        [pscustomobject]@{ Name = 'SomeOtherSvc'; StartMode = 'Disabled'; State = 'Stopped' }); Services = @(); Devices = @(); WuEntries = @(); Events = @(); Flags = @{} }
    $m = @(Invoke-AutRuleMatch -Rules $l.Rules -Findings $f | Where-Object { $_.RuleId -eq 'svc-update-disabled' })
    Assert-Equal 2 $m.Count 'wuauserv + BITS expected, SomeOtherSvc not named by the rule'
    $p = @(Get-AutFixPlan -Rules $l.Rules -RuleMatches $m -State $baseState)
    Assert-True (@($p | Where-Object { $_.Status -match '^overlap' }).Count -eq 0) ('overlap: ' + (($p | ForEach-Object Status) -join '; '))
    # No findings key (an older S03) = no match, no throw.
    Assert-Equal 0 @(Invoke-AutRuleMatch -Rules $l.Rules -Findings @{ Services = @(); Devices = @(); WuEntries = @(); Events = @(); Flags = @{} } | Where-Object { $_.RuleId -eq 'svc-update-disabled' }).Count
}
Invoke-AutTest 'P12 (VM broken-1): every service the rule names has a known default start type' {
    $l = Import-AutRules -ToolRoot $global:AutTestRoot
    $r = @($l.Rules | Where-Object { $_.id -eq 'svc-update-disabled' })[0]
    foreach ($n in @($r.detect.params.names)) { Assert-True ($null -ne (Get-AutServiceDefaultStart -Name $n)) ('no default for ' + $n) }
    Assert-Equal 'Manual' (Get-AutServiceDefaultStart -Name 'WUAUSERV') 'case-insensitive lookup'
    Assert-True ($null -eq (Get-AutServiceDefaultStart -Name 'Spooler')) 'unknown service must have no default'
}
Invoke-AutTest 'P8 HResult families: named codes' {
    Assert-Equal 'service-not-running' (Get-AutHResultFamily -HResult ([uint32]2147943458))
    Assert-Equal 'datastore' (Get-AutHResultFamily -HResult ([uint32]2149875713))
    Assert-Equal 'dns-or-proxy' (Get-AutHResultFamily -HResult ([uint32]2149859372))
    Assert-Equal 'success' (Get-AutHResultFamily -HResult ([uint32]0))
}

# --- services (real G16 names) ------------------------------------------------------
Invoke-AutTest 'P8 services: ignore list loads (28 Zabbix patterns) and matches real G16 names' {
    $ig = @(Get-AutServiceIgnoreList -ToolRoot $global:AutTestRoot)
    Assert-Equal 28 $ig.Count
    Assert-True ($null -ne (Test-AutServiceIgnored -Name 'edgeupdate' -IgnoreList $ig)) 'edgeupdate'
    Assert-True ($null -ne (Test-AutServiceIgnored -Name 'MapsBroker' -IgnoreList $ig -ExitCode 50)) 'MapsBroker'
    Assert-True ($null -ne (Test-AutServiceIgnored -Name 'CDPUserSvc_1a2b3' -IgnoreList $ig)) 'per-user suffix'
    Assert-True ($null -eq (Test-AutServiceIgnored -Name 'tvnserver' -IgnoreList $ig)) 'tvnserver must be reported'
    Assert-True ($null -ne (Test-AutServiceIgnored -Name 'BITS' -IgnoreList $ig -ExitCode 0)) 'BITS exit 0 ignored'
    Assert-True ($null -eq (Test-AutServiceIgnored -Name 'BITS' -IgnoreList $ig -ExitCode 1067)) 'BITS with an error exit must be reported'
}

# --- bugchecks -----------------------------------------------------------------------
Invoke-AutTest 'P8 bugcheck: event 1001 documented message parses' {
    $p = ConvertFrom-AutBugcheckMessage -Message 'The computer has rebooted from a bugcheck.  The bugcheck was: 0x00000154 (0xffff8a0c5e7a1000, 0xffffd201c1b9ef70, 0x0000000000000002, 0x0000000000000000). A dump was saved in: C:\Windows\Minidump\120423-4406-01.dmp. Report Id: 1d1a2bb5-0000-0000-0000-000000000000.'
    Assert-Equal '0x00000154' $p.Code
    Assert-Equal 'C:\Windows\Minidump\120423-4406-01.dmp' $p.DumpPath
}
Invoke-AutTest 'P8 bugcheck: !analyze field lines parse; wrong symbols flagged' {
    $t = "BUGCHECK_CODE:  9f`r`nMODULE_NAME: pci`r`nIMAGE_NAME:  pci.sys`r`nFAILURE_BUCKET_ID:  0x9F_3_POWER_DOWN_pci!unknown`r`n*** WARNING: Unable to verify timestamp ... WRONG symbols"
    $f = ConvertFrom-AutAnalyzeText -Text $t
    Assert-Equal '9f' $f.BUGCHECK_CODE; Assert-Equal 'pci.sys' $f.IMAGE_NAME; Assert-True $f.WrongSymbols 'wrong symbols not flagged'
}
Invoke-AutTest 'P8 bugcheck: no cdb on the stick -> analysis skipped with a reason' {
    $a = Invoke-AutDumpAnalysis -ToolRoot $global:AutTestRoot -DumpPath 'C:\x.dmp' -ArtifactDir $global:AutTestTemp
    Assert-True (-not $a.Ran) 'ran without cdb'
    Assert-True ($a.Reason -match 'not on the stick') $a.Reason
}

# --- live, read-only ---------------------------------------------------------------------
Invoke-AutTest 'P8 live: error event summary groups without errors' {
    $e = Get-AutErrorEventSummary -Days 30
    Assert-Equal 0 @($e.Errors).Count ($e.Errors -join ' | ')
}
Invoke-AutTest 'P8 live: reliability summary in a job with timeout' {
    $r = Get-AutReliabilitySummary -Days 30 -TimeoutSec 120
    Assert-True ($r.Ok -or $null -ne $r.Error) 'neither ok nor error'
}
Invoke-AutTest 'P8 live: device problems exclude phantom (45)' {
    Assert-Equal 0 @(Get-AutDeviceProblems | Where-Object { $_.Code -eq 45 }).Count
}
Invoke-AutTest 'P8 live: WU history in window' {
    $w = Get-AutWuHistory -Days 30
    Assert-True $w.Ok $w.Error
}
Invoke-AutTest 'P8 live: stopped services split into reported / ignored' {
    $s = Get-AutStoppedServices -ToolRoot $global:AutTestRoot
    foreach ($x in @($s.Ignored)) { Assert-True ($null -ne $x.Reason) ('no reason for ' + $x.Name) }
    if ($env:COMPUTERNAME -eq 'DESKTOP-62SE062') { Assert-True (@($s.Ignored | Where-Object { $_.Name -eq 'edgeupdate' }).Count -eq 1) 'edgeupdate not ignored' }
}
Invoke-AutTest 'P8 live: bugcheck collector (unelevated: dump folder error is captured, not thrown)' {
    $b = Get-AutBugchecks -Days 30
    Assert-True ($b.CrashDumpEnabled -ge 0) 'no CrashControl read'
}
Invoke-AutTest 'P8 live: measurements (boot time unavailable on 26300 is reported, not guessed)' {
    $m = Get-AutMeasurements
    Assert-True ($m.Contains('boot_time_available')) 'missing field'
    if (-not $m.boot_time_available) { Assert-True ($null -eq $m.boot_time_ms) 'guessed a boot time' }
}
Invoke-AutTest 'P8 guardrail 2 exception (VM broken-3): DISM + SFC rules on one corruption = ONE repair (the sfc one), not a block' {
    $l = Import-AutRules -ToolRoot $global:AutTestRoot
    $m = @([pscustomobject]@{ RuleId = 'os-component-store-corrupt'; Instance = 'integrity.component_store_repairable'; Detail = '' }, [pscustomobject]@{ RuleId = 'os-system-files-corrupt'; Instance = 'integrity.sfc_violations'; Detail = '' })
    $p = @(Get-AutFixPlan -Rules $l.Rules -RuleMatches $m -State $baseState)
    $sfc = @($p | Where-Object { $_.RuleId -eq 'os-system-files-corrupt' })[0]
    $cs = @($p | Where-Object { $_.RuleId -eq 'os-component-store-corrupt' })[0]
    Assert-True $sfc.WillRun ('sfc rule must run: ' + $sfc.Status)
    Assert-True (-not $cs.WillRun) 'the covered rule must not run a second DISM'
    Assert-True ($cs.Status -match '^covered') $cs.Status
}
