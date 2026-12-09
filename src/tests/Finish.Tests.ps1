# P13 privacy + DNS / P15 OEM drivers / P16 verify + cleanup tests. Pure
# logic, config checks and write guards. No test writes to the machine.
foreach ($fm in 'Snapshot', 'Privacy', 'Dns', 'OemDrivers', 'Verify', 'Cleanup') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }
$audit = @{ Mode = 'Audit'; RunId = 't'; RunFolder = $global:AutTestTemp }
$entries = @(Get-AutPrivacyEntries -ToolRoot $global:AutTestRoot)
function Get-TestEntry { param([string]$Id) return @($entries | Where-Object { $_.id -eq $Id })[0] }

# --- P13 privacy -------------------------------------------------------------------------------
Invoke-AutTest 'P13 config: ids unique; AllowTelemetry is 1 (never 0); Appraiser/WerSvc never listed' {
    Assert-Equal @($entries).Count @($entries | ForEach-Object { $_.id } | Select-Object -Unique).Count
    Assert-Equal 1 ([int](Get-TestEntry 'diag.level').value)
    Assert-Equal 0 @($entries | Where-Object { [string]$_.name -match '(?i)appraiser|ProgramDataUpdater|WerSvc' }).Count
}
Invoke-AutTest 'P13 config: Defender sample submission is read only; MAPS/SpyNet never written' {
    Assert-Equal 'read_only' (Get-TestEntry 'def.samples').action
    Assert-Equal 0 @($entries | Where-Object { (@(Get-AutPropertyNames $_) -contains 'path') -and [string]$_.path -match '(?i)Windows Defender' -and $_.action -ne 'read_only' }).Count
}
Invoke-AutTest 'P13 decision: Enterprise-only policy on Home/Pro -> not applied, "not effective"' {
    $d = Get-AutPrivacyDecision -Entry (Get-TestEntry 'cc.consumer') -EditionClass 'Pro'
    Assert-True (-not $d.Apply) 'applied'; Assert-True ($d.Status -match 'not effective') $d.Status
    Assert-True (Get-AutPrivacyDecision -Entry (Get-TestEntry 'cc.consumer') -EditionClass 'Enterprise').Apply 'Enterprise'
}
Invoke-AutTest 'P13 decision: opt-in never automatic; build gates (Win10 skips Win11-only, Recall needs 26100.3915)' {
    Assert-True (-not (Get-AutPrivacyDecision -Entry (Get-TestEntry 'diag.onesettings') -EditionClass 'Pro' -Build 26300).Apply) 'opt-in'
    Assert-True (-not (Get-AutPrivacyDecision -Entry (Get-TestEntry 'diag.logs') -EditionClass 'Pro' -Build 19045).Apply) 'Win10'
    Assert-True (-not (Get-AutPrivacyDecision -Entry (Get-TestEntry 'ai.recall.enable') -EditionClass 'Pro' -Build 26100 -Ubr 3000).Apply) '26100.3000'
    Assert-True (Get-AutPrivacyDecision -Entry (Get-TestEntry 'ai.recall.enable') -EditionClass 'Pro' -Build 26100 -Ubr 4000).Apply '26100.4000'
    Assert-True (Get-AutPrivacyDecision -Entry (Get-TestEntry 'ai.recall.enable') -EditionClass 'Pro' -Build 26300 -Ubr 1).Apply '26300'
}
Invoke-AutTest 'P13 decision: D-04 default location OFF - desktop DisableLocation, laptop app-deny only' {
    Assert-True (Get-AutPrivacyDecision -Entry (Get-TestEntry 'loc.disable') -EditionClass 'Pro' -IsLaptop $false).Apply 'desktop disable'
    Assert-True (-not (Get-AutPrivacyDecision -Entry (Get-TestEntry 'loc.disable') -EditionClass 'Pro' -IsLaptop $true).Apply) 'laptop disable'
    Assert-True (Get-AutPrivacyDecision -Entry (Get-TestEntry 'loc.apps') -EditionClass 'Pro' -IsLaptop $true).Apply 'laptop app deny'
    Assert-True (-not (Get-AutPrivacyDecision -Entry (Get-TestEntry 'loc.disable') -EditionClass 'Pro' -IsLaptop $false -Answers @{ 'D-04' = 'location_unchanged' }).Apply) 'answered unchanged'
}
Invoke-AutTest 'P13 compliance: value compare, service/task Disabled, missing = not compliant' {
    $e = Get-TestEntry 'diag.level'
    Assert-True (Test-AutPrivacyCompliant -Entry $e -Current ([pscustomobject]@{ Exists = $true; Value = 1 })) '1'
    Assert-True (-not (Test-AutPrivacyCompliant -Entry $e -Current ([pscustomobject]@{ Exists = $true; Value = 3 }))) '3'
    Assert-True (-not (Test-AutPrivacyCompliant -Entry $e -Current ([pscustomobject]@{ Exists = $false; Value = $null }))) 'missing'
    Assert-True (Test-AutPrivacyCompliant -Entry (Get-TestEntry 'svc.diagtrack') -Current ([pscustomobject]@{ Exists = $true; Value = 'Disabled' })) 'svc'
}
Invoke-AutTest 'P13 reg path for the S04 export: HKEY_LOCAL_MACHINE\... form' {
    Assert-Equal 'HKEY_LOCAL_MACHINE\SOFTWARE\X' (ConvertTo-AutRegExePath -Hive 'HKLM' -Path 'SOFTWARE\X')
    Assert-Equal 'HKEY_CURRENT_USER\Software\Y' (ConvertTo-AutRegExePath -Hive 'HKCU' -Path 'Software\Y')
}
Invoke-AutTest 'P13 live: privacy plan reads every entry (read-only)' {
    $p = @(Get-AutPrivacyPlan -Entries $entries -EditionClass 'Home' -Build 26300 -Ubr 1)
    Assert-Equal @($entries).Count $p.Count
}
Invoke-AutTest 'P13 operator answers: null = unanswered' {
    Assert-Equal 0 (Get-AutOperatorAnswers -ToolRoot $global:AutTestRoot).Count
}
Invoke-AutTest 'P13 privacy write guard refuses in Audit' {
    Assert-Throws { Set-AutPrivacyEntry -Context $audit -Entry (Get-TestEntry 'diag.level') } -Like 'WRITE-BLOCKED*'
}

# --- P13 DNS -----------------------------------------------------------------------------------
Invoke-AutTest 'P13 DNS private ranges: RFC1918, link-local, loopback, ULA; 100.64/10 and public are NOT' {
    foreach ($a in '10.1.2.3', '172.16.0.1', '172.31.255.1', '192.168.2.3', '169.254.1.1', '127.0.0.1', '::1', 'fd00::1', 'fe80::1%12') { Assert-True (Test-AutPrivateAddress -Address $a) $a }
    foreach ($a in '172.32.0.1', '100.64.0.1', '8.8.8.8', '208.67.222.222', '2620:119:35::35', 'not-an-ip') { Assert-True (-not (Test-AutPrivateAddress -Address $a)) $a }
}
Invoke-AutTest 'P13 DNS verdict: ANY private server = local (left alone); gateway as DNS = local' {
    Assert-True (Get-AutDnsVerdict -Servers @('8.8.8.8', '192.168.2.3')).Local 'mixed'
    Assert-True (Get-AutDnsVerdict -Servers @('203.0.113.1') -Gateways @('203.0.113.1')).Local 'gateway'
    $v = Get-AutDnsVerdict -Servers @('1.1.1.1', '8.8.8.8')
    Assert-True (-not $v.Local) 'public'; Assert-True $v.DohLost 'DoH loss flagged'
}
Invoke-AutTest 'P13 DNS verdict: fec0 placeholders ignored; nothing configured = not local' {
    Assert-True (-not (Get-AutDnsVerdict -Servers @('fec0:0:0:ffff::1', 'fec0:0:0:ffff::2')).Local) 'placeholders'
    Assert-Equal 'no DNS server configured' (Get-AutDnsVerdict -Servers @()).Reason
}
Invoke-AutTest 'P13 DNS targets [OP 2026-12-04]: default 8.8.8.8 first; IPv6 only with a global IPv6 address; settings.json wins' {
    Assert-Equal 2 @(Get-AutToolDnsTargets -Config $null -GlobalIPv6 $false).Count
    Assert-Equal 4 @(Get-AutToolDnsTargets -Config $null -GlobalIPv6 $true).Count
    Assert-Equal '8.8.8.8' @(Get-AutToolDnsTargets -Config $null -GlobalIPv6 $false)[0]
    $cfg = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'config\settings.json')) | ConvertFrom-Json
    Assert-Equal '8.8.8.8' @(Get-AutToolDnsTargets -Config $cfg -GlobalIPv6 $false)[0] 'shipped settings: 8.8.8.8 first'
    $own = [pscustomobject]@{ dns = [pscustomobject]@{ servers_ipv4 = @('9.9.9.9') } }
    Assert-Equal '9.9.9.9' @(Get-AutToolDnsTargets -Config $own -GlobalIPv6 $false)[0] 'operator value wins'
    Assert-True (Test-AutAlreadyToolDns -Servers @('8.8.8.8', '8.8.4.4') -V4 @('8.8.8.8', '8.8.4.4')) 'already set'
    Assert-True (-not (Test-AutAlreadyToolDns -Servers @('8.8.8.8', '1.1.1.1') -V4 @('8.8.8.8', '8.8.4.4'))) 'mixed = not already'
    Assert-True (-not (Test-AutAlreadyToolDns -Servers @() -V4 @('8.8.8.8'))) 'none = not already'
}
Invoke-AutTest 'P13 DNS write guard refuses in Audit' {
    Assert-Throws { Set-AutToolDns -Context $audit -Adapter ([pscustomobject]@{ Name = 'x'; Index = 1; GlobalIPv6 = $false }) -Targets @('8.8.8.8') } -Like 'WRITE-BLOCKED*'
}

# --- P15 OEM -----------------------------------------------------------------------------------
Invoke-AutTest 'P15 router: Dell / Lenovo / HP / Hewlett-Packard / custom build' {
    Assert-Equal 'Dell' (Get-AutOemRoute -Manufacturer 'Dell Inc.')
    Assert-Equal 'Lenovo' (Get-AutOemRoute -Manufacturer 'LENOVO')
    Assert-Equal 'HP' (Get-AutOemRoute -Manufacturer 'HP')
    Assert-Equal 'HP' (Get-AutOemRoute -Manufacturer 'Hewlett-Packard')
    Assert-Equal 'Other' (Get-AutOemRoute -Manufacturer 'ASUS')
    Assert-Equal 'Other' (Get-AutOemRoute -Manufacturer $null)
}
Invoke-AutTest 'P15 Dell exit codes (corrected table): 1 = reboot, 2 = error, 500 = none, 7 = unsupported, 3004 = busy' {
    $r = ConvertTo-AutOemOutcome -Route 'Dell' -ExitCode 1; Assert-Equal 'updated' $r.Outcome; Assert-True $r.Reboot 'reboot'
    Assert-Equal 'failed' (ConvertTo-AutOemOutcome -Route 'Dell' -ExitCode 2).Outcome
    Assert-Equal 'none' (ConvertTo-AutOemOutcome -Route 'Dell' -ExitCode 500).Outcome
    $u = ConvertTo-AutOemOutcome -Route 'Dell' -ExitCode 7; Assert-Equal 'unsupported' $u.Outcome; Assert-True $u.FallbackToWu 'fallback'
    Assert-Equal 'busy' (ConvertTo-AutOemOutcome -Route 'Dell' -ExitCode 3004).Outcome
    Assert-True ((ConvertTo-AutOemOutcome -Route 'Dell' -ExitCode 12345).Meaning -match 'undocumented') 'unknown'
}
Invoke-AutTest 'P15 HP / Lenovo exit codes: 256/257 none, 3010 reboot, 4096 unsupported; Lenovo 10001 found' {
    Assert-Equal 'none' (ConvertTo-AutOemOutcome -Route 'HP' -ExitCode 257).Outcome
    Assert-True (ConvertTo-AutOemOutcome -Route 'HP' -ExitCode 3010).Reboot 'hp reboot'
    Assert-Equal 'unsupported' (ConvertTo-AutOemOutcome -Route 'HP' -ExitCode 4096).Outcome
    Assert-Equal 'updated' (ConvertTo-AutOemOutcome -Route 'Lenovo' -ExitCode 10001).Outcome
    Assert-Equal 'none' (ConvertTo-AutOemOutcome -Route 'Lenovo' -ExitCode 10000).Outcome
}
Invoke-AutTest 'P15 command lines: drivers only, no reboot, never BIOS/firmware' {
    foreach ($rt in 'Dell', 'Lenovo', 'HP') {
        foreach ($ph in 'Scan', 'Apply') {
            $a = (@(Get-AutOemArguments -Route $rt -Phase $ph -WorkDir 'C:\w') -join ' ')
            Assert-True ($a -notmatch '(?i)bios|firmware') ($rt + ' ' + $ph + ': ' + $a)
        }
    }
    Assert-True ((@(Get-AutOemArguments -Route 'Dell' -Phase 'Apply' -WorkDir 'C:\w') -join ' ') -match '-updateType=driver -reboot=disable') 'dell'
    Assert-True ((@(Get-AutOemArguments -Route 'Lenovo' -Phase 'Apply' -WorkDir 'C:\w') -join ' ') -match '-packagetypes 2 .*-noreboot') 'lenovo'
    Assert-True ((@(Get-AutOemArguments -Route 'Lenovo' -Phase 'Apply' -WorkDir 'C:\w') -join ' ') -notmatch '-includerebootpackages [^ ]*5') 'lenovo never 5'
    Assert-True ((@(Get-AutOemArguments -Route 'HP' -Phase 'Apply' -WorkDir 'C:\w') -join ' ') -match '/Category:Drivers ') 'hp'
}
Invoke-AutTest 'P15 tool lookup: custom build -> none; absent tools reported, not an error' {
    Assert-True (-not (Get-AutOemTool -ToolRoot $global:AutTestRoot -Route 'Other').Present) 'other'
    Assert-True (-not (Get-AutOemTool -ToolRoot $global:AutTestRoot -Route 'HP').Present) 'hp not carried'
}
Invoke-AutTest 'P15.7 device compare: changed drivers; regressed only when a NEW problem code appears' {
    $b = @([pscustomobject]@{ DeviceID = 'A'; DeviceName = 'Wifi'; HardwareId = 'PCI\VEN_1'; InfName = 'oem3.inf'; DriverVersion = '1.0'; Problem = 0 },
           [pscustomobject]@{ DeviceID = 'B'; DeviceName = 'Audio'; HardwareId = 'HDAUDIO\X'; InfName = 'oem4.inf'; DriverVersion = '2.0'; Problem = 0 },
           [pscustomobject]@{ DeviceID = 'C'; DeviceName = 'Same'; HardwareId = 'USB\Y'; InfName = 'usb.inf'; DriverVersion = '1.0'; Problem = 0 })
    $a = @([pscustomobject]@{ DeviceID = 'A'; DeviceName = 'Wifi'; HardwareId = 'PCI\VEN_1'; InfName = 'oem9.inf'; DriverVersion = '1.1'; Problem = 0 },
           [pscustomobject]@{ DeviceID = 'B'; DeviceName = 'Audio'; HardwareId = 'HDAUDIO\X'; InfName = 'oem10.inf'; DriverVersion = '2.1'; Problem = 10 },
           [pscustomobject]@{ DeviceID = 'C'; DeviceName = 'Same'; HardwareId = 'USB\Y'; InfName = 'usb.inf'; DriverVersion = '1.0'; Problem = 0 })
    $c = Compare-AutDeviceDrivers -Before $b -After $a
    Assert-Equal 2 @($c.Changed).Count; Assert-Equal 1 @($c.Regressed).Count; Assert-Equal 'B' $c.Regressed[0].DeviceID
}
Invoke-AutTest 'P15.7 device compare: problem code 14 (restart needed) right after an update is NOT a regression' {
    $b = @([pscustomobject]@{ DeviceID = 'A'; DeviceName = 'Wifi'; HardwareId = 'h'; InfName = 'oem3.inf'; DriverVersion = '1.0'; Problem = 0 })
    $a = @([pscustomobject]@{ DeviceID = 'A'; DeviceName = 'Wifi'; HardwareId = 'h'; InfName = 'oem9.inf'; DriverVersion = '1.1'; Problem = 14 })
    Assert-Equal 0 @((Compare-AutDeviceDrivers -Before $b -After $a).Regressed).Count
}
Invoke-AutTest 'P15.5 WU driver skipped when the OEM tool already updated that hardware id' {
    Assert-True (Test-AutWuDriverAlreadyUpdated -Record ([pscustomobject]@{ DriverHardwareID = 'pci\ven_1' }) -UpdatedHardwareIds @('PCI\VEN_1')) 'match'
    Assert-True (-not (Test-AutWuDriverAlreadyUpdated -Record ([pscustomobject]@{ DriverHardwareID = '' }) -UpdatedHardwareIds @('PCI\VEN_1'))) 'empty'
}
Invoke-AutTest 'P15 OEM write guards refuse in Audit; inbox INF is never deleted by the revert' {
    Assert-Throws { Invoke-AutOemRun -Context $audit -Route 'Dell' -ToolPath 'C:\none.exe' -Phase 'Apply' -WorkDir $global:AutTestTemp } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Install-AutDellCommandUpdate -Context $audit -Installer 'C:\none.exe' } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Undo-AutDriverUpdate -Context $audit -Row ([pscustomobject]@{ DeviceName = 'x'; NewInf = 'oem1.inf' }) } -Like 'WRITE-BLOCKED*'
}

# --- P16 verify --------------------------------------------------------------------------------
$m = { param($r, $i) [pscustomobject]@{ RuleId = $r; Instance = $i; Detail = ($r + ' ' + $i) } }
Invoke-AutTest 'P16.1 classifier: FIXED / UNCHANGED / NEW / REGRESSED' {
    $before = @((& $m 'svc' 'Spooler'), (& $m 'dev' 'A'), (& $m 'flag' 'x'))
    $after = @((& $m 'dev' 'A'), (& $m 'svc' 'BITS'), (& $m 'flag' 'x'))
    $c = @(Compare-AutFindingSets -Before $before -After $after -FixedThisRun @('flag|x'))
    Assert-Equal 'FIXED' @($c | Where-Object { $_.Key -eq 'svc|Spooler' })[0].Class
    Assert-Equal 'UNCHANGED' @($c | Where-Object { $_.Key -eq 'dev|A' })[0].Class
    Assert-Equal 'NEW' @($c | Where-Object { $_.Key -eq 'svc|BITS' })[0].Class
    Assert-Equal 'REGRESSED' @($c | Where-Object { $_.Key -eq 'flag|x' })[0].Class
}
Invoke-AutTest 'P16.1 events: run-window group never seen in the S03 window = NEW' {
    $e = @(Compare-AutEventGroups -Before @([pscustomobject]@{ Provider = 'disk'; Id = 153; Count = 900 }) -After @([pscustomobject]@{ Provider = 'disk'; Id = 153; Count = 3 }, [pscustomobject]@{ Provider = 'Ntfs'; Id = 55; Count = 1 }))
    Assert-Equal 'RECURRING' $e[0].Class; Assert-Equal 'NEW' $e[1].Class
}
Invoke-AutTest 'P16.1 events (VM broken-1): Firewall 2042 from config\event-benign.json is BENIGN, not NEW; the verdict stays clean' {
    $bn = @(Get-AutBenignEvents -ToolRoot $global:AutTestRoot)
    Assert-True ($bn.Count -ge 1) 'event-benign.json not read'
    $fw = [pscustomobject]@{ Provider = 'Microsoft-Windows-Windows Firewall With Advanced Security'; Id = 2042; Count = 4 }
    $e = @(Compare-AutEventGroups -Before @() -After @($fw) -Benign $bn)
    Assert-Equal 'BENIGN' $e[0].Class
    Assert-True (Get-AutVerifyVerdict -EventClasses $e -Rules @()).Clean 'a BENIGN group must not fail the verdict'
    Assert-Equal 'NEW' @(Compare-AutEventGroups -Before @() -After @($fw))[0].Class 'without the list it stays NEW'
    Assert-Equal 0 @(Get-AutBenignEvents -ToolRoot (Join-Path $global:AutTestTemp 'no-such-root')).Count 'missing file = nothing benign'
}
Invoke-AutTest 'P16.1 verdict: clean only with no NEW/REGRESSED and no open OS-integrity/storage finding' {
    $rules = @([pscustomobject]@{ id = 'os'; layer = 'os_integrity' }, [pscustomobject]@{ id = 'svc'; layer = 'services' }, [pscustomobject]@{ id = 'hw'; layer = 'hardware' })
    Assert-True (Get-AutVerifyVerdict -Classified @([pscustomobject]@{ Key = 'svc|a'; RuleId = 'svc'; Class = 'UNCHANGED' }, [pscustomobject]@{ Key = 'hw|b'; RuleId = 'hw'; Class = 'UNCHANGED' }) -Rules $rules).Clean 'unchanged services/hardware history'
    Assert-True (-not (Get-AutVerifyVerdict -Classified @([pscustomobject]@{ Key = 'os|f'; RuleId = 'os'; Class = 'UNCHANGED' }) -Rules $rules).Clean) 'os open'
    Assert-True (Get-AutVerifyVerdict -Classified @([pscustomobject]@{ Key = 'os|f'; RuleId = 'os'; Class = 'FIXED' }) -Rules $rules).Clean 'os fixed'
    Assert-True (-not (Get-AutVerifyVerdict -Classified @([pscustomobject]@{ Key = 'svc|n'; RuleId = 'svc'; Class = 'NEW' }) -Rules $rules).Clean) 'new'
    Assert-True (-not (Get-AutVerifyVerdict -EventClasses @([pscustomobject]@{ Provider = 'p'; Id = 1; Count = 1; Class = 'NEW' }) -Rules $rules).Clean) 'new event'
}
Invoke-AutTest 'P16.6 measurement deltas: numeric only, booleans and missing keys skipped' {
    $d = Get-AutMeasurementDeltas -Before ([ordered]@{ errors_7d = 10; boot_time_ms = 30000; boot_time_available = $true; only_before = 1 }) -After ([ordered]@{ errors_7d = 4; boot_time_ms = 28000; boot_time_available = $true })
    Assert-Equal -6 $d['errors_7d']; Assert-Equal -2000 $d['boot_time_ms']
    Assert-True (-not $d.Contains('boot_time_available')) 'bool'; Assert-True (-not $d.Contains('only_before')) 'missing'
}
Invoke-AutTest 'P16 run carry: survives in the run folder; absent name -> null' {
    $c = @{ RunFolder = (Join-Path $global:AutTestTemp 'carryrun') }; New-Item -ItemType Directory -Path $c.RunFolder -Force | Out-Null
    Assert-True ($null -eq (Get-AutRunCarry -Context $c -Name 'WuInstalled')) 'absent'
    Set-AutRunCarry -Context $c -Name 'FixedThisRun' -Value @('a|b')
    Set-AutRunCarry -Context $c -Name 'WuInstalled' -Value @([pscustomobject]@{ Title = 'KB1'; ResultCode = 2 })
    Assert-Equal 'a|b' @(Get-AutRunCarryItems -Context $c -Name 'FixedThisRun')[0]
    Assert-Equal 'KB1' @(Get-AutRunCarryItems -Context $c -Name 'WuInstalled')[0].Title
}
Invoke-AutTest 'VM 2026-11-27 run carry append stays flat (no { value; Count } nesting); legacy wrapper unrolled' {
    $c = @{ RunFolder = (Join-Path $global:AutTestTemp 'carryappend') }; New-Item -ItemType Directory -Path $c.RunFolder -Force | Out-Null
    Add-AutRunCarry -Context $c -Name 'WuInstalled' -Items @([pscustomobject]@{ Title = 'A'; ResultCode = 4 })
    Add-AutRunCarry -Context $c -Name 'WuInstalled' -Items @([pscustomobject]@{ Title = 'B'; ResultCode = 2 })
    Add-AutRunCarry -Context $c -Name 'WuInstalled' -Items @([pscustomobject]@{ Title = 'C'; ResultCode = 2 })
    $got = @(Get-AutRunCarryItems -Context $c -Name 'WuInstalled')
    Assert-Equal 3 $got.Count
    Assert-Equal 'A,B,C' ((@($got | ForEach-Object { $_.Title })) -join ',')
    Assert-True ((Get-Content -Raw (Join-Path $c.RunFolder 'carry.json')) -notmatch '"value"') 'no value wrapper on disk'
    # the file cycle 2 wrote: element 0 a { value; Count } wrapper
    $legacy = '{ "WuInstalled": [ { "value": [ { "Title": "N", "ResultCode": 4, "ResultName": "Failed", "HResult": "0x80240035" } ], "Count": 1 }, { "Title": "K", "ResultCode": 0, "ResultName": "NotStarted", "HResult": "0x00000000" } ] }'
    [IO.File]::WriteAllText((Join-Path $c.RunFolder 'carry.json'), $legacy)
    $got = @(Get-AutRunCarryItems -Context $c -Name 'WuInstalled')
    Assert-Equal 'N,K' ((@($got | ForEach-Object { $_.Title })) -join ',')
    $g = Get-AutCleanupGate -Verdict ([pscustomobject]@{ Clean = $true; Reasons = @() }) -Installed $got
    Assert-True (-not $g.Allowed) 'failed update blocks the gate, no exception'
    # S08 pattern: FixedThisRun appended over two fixes stays a flat list of strings
    foreach ($k in 'r1|i1', 'r2|i2', 'r1|i1') { Set-AutRunCarry -Context $c -Name 'FixedThisRun' -Value @(@(Get-AutRunCarryItems -Context $c -Name 'FixedThisRun') + @($k) | Where-Object { $_ } | ForEach-Object { [string]$_ } | Select-Object -Unique) }
    Assert-Equal 'r1|i1,r2|i2' ((@(Get-AutRunCarryItems -Context $c -Name 'FixedThisRun')) -join ',')
}

# --- P16 gate + cleanup ------------------------------------------------------------------------
$clean = [pscustomobject]@{ Clean = $true; Reasons = @() }
Invoke-AutTest 'P16.2 uninstall window parse: last "label : integer" line; versions ignored' {
    $t = "Deployment Image Servicing and Management tool`r`nVersion: 10.0.26100.5074`r`n`r`nImage Version: 10.0.26300.1`r`n`r`nUninstall Window : 10`r`n`r`nThe operation completed successfully."
    Assert-Equal 10 (ConvertFrom-AutUninstallWindow -Text $t)
    Assert-True ($null -eq (ConvertFrom-AutUninstallWindow -Text 'The operation completed successfully.')) 'no number'
}
Invoke-AutTest 'P16.2 gate: all conditions pass -> allowed, Windows.old removed' {
    $g = Get-AutCleanupGate -Verdict $clean -Installed @([pscustomobject]@{ Title = '2026-11 Update for .NET'; ResultCode = 2 }) -WindowsOld ([pscustomobject]@{ Exists = $true; Open = $true; DaysSince = 3; WindowDays = 10; DismExit = 0 })
    Assert-True $g.Allowed 'allowed'; Assert-True $g.IncludePreviousInstallations 'prev'; Assert-True ($g.WindowsOldNote -match 'removed') $g.WindowsOldNote
}
Invoke-AutTest 'P16.2 gate: feature update this run / failed update / health / verify each block; Windows.old KEPT' {
    $wo = [pscustomobject]@{ Exists = $true; Open = $true; DaysSince = 0; WindowDays = 10; DismExit = 0 }
    $g = Get-AutCleanupGate -Verdict $clean -Installed @([pscustomobject]@{ Title = 'Windows 11, version 26H2'; ResultCode = 2 }) -WindowsOld $wo
    Assert-True (-not $g.Allowed) 'feature'; Assert-True ($g.WindowsOldNote -match 'KEPT') 'kept'
    Assert-True (-not (Get-AutCleanupGate -Verdict $clean -Installed @([pscustomobject]@{ Title = 'KB1'; ResultCode = 4; ResultName = 'Failed'; HResult = '0x80070005' })).Allowed) 'failed update'
    Assert-True (-not (Get-AutCleanupGate -Verdict $clean -HealthPassed $false).Allowed) 'health'
    Assert-True (-not (Get-AutCleanupGate -Verdict ([pscustomobject]@{ Clean = $false; Reasons = @('1 NEW') })).Allowed) 'verify'
    Assert-True (-not (Get-AutCleanupGate -Verdict $null).Allowed) 'no verify'
}
Invoke-AutTest 'P16.2 gate: a CU installed this run skips component cleanup (gate still passes)' {
    $g = Get-AutCleanupGate -Verdict $clean -Installed @([pscustomobject]@{ Title = '2026-11 Cumulative Update for Windows 11 Version 26H1 (KB5099999)'; ResultCode = 2 })
    Assert-True $g.Allowed 'allowed'; Assert-True $g.SkipComponentCleanup 'skip'
}
$prof = Get-AutCleanmgrProfile -ToolRoot $global:AutTestRoot
Invoke-AutTest 'P16.3 cleanmgr plan: default deny, Recycle Bin/Downloads always 0, gate-only only when allowed' {
    $h = @('Recycle Bin', 'DownloadsFolder', 'Temporary Files', 'Previous Installations', 'Some Vendor Handler', 'Offline Pages Files', 'Update Cleanup')
    $p = @(Get-AutCleanmgrPlan -Handlers $h -CleanProfile $prof -IncludeGateOnly $false)
    $v = @{}; foreach ($x in $p) { $v[$x.Name] = $x.Value }
    Assert-Equal 0 $v['Recycle Bin']; Assert-Equal 0 $v['DownloadsFolder']; Assert-Equal 2 $v['Temporary Files']
    Assert-Equal 0 $v['Previous Installations']; Assert-Equal 0 $v['Some Vendor Handler']; Assert-Equal 0 $v['Update Cleanup']
    Assert-True ($null -eq $v['Offline Pages Files']) 'no StateFlags'
    Assert-Equal 2 (@(Get-AutCleanmgrPlan -Handlers @('Previous Installations') -CleanProfile $prof -IncludeGateOnly $true)[0].Value)
}
Invoke-AutTest 'P16.3 profile config: never-list wins over include; profile is 4 digits' {
    Assert-Equal 0 @($prof.include | Where-Object { @($prof.never) -contains $_ -or @($prof.gate_only) -contains $_ }).Count
    Assert-True ([int]$prof.profile -ge 1000 -and [int]$prof.profile -le 9999) 'profile'
    foreach ($n in 'Recycle Bin', 'DownloadsFolder', 'User file versions') { Assert-True (@($prof.never) -contains $n) $n }
}
Invoke-AutTest 'P16.3 cleanmgr wait: both gone = done; only an idle cleanmgr without dismhost may be stopped' {
    Assert-Equal 'Done' (Get-AutCleanmgrWaitAction -CleanmgrRunning $false -DismhostRunning $false -IdleSec 0 -ElapsedSec 10)
    Assert-Equal 'Wait' (Get-AutCleanmgrWaitAction -CleanmgrRunning $false -DismhostRunning $true -IdleSec 900 -ElapsedSec 100)
    Assert-Equal 'Wait' (Get-AutCleanmgrWaitAction -CleanmgrRunning $true -DismhostRunning $true -IdleSec 900 -ElapsedSec 100)
    Assert-Equal 'StopHungCleanmgr' (Get-AutCleanmgrWaitAction -CleanmgrRunning $true -DismhostRunning $false -IdleSec 300 -ElapsedSec 400)
    Assert-Equal 'Timeout' (Get-AutCleanmgrWaitAction -CleanmgrRunning $true -DismhostRunning $true -IdleSec 0 -ElapsedSec 3600)
}
Invoke-AutTest 'P16.4 static: the base-reset switch appears nowhere in the code' {
    $hits = @(Get-ChildItem -LiteralPath (Join-Path $global:AutTestRoot 'src') -Recurse -File | Where-Object { $_.Extension -eq '.psm1' -or $_.Extension -eq '.ps1' } | Where-Object { [IO.File]::ReadAllText($_.FullName) -match '(?i)reset' + 'base' })
    Assert-Equal 0 $hits.Count (@($hits | ForEach-Object { $_.Name }) -join ', ')
}
Invoke-AutTest 'P16.4 component analysis parse: last Yes/No line and last integer line' {
    $t = "Actual Size of Component Store : 8.13 GB`r`nNumber of Reclaimable Packages : 2`r`nComponent Store Cleanup Recommended : Yes"
    $r = ConvertFrom-AutComponentAnalysis -Text $t
    Assert-True $r.Recommended 'yes'; Assert-Equal 2 $r.Reclaimable
}
Invoke-AutTest 'P16.5 defrag: internal SATA HDD only; Unspecified, SSD, USB, RAID, stick, FAT skipped' {
    $hdd = [pscustomobject]@{ DriveLetter = 'D'; DiskNumber = 1; MediaType = 3; BusType = 11; SpindleSpeed = 7200; FileSystem = 'NTFS'; DriveType = 'Fixed' }
    Assert-True (Test-AutDefragEligible -Row $hdd -StickDiskNumber 3).Eligible 'hdd'
    foreach ($chg in @(@{ MediaType = 0 }, @{ MediaType = 4 }, @{ BusType = 7 }, @{ BusType = 8 }, @{ SpindleSpeed = 0 }, @{ FileSystem = 'exFAT' }, @{ DriveType = 'Removable' }, @{ DiskNumber = 3 })) {
        $r = $hdd.PSObject.Copy(); foreach ($k in $chg.Keys) { $r.$k = $chg[$k] }
        Assert-True (-not (Test-AutDefragEligible -Row $r -StickDiskNumber 3).Eligible) (($chg.Keys | ForEach-Object { $_ + '=' + $chg[$_] }) -join ',')
    }
}
Invoke-AutTest 'P16 cleanup write guards refuse in Audit' {
    Assert-Throws { Set-AutCleanmgrProfile -Context $audit -Plan @([pscustomobject]@{ Name = 'Temporary Files'; Value = 0 }) -ProfileNumber 4217 } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Remove-AutCleanmgrProfile -Context $audit -ProfileNumber 4217 } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Invoke-AutCleanmgr -Context $audit -ProfileNumber 4217 } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Invoke-AutComponentCleanup -Context $audit -ArtifactDir $global:AutTestTemp } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Invoke-AutDefrag -Context $audit -DriveLetter 'C' -ArtifactDir $global:AutTestTemp } -Like 'WRITE-BLOCKED*'
}
Invoke-AutTest 'P16 live: cleanmgr handlers and defrag inputs read (read-only)' {
    Assert-True (@(Get-AutCleanmgrHandlers -ProfileNumber 4217).Count -gt 5) 'handlers'
    $rows = @(Get-AutDefragInputs); Assert-True ($rows.Count -gt 0) 'volumes'
    $c = @($rows | Where-Object { $_.DriveLetter -eq 'C' })
    if ($c.Count -gt 0) { Assert-True (-not (Test-AutDefragEligible -Row $c[0]).Eligible) 'G16 C: is NVMe SSD: never defragged' }
}

Invoke-AutTest 'VM 2026-11-27 gate: simplified CU title counts; deferred CU / feature update count for 2 and 5, not 3' {
    $ok = [pscustomobject]@{ Clean = $true; Reasons = @() }
    Assert-True (Test-AutCumulativeTitle -Title '2026-11 Security Update (KB5132061) (26300.9974)') 'simplified LCU title'
    Assert-True (-not (Test-AutCumulativeTitle -Title '2026-10 .NET Framework Security Update (KB5127694)')) '.NET is not the LCU'
    $cu = [pscustomobject]@{ Title = '2026-11 Security Update (KB5132061) (26300.9974)'; Deferred = 'restart already pending before install' }
    $g = Get-AutCleanupGate -Verdict $ok -Installed @() -Deferred @($cu)
    Assert-True $g.Allowed 'a deferred update is not a failure'
    Assert-True $g.SkipComponentCleanup 'deferred CU -> StartComponentCleanup skipped'
    $fu = [pscustomobject]@{ Title = 'Windows 11, version 26H2'; Deferred = 'installer busy' }
    $g = Get-AutCleanupGate -Verdict $ok -Installed @() -Deferred @($fu)
    Assert-True (-not $g.Allowed) 'deferred feature update blocks the gate (Windows.old kept)'
    $g = Get-AutCleanupGate -Verdict $ok -Installed @()
    Assert-True ($g.Allowed -and -not $g.SkipComponentCleanup) 'nothing installed or deferred'
}
