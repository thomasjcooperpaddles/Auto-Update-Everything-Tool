# Preflight.psm1 - S01's read-only checks. Nothing on the machine changes here. The
# classifiers are pure so they can be tested with real captured values (from the G16).

Set-StrictMode -Version 2.0

# Edition, by the numeric OperatingSystemSKU. Caption is translated and ProductName
# says "Windows 10 Home" on Windows 11 (seen on the G16), so neither is used for logic.
$script:SkuHome       = @(98, 99, 100, 101)
$script:SkuPro        = @(48, 49, 161, 162, 164)
$script:SkuEnterprise = @(4, 27, 125, 175, 188, 191)
$script:SkuEducation  = @(121, 122)

function ConvertTo-AutEditionClass {
    param([Parameter(Mandatory = $true)][int]$Sku)
    if ($script:SkuHome -contains $Sku) { return 'Home' }
    if ($script:SkuPro -contains $Sku) { return 'Pro' }
    if ($script:SkuEnterprise -contains $Sku) { return 'Enterprise' }
    if ($script:SkuEducation -contains $Sku) { return 'Education' }
    return 'Other'
}

# Laptop. Portable chassis types are 8, 9, 10, 11, 14, 30, 31, 32 (12 / 18 / 21 are
# docks and peripherals). A UPS can show up as a battery, so a battery only counts
# when the chassis isn't a known desktop type.
$script:PortableChassis = @(8, 9, 10, 11, 14, 30, 31, 32)
$script:DesktopChassis  = @(3, 4, 5, 6, 7, 13, 15, 16, 24, 35, 36)

function Test-AutPortableChassis {
    # Laptop or not, and why.
    param([int[]]$ChassisTypes = @(), [bool]$BatteryPresent = $false)
    foreach ($c in $ChassisTypes) {
        if ($script:PortableChassis -contains $c) {
            return [pscustomobject]@{ IsLaptop = $true; Reason = ('chassis type ' + $c + ' is portable') }
        }
    }
    $isDesktop = $false
    foreach ($c in $ChassisTypes) { if ($script:DesktopChassis -contains $c) { $isDesktop = $true } }
    if ($BatteryPresent -and -not $isDesktop) {
        return [pscustomobject]@{ IsLaptop = $true; Reason = 'battery present and chassis type is not a desktop type' }
    }
    if ($BatteryPresent -and $isDesktop) {
        return [pscustomobject]@{ IsLaptop = $false; Reason = 'battery present but chassis is a desktop type (likely a UPS)' }
    }
    return [pscustomobject]@{ IsLaptop = $false; Reason = 'no portable chassis type and no battery' }
}

# Disks: USB / SD / MMC bus = external, so the tool's own stick is external.
$script:ExternalBus = @('USB', 'SD', 'MMC')

function Get-AutTrimmed {
    param($Value)
    if ($null -eq $Value) { return $null }
    $s = ([string]$Value).Trim()
    if ($s.Length -eq 0) { return $null }
    return $s
}

function Get-AutDiskInventory {
    # Every disk with all three ids, trimmed. On NVMe, SerialNumber is the EUI / NGUID
    # (trailing '.'); the printed serial is AdapterSerialNumber (padded).
    $ErrorActionPreference = 'Stop'
    $phys = @{}
    foreach ($pd in @(Get-PhysicalDisk)) { $phys[[string]$pd.DeviceId] = $pd }
    $list = New-Object System.Collections.ArrayList
    foreach ($d in @(Get-Disk)) {
        $pd = $null
        if ($phys.ContainsKey([string]$d.Number)) { $pd = $phys[[string]$d.Number] }
        $adapter = $null
        $media = $null
        if ($null -ne $pd) {
            if (@(Get-AutPropertyNames $pd) -contains 'AdapterSerialNumber') { $adapter = Get-AutTrimmed $pd.AdapterSerialNumber }
            $media = [string]$pd.MediaType
        }
        $bus = [string]$d.BusType
        [void]$list.Add([pscustomobject]@{
            Number = [int]$d.Number; FriendlyName = [string]$d.FriendlyName; BusType = $bus
            IsExternal = ($script:ExternalBus -contains $bus); SizeBytes = [int64]$d.Size; MediaType = $media
            SerialNumber = (Get-AutTrimmed $d.SerialNumber); AdapterSerialNumber = $adapter; UniqueId = (Get-AutTrimmed $d.UniqueId)
        })
    }
    return $list.ToArray()
}

function Get-AutVolumeDiskMap {
    # Volume GUID path and 'X:' -> disk number, from Get-Partition AccessPaths.
    $ErrorActionPreference = 'Stop'
    $map = @{}
    foreach ($p in @(Get-Partition)) {
        foreach ($ap in @($p.AccessPaths)) {
            if ($null -ne $ap) { $map[([string]$ap).ToUpperInvariant()] = [int]$p.DiskNumber }
        }
        if ($p.DriveLetter -and [string]$p.DriveLetter -match '^[A-Za-z]$') {
            $map[([string]$p.DriveLetter).ToUpperInvariant() + ':'] = [int]$p.DiskNumber
        }
    }
    return $map
}

# Identity
function Get-AutIdentity {
    $ErrorActionPreference = 'Stop'
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem
    $bios = Get-CimInstance -ClassName Win32_BIOS
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $enc = Get-CimInstance -ClassName Win32_SystemEnclosure
    $bat = @(Get-CimInstance -ClassName Win32_Battery)
    $cpu = @(Get-CimInstance -ClassName Win32_Processor | ForEach-Object { Get-AutTrimmed $_.Name })
    $gpu = @(Get-CimInstance -ClassName Win32_VideoController | ForEach-Object { Get-AutTrimmed $_.Name })
    $cv = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $cvNames = @(Get-AutPropertyNames $cv)
    $display = $null; if ($cvNames -contains 'DisplayVersion') { $display = [string]$cv.DisplayVersion }
    $ubr = $null; if ($cvNames -contains 'UBR') { $ubr = [int]$cv.UBR }
    $edId = $null; if ($cvNames -contains 'EditionID') { $edId = [string]$cv.EditionID }
    $sku = [int]$os.OperatingSystemSKU
    $build = [int]$os.BuildNumber
    $chassis = @($enc.ChassisTypes | ForEach-Object { [int]$_ })
    $laptop = Test-AutPortableChassis -ChassisTypes $chassis -BatteryPresent ($bat.Count -gt 0)
    $biosDate = $null
    if ($null -ne $bios.ReleaseDate) { $biosDate = ([datetime]$bios.ReleaseDate).ToString('yyyy-MM-dd') }
    $installDate = $null
    if ($null -ne $os.InstallDate) { $installDate = ([datetime]$os.InstallDate).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    $win = 'Windows 10'; if ($build -ge 22000) { $win = 'Windows 11' }
    return [pscustomobject]@{
        Manufacturer = (Get-AutTrimmed $cs.Manufacturer); Model = (Get-AutTrimmed $cs.Model)
        BiosSerial = (Get-AutTrimmed $bios.SerialNumber); BiosVersion = (Get-AutTrimmed $bios.SMBIOSBIOSVersion); BiosDate = $biosDate
        OsCaption = (Get-AutTrimmed $os.Caption); OsVersion = [string]$os.Version; Build = $build; Ubr = $ubr
        DisplayVersion = $display; Windows = $win; Sku = $sku; EditionId = $edId; EditionClass = (ConvertTo-AutEditionClass -Sku $sku)
        InstallDate = $installDate; ChassisTypes = $chassis; BatteryPresent = ($bat.Count -gt 0)
        IsLaptop = $laptop.IsLaptop; LaptopReason = $laptop.Reason
        Cpu = $cpu; RamBytes = [int64]$cs.TotalPhysicalMemory; Gpu = $gpu
        ConsoleUser = (Get-AutTrimmed $cs.UserName); ProcessUser = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    }
}

# BitLocker / Device Encryption. Block on ConversionStatus != 0 (not fully decrypted)
# on any INTERNAL volume - never go by ProtectionStatus, because Home Device Encryption
# leaves volumes encrypted with protection off. A locked volume blocks too. External
# volumes are only reported (the user's call, D-03). Needs admin.
$script:ConversionNames = @{ 0 = 'Fully decrypted'; 1 = 'Fully encrypted'; 2 = 'Encryption in progress'; 3 = 'Decryption in progress'; 4 = 'Encryption paused'; 5 = 'Decryption paused' }
$script:FveLocked = [uint32]2150694912   # 0x80310000

function ConvertTo-AutEncryptionVerdict {
    # Pure. Which volumes block the run, and which encrypted ones are external.
    param([object[]]$Volumes = @())
    $blocking = New-Object System.Collections.ArrayList
    $external = New-Object System.Collections.ArrayList
    foreach ($v in $Volumes) {
        $locked = ($null -ne $v.ConvReturn -and [uint32]$v.ConvReturn -eq $script:FveLocked) -or ($v.ProtectionStatus -eq 2)
        $encrypted = $locked -or ($null -eq $v.ConversionStatus) -or ([int]$v.ConversionStatus -ne 0)
        if (-not $encrypted) { continue }
        if ($v.IsExternal) { [void]$external.Add($v) } else { [void]$blocking.Add($v) }
    }
    return [pscustomobject]@{ Blocked = ($blocking.Count -gt 0); Blocking = $blocking.ToArray(); External = $external.ToArray() }
}

function Get-AutEncryptionState {
    # Read only.
    $ErrorActionPreference = 'Stop'
    try {
        $vols = @(Get-CimInstance -Namespace 'root/cimv2/Security/MicrosoftVolumeEncryption' -ClassName Win32_EncryptableVolume)
    } catch {
        return [pscustomobject]@{ Available = $false; Error = ($_.Exception.GetType().FullName + ': ' + $_.Exception.Message); Volumes = @() }
    }
    $map = Get-AutVolumeDiskMap
    $disks = @{}
    foreach ($d in @(Get-AutDiskInventory)) { $disks[$d.Number] = $d }
    $out = New-Object System.Collections.ArrayList
    foreach ($v in $vols) {
        $conv = Invoke-CimMethod -InputObject $v -MethodName GetConversionStatus
        $prot = Invoke-CimMethod -InputObject $v -MethodName GetProtectionStatus
        $letter = Get-AutTrimmed $v.DriveLetter
        $dev = Get-AutTrimmed $v.DeviceID
        $diskNo = $null
        if ($null -ne $dev -and $map.ContainsKey($dev.ToUpperInvariant())) { $diskNo = $map[$dev.ToUpperInvariant()] }
        elseif ($null -ne $letter -and $map.ContainsKey($letter.ToUpperInvariant())) { $diskNo = $map[$letter.ToUpperInvariant()] }
        $bus = $null; $ext = $false
        if ($null -ne $diskNo -and $disks.ContainsKey($diskNo)) { $bus = $disks[$diskNo].BusType; $ext = $disks[$diskNo].IsExternal }
        $cs = $null; $pct = $null
        if ([uint32]$conv.ReturnValue -eq 0) { $cs = [int]$conv.ConversionStatus; $pct = [double]$conv.EncryptionPercentage }
        $ps = $null
        if ([uint32]$prot.ReturnValue -eq 0) { $ps = [int]$prot.ProtectionStatus }
        $name = 'unknown'
        if ($null -ne $cs -and $script:ConversionNames.ContainsKey($cs)) { $name = $script:ConversionNames[$cs] }
        [void]$out.Add([pscustomobject]@{
            DriveLetter = $letter; DeviceId = $dev; DiskNumber = $diskNo; BusType = $bus; IsExternal = $ext
            VolumeType = $v.VolumeType; EncryptionMethod = $v.EncryptionMethod
            ConversionStatus = $cs; ConversionName = $name; ConvReturn = [uint32]$conv.ReturnValue
            EncryptionPercentage = $pct; ProtectionStatus = $ps; ProtReturn = [uint32]$prot.ReturnValue
        })
    }
    return [pscustomobject]@{ Available = $true; Error = $null; Volumes = $out.ToArray() }
}

function ConvertFrom-AutManageBdeVolumes {
    # Pure. Drive LETTERS only from manage-bde -status (the rest is translated).
    param([AllowEmptyString()][string]$Text)
    $letters = New-Object System.Collections.ArrayList
    foreach ($m in [regex]::Matches([string]$Text, '(?m)^\S+\s+([A-Za-z]):\s')) {
        $l = $m.Groups[1].Value.ToUpperInvariant() + ':'
        if (-not $letters.Contains($l)) { [void]$letters.Add($l) }
    }
    return $letters.ToArray()
}

function Get-AutBitLockerMessage {
    # The "turn it off" message. On Pro it's Control Panel, not Settings.
    param([Parameter(Mandatory = $true)][string]$EditionClass, [object[]]$Blocking = @(), [string]$Windows = 'Windows 11')
    $lines = New-Object System.Collections.ArrayList
    [void]$lines.Add('This machine has encrypted internal drives. The tool will not run until encryption is fully off.')
    foreach ($v in $Blocking) {
        $id = $v.DriveLetter; if ($null -eq $id) { $id = $v.DeviceId }
        $pct = ''; if ($null -ne $v.EncryptionPercentage) { $pct = (' - ' + $v.EncryptionPercentage + '% encrypted') }
        [void]$lines.Add('  ' + $id + ': ' + $v.ConversionName + $pct)
    }
    if ($EditionClass -eq 'Home') {
        if ($Windows -eq 'Windows 11') {
            [void]$lines.Add('Turn it off: Settings > Privacy & security > Device encryption > Off > Turn off.')
        } else {
            [void]$lines.Add('Turn it off: Settings > Update & Security > Device encryption > Turn off (Windows 10 path not verified).')
        }
    } else {
        [void]$lines.Add('Turn it off: Control Panel > System and Security > BitLocker Drive Encryption (Manage BitLocker) > Turn off BitLocker, for each drive listed.')
    }
    [void]$lines.Add('Decryption runs in the background and Settings shows no progress. Re-run this tool: it shows the percentage. Run again when every drive shows Fully decrypted.')
    return ($lines.ToArray() -join "`r`n")
}

# Pending restart. Blocking: CBS RebootPending / PackagesPending, WU RebootRequired,
# a computer rename, Netlogon JoinDomain / AvoidSpnSet. Just info (too noisy to block
# on): PendingFileRenameOperations - the G16 had it with nothing else pending - and
# UpdateExeVolatile.
function Get-AutPendingReboot {
    # Read only.
    $ErrorActionPreference = 'Stop'
    $blocking = New-Object System.Collections.ArrayList
    $info = New-Object System.Collections.ArrayList
    $cbs = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing'
    if (Test-Path -LiteralPath (Join-Path $cbs 'RebootPending')) { [void]$blocking.Add('CBS RebootPending') }
    if (Test-Path -LiteralPath (Join-Path $cbs 'PackagesPending')) { [void]$blocking.Add('CBS PackagesPending') }
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { [void]$blocking.Add('Windows Update RebootRequired') }
    $active = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName').ComputerName
    $pendingName = (Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\ComputerName\ComputerName').ComputerName
    if ([string]$active -ne [string]$pendingName) { [void]$blocking.Add('computer rename pending (' + $active + ' -> ' + $pendingName + ')') }
    $nl = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Services\Netlogon'
    $nlNames = @(Get-AutPropertyNames $nl)
    if ($nlNames -contains 'JoinDomain') { [void]$blocking.Add('Netlogon JoinDomain') }
    if ($nlNames -contains 'AvoidSpnSet') { [void]$blocking.Add('Netlogon AvoidSpnSet') }
    $sm = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager'
    if (@(Get-AutPropertyNames $sm) -contains 'PendingFileRenameOperations') { [void]$info.Add('PendingFileRenameOperations (informational: often set by anti-virus/backup)') }
    $uev = 'HKLM:\SOFTWARE\Microsoft\Updates\UpdateExeVolatile'
    if (Test-Path -LiteralPath $uev) {
        $f = Get-ItemProperty -LiteralPath $uev
        if (@(Get-AutPropertyNames $f) -contains 'Flags' -and [int]$f.Flags -ne 0) { [void]$info.Add('UpdateExeVolatile Flags=' + $f.Flags + ' (informational)') }
    }
    return [pscustomobject]@{ Pending = ($blocking.Count -gt 0); Blocking = $blocking.ToArray(); Info = $info.ToArray() }
}

# Power: GetSystemPowerStatus ACLineStatus (0 off, 1 on, 255 unknown) is the answer;
# Win32_Battery is only a cross-check.
function Initialize-AutPowerType {
    if ('AutoUpdateTool.Power' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
namespace AutoUpdateTool {
  [StructLayout(LayoutKind.Sequential)]
  public struct SYSTEM_POWER_STATUS {
    public byte ACLineStatus; public byte BatteryFlag; public byte BatteryLifePercent;
    public byte SystemStatusFlag; public int BatteryLifeTime; public int BatteryFullLifeTime;
  }
  public static class Power {
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool GetSystemPowerStatus(out SYSTEM_POWER_STATUS status);
  }
}
'@
}

function ConvertTo-AutAcState {
    param([int]$ACLineStatus)
    switch ($ACLineStatus) { 0 { return 'Offline' } 1 { return 'Online' } default { return 'Unknown' } }
}

function Get-AutPowerState {
    $ErrorActionPreference = 'Stop'
    Initialize-AutPowerType
    $s = New-Object AutoUpdateTool.SYSTEM_POWER_STATUS
    $ok = [AutoUpdateTool.Power]::GetSystemPowerStatus([ref]$s)
    $ac = 'Unknown'
    if ($ok) { $ac = ConvertTo-AutAcState -ACLineStatus ([int]$s.ACLineStatus) }
    $bs = @(Get-CimInstance -ClassName Win32_Battery | ForEach-Object { [int]$_.BatteryStatus })
    return [pscustomobject]@{
        ApiOk = $ok; AcLine = $ac; ACLineStatus = [int]$s.ACLineStatus; BatteryFlag = [int]$s.BatteryFlag
        BatteryPercent = [int]$s.BatteryLifePercent; BatterySaverOn = ([int]$s.SystemStatusFlag -eq 1)
        Win32BatteryStatus = $bs
    }
}

# Free space
function Get-AutFreeSpace {
    param([Parameter(Mandatory = $true)][string]$DriveLetter)
    $ErrorActionPreference = 'Stop'
    $v = Get-Volume -DriveLetter $DriveLetter.TrimEnd(':')
    return [pscustomobject]@{
        Drive = ($DriveLetter.TrimEnd(':') + ':'); FreeBytes = [int64]$v.SizeRemaining; SizeBytes = [int64]$v.Size
        FreeGb = [math]::Round([double]$v.SizeRemaining / 1GB, 2); FileSystem = [string]$v.FileSystem
    }
}

# Internet: Microsoft's own NCSI probe - GET http://www.msftconnecttest.com/connecttest.txt
# must return "Microsoft Connect Test" (a captive portal returns something else), plus
# a DNS lookup of dns.msftncsi.com.
function Test-AutInternet {
    param([int]$TimeoutSec = 10)
    $r = [ordered]@{ Online = $false; DnsOk = $false; DnsMs = $null; HttpOk = $false; HttpMs = $null; HttpStatus = $null; ContentMatch = $false; NcsiDnsOk = $false; DateHeader = $null; Error = $null }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    # Windows' DNS client (Resolve-DnsName), never the .NET resolver - the user's call.
    try {
        $a = @(Resolve-DnsName -Name 'www.msftconnecttest.com' -Type A -QuickTimeout -ErrorAction Stop | Where-Object { @(Get-AutPropertyNames $_) -contains 'IPAddress' -and $_.IPAddress })
        $r.DnsOk = ($a.Count -gt 0); $r.DnsMs = [int64]$sw.ElapsedMilliseconds
    } catch { $r.Error = 'DNS: ' + $_.Exception.Message }
    if ($r.DnsOk) {
        $sw.Restart()
        $oldProgress = $ProgressPreference
        $ProgressPreference = 'SilentlyContinue'   # hides the progress bar only; errors still get caught
        try {
            $resp = Invoke-WebRequest -Uri 'http://www.msftconnecttest.com/connecttest.txt' -UseBasicParsing -TimeoutSec $TimeoutSec
            $r.HttpMs = [int64]$sw.ElapsedMilliseconds; $r.HttpOk = $true; $r.HttpStatus = [int]$resp.StatusCode
            $r.ContentMatch = ([string]$resp.Content).Trim() -eq 'Microsoft Connect Test'
            if ($resp.Headers.ContainsKey('Date')) { $r.DateHeader = [string]$resp.Headers['Date'] }
        } catch { $r.Error = 'HTTP: ' + $_.Exception.Message }
        finally { $ProgressPreference = $oldProgress }
        try { $r.NcsiDnsOk = (@(Resolve-DnsName -Name 'dns.msftncsi.com' -QuickTimeout -ErrorAction Stop | Where-Object { @(Get-AutPropertyNames $_) -contains 'IPAddress' -and $_.IPAddress }).Count -gt 0) } catch { if ($null -eq $r.Error) { $r.Error = 'NCSI DNS: ' + $_.Exception.Message } }
    }
    $r.Online = $r.DnsOk -and $r.HttpOk -and $r.ContentMatch
    return [pscustomobject]$r
}

# Clock
function ConvertFrom-AutStripchart {
    # Pure. Offsets (seconds) from w32tm /stripchart /dataonly. Takes '.' or ',' decimals;
    # error lines are skipped. Checked against real G16 output.
    param([AllowEmptyString()][string]$Text)
    $vals = New-Object System.Collections.ArrayList
    foreach ($m in [regex]::Matches([string]$Text, ',\s*([+-]\d+[.,]\d+)s')) {
        $t = $m.Groups[1].Value.Replace(',', '.')
        [void]$vals.Add([double]::Parse($t, [Globalization.CultureInfo]::InvariantCulture))
    }
    return $vals.ToArray()
}

function Get-AutMedian {
    param([double[]]$Values)
    if ($null -eq $Values -or $Values.Count -eq 0) { return $null }
    $s = @($Values | Sort-Object)
    $n = $s.Count
    if ($n % 2 -eq 1) { return [double]$s[[int](($n - 1) / 2)] }
    return ([double]$s[$n / 2 - 1] + [double]$s[$n / 2]) / 2
}

# Who moved the clock. Windows logs every time change as Kernel-General event 1 with
# OldTime / NewTime / TimeDeltaInMs and the ProcessName that did it (field names aren't
# translated). A big change during a run shows who fixed the clock - our w32tm step,
# Secure Time Seeding at boot, or a VM's time sync.
function Get-AutRunStartUtc {
    # Pure. Run folder "<host>_yyyyMMdd-HHmmss" (local time) -> UTC; $null without a stamp.
    param([string]$RunFolder)
    if ([string]::IsNullOrEmpty($RunFolder)) { return $null }
    $m = [regex]::Match([string](Split-Path -Leaf ([string]$RunFolder)), '_(\d{8}-\d{6})$')
    if (-not $m.Success) { return $null }
    return [datetime]::ParseExact($m.Groups[1].Value, 'yyyyMMdd-HHmmss', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeLocal).ToUniversalTime()
}

function Select-AutClockChanges {
    # Pure. Changes of at least MinSec either way, oldest first.
    param([object[]]$Changes = @(), [int]$MinSec = 60)
    return @($Changes | Where-Object { $null -ne $_ -and [math]::Abs([double]$_.DeltaMs) -ge ([double]$MinSec * 1000) } | Sort-Object TimeUtc)
}

function Get-AutClockChanges {
    # Read only. Clock changes since SinceUtc.
    param([Parameter(Mandatory = $true)][datetime]$SinceUtc)
    $out = New-Object System.Collections.ArrayList
    $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-General'; Id = 1; StartTime = $SinceUtc.ToLocalTime().AddMinutes(-5) } -MaxEvents 500 -ErrorAction SilentlyContinue)   # presence test: no change = empty
    foreach ($e in $ev) {
        $d = @{}
        try { foreach ($x in @(([xml]$e.ToXml()).Event.EventData.Data)) { $d[[string]$x.Name] = [string]$x.'#text' } } catch { }
        $ms = [double]0; if ($d.ContainsKey('TimeDeltaInMs')) { [void][double]::TryParse($d['TimeDeltaInMs'], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$ms) }
        [void]$out.Add([pscustomobject]@{ TimeUtc = $e.TimeCreated.ToUniversalTime(); DeltaMs = $ms; OldTime = $(if ($d.ContainsKey('OldTime')) { $d['OldTime'] } else { '' }); NewTime = $(if ($d.ContainsKey('NewTime')) { $d['NewTime'] } else { '' }); Process = $(if ($d.ContainsKey('ProcessName')) { Split-Path -Leaf $d['ProcessName'] } else { '' }) })
    }
    return $out.ToArray()
}

function Get-AutClockOffset {
    # Servers in order (settings.json time.ntp_servers): NIST by IP first, so the clock
    # can be measured with DNS broken, then time.windows.com. First one that answers
    # wins. /period:5 because NIST asks for at most one query every 4 s.
    param([string]$ArtifactDir, [string]$HttpDateHeader, [int]$TimeoutSec = 60, [string[]]$Servers = @('129.6.15.28', '129.6.15.29', 'time.windows.com'))
    $ErrorActionPreference = 'Stop'
    $w = Join-Path $env:SystemRoot 'System32\w32tm.exe'
    $res = $null
    foreach ($srv in @($Servers | Where-Object { $_ })) {
        $res = Invoke-AutTool -FilePath $w -ArgumentList @('/stripchart', ('/computer:' + $srv), '/samples:3', '/period:5', '/dataonly') -Name ('w32tm-stripchart-' + ($srv -replace '[^A-Za-z0-9.-]', '_')) -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir
        $samples = @(ConvertFrom-AutStripchart -Text $res.StdOut)
        if ($samples.Count -gt 0) {
            return [pscustomobject]@{ Method = ('w32tm stripchart ' + $srv); OffsetSec = (Get-AutMedian -Values $samples); Samples = $samples; ExitCode = $res.ExitCode; Evidence = $res.StdOutFile }
        }
    }
    if ($null -eq $res) { $res = [pscustomobject]@{ ExitCode = $null; StdOutFile = $null } }
    # Fallback: the HTTP Date header from the internet check (1-second resolution).
    if (-not [string]::IsNullOrEmpty($HttpDateHeader)) {
        $server = [DateTime]::Parse($HttpDateHeader, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)
        $off = ($server - [DateTime]::UtcNow).TotalSeconds
        return [pscustomobject]@{ Method = 'HTTP Date header (w32tm gave no samples)'; OffsetSec = [math]::Round($off, 1); Samples = @(); ExitCode = $res.ExitCode; Evidence = $res.StdOutFile }
    }
    return [pscustomobject]@{ Method = 'none (w32tm gave no samples, no HTTP Date)'; OffsetSec = $null; Samples = @(); ExitCode = $res.ExitCode; Evidence = $res.StdOutFile }
}

# Tooling
function Get-AutWingetPath {
    # PATH, then the per-user alias, then App Installer's InstallLocation (unsupported,
    # last resort). Never registers the package.
    $c = Get-Command winget.exe -ErrorAction SilentlyContinue   # presence test
    if ($null -ne $c) { return [pscustomobject]@{ Path = $c.Source; How = 'PATH' } }
    $alias = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    if (Test-Path -LiteralPath $alias) { return [pscustomobject]@{ Path = $alias; How = 'per-user alias' } }
    $pkg = @(Get-AppxPackage -Name Microsoft.DesktopAppInstaller)
    foreach ($p in $pkg) {
        $exe = Join-Path $p.InstallLocation 'winget.exe'
        if (Test-Path -LiteralPath $exe) { return [pscustomobject]@{ Path = $exe; How = 'App Installer InstallLocation (unsupported)' } }
    }
    return [pscustomobject]@{ Path = $null; How = 'not found' }
}

function Test-AutBundledTools {
    # Each tools\<name>\SOURCE.json (url, version, sha256, licence, date, approved_by,
    # file) - the carried file must match its SHA-256.
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $ErrorActionPreference = 'Stop'
    $out = New-Object System.Collections.ArrayList
    $tdir = Join-Path $ToolRoot 'tools'
    if (-not (Test-Path -LiteralPath $tdir)) { return $out.ToArray() }
    foreach ($d in @(Get-ChildItem -LiteralPath $tdir -Directory)) {
        $src = Join-Path $d.FullName 'SOURCE.json'
        if (-not (Test-Path -LiteralPath $src)) { [void]$out.Add([pscustomobject]@{ Name = $d.Name; File = $null; Ok = $false; Reason = 'SOURCE.json missing (B13)' }); continue }
        try { $j = [IO.File]::ReadAllText($src, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { $j = $null }
        if ($null -eq $j -or -not (@(Get-AutPropertyNames $j) -contains 'file') -or -not (@(Get-AutPropertyNames $j) -contains 'sha256')) {
            [void]$out.Add([pscustomobject]@{ Name = $d.Name; File = $null; Ok = $false; Reason = 'SOURCE.json unreadable or missing file/sha256' }); continue
        }
        $f = Join-Path $d.FullName ([string]$j.file)
        if (-not (Test-Path -LiteralPath $f)) { [void]$out.Add([pscustomobject]@{ Name = $d.Name; File = $f; Ok = $false; Reason = 'file missing' }); continue }
        $h = (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash
        $ok = [string]::Equals($h, [string]$j.sha256, [StringComparison]::OrdinalIgnoreCase)
        $why = 'hash matches'; if (-not $ok) { $why = 'SHA-256 mismatch' }
        [void]$out.Add([pscustomobject]@{ Name = $d.Name; File = $f; Ok = $ok; Reason = $why })
    }
    return $out.ToArray()
}

Export-ModuleMember -Function Get-AutRunStartUtc, Select-AutClockChanges, Get-AutClockChanges, ConvertTo-AutEditionClass, Test-AutPortableChassis, Get-AutDiskInventory, Get-AutVolumeDiskMap, Get-AutIdentity, ConvertTo-AutEncryptionVerdict, Get-AutEncryptionState, ConvertFrom-AutManageBdeVolumes, Get-AutBitLockerMessage, Get-AutPendingReboot, ConvertTo-AutAcState, Get-AutPowerState, Get-AutFreeSpace, Test-AutInternet, ConvertFrom-AutStripchart, Get-AutMedian, Get-AutClockOffset, Get-AutWingetPath, Test-AutBundledTools
