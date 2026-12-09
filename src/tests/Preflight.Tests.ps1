# Preflight.psm1 tests. Pure classifiers use REAL values captured on the G16
# (2026-11-26 probe) or documented enum values; live collectors are
# read-only and run unelevated.
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Preflight.psm1') -Force -DisableNameChecking

# --- edition ------------------------------------------------------------------
Invoke-AutTest 'P1.2 edition: SKU table (101 = G16 real value)' {
    Assert-Equal 'Home' (ConvertTo-AutEditionClass -Sku 101)
    Assert-Equal 'Home' (ConvertTo-AutEditionClass -Sku 100)
    Assert-Equal 'Pro' (ConvertTo-AutEditionClass -Sku 48)
    Assert-Equal 'Pro' (ConvertTo-AutEditionClass -Sku 161)
    Assert-Equal 'Enterprise' (ConvertTo-AutEditionClass -Sku 4)
    Assert-Equal 'Education' (ConvertTo-AutEditionClass -Sku 121)
    Assert-Equal 'Other' (ConvertTo-AutEditionClass -Sku 0)
}

# --- laptop -------------------------------------------------------------------
Invoke-AutTest 'P1.3 laptop: chassis 10 + battery (G16 real) is a laptop' {
    Assert-True (Test-AutPortableChassis -ChassisTypes @(10) -BatteryPresent $true).IsLaptop
}
Invoke-AutTest 'P1.3 laptop: 12/18/21 are NOT portable (corrected set)' {
    foreach ($c in 12, 18, 21) { Assert-True (-not (Test-AutPortableChassis -ChassisTypes @($c) -BatteryPresent $false).IsLaptop) ('chassis ' + $c) }
}
Invoke-AutTest 'P1.3 laptop: desktop chassis with a battery (UPS) is not a laptop' {
    Assert-True (-not (Test-AutPortableChassis -ChassisTypes @(3) -BatteryPresent $true).IsLaptop)
}
Invoke-AutTest 'P1.3 laptop: unknown chassis with a battery counts as laptop' {
    Assert-True (Test-AutPortableChassis -ChassisTypes @(2) -BatteryPresent $true).IsLaptop
}
Invoke-AutTest 'P1.3 laptop: 30/31/32 tablet/convertible/detachable are portable' {
    foreach ($c in 30, 31, 32) { Assert-True (Test-AutPortableChassis -ChassisTypes @($c) -BatteryPresent $false).IsLaptop ('chassis ' + $c) }
}

# --- BitLocker verdict (documented ConversionStatus/ProtectionStatus values) ---
function New-AutTestVol($Letter, $Ext, $Conv, $Prot, $Ret = 0) {
    return [pscustomobject]@{ DriveLetter = $Letter; DeviceId = $null; IsExternal = $Ext; ConversionStatus = $Conv; ConvReturn = [uint32]$Ret; ProtectionStatus = $Prot; EncryptionPercentage = 0; ConversionName = 'x' }
}
Invoke-AutTest 'P1.4 BitLocker: all internal fully decrypted -> not blocked' {
    $v = ConvertTo-AutEncryptionVerdict -Volumes @((New-AutTestVol 'C:' $false 0 0), (New-AutTestVol 'D:' $false 0 0))
    Assert-True (-not $v.Blocked)
}
Invoke-AutTest 'P1.4 BitLocker: Home clear key (encrypted, protection OFF) blocks' {
    $v = ConvertTo-AutEncryptionVerdict -Volumes @(New-AutTestVol 'C:' $false 1 0)
    Assert-True $v.Blocked 'clear key must block: never decide on ProtectionStatus'
}
Invoke-AutTest 'P1.4 BitLocker: decrypting / paused / encrypting all block' {
    foreach ($cs in 2, 3, 4, 5) { Assert-True (ConvertTo-AutEncryptionVerdict -Volumes @(New-AutTestVol 'C:' $false $cs 1)).Blocked ('status ' + $cs) }
}
Invoke-AutTest 'P1.4 BitLocker: locked volume (0x80310000) blocks' {
    Assert-True (ConvertTo-AutEncryptionVerdict -Volumes @(New-AutTestVol 'D:' $false $null 2 2150694912)).Blocked
}
Invoke-AutTest 'P1.4 BitLocker: unreadable status (null) blocks' {
    Assert-True (ConvertTo-AutEncryptionVerdict -Volumes @(New-AutTestVol 'D:' $false $null $null)).Blocked
}
Invoke-AutTest 'P1.4 BitLocker: encrypted EXTERNAL volume is reported, not blocking (D-03)' {
    $v = ConvertTo-AutEncryptionVerdict -Volumes @((New-AutTestVol 'C:' $false 0 0), (New-AutTestVol 'E:' $true 1 1))
    Assert-True (-not $v.Blocked) 'external blocked the run'
    Assert-Equal 1 @($v.External).Count
}
Invoke-AutTest 'P1.4 BitLocker: message uses Settings for Home, Control Panel for Pro' {
    $b = @(New-AutTestVol 'C:' $false 1 0)
    Assert-True ((Get-AutBitLockerMessage -EditionClass 'Home' -Blocking $b -Windows 'Windows 11') -match 'Privacy & security > Device encryption')
    Assert-True ((Get-AutBitLockerMessage -EditionClass 'Pro' -Blocking $b -Windows 'Windows 11') -match 'Control Panel.*Manage BitLocker')
}
Invoke-AutTest 'P1.4 BitLocker: unelevated WMI read is reported as unavailable, not as decrypted' {
    if (Test-AutElevated) { return }   # elevated runs read the real state instead
    $e = Get-AutEncryptionState
    Assert-True (-not $e.Available) 'claimed available unelevated'
    Assert-True ($e.Error -match 'Access denied') ('error: ' + $e.Error)
}
Invoke-AutTest 'P1.4 manage-bde: volume letters from the REAL elevated capture (G16, 2026-11-26)' {
    $txt = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'tests\fixtures\manage-bde_status_G16_2026-11-26.txt'))
    $l = @(ConvertFrom-AutManageBdeVolumes -Text $txt)
    Assert-Equal 2 $l.Count
    Assert-Equal 'C:' $l[0]
    Assert-Equal 'D:' $l[1]
}

# --- clock ------------------------------------------------------------------------
Invoke-AutTest 'P1.10 clock: parses the REAL w32tm stripchart capture (G16)' {
    $txt = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'tests\fixtures\w32tm_stripchart_G16_2026-11-26.txt'))
    $s = @(ConvertFrom-AutStripchart -Text $txt)
    Assert-Equal 3 $s.Count
    Assert-True ([math]::Abs($s[0] - (-0.0260693)) -lt 1e-9) ('first sample ' + $s[0])
    $m = Get-AutMedian -Values $s
    Assert-True ([math]::Abs($m - (-0.02527)) -lt 1e-6) ('median ' + $m)
}
Invoke-AutTest 'P1.10 clock: comma decimals and error lines' {
    $s = @(ConvertFrom-AutStripchart -Text "00:28:41, +01,5000000s`r`n00:28:43, error: 0x800705B4")
    Assert-Equal 1 $s.Count
    Assert-Equal 1.5 $s[0]
}

# --- power ------------------------------------------------------------------------
Invoke-AutTest 'P1.6 power: ACLineStatus mapping (0/1/255)' {
    Assert-Equal 'Offline' (ConvertTo-AutAcState -ACLineStatus 0)
    Assert-Equal 'Online' (ConvertTo-AutAcState -ACLineStatus 1)
    Assert-Equal 'Unknown' (ConvertTo-AutAcState -ACLineStatus 255)
}

# --- bundled tools (B13) ----------------------------------------------------------
Invoke-AutTest 'P1.9 tools: SOURCE.json hash match / mismatch / missing' {
    $root = Join-Path $global:AutTestTemp ('tools_' + [guid]::NewGuid().ToString('N'))
    $good = Join-Path $root 'tools\good'; $bad = Join-Path $root 'tools\bad'; $none = Join-Path $root 'tools\none'
    New-Item -ItemType Directory -Path $good, $bad, $none -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $good 'x.bin'), 'hello'); [IO.File]::WriteAllText((Join-Path $bad 'x.bin'), 'hello')
    $h = (Get-FileHash -LiteralPath (Join-Path $good 'x.bin')).Hash
    [IO.File]::WriteAllText((Join-Path $good 'SOURCE.json'), ('{"file":"x.bin","sha256":"' + $h.ToLower() + '"}'))
    [IO.File]::WriteAllText((Join-Path $bad 'SOURCE.json'), '{"file":"x.bin","sha256":"00"}')
    $r = @(Test-AutBundledTools -ToolRoot $root)
    Assert-Equal 3 $r.Count
    Assert-True (($r | Where-Object { $_.Name -eq 'good' }).Ok) 'good failed'
    Assert-True (-not ($r | Where-Object { $_.Name -eq 'bad' }).Ok) 'bad passed'
    Assert-True (($r | Where-Object { $_.Name -eq 'none' }).Reason -match 'SOURCE.json missing') 'missing not reported'
}

# --- live, read-only collectors on this machine ----------------------------------
Invoke-AutTest 'P1.1 live: identity reads (A1.1: G16 model)' {
    $i = Get-AutIdentity
    Assert-True ($i.Sku -gt 0) 'no SKU'
    Assert-True ($i.Build -ge 19041) ('build ' + $i.Build)
    if ($env:COMPUTERNAME -eq 'DESKTOP-62SE062') {
        Assert-Equal 'Dell G16 7630' $i.Model
        Assert-Equal 'Home' $i.EditionClass
        Assert-True $i.IsLaptop 'G16 not classed as laptop'
        Assert-Equal 'Windows 11' $i.Windows
    }
}
Invoke-AutTest 'P1.1 live: disk inventory trims serials and finds internal disks' {
    $d = @(Get-AutDiskInventory)
    Assert-True (@($d | Where-Object { -not $_.IsExternal }).Count -ge 1) 'no internal disk'
    foreach ($x in $d) {
        if ($null -ne $x.AdapterSerialNumber) { Assert-Equal $x.AdapterSerialNumber.Trim() $x.AdapterSerialNumber 'not trimmed' }
    }
}
Invoke-AutTest 'P1.5 live: pending-reboot check returns its documented shape' {
    $p = Get-AutPendingReboot
    Assert-True ($p.Pending -is [bool]) 'Pending not bool'
    Assert-Equal (@($p.Blocking).Count -gt 0) $p.Pending
}
Invoke-AutTest 'P1.6 live: GetSystemPowerStatus answers' {
    $p = Get-AutPowerState
    Assert-True $p.ApiOk 'API call failed'
    Assert-True (@('Online', 'Offline', 'Unknown') -contains $p.AcLine) $p.AcLine
}
Invoke-AutTest 'P1.7 live: system drive free space' {
    $f = Get-AutFreeSpace -DriveLetter $env:SystemDrive
    Assert-True ($f.FreeBytes -gt 0) 'no free bytes'
}
Invoke-AutTest 'P1.8 live: NCSI probe (needs network)' {
    $n = Test-AutInternet -TimeoutSec 10
    Assert-True $n.Online ('offline: ' + $n.Error)
    Assert-True $n.ContentMatch 'content mismatch'
}
Invoke-AutTest 'P1.9 live: winget found' {
    $w = Get-AutWingetPath
    Assert-True ($null -ne $w.Path) $w.How
}
