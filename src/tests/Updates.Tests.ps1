# P3 winget / P4 Store / P14 Windows Update tests. The WUA fixture is a REAL
# G16 search (2026-11-26). The winget table sample follows the documented
# layout (real capture is a morning test: winget listing can download its
# source index). No test performs a write.
foreach ($fm in 'Winget', 'WindowsUpdate', 'StoreApps') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }
$ell = [string][char]0x2026
$wgSample = @"
Name                         Id                           Version      Available    Source
-------------------------------------------------------------------------------------------
Mozilla Firefox (x64 en-US)  Mozilla.Firefox              144.0        145.0.1      winget
7-Zip 24.08 (x64)            7zip.7zip                    24.08        25.01        winget
Some Long Product Name       Vendor.SomeVeryLongProd$ell     1.0          2.0          winget
Old Thing                    Old.Thing                    Unknown      3.2          winget
3 upgrades available.

The following packages have an upgrade available, but require explicit targeting for upgrade:
Name                         Id                           Version      Available    Source
-------------------------------------------------------------------------------------------
Pinned App                   Pin.App                      1.0          1.1          winget
"@

Invoke-AutTest 'P3 table: rows, columns, truncation and the explicit-targeting table' {
    $r = @(ConvertFrom-AutWingetTable -Text $wgSample)
    Assert-Equal 5 $r.Count
    Assert-Equal 'Mozilla.Firefox' $r[0].Id; Assert-Equal '144.0' $r[0].Version; Assert-Equal '145.0.1' $r[0].Available; Assert-Equal 'winget' $r[0].Source
    Assert-Equal 'Mozilla Firefox (x64 en-US)' $r[0].Name
    Assert-True $r[2].Truncated 'ellipsis not flagged'
    Assert-Equal 1 $r[4].TableIndex
}
Invoke-AutTest 'P3 plan: pinned / unknown / explicit / truncated / upgrade' {
    $rows = @(ConvertFrom-AutWingetTable -Text $wgSample | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Name = $_.Name; Installed = $_.Version; Available = $_.Available; Source = $_.Source; Explicit = ($_.TableIndex -gt 0); Truncated = $_.Truncated } })
    $pins = @([pscustomobject]@{ id = '7zip.7zip'; reason = 'test pin' })
    $p = Get-AutWingetPlan -Packages $rows -Pins $pins
    Assert-Equal 1 @($p.Upgrade).Count; Assert-Equal 'Mozilla.Firefox' $p.Upgrade[0].Id
    Assert-Equal 1 @($p.Pinned).Count; Assert-Equal 1 @($p.Unknown).Count; Assert-Equal 1 @($p.Explicit).Count; Assert-Equal 1 @($p.Truncated).Count
}
Invoke-AutTest 'P3 pins: expiry date is honoured' {
    $pins = @([pscustomobject]@{ id = 'A.B'; reason = 'r'; until = '2026-01-01' })
    Assert-True (Test-AutPinned -Id 'a.b' -Pins $pins -Now ([datetime]'2025-12-31')).Pinned 'not pinned before expiry'
    $x = Test-AutPinned -Id 'A.B' -Pins $pins -Now ([datetime]'2026-02-01')
    Assert-True (-not $x.Pinned -and $x.Expired) 'expired pin still applied'
}
Invoke-AutTest 'P3 exit codes: official table, signed codes, unmapped = failed' {
    $t = Get-AutWingetCodeTable -ToolRoot $global:AutTestRoot
    Assert-Equal 'not_applicable' (Get-AutWingetOutcome -ExitCode (-1978335189) -Table $t).Outcome
    Assert-Equal 'success_reboot' (Get-AutWingetOutcome -ExitCode ([int][BitConverter]::ToInt32([BitConverter]::GetBytes([uint32]2316632331), 0)) -Table $t).Outcome
    Assert-Equal 'success' (Get-AutWingetOutcome -ExitCode 0 -Table $t).Outcome
    Assert-Equal 'failed' (Get-AutWingetOutcome -ExitCode 12345 -Table $t).Outcome
}
Invoke-AutTest 'P3 running-app location from ARP data' {
    $arp = @([pscustomobject]@{ DisplayName = 'Mozilla Firefox (x64 en-US)'; InstallLocation = 'C:\Program Files\Mozilla Firefox\'; DisplayIcon = '' }, [pscustomobject]@{ DisplayName = '7-Zip 24.08 (x64)'; InstallLocation = ''; DisplayIcon = '"C:\Program Files\7-Zip\7zFM.exe",0' })
    Assert-Equal 'C:\Program Files\Mozilla Firefox' (Get-AutPackageLocation -Name 'Mozilla Firefox (x64 en-US)' -Arp $arp)
    Assert-Equal 'C:\Program Files\7-Zip' (Get-AutPackageLocation -Name '7-Zip 24.08 (x64)' -Arp $arp)
    Assert-True ($null -eq (Get-AutPackageLocation -Name 'Nope' -Arp $arp)) 'unknown found'
}
Invoke-AutTest 'P3 live: ARP read (all hives, read-only)' {
    Assert-True (@(Get-AutArpEntries).Count -ge 1) 'no uninstall entries'
}

# --- Windows Update (REAL G16 fixture) ---------------------------------------------------
$wuFx = @(); foreach ($x in ([IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'tests\fixtures\wua_search_G16_2026-11-26.json')) | ConvertFrom-Json)) { $wuFx += $x }
Invoke-AutTest 'P15/P14 REAL G16: the Dell firmware driver update is excluded, the 6 drivers included' {
    Assert-Equal 7 $wuFx.Count
    $out = @($wuFx | Where-Object { -not (Get-AutUpdateDecision -Record $_).Include })
    Assert-Equal 1 $out.Count
    Assert-True ($out[0].Title -match 'Firmware') $out[0].Title
    Assert-Equal 'Firmware' $out[0].DriverClass
}
Invoke-AutTest 'P14 decisions: feature upgrades and previews excluded by default' {
    $f = [pscustomobject]@{ Title = 'Feature update to Windows 11, version 26H2'; Categories = @('Upgrades'); Type = 1; BrowseOnly = $false; DriverClass = $null; DriverHardwareID = $null }
    $e = [pscustomobject]@{ Title = 'Windows 11, version 26H2 enablement package (KB5121794)'; Categories = @('Upgrades'); Type = 1; BrowseOnly = $false; DriverClass = $null; DriverHardwareID = $null }
    $pv = [pscustomobject]@{ Title = '2026-11 Cumulative Update Preview for Windows 11'; Categories = @('Updates'); Type = 1; BrowseOnly = $false; DriverClass = $null; DriverHardwareID = $null }
    $cu = [pscustomobject]@{ Title = '2026-11 Cumulative Update for Windows 11 Version 25H2 (KB5124010)'; Categories = @('Security Updates'); Type = 1; BrowseOnly = $false; DriverClass = $null; DriverHardwareID = $null }
    Assert-True (-not (Get-AutUpdateDecision -Record $f).Include) 'feature update included'
    Assert-True (-not (Get-AutUpdateDecision -Record $e).Include) 'enablement package included'
    Assert-True (-not (Get-AutUpdateDecision -Record $pv).Include) 'preview included'
    Assert-True ((Get-AutUpdateDecision -Record $cu).Include) 'cumulative update excluded'
    Assert-True ((Get-AutUpdateDecision -Record $f -AllowFeature).Include) 'AllowFeature ignored'
}
Invoke-AutTest 'P14 result codes 0-5 named' {
    Assert-Equal 'Succeeded' (Get-AutResultName -Code 2); Assert-Equal 'Aborted' (Get-AutResultName -Code 5); Assert-Equal 'NotStarted' (Get-AutResultName -Code 0)
}

# --- Store ---------------------------------------------------------------------------------
Invoke-AutTest 'P4 Store: snapshot compare reports only version increases' {
    $b = @{ 'A_1' = '1.0.0.0'; 'B_1' = '2.0.0.0'; 'C_1' = '1.0.0.0' }
    $a = @{ 'A_1' = '1.1.0.0'; 'B_1' = '2.0.0.0'; 'C_1' = '0.9.0.0'; 'D_1' = '1.0.0.0' }
    $r = @(Compare-AutStoreSnapshots -Before $b -After $a)
    Assert-Equal 1 $r.Count; Assert-Equal 'A_1' $r[0].Family
}
Invoke-AutTest 'P4 live: Store snapshot reads (per-user, read-only)' {
    Assert-True ((Get-AutStoreSnapshot).Count -ge 0) 'snapshot failed'
}

# --- every write refuses in Audit mode before doing anything ------------------------------
Invoke-AutTest 'Write guard: winget / WU / Store / MU writes refuse in Audit' {
    $c = @{ Mode = 'Audit' }
    $pkg = [pscustomobject]@{ Id = 'X.Y'; Installed = '1' }
    Assert-Throws { Invoke-AutWingetUpgradeOne -Context $c -WingetPath 'C:\nowhere\winget.exe' -Package $pkg -CodeTable @{} } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Install-AutUpdates -Context $c -ComUpdates @() } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Invoke-AutStoreUpdate -Context $c } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Register-AutMicrosoftUpdate -Context $c } -Like 'WRITE-BLOCKED*'
}

Invoke-AutTest 'VM 2026-11-27 WU result class: installed / deferred while servicing pending / failed' {
    $r = { param($c, $h, $d) [pscustomobject]@{ Title = 't'; ResultCode = $c; HResult = $h; Deferred = $d } }
    Assert-Equal 'installed' (Get-AutWuResultClass -Result (& $r 2 '0x00000000' $null))
    Assert-Equal 'installed' (Get-AutWuResultClass -Result (& $r 3 '0x00000000' $null) -ServicingPending $true)
    Assert-Equal 'deferred' (Get-AutWuResultClass -Result (& $r 4 '0x80240035' $null) -ServicingPending $true)
    Assert-Equal 'deferred' (Get-AutWuResultClass -Result (& $r 0 '0x00000000' $null) -ServicingPending $true)
    Assert-Equal 'deferred' (Get-AutWuResultClass -Result (& $r 0 $null 'restart required before installation'))
    Assert-Equal 'failed' (Get-AutWuResultClass -Result (& $r 4 '0x80240035' $null))
    Assert-Equal 'failed' (Get-AutWuResultClass -Result (& $r 4 '0x80070643' $null) -ServicingPending $true)
    Assert-Equal 'failed' (Get-AutWuResultClass -Result ([pscustomobject]@{ Title = 'old record'; ResultCode = 4; HResult = '0x80070643' }))
}
Invoke-AutTest 'VM 2026-11-27 servicing pending: CBS / WU restart keys only, not rename or PFRO' {
    Assert-True (Test-AutServicingPending -PendingReboot ([pscustomobject]@{ Blocking = @('CBS RebootPending', 'Windows Update RebootRequired'); Info = @() })) 'cbs'
    Assert-True (-not (Test-AutServicingPending -PendingReboot ([pscustomobject]@{ Blocking = @('computer rename pending (a -> b)'); Info = @('PendingFileRenameOperations') }))) 'rename'
    Assert-True (-not (Test-AutServicingPending -PendingReboot $null)) 'null'
}

# --- [OP 2026-11-27] full-scan policy + Store completion -------------------------------------
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Integrity.psm1') -Force -DisableNameChecking
Invoke-AutTest 'OP 2026-11-27 full scan: first touch / change / unhealthy / age force it; clean + recent + unchanged skips' {
    $id = [pscustomobject]@{ Build = 26300; EditionId = 'Core'; InstallDate = '2026-11-27T05:00:00Z'; Model = 'VirtualBox'; Cpu = @('i9') }
    $fp = Get-AutIntegrityFingerprint -Identity $id
    $now = [datetime]'2026-11-28T12:00:00Z'
    Assert-True (Get-AutFullScanDecision -Record $null -Fingerprint $fp -NowUtc $now).Full 'first touch'
    $dism = [pscustomobject]@{ Ok = $true; Check = 'Healthy'; Scan = 'Healthy'; Error = $null }
    $sfc = [pscustomobject]@{ Parsed = [pscustomobject]@{ Violations = @(); VerifyComplete = $true } }
    $rec = ConvertTo-AutIntegrityRecord -Dism $dism -Sfc $sfc -Fingerprint $fp -NowUtc ([datetime]'2026-11-28T06:00:00Z')
    Assert-True $rec.healthy 'clean record'
    $r = [pscustomobject]$rec | ConvertTo-Json -Depth 5 | ConvertFrom-Json   # as read back from the stick
    $d = Get-AutFullScanDecision -Record $r -Fingerprint $fp -NowUtc $now -MaxAgeHours 24
    Assert-True (-not $d.Full) ('6 h old, limit 24: skip (' + $d.Reason + ')')
    Assert-True (Get-AutFullScanDecision -Record $r -Fingerprint $fp -NowUtc $now -MaxAgeHours 5).Full '6 h old, limit 5'
    $id2 = [pscustomobject]@{ Build = 26400; EditionId = 'Core'; InstallDate = '2026-11-27T05:00:00Z'; Model = 'VirtualBox'; Cpu = @('i9') }
    $d2 = Get-AutFullScanDecision -Record $r -Fingerprint (Get-AutIntegrityFingerprint -Identity $id2) -NowUtc $now -MaxAgeHours 720
    Assert-True ($d2.Full -and $d2.Reason -match 'build 26300 -> 26400') 'feature update = drastic change'
    $bad = ConvertTo-AutIntegrityRecord -Dism ([pscustomobject]@{ Ok = $true; Check = 'Healthy'; Scan = 'Repairable'; Error = $null }) -Sfc $sfc -Fingerprint $fp -NowUtc ([datetime]'2026-11-28T06:00:00Z')
    Assert-True (-not $bad.healthy) 'repairable store is not healthy'
    Assert-True (Get-AutFullScanDecision -Record ([pscustomobject]$bad | ConvertTo-Json -Depth 5 | ConvertFrom-Json) -Fingerprint $fp -NowUtc $now -MaxAgeHours 720).Full 'unhealthy -> full again'
    $inc = ConvertTo-AutIntegrityRecord -Dism $dism -Sfc ([pscustomobject]@{ Parsed = [pscustomobject]@{ Violations = @(); VerifyComplete = $false } }) -Fingerprint $fp
    Assert-True (-not $inc.healthy) 'sfc without Verify complete is not healthy'
}
Invoke-AutTest 'OP 2026-11-27 Store wait: settle, then done when the queue is idle; idle fallback; hard limit' {
    Assert-Equal 'wait' (Get-AutStoreWaitAction -ElapsedSec 30 -SettleSec 90 -MaxSec 900 -QueueOk $true -ActiveCount 0 -SinceLastChangeSec 30 -IdleSec 180)
    Assert-Equal 'done-queue' (Get-AutStoreWaitAction -ElapsedSec 105 -SettleSec 90 -MaxSec 900 -QueueOk $true -ActiveCount 0 -SinceLastChangeSec 105 -IdleSec 180)
    Assert-Equal 'wait' (Get-AutStoreWaitAction -ElapsedSec 300 -SettleSec 90 -MaxSec 900 -QueueOk $true -ActiveCount 2 -SinceLastChangeSec 10 -IdleSec 180)
    Assert-Equal 'wait' (Get-AutStoreWaitAction -ElapsedSec 120 -SettleSec 90 -MaxSec 900 -QueueOk $false -ActiveCount 0 -SinceLastChangeSec 60 -IdleSec 180)
    Assert-Equal 'done-idle' (Get-AutStoreWaitAction -ElapsedSec 200 -SettleSec 90 -MaxSec 900 -QueueOk $false -ActiveCount 0 -SinceLastChangeSec 190 -IdleSec 180)
    Assert-Equal 'timeout' (Get-AutStoreWaitAction -ElapsedSec 900 -SettleSec 90 -MaxSec 900 -QueueOk $true -ActiveCount 1 -SinceLastChangeSec 5 -IdleSec 180)
}
Invoke-AutTest 'OP 2026-11-27 Store queue reads on this machine without errors (read only)' {
    $q = Get-AutStoreQueue
    Assert-True ($q.Ok -or $q.Error) 'returns a result either way'
    foreach ($i in @($q.Items)) { Assert-True ([string]$i.State -ne '') 'state read' }
}

# --- [OP 2026-11-27] baseline apps + update-only rule ----------------------------------------
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\BaselineApps.psm1') -Force -DisableNameChecking
Invoke-AutTest 'OP 2026-11-27 baseline config: 7 apps, no WhatsApp, valid families' {
    $c = Get-AutBaselineConfig -ToolRoot $global:AutTestRoot
    $keys = @($c.apps | ForEach-Object { $_.key })
    Assert-Equal '7zip,klite,dotnet,java,powertoys,irfanview,windirstat' ($keys -join ',')
    Assert-True (@($c.apps | Where-Object { $_.name -match 'WhatsApp' }).Count -eq 0) 'WhatsApp removed by the operator'
    Assert-True ([bool]$c.remove_new_desktop_shortcuts -and [bool]$c.disable_new_startup_entries) 'no shortcut, no startup'
}
Invoke-AutTest 'OP 2026-11-27 family pick: newest .NET / Java LTS from REAL winget search ids (G16 2026-11-27)' {
    $dn = @('Microsoft.DotNet.DesktopRuntime.5', 'Microsoft.DotNet.DesktopRuntime.6', 'Microsoft.DotNet.DesktopRuntime.6.x86', 'Microsoft.DotNet.DesktopRuntime.8', 'Microsoft.DotNet.DesktopRuntime.8.arm64', 'Microsoft.DotNet.DesktopRuntime.9', 'Microsoft.DotNet.DesktopRuntime.10', 'Microsoft.DotNet.DesktopRuntime.Preview', 'Microsoft.DotNet.DesktopRuntime.11')
    Assert-Equal 'Microsoft.DotNet.DesktopRuntime.11' (Select-AutFamilyId -Ids $dn -Family 'dotnet-desktop' -Track 'latest')
    Assert-Equal 'Microsoft.DotNet.DesktopRuntime.10' (Select-AutFamilyId -Ids $dn -Family 'dotnet-desktop' -Track 'lts')
    $jr = @('EclipseAdoptium.Temurin.8.JRE', 'EclipseAdoptium.Temurin.11.JRE', 'EclipseAdoptium.Temurin.19.JRE.x86', 'EclipseAdoptium.Temurin.21.JRE', 'EclipseAdoptium.Temurin.25.JRE', 'EclipseAdoptium.Temurin.26.JRE', 'EclipseAdoptium.Temurin.27.JRE')
    Assert-Equal 'EclipseAdoptium.Temurin.25.JRE' (Select-AutFamilyId -Ids $jr -Family 'temurin-jre' -Track 'lts')
    Assert-Equal 'EclipseAdoptium.Temurin.27.JRE' (Select-AutFamilyId -Ids $jr -Family 'temurin-jre' -Track 'latest')
    Assert-True ((Test-AutJavaLts 8) -and (Test-AutJavaLts 21) -and (Test-AutJavaLts 29) -and -not (Test-AutJavaLts 27)) 'LTS rule'
    Assert-True ($null -eq (Select-AutFamilyId -Ids @() -Family 'temurin-jre')) 'nothing found'
}
Invoke-AutTest 'OP 2026-11-27 OS architecture, also from a 32-bit process' {
    Assert-Equal 'x64' (Get-AutOsArch -ProcessorArchitecture 'AMD64' -ProcessorArchiteW6432 '')
    Assert-Equal 'x64' (Get-AutOsArch -ProcessorArchitecture 'x86' -ProcessorArchiteW6432 'AMD64')
    Assert-Equal 'arm64' (Get-AutOsArch -ProcessorArchitecture 'ARM64' -ProcessorArchiteW6432 '')
    Assert-Equal 'x86' (Get-AutOsArch -ProcessorArchitecture 'x86' -ProcessorArchiteW6432 '')
}
Invoke-AutTest 'OP 2026-11-27 baseline plan: present apps left alone, missing installed, unresolved family reported' {
    $c = Get-AutBaselineConfig -ToolRoot $global:AutTestRoot
    $plan = @(Get-AutBaselinePlan -Apps @($c.apps) -ResolvedIds @{ dotnet = 'Microsoft.DotNet.DesktopRuntime.11' } -Present @{ '7zip' = 'installed: 7-Zip 26.06'; irfanview = 'installed: IrfanView' })
    $a = @{}; foreach ($p in $plan) { $a[$p.Key] = $p.Action }
    Assert-Equal 'present' $a['7zip']; Assert-Equal 'present' $a['irfanview']
    Assert-Equal 'install' $a['klite']; Assert-Equal 'install' $a['dotnet']; Assert-Equal 'install' $a['powertoys']
    Assert-Equal 'unresolved' $a['java']
    Assert-Equal 'powertoys-startup-off' (@($plan | Where-Object { $_.Key -eq 'powertoys' })[0].Post)
}
Invoke-AutTest 'OP 2026-11-27 autostart diff: only new items; tasks only with a logon/boot trigger' {
    $b = @([pscustomobject]@{ Kind = 'desktop'; Key = 'desktop|c:\users\public\desktop\edge.lnk'; Data = 'x' })
    $a = $b + @(
        [pscustomobject]@{ Kind = 'desktop'; Key = 'desktop|c:\users\public\desktop\irfanview.lnk'; Data = 'x' },
        [pscustomobject]@{ Kind = 'run'; Key = 'run|hklm\run|klite'; Data = 'x' },
        [pscustomobject]@{ Kind = 'task'; Key = 'task|\powertoys\autorun for t'; Data = 'MSFT_TaskLogonTrigger|Ready' },
        [pscustomobject]@{ Kind = 'task'; Key = 'task|\other\daily'; Data = 'MSFT_TaskDailyTrigger|Ready' })
    $n = @(Compare-AutAutostart -Before $b -After $a)
    Assert-Equal 3 $n.Count
    Assert-True (@($n | Where-Object { $_.Key -like 'task|\other*' }).Count -eq 0) 'daily task is not a startup entry'
}
Invoke-AutTest 'OP 2026-11-27 write guard: baseline installs and cleanup refuse in Audit' {
    $c = @{ Mode = 'Audit' }
    Assert-Throws { Install-AutBaselineApp -Context $c -WingetPath 'C:\nowhere\winget.exe' -Id 'X.Y' -CodeTable @{} } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Remove-AutNewAutostart -Context $c -Item ([pscustomobject]@{ Kind = 'run'; Name = 'n'; Location = 'l'; Data = 'd' }) -BackupDir $global:AutTestTemp } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Set-AutPowerToysStartupOff -Context $c -BackupDir $global:AutTestTemp } -Like 'WRITE-BLOCKED*'
}
Invoke-AutTest 'OP 2026-11-27 autostart snapshot reads this machine without errors (read only)' {
    $s = @(Get-AutAutostartSnapshot)
    Assert-True ($s.Count -gt 0) 'some entries'
    Assert-True (@($s | Where-Object { @('desktop', 'startupfolder', 'run', 'task') -notcontains $_.Kind }).Count -eq 0) 'known kinds'
}

# --- 2026-11-28 VM broken-3: inbox winget 1.11 ---------------------------------------------
Invoke-AutTest 'P3 table parser (VM broken-3): winget 1.11 spinner on the header line, overwritten with CR (real capture)' {
    $t = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'tests\fixtures\winget-1.11-search-dotnet-spinner.txt'))
    $ids = @(ConvertFrom-AutWingetTable -Text $t | ForEach-Object { $_.Id })
    Assert-True ($ids -contains 'Microsoft.DotNet.DesktopRuntime.11') ('ids: ' + ($ids -join ', '))
    Assert-True ($ids -contains 'Microsoft.DotNet.DesktopRuntime.8') 'DesktopRuntime.8 missing'
    Assert-Equal 'Microsoft.DotNet.DesktopRuntime.11' (Select-AutFamilyId -Family 'dotnet-desktop' -Ids $ids -Track 'latest') 'family pick from the 1.11 output'
}
Invoke-AutTest 'P3 optional winget arguments (live G16 winget, read only): known option listed, unknown not' {
    $wg = (Get-Command winget -ErrorAction SilentlyContinue).Source   # presence test
    if (-not $wg) { return }
    Assert-True (Test-AutWingetOption -WingetPath $wg -Command 'install' -Option '--silent' -ArtifactDir $global:AutTestTemp) '--silent not found in install --help'
    Assert-True (-not (Test-AutWingetOption -WingetPath $wg -Command 'install' -Option '--no-such-option-aut' -ArtifactDir $global:AutTestTemp)) 'made-up option reported as supported'
    $a = @(Get-AutWingetOptionalArgs -WingetPath $wg -Command 'upgrade' -LogPath 'C:\x.log' -ArtifactDir $global:AutTestTemp)
    Assert-True ($a -contains '--log') ('optional args: ' + ($a -join ' '))
}
Invoke-AutTest 'P14 (VM broken-3): Windows Update client events are matched to the failed update by KB; live read works' {
    $ev = @([pscustomobject]@{ TimeUtc = 't'; Id = 20; Message = 'Installation Failure: Windows failed to install the following update with error 0x800F0922: 2026-11 Security Update (KB5132061).' }, [pscustomobject]@{ TimeUtc = 't'; Id = 19; Message = 'Installation Successful: ... (KB5127694).' })
    $m = @(Select-AutWuEventsForUpdate -Events $ev -KBs @('KB5132061'))
    Assert-Equal 1 $m.Count; Assert-Equal 20 $m[0].Id
    Assert-Equal 0 @(Select-AutWuEventsForUpdate -Events $ev -KBs @()).Count 'no KB = no match'
    $null = @(Get-AutWuClientEvents -Since (Get-Date).AddDays(-2))
}
