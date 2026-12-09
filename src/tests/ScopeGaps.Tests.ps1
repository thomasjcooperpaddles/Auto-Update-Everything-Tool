# Scope gaps found 2026-11-26 by comparing the build with the original scope
# conversation ("Computer auto-updater project scope"): #18 crash->driver
# linkage, #4 Patch My PC run, #21 network reset. Pure logic, live READ-only
# probes, and Audit-mode refusals; nothing is changed.
foreach ($fm in 'Diagnose', 'StoreApps', 'Repair', 'Winget') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }
$audit = @{ Mode = 'Audit'; RunId = 't'; RunFolder = $global:AutTestTemp }

# --- #18 --------------------------------------------------------------------------------------
$drivers = @([pscustomobject]@{ Name = 'nvlddmkm'; PathName = 'C:\WINDOWS\System32\DriverStore\FileRepository\nv_dispi.inf_amd64_x\nvlddmkm.sys' },
             [pscustomobject]@{ Name = 'pci'; PathName = '"C:\WINDOWS\System32\drivers\pci.sys"' })
$pnp = @([pscustomobject]@{ Name = 'NVIDIA GeForce RTX 4070 Laptop GPU'; PNPDeviceID = 'PCI\VEN_10DE&DEV_2820\4&1'; Service = 'nvlddmkm'; HardwareID = @('PCI\VEN_10DE&DEV_2820&SUBSYS_0C1C1028', 'PCI\VEN_10DE&DEV_2820') },
         [pscustomobject]@{ Name = 'Other'; PNPDeviceID = 'X'; Service = 'other'; HardwareID = @('X') })
Invoke-AutTest '#18: crash image -> driver service -> device with hardware ids' {
    $l = Resolve-AutBugcheckDriver -Image 'nvlddmkm.sys' -SystemDrivers $drivers -PnpEntities $pnp
    Assert-Equal 'nvlddmkm' $l.Service
    Assert-Equal 1 @($l.Devices).Count
    Assert-Equal 'PCI\VEN_10DE&DEV_2820' $l.Devices[0].HardwareIds[1]
}
Invoke-AutTest '#18: MODULE_NAME without extension and a quoted driver path resolve; unknown image is null' {
    Assert-Equal 'pci' (Resolve-AutBugcheckDriver -Image 'pci' -SystemDrivers $drivers -PnpEntities $pnp).Service
    Assert-True ($null -eq (Resolve-AutBugcheckDriver -Image 'ntoskrnl.exe' -SystemDrivers $drivers -PnpEntities $pnp)) 'kernel image is not a device driver'
}
Invoke-AutTest '#18: a WU driver for the crashing device is recognised; others are not' {
    $l = Resolve-AutBugcheckDriver -Image 'nvlddmkm.sys' -SystemDrivers $drivers -PnpEntities $pnp
    Assert-True ($null -ne (Test-AutUpdateLinkedToCrash -Record ([pscustomobject]@{ DriverHardwareID = 'pci\ven_10de&dev_2820' }) -Links @($l))) 'case-insensitive match'
    Assert-True ($null -eq (Test-AutUpdateLinkedToCrash -Record ([pscustomobject]@{ DriverHardwareID = 'USB\VID_1234' }) -Links @($l))) 'other device'
    Assert-True ($null -eq (Test-AutUpdateLinkedToCrash -Record ([pscustomobject]@{ DriverHardwareID = $null }) -Links @($l))) 'software update'
}
Invoke-AutTest '#18: live driver/device inventory reads (read-only) and resolves a real loaded driver' {
    $in = Get-AutBugcheckDriverInputs
    Assert-True (@($in.SystemDrivers).Count -gt 20) 'drivers'
    Assert-True (@($in.PnpEntities).Count -gt 20) 'devices'
    $l = Resolve-AutBugcheckDriver -Image 'ACPI.sys' -SystemDrivers @($in.SystemDrivers) -PnpEntities @($in.PnpEntities)
    Assert-True ($null -ne $l -and $l.Service -ieq 'ACPI') 'ACPI.sys resolves'
}
Invoke-AutTest '#18: S03 links dumps and S10 orders crash-linked drivers first (static wiring check)' {
    $s3 = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S03.psm1'))
    $s10 = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S10.psm1'))
    Assert-True ($s3 -match 'Resolve-AutBugcheckDriver' -and $s3 -match "CrashDriverLinks") 'S03'
    Assert-True ($s10 -match 'Test-AutUpdateLinkedToCrash' -and $s10 -match 'prioritised') 'S10'
}

# --- #4 ---------------------------------------------------------------------------------------
Invoke-AutTest '#4: Patch My PC runs only from a hash-verified copy' {
    Assert-True ($null -eq (Get-AutPatchMyPcExe -Bundled @() -ToolRoot 'X:\').Path) 'absent'
    $bad = Get-AutPatchMyPcExe -Bundled @([pscustomobject]@{ Name = 'PatchMyPC'; File = 'X:\tools\PatchMyPC\p.exe'; Ok = $false; Reason = 'SHA-256 mismatch' }) -ToolRoot 'X:\'
    Assert-True ($null -eq $bad.Path -and $bad.Reason -match 'mismatch') 'mismatch'
    Assert-Equal 'X:\tools\PatchMyPC\p.exe' (Get-AutPatchMyPcExe -Bundled @([pscustomobject]@{ Name = 'PatchMyPC'; File = 'X:\tools\PatchMyPC\p.exe'; Ok = $true; Reason = 'hash matches' }) -ToolRoot 'X:\').Path
}
Invoke-AutTest '#4: result judged by installed versions, not the exit code' {
    $b = @([pscustomobject]@{ Key = 'k1'; DisplayName = 'App1'; DisplayVersion = '1.0'; InstallLocation = 'C:\A1' }, [pscustomobject]@{ Key = 'k2'; DisplayName = 'App2'; DisplayVersion = '2.0'; InstallLocation = 'C:\A2' })
    $a = @([pscustomobject]@{ Key = 'k1'; DisplayName = 'App1'; DisplayVersion = '1.1'; InstallLocation = 'C:\A1v' }, [pscustomobject]@{ Key = 'k2'; DisplayName = 'App2'; DisplayVersion = '2.0'; InstallLocation = 'C:\A2' }, [pscustomobject]@{ Key = 'k3'; DisplayName = 'New'; DisplayVersion = '1'; InstallLocation = '' })
    $c = Compare-AutArpSnapshots -Before $b -After $a
    Assert-Equal 1 @($c.Changed).Count; Assert-Equal 'App1' $c.Changed[0].Name; Assert-Equal '1.1' $c.Changed[0].After
    Assert-Equal 'C:\A1' $c.Changed[0].OldLocation   # feeds the S11 firewall reconcile (#7)
    Assert-Equal 'New' @($c.Added)[0]
}
Invoke-AutTest '#4: Patch My PC refuses in Audit; settings carry its arguments; S10 no longer just skips it' {
    Assert-Throws { Invoke-AutPatchMyPc -Context $audit -ExePath 'C:\nope.exe' } -Like 'WRITE-BLOCKED*'
    $cfg = Get-Content -LiteralPath (Join-Path $global:AutTestRoot 'config\settings.json') -Raw | ConvertFrom-Json
    Assert-Equal '/silent' @($cfg.patchmypc.args)[0]
    Assert-True (-not ([IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S10.psm1')) -match 'P4\.1 spike on a VM first')) 'old skip message still present'
}

# --- #21 --------------------------------------------------------------------------------------
Invoke-AutTest '#21: network reset is safe only with DHCP physical adapters' {
    $wifi = [pscustomobject]@{ Name = 'Wi-Fi'; Description = 'Intel(R) Wi-Fi 6E AX211 160MHz'; Up = $true; DhcpV4 = $true; HasIPv4 = $true }
    Assert-True (Test-AutNetworkResetSafe -Adapters @($wifi)).Safe 'plain DHCP Wi-Fi'
    $static = [pscustomobject]@{ Name = 'Ethernet'; Description = 'Realtek PCIe 2.5GbE'; Up = $true; DhcpV4 = $false; HasIPv4 = $true }
    Assert-True (-not (Test-AutNetworkResetSafe -Adapters @($wifi, $static)).Safe) 'static IPv4'
    foreach ($d in 'WireGuard Tunnel', 'ProtonVPN TUN', 'Tailscale Tunnel', 'Hyper-V Virtual Ethernet Adapter', 'VirtualBox Host-Only Ethernet Adapter', 'TAP-Windows Adapter V9') {
        Assert-True (-not (Test-AutNetworkResetSafe -Adapters @($wifi, [pscustomobject]@{ Name = 'x'; Description = $d; Up = $false; DhcpV4 = $true; HasIPv4 = $false })).Safe) $d
    }
    $down = [pscustomobject]@{ Name = 'Ethernet 2'; Description = 'Realtek USB GbE'; Up = $false; DhcpV4 = $false; HasIPv4 = $false }
    Assert-True (Test-AutNetworkResetSafe -Adapters @($wifi, $down)).Safe 'unplugged adapter with no address does not block'
}
Invoke-AutTest '#21: live adapter read (read-only); winsock reset refuses in Audit' {
    $in = @(Get-AutNetworkResetInputs)
    Assert-True ($in.Count -gt 0) 'adapters'
    $v = Test-AutNetworkResetSafe -Adapters $in
    Assert-True ($v.Safe -is [bool]) 'verdict'
    Assert-Throws { Invoke-AutWinsockReset -Context $audit } -Like 'WRITE-BLOCKED*'
}
Invoke-AutTest '#21: the no-internet rule escalates to winsock; int ip reset is never used' {
    $r = @((Get-Content -LiteralPath (Join-Path $global:AutTestRoot 'rules\core-v1.json') -Raw | ConvertFrom-Json).rules | Where-Object { $_.id -eq 'net-offline-dns' })[0]
    Assert-True ([bool]$r.fix.params.escalate_winsock) 'escalate_winsock'
    $src = (Get-ChildItem -LiteralPath (Join-Path $global:AutTestRoot 'src') -Recurse -Filter '*.psm1' | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
    Assert-True (-not ($src -match "ArgumentList @\('int', 'ip', 'reset'")) 'int ip reset must never be run'
    $l = Import-AutRules -ToolRoot $global:AutTestRoot
    Assert-Equal 0 @($l.Errors).Count ('rule errors: ' + (@($l.Errors) -join '; '))
}
