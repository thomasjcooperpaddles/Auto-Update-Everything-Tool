# Health.psm1 / S02 tests. Event and battery fixtures are REAL G16 captures
# (2026-11-26). Live checks are read-only.
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Preflight.psm1') -Force -DisableNameChecking
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Health.psm1') -Force -DisableNameChecking

# 5.1 ConvertFrom-Json emits a top-level array as ONE object (verified
# 2026-11-26), so unwrap it with foreach.
$fxEvents = @()
foreach ($x in ([IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'tests\fixtures\health_events_G16_2026-11-26.json')) | ConvertFrom-Json)) { $fxEvents += $x }
$th = (Import-AutConfig -Path (Join-Path $global:AutTestRoot 'config\settings.json')).health

Invoke-AutTest 'P7 attribution: real disk 153 on Disk 2 (USB, now detached) is External' {
    $r = $fxEvents | Where-Object { $_.ProviderName -eq 'disk' -and $_.Id -eq 153 } | Select-Object -First 1
    $a = Resolve-AutEventDisk -Record $r -InternalDisks @(0, 1) -LetterMap @{ 'C:' = 0; 'D:' = 1 }
    Assert-Equal 'External' $a.Attribution $a.Why
    Assert-Equal 2 $a.DiskNumber
}
Invoke-AutTest 'P7 attribution: the same event counts as Internal if disk 2 were internal' {
    $r = $fxEvents | Where-Object { $_.ProviderName -eq 'disk' -and $_.Id -eq 153 } | Select-Object -First 1
    Assert-Equal 'Internal' (Resolve-AutEventDisk -Record $r -InternalDisks @(0, 2) -LetterMap @{}).Attribution
}
Invoke-AutTest 'P7 attribution: real Ntfs 55 on H: (not mounted now) is External' {
    $r = $fxEvents | Where-Object { $_.Id -eq 55 } | Select-Object -First 1
    $a = Resolve-AutEventDisk -Record $r -InternalDisks @(0, 1) -LetterMap @{ 'C:' = 0; 'D:' = 1 }
    Assert-Equal 'External' $a.Attribution $a.Why
}
Invoke-AutTest 'P7 attribution: real Ntfs 55 maps to Internal when H: is an internal volume' {
    $r = $fxEvents | Where-Object { $_.Id -eq 55 } | Select-Object -First 1
    Assert-Equal 'Internal' (Resolve-AutEventDisk -Record $r -InternalDisks @(0) -LetterMap @{ 'H:' = 0 }).Attribution
}
Invoke-AutTest 'P7 attribution: real Ntfs 140 carries BusType 7 -> External even if E: is mounted' {
    $r = $fxEvents | Where-Object { $_.Id -eq 140 } | Select-Object -First 1
    Assert-Equal 'External' (Resolve-AutEventDisk -Record $r -InternalDisks @(0) -LetterMap @{ 'E:' = 0 }).Attribution
}

Invoke-AutTest 'P7 verdict: the G16 real events (all external) do NOT fail the gate' {
    $disks = @([pscustomobject]@{ FriendlyName = 'nvme0'; IsExternal = $false; HealthStatus = 'Healthy'; Counters = $null })
    $v = Get-AutHealthVerdict -Disks $disks -Records $fxEvents -InternalDisks @(0, 1) -LetterMap @{ 'C:' = 0; 'D:' = 1 } -Thresholds $th
    Assert-Equal 'Pass' $v.Gate (($v.Fails) -join ' | ')
    Assert-True (@($v.Warns | Where-Object { $_ -match 'WHEA-Logger 17' }).Count -eq 1) ('WHEA 17 not warned: ' + ($v.Warns -join ' | '))
}
Invoke-AutTest 'P7 verdict: the same Ntfs 55 on an internal volume FAILS the gate' {
    $disks = @([pscustomobject]@{ FriendlyName = 'nvme0'; IsExternal = $false; HealthStatus = 'Healthy'; Counters = $null })
    $v = Get-AutHealthVerdict -Disks $disks -Records $fxEvents -InternalDisks @(0) -LetterMap @{ 'H:' = 0 } -Thresholds $th
    Assert-Equal 'Fail' $v.Gate
    Assert-True (@($v.Fails | Where-Object { $_ -match 'Ntfs 55' }).Count -eq 1) ($v.Fails -join ' | ')
}
Invoke-AutTest 'P7 verdict: real disk-153 burst counts against the threshold only when internal' {
    $recs = @($fxEvents | Where-Object { $_.Id -eq 153 })
    $th2 = [pscustomobject]@{ wear_fail_pct = 90; wear_warn_pct = 80; timeout_events_fail = 2; battery_worn_wear_pct = 20; battery_replace_wear_pct = 40 }
    $ext = Get-AutHealthVerdict -Records $recs -InternalDisks @(0) -Thresholds $th2
    Assert-Equal 'Pass' $ext.Gate
    $int = Get-AutHealthVerdict -Records $recs -InternalDisks @(2) -Thresholds $th2
    Assert-Equal 'Fail' $int.Gate ('3 internal 153s > 2 should fail: ' + ($int.Fails -join ' | '))
}
Invoke-AutTest 'P7 verdict: Ntfs 98 Information (healthy) ignored, Warning warns' {
    $recs = @($fxEvents | Where-Object { $_.Id -eq 98 })
    $v = Get-AutHealthVerdict -Records $recs -InternalDisks @(0) -LetterMap @{ 'H:' = 0; 'E:' = 0; 'I:' = 0 } -Thresholds $th
    Assert-Equal 'Pass' $v.Gate
    Assert-True (@($v.Warns | Where-Object { $_ -match 'Warning level' }).Count -eq 1) ($v.Warns -join ' | ')
}
Invoke-AutTest 'P7 verdict: disk health Warning / Unhealthy and wear thresholds' {
    $d = @(
        [pscustomobject]@{ FriendlyName = 'a'; IsExternal = $false; HealthStatus = 'Warning'; Counters = $null },
        [pscustomobject]@{ FriendlyName = 'b'; IsExternal = $true; HealthStatus = 'Unhealthy'; Counters = $null },
        [pscustomobject]@{ FriendlyName = 'c'; IsExternal = $false; HealthStatus = 'Healthy'; Counters = [ordered]@{ Wear = 85 } },
        [pscustomobject]@{ FriendlyName = 'e'; IsExternal = $false; HealthStatus = 'Healthy'; Counters = [ordered]@{ Wear = 95 } }
    )
    $v = Get-AutHealthVerdict -Disks $d -Thresholds $th
    Assert-Equal 'Fail' $v.Gate
    Assert-True (@($v.Fails | Where-Object { $_ -match ' a HealthStatus Warning' }).Count -eq 1) 'internal Warning not failed'
    Assert-True (@($v.Fails | Where-Object { $_ -match ' b ' }).Count -eq 0) 'external disk gated the run'
    Assert-True (@($v.Warns | Where-Object { $_ -match ' c wear 85' }).Count -eq 1) 'wear 85 not warned'
    Assert-True (@($v.Fails | Where-Object { $_ -match ' e wear 95' }).Count -eq 1) 'wear 95 not failed'
}
Invoke-AutTest 'P7 verdict: WHEA 18 (fatal hardware) fails without a disk' {
    $r = [pscustomobject]@{ ProviderName = 'Microsoft-Windows-WHEA-Logger'; Id = 18; Level = 2; Properties = @(); EventData = [ordered]@{} }
    Assert-Equal 'Fail' (Get-AutHealthVerdict -Records @($r) -Thresholds $th).Gate
}

Invoke-AutTest 'P7 trend: rise warns, rise twice in a row is Critical, drop is a reset' {
    $p1 = [pscustomobject]@{ counters = [pscustomobject]@{ ReadErrorsUncorrected = 0 } }
    $p2 = [pscustomobject]@{ counters = [pscustomobject]@{ ReadErrorsUncorrected = 1 } }
    $f1 = @(Get-AutTrendFlags -DiskName 'd' -Previous @($p1) -Current ([ordered]@{ ReadErrorsUncorrected = 1 }))
    Assert-Equal 'Warn' $f1[0].Severity
    $f2 = @(Get-AutTrendFlags -DiskName 'd' -Previous @($p1, $p2) -Current ([ordered]@{ ReadErrorsUncorrected = 3 }))
    Assert-Equal 'Critical' $f2[0].Severity
    $f3 = @(Get-AutTrendFlags -DiskName 'd' -Previous @($p2) -Current ([ordered]@{ ReadErrorsUncorrected = 0 }))
    Assert-Equal 'Info' $f3[0].Severity
    Assert-Equal 0 @(Get-AutTrendFlags -DiskName 'd' -Previous @($p2) -Current ([ordered]@{ ReadErrorsUncorrected = $null })).Count 'null should be unknown, not a flag'
}
Invoke-AutTest 'P7 trend: history file round-trips and the second run compares' {
    $sd = Join-Path $global:AutTestTemp ('hist_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $sd | Out-Null
    $d1 = @([pscustomobject]@{ FriendlyName = 'x'; IsExternal = $false; HealthStatus = 'Healthy'; HistoryKey = 'K1'; Counters = [ordered]@{ ReadErrorsUncorrected = 0 }; CountersError = $null })
    $d2 = @([pscustomobject]@{ FriendlyName = 'x'; IsExternal = $false; HealthStatus = 'Healthy'; HistoryKey = 'K1'; Counters = [ordered]@{ ReadErrorsUncorrected = 4 }; CountersError = $null })
    Assert-Equal 0 @(Update-AutDiskHistory -StateDir $sd -RunId 'r1' -Disks $d1).Count
    $f = @(Update-AutDiskHistory -StateDir $sd -RunId 'r2' -Disks $d2)
    Assert-Equal 1 $f.Count
    Assert-True ($f[0].Text -match '0 -> 4') $f[0].Text
}

Invoke-AutTest 'P7 battery: REAL G16 report parses (84292 design, 46489 full, 74 cycles)' {
    $b = @(ConvertFrom-AutBatteryXml -Xml ([IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'tests\fixtures\battery_report_G16_2026-11-26.xml'))) -Thresholds $th)
    Assert-Equal 1 $b.Count
    Assert-Equal 84292 $b[0].DesignMWh
    Assert-Equal 46489 $b[0].FullMWh
    Assert-Equal 74 $b[0].CycleCount
    Assert-Equal 44.8 $b[0].WearPct
    Assert-Equal 'replace' $b[0].Band
}

Invoke-AutTest 'P7 live: disk health reads; counters need admin and are reported, not fatal' {
    $d = @(Get-AutPhysicalDiskHealth)
    Assert-True ($d.Count -ge 1) 'no disks'
    if (-not (Test-AutElevated)) { Assert-True ($null -ne $d[0].CountersError) 'unelevated counters should report an error' }
}
Invoke-AutTest 'P7 live: event collection skips absent providers and raises no errors' {
    $e = Get-AutHealthEvents -Days 30
    Assert-Equal 0 @($e.Errors).Count ($e.Errors -join ' | ')
    if ($env:COMPUTERNAME -eq 'DESKTOP-62SE062') { Assert-True (@($e.ProvidersAbsent) -contains 'iaStorAC') 'iaStorAC should be absent on the G16' }
}
Invoke-AutTest 'P7 live: RAM report (G16: 2 x 4800 MT/s)' {
    $r = Get-AutRamReport
    Assert-True (@($r.Modules).Count -ge 1) 'no modules'
    if ($env:COMPUTERNAME -eq 'DESKTOP-62SE062') { Assert-Equal 4800 $r.Modules[0].ConfiguredMTs }
}
