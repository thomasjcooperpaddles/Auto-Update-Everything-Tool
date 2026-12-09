# S01.psm1 - preflight, read only: identity, edition, laptop, BitLocker, pending
# restart, power, free space, internet, tooling, clock. Results land in Context.Preflight.
#   - BitLocker on an internal drive, or its state can't be read -> refused (exit 2)
#   - restart pending, or a laptop not on the charger -> write stages refused
#   - no internet -> Context.Offline; C: below the minimum -> Context.LowSystemSpace
# A check that fails never stops the stage, and a gate check fails SAFE: unknown
# identity / restart / power = writes refused, unknown space = low, unknown internet
# = offline, unknown encryption = refused.

Set-StrictMode -Version 2.0

function Add-AutWriteBlock {
    param([hashtable]$Context, [string]$Reason, [string]$Target)
    [void]$Context.WriteBlockReasons.Add($Reason)
    $Context.WriteBlocked = $true
    Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'skipped' -Target $Target -Message ('write stages refused: ' + $Reason) | Out-Null
}

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $art = Join-Path $Context.RunFolder 'artifacts'
    $pf = [ordered]@{}
    $Context.Preflight = $pf   # filled as checks finish
    $chk = @{ Stage = 'S01'; Module = 'Preflight'; Context = $Context }

    # Identity, edition, laptop.
    $id = Invoke-AutCheck @chk -Name 'identity' -Block {
        $i = Get-AutIdentity
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'found' -Target 'identity' -Method 'Win32_ComputerSystem/BIOS/OperatingSystem/SystemEnclosure/Battery/Processor/VideoController; HKLM CurrentVersion' -After $i -Message ($i.Manufacturer + ' ' + $i.Model + ', ' + $i.Windows + ' ' + $i.EditionClass + ' (SKU ' + $i.Sku + '), build ' + $i.Build + '.' + $i.Ubr + ' ' + $i.DisplayVersion + ', laptop=' + $i.IsLaptop) | Out-Null
        $i
    }
    if ($null -eq $id) {
        # Safe stand-in: treat it as a laptop (forces the AC check) with the strict privacy floor.
        $id = [pscustomobject]@{ Manufacturer = $null; Model = $null; BiosSerial = $null; OsCaption = $null; Build = 0; Ubr = 0; DisplayVersion = $null; Windows = 'Windows'; Sku = $null; EditionId = $null; EditionClass = 'Other'; IsLaptop = $true; BatteryPresent = $false; ConsoleUser = $null; ProcessUser = $null; Unknown = $true }
        Add-AutWriteBlock -Context $Context -Target 'identity' -Reason 'machine identity could not be read (edition, build and laptop are unknown)'
    }
    $pf.Identity = $id
    if ($id.EditionClass -eq 'Other') {
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'info' -Target ('SKU ' + $id.Sku) -Message 'edition not in the Home/Pro/Enterprise/Education table; later stages use the strict privacy floor' | Out-Null
    }
    if ($id.ConsoleUser -and $id.ProcessUser -and $id.ConsoleUser -ne $id.ProcessUser) {
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'info' -Target 'user' -After ([ordered]@{ console_user = $id.ConsoleUser; elevated_as = $id.ProcessUser }) -Message 'elevated as a different account than the signed-in user: per-user apps and winget of the signed-in user may be invisible' | Out-Null
    }

    $disks = @(Invoke-AutCheck @chk -Name 'disk inventory' -Default @() -Block {
        $d = @(Get-AutDiskInventory)
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'found' -Target 'disks' -Method 'Get-Disk + Get-PhysicalDisk' -After $d -Message ('' + @($d | Where-Object { -not $_.IsExternal }).Count + ' internal, ' + @($d | Where-Object { $_.IsExternal }).Count + ' external disk(s)') | Out-Null
        , $d
    } | Where-Object { $null -ne $_ })
    $pf.Disks = $disks

    # BitLocker / Device Encryption.
    $enc = Invoke-AutCheck @chk -Name 'encryption state' -Default ([pscustomobject]@{ Available = $false; Volumes = @(); Error = 'the check failed (see the error event)' }) -Block { Get-AutEncryptionState }
    $pf.Encryption = $enc
    if (-not $enc.Available) {
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'error' -Target 'Win32_EncryptableVolume' -Method 'Get-CimInstance root/cimv2/Security/MicrosoftVolumeEncryption' -Message ('encryption state could not be read: ' + $enc.Error) | Out-Null
        $Context.Refused = $true
        $Context.RefuseReason = 'BitLocker / Device Encryption state could not be read, so decryption cannot be confirmed'
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'skipped' -Target 'BitLocker' -Message ('refused: ' + $Context.RefuseReason) | Out-Null
        return
    }
    foreach ($v in $enc.Volumes) {
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'found' -Target ([string]$(if ($v.DriveLetter) { $v.DriveLetter } else { $v.DeviceId })) -Method 'Win32_EncryptableVolume GetConversionStatus / GetProtectionStatus' -After $v -Message ($v.ConversionName + ', protection ' + $v.ProtectionStatus + ', external=' + $v.IsExternal) | Out-Null
    }
    # Cross-check with manage-bde, comparing drive LETTERS only (its text is translated).
    Invoke-AutCheck @chk -Name 'manage-bde cross-check' -Block {
        $mb = Join-Path $env:SystemRoot 'System32\manage-bde.exe'
        if (Test-Path -LiteralPath $mb) {
            $mbr = Invoke-AutTool -FilePath $mb -ArgumentList @('-status') -Name 'manage-bde-status' -TimeoutSec (Get-AutToolTimeout -Config $Context.Config -Tool 'manage-bde') -ArtifactDir $art
            $mbLetters = @(ConvertFrom-AutManageBdeVolumes -Text $mbr.StdOut)
            $wmiLetters = @($enc.Volumes | Where-Object { $_.DriveLetter } | ForEach-Object { ([string]$_.DriveLetter).ToUpperInvariant() })
            $onlyMb = @($mbLetters | Where-Object { $wmiLetters -notcontains $_ })
            $onlyWmi = @($wmiLetters | Where-Object { $mbLetters -notcontains $_ })
            $agree = ($mbr.ExitCode -eq 0 -and $onlyMb.Count -eq 0 -and $onlyWmi.Count -eq 0)
            Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'info' -Target 'manage-bde -status' -Method ($mb + ' -status') -ExitCode $mbr.ExitCode -Evidence $mbr.StdOutFile -After ([ordered]@{ manage_bde_letters = $mbLetters; wmi_letters = $wmiLetters; only_manage_bde = $onlyMb; only_wmi = $onlyWmi; agree = $agree }) -Message ('cross-check: volume lists agree=' + $agree) | Out-Null
        }
    } | Out-Null
    # The verdict is the gate: if it can't be worked out, the run is refused.
    $verdict = Invoke-AutCheck @chk -Name 'encryption verdict' -Block { ConvertTo-AutEncryptionVerdict -Volumes $enc.Volumes }
    if ($null -eq $verdict) {
        $Context.Refused = $true
        $Context.RefuseReason = 'BitLocker / Device Encryption verdict could not be computed, so decryption cannot be confirmed'
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'skipped' -Target 'BitLocker' -Message ('refused: ' + $Context.RefuseReason) | Out-Null
        return
    }
    foreach ($x in $verdict.External) {
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'info' -Target ([string]$x.DriveLetter) -Message ('external volume is encrypted (' + $x.ConversionName + '): reported only, does not block [OP D-03]') | Out-Null
    }
    if ($verdict.Blocked) {
        $Context.Refused = $true
        $Context.RefuseReason = 'BitLocker / Device Encryption is on for an internal drive'
        $msg = Invoke-AutCheck @chk -Name 'BitLocker message' -Default $Context.RefuseReason -Block { Get-AutBitLockerMessage -EditionClass $id.EditionClass -Blocking $verdict.Blocking -Windows $id.Windows }
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'skipped' -Target 'BitLocker' -After @($verdict.Blocking) -Message ('refused: ' + $msg) | Out-Null
        Write-Host ''
        Write-Host $msg
        # Keep a history on the stick; a pass is never cached.
        Invoke-AutCheck @chk -Name 'BitLocker history' -Block {
            $hist = Join-Path $Context.StateDir 'bitlocker_history.json'
            $old = Read-AutStateFile -Path $hist
            $entries = New-Object System.Collections.ArrayList
            if ($old.Exists -and -not $old.Corrupt) { foreach ($e in @($old.Data)) { [void]$entries.Add($e) } }
            [void]$entries.Add([ordered]@{ ts = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'); run_id = $Context.RunId; volumes = @($verdict.Blocking | ForEach-Object { [ordered]@{ volume = $_.DriveLetter; status = $_.ConversionName; percent = $_.EncryptionPercentage } }) })
            Write-AutStateFile -Path $hist -Data @($entries.ToArray()) | Out-Null
        } | Out-Null
        return
    }
    Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'info' -Target 'BitLocker' -Message 'all internal volumes fully decrypted: BitLocker gate passed' | Out-Null

    # Pending restart.
    $pr = Invoke-AutCheck @chk -Name 'pending reboot' -Block {
        $p = Get-AutPendingReboot
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'found' -Target 'pending reboot' -Method 'HKLM CBS / WindowsUpdate / ComputerName / Netlogon / Session Manager' -After $p -Message ('blocking signals: ' + @($p.Blocking).Count + ', informational: ' + @($p.Info).Count) | Out-Null
        $p
    }
    if ($null -eq $pr) {
        $pr = [pscustomobject]@{ Pending = $true; Blocking = @('pending-reboot state could not be read'); Info = @() }
        Add-AutWriteBlock -Context $Context -Target 'pending reboot' -Reason 'the pending-restart state could not be read, so a safe start cannot be confirmed'
    } elseif ($pr.Pending) {
        Add-AutWriteBlock -Context $Context -Target 'pending reboot' -Reason ('a restart is pending (' + (@($pr.Blocking) -join '; ') + '). Restart, wait a few minutes, then run again.')
    }
    $pf.PendingReboot = $pr

    # Power.
    $pw = Invoke-AutCheck @chk -Name 'power' -Block {
        $p = Get-AutPowerState
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'found' -Target 'power' -Method 'GetSystemPowerStatus; Win32_Battery.BatteryStatus (cross-check)' -After $p -Message ('AC line ' + $p.AcLine + ', battery ' + $p.BatteryPercent + '%') | Out-Null
        $p
    }
    if ($null -eq $pw) { $pw = [pscustomobject]@{ ApiOk = $false; AcLine = 'Unknown'; BatteryPercent = $null } }
    $pf.Power = $pw
    if ($id.IsLaptop -and $pw.AcLine -ne 'Online') {
        Add-AutWriteBlock -Context $Context -Target 'power' -Reason ('laptop is not confirmed on mains power (AC line ' + $pw.AcLine + '). Plug in the charger and run again.')
    }

    # Free space on C:.
    $minC = [double]$Context.Config.free_space_min_gb.system_drive
    $fsC = Invoke-AutCheck @chk -Name 'system drive free space' -Block {
        $f = Get-AutFreeSpace -DriveLetter ($env:SystemDrive.TrimEnd(':'))
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'found' -Target $f.Drive -Method 'Get-Volume' -After $f -Message ('system drive free ' + $f.FreeGb + ' GB (minimum ' + $minC + ' GB, tool design margin)') | Out-Null
        $f
    }
    if ($null -eq $fsC) { $fsC = [pscustomobject]@{ Drive = $env:SystemDrive; FreeBytes = $null; SizeBytes = $null; FreeGb = 0; FileSystem = $null } }   # unknown = treated as low
    $pf.FreeSpaceSystem = $fsC
    $Context.LowSystemSpace = ($fsC.FreeGb -lt $minC)
    if ($Context.LowSystemSpace) {
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'info' -Target $fsC.Drive -Message 'WARNING: below the minimum (or unknown); temp cleanup runs first and Windows Update is skipped if it is still low' | Out-Null
    }
    # (The stick was checked in S00.)

    # Internet.
    $net = Invoke-AutCheck @chk -Name 'internet' -Block {
        $n = Test-AutInternet -TimeoutSec 10
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'found' -Target 'internet' -Method 'DNS www.msftconnecttest.com; HTTP GET /connecttest.txt; DNS dns.msftncsi.com' -After $n -Message ('online=' + $n.Online + ', DNS ' + $n.DnsMs + ' ms, HTTP ' + $n.HttpMs + ' ms') | Out-Null
        $n
    }
    if ($null -eq $net) { $net = [pscustomobject]@{ Online = $false; DnsOk = $false; HttpOk = $false; ContentMatch = $false; DateHeader = $null; Error = 'internet check failed' } }
    $pf.Internet = $net
    $Context.Offline = -not $net.Online
    if ($Context.Offline) {
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'skipped' -Target 'internet' -Message ('no verified internet (' + $net.Error + '; content match ' + $net.ContentMatch + '): online-only stages will be skipped') | Out-Null
    }

    # Tooling: winget, the WU COM API, tools carried on the stick.
    $pf.Tooling = [ordered]@{ winget_path = $null; winget_found_by = $null; winget_version = $null; wua_com = $false; wua_error = 'tooling check failed'; bundled = @() }
    Invoke-AutCheck @chk -Name 'tooling' -Block {
        $wg = Get-AutWingetPath
        $wgVer = $null
        if ($null -ne $wg.Path) {
            $wr = Invoke-AutTool -FilePath $wg.Path -ArgumentList @('--version') -Name 'winget-version' -TimeoutSec 60 -ArtifactDir $art -Encoding Utf8
            if ($wr.ExitCode -eq 0) { $wgVer = ([string]$wr.StdOut).Trim() }
        }
        $wua = $false
        $wuaErr = $null
        try { $s = New-Object -ComObject Microsoft.Update.Session; $wua = ($null -ne $s) } catch { $wuaErr = $_.Exception.Message }
        $tools = @(Test-AutBundledTools -ToolRoot $Context.ToolRoot)
        $tooling = [ordered]@{ winget_path = $wg.Path; winget_found_by = $wg.How; winget_version = $wgVer; wua_com = $wua; wua_error = $wuaErr; bundled = $tools }
        $pf.Tooling = $tooling
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'found' -Target 'tooling' -After $tooling -Message ('winget ' + $wgVer + ' (' + $wg.How + '), WUA COM ' + $wua + ', bundled tools ' + $tools.Count) | Out-Null
        foreach ($t in $tools) {
            if (-not $t.Ok) {
                Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'error' -Target $t.Name -Message ('bundled tool failed its SOURCE.json check: ' + $t.Reason + '; stages that need it will skip') | Out-Null
            }
        }
    } | Out-Null

    # Clock. Measured even when the internet check failed: the first time servers are
    # IP addresses, so a dead DNS can't hide a wrong clock.
    Invoke-AutCheck @chk -Name 'clock offset' -Block {
        $clk = Get-AutClockOffset -ArtifactDir $art -HttpDateHeader $net.DateHeader -TimeoutSec (Get-AutToolTimeout -Config $Context.Config -Tool 'w32tm') -Servers @(Get-AutTimeServers -Config $Context.Config)
        $pf.Clock = $clk
        $Context.ClockOffsetSec = $clk.OffsetSec
        Write-AutEvent -Stage 'S01' -Module 'Preflight' -Kind 'found' -Target 'clock' -Method $clk.Method -ExitCode $clk.ExitCode -Evidence $clk.Evidence -After $clk -Message ('clock offset ' + $clk.OffsetSec + ' s') | Out-Null
    } | Out-Null
}

Export-ModuleMember -Function Invoke-Stage
