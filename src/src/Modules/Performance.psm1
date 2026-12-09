# Performance.psm1 - S06's basics.
#   - power: High performance plan for the run. Modern Standby PCs only allow
#     Balanced-based plans, so those get the Best performance overlay instead (its
#     setter is undocumented). Restore = scheme first, then the ACTUAL overlay.
#   - Modern Standby is detected with GetPwrCapabilities AoAc (powercfg /a is translated).
#   - ReTrim on internal SSDs. Low value (Windows retrims weekly), but it's in scope.
#   - WSearch gets stopped WITHOUT touching its start type; S15 starts it again.
#   - temp: walked by hand, skips links, only files older than 48 h AND older than the
#     run start; locked files are skipped and counted.

Set-StrictMode -Version 2.0

$script:HighPerf = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$script:BestPerfOverlay = 'ded574b5-45a0-4f42-8737-46345c09c238'

function Initialize-AutPowerApi {
    if ('AutoUpdateTool.PowerApi' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
namespace AutoUpdateTool {
  [StructLayout(LayoutKind.Sequential)]
  public struct BATTERY_REPORTING_SCALE { public uint Granularity; public uint Capacity; }
  [StructLayout(LayoutKind.Sequential)]
  public struct SYSTEM_POWER_CAPABILITIES {
    [MarshalAs(UnmanagedType.U1)] public bool PowerButtonPresent;
    [MarshalAs(UnmanagedType.U1)] public bool SleepButtonPresent;
    [MarshalAs(UnmanagedType.U1)] public bool LidPresent;
    [MarshalAs(UnmanagedType.U1)] public bool SystemS1;
    [MarshalAs(UnmanagedType.U1)] public bool SystemS2;
    [MarshalAs(UnmanagedType.U1)] public bool SystemS3;
    [MarshalAs(UnmanagedType.U1)] public bool SystemS4;
    [MarshalAs(UnmanagedType.U1)] public bool SystemS5;
    [MarshalAs(UnmanagedType.U1)] public bool HiberFilePresent;
    [MarshalAs(UnmanagedType.U1)] public bool FullWake;
    [MarshalAs(UnmanagedType.U1)] public bool VideoDimPresent;
    [MarshalAs(UnmanagedType.U1)] public bool ApmPresent;
    [MarshalAs(UnmanagedType.U1)] public bool UpsPresent;
    [MarshalAs(UnmanagedType.U1)] public bool ThermalControl;
    [MarshalAs(UnmanagedType.U1)] public bool ProcessorThrottle;
    public byte ProcessorMinThrottle;
    public byte ProcessorMaxThrottle;
    [MarshalAs(UnmanagedType.U1)] public bool FastSystemS4;
    [MarshalAs(UnmanagedType.U1)] public bool Hiberboot;
    [MarshalAs(UnmanagedType.U1)] public bool WakeAlarmPresent;
    [MarshalAs(UnmanagedType.U1)] public bool AoAc;
    [MarshalAs(UnmanagedType.U1)] public bool DiskSpinDown;
    public byte HiberFileType;
    [MarshalAs(UnmanagedType.U1)] public bool AoAcConnectivitySupported;
    [MarshalAs(UnmanagedType.ByValArray, SizeConst = 6)] public byte[] spare3;
    [MarshalAs(UnmanagedType.U1)] public bool SystemBatteriesPresent;
    [MarshalAs(UnmanagedType.U1)] public bool BatteriesAreShortTerm;
    [MarshalAs(UnmanagedType.ByValArray, SizeConst = 3)] public BATTERY_REPORTING_SCALE[] BatteryScale;
    public int AcOnLineWake; public int SoftLidWake; public int RtcWake; public int MinDeviceWakeState; public int DefaultLowLatencyWake;
  }
  public static class PowerApi {
    [DllImport("powrprof.dll")] public static extern bool GetPwrCapabilities(out SYSTEM_POWER_CAPABILITIES caps);
    [DllImport("powrprof.dll")] public static extern uint PowerGetActualOverlayScheme(out Guid overlay);
    [DllImport("powrprof.dll")] public static extern uint PowerGetEffectiveOverlayScheme(out Guid overlay);
    [DllImport("powrprof.dll")] public static extern uint PowerSetActiveOverlayScheme(Guid overlay);
  }
}
'@
}

function Get-AutPowerState2 {
    # Read only.
    $ErrorActionPreference = 'Stop'
    Initialize-AutPowerApi
    $caps = New-Object AutoUpdateTool.SYSTEM_POWER_CAPABILITIES
    $ms = $null; if ([AutoUpdateTool.PowerApi]::GetPwrCapabilities([ref]$caps)) { $ms = [bool]$caps.AoAc }
    $pc = Join-Path $env:SystemRoot 'System32\powercfg.exe'
    $act = Invoke-AutTool -FilePath $pc -ArgumentList @('/getactivescheme') -Name 'powercfg-getactivescheme' -TimeoutSec 60
    $lst = Invoke-AutTool -FilePath $pc -ArgumentList @('/list') -Name 'powercfg-list' -TimeoutSec 60
    $guidRe = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
    $active = $null; $m = [regex]::Match([string]$act.StdOut, $guidRe); if ($m.Success) { $active = $m.Value.ToLowerInvariant() }
    $schemes = @([regex]::Matches([string]$lst.StdOut, $guidRe) | ForEach-Object { $_.Value.ToLowerInvariant() })
    $ov = $null; $ovErr = $null
    try { $g = [guid]::Empty; $rc = [AutoUpdateTool.PowerApi]::PowerGetActualOverlayScheme([ref]$g); if ($rc -eq 0) { $ov = $g.ToString() } else { $ovErr = ('rc ' + $rc) } } catch { $ovErr = $_.Exception.Message }
    return [pscustomobject]@{ ModernStandby = $ms; ActiveScheme = $active; Schemes = $schemes; ActualOverlay = $ov; OverlayError = $ovErr }
}

function Get-AutPowerPlanAction {
    # Pure. SetScheme / SetOverlay / None.
    param([Parameter(Mandatory = $true)]$State)
    if ($State.ModernStandby -eq $true) {
        if ($State.ActualOverlay -eq $script:BestPerfOverlay) { return [pscustomobject]@{ Action = 'None'; Target = $null; Reason = 'already on the Best performance power mode' } }
        return [pscustomobject]@{ Action = 'SetOverlay'; Target = $script:BestPerfOverlay; Reason = 'Modern Standby: Best performance power mode for the run (no extra plans on these devices)' }
    }
    if ($State.ActiveScheme -eq $script:HighPerf) { return [pscustomobject]@{ Action = 'None'; Target = $null; Reason = 'already on High performance' } }
    if (@($State.Schemes) -contains $script:HighPerf) { return [pscustomobject]@{ Action = 'SetScheme'; Target = $script:HighPerf; Reason = 'High performance plan for the run' } }
    return [pscustomobject]@{ Action = 'None'; Target = $null; Reason = 'High performance plan not present (not created: the tool does not add plans)' }
}

function Set-AutPowerForRun {
    # Applies it and records what to put back after the run.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$State, [Parameter(Mandatory = $true)]$Action)
    Assert-AutWriteAllowed -Context $Context -What 'power plan for the run'
    $pc = Join-Path $env:SystemRoot 'System32\powercfg.exe'
    if ($Action.Action -eq 'SetScheme') {
        Add-AutRunOnlySetting -Context $Context -Kind 'PowerScheme' -Data ([ordered]@{ scheme = $State.ActiveScheme })
        $r = Invoke-AutTool -FilePath $pc -ArgumentList @('/setactive', $Action.Target) -Name 'powercfg-setactive' -TimeoutSec 60
        return [pscustomobject]@{ Ok = ($r.ExitCode -eq 0); Detail = ('powercfg /setactive exit ' + $r.ExitCode) }
    }
    if ($Action.Action -eq 'SetOverlay') {
        Add-AutRunOnlySetting -Context $Context -Kind 'PowerOverlay' -Data ([ordered]@{ overlay = $State.ActualOverlay })
        $rc = [AutoUpdateTool.PowerApi]::PowerSetActiveOverlayScheme([guid]$Action.Target)
        $after = Get-AutPowerState2
        return [pscustomobject]@{ Ok = ($rc -eq 0 -and $after.ActualOverlay -eq $Action.Target); Detail = ('PowerSetActiveOverlayScheme rc ' + $rc + ', read back ' + $after.ActualOverlay) }
    }
    return [pscustomobject]@{ Ok = $true; Detail = 'nothing to change' }
}

function Restore-AutRunOnlyPowerScheme {
    param([Parameter(Mandatory = $true)][hashtable]$Context, $Data)
    Assert-AutWriteAllowed -Context $Context -What 'power scheme restore'
    if (-not $Data.scheme) { return 'no previous scheme recorded' }
    $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\powercfg.exe') -ArgumentList @('/setactive', [string]$Data.scheme) -Name 'powercfg-restore' -TimeoutSec 60
    return ('scheme ' + $Data.scheme + ' (exit ' + $r.ExitCode + ')')
}

function Restore-AutRunOnlyPowerOverlay {
    param([Parameter(Mandatory = $true)][hashtable]$Context, $Data)
    Assert-AutWriteAllowed -Context $Context -What 'power overlay restore'
    Initialize-AutPowerApi
    if (-not $Data.overlay) { return 'no previous overlay recorded' }
    $rc = [AutoUpdateTool.PowerApi]::PowerSetActiveOverlayScheme([guid][string]$Data.overlay)
    return ('overlay ' + $Data.overlay + ' (rc ' + $rc + ')')
}

function Stop-AutSearchForRun {
    # Stops WSearch without touching its start type.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'pause Windows Search'
    $s = Get-Service -Name WSearch -ErrorAction SilentlyContinue   # presence test
    if ($null -eq $s) { return 'WSearch not present' }
    if ($s.Status -ne 'Running') { return ('WSearch already ' + $s.Status) }
    Add-AutRunOnlySetting -Context $Context -Kind 'WSearch' -Data ([ordered]@{ was = 'Running' })
    Stop-Service -Name WSearch -Force
    return ('stopped (now ' + (Get-Service -Name WSearch).Status + ')')
}

function Restore-AutRunOnlyWSearch {
    param([Parameter(Mandatory = $true)][hashtable]$Context, $Data)
    Assert-AutWriteAllowed -Context $Context -What 'restart Windows Search'
    if ([string]$Data.was -ne 'Running') { return 'was not running: left as is' }
    Start-Service -Name WSearch
    return ('started (now ' + (Get-Service -Name WSearch).Status + ')')
}

function Get-AutTempCandidates {
    # Read only. Files older than 48 h and older than the run start, no links followed.
    param([Parameter(Mandatory = $true)][string[]]$Roots, [Parameter(Mandatory = $true)][datetime]$RunStartUtc, [int]$MinAgeHours = 48)
    $cut = [DateTime]::UtcNow.AddHours(-$MinAgeHours)
    if ($RunStartUtc.ToUniversalTime() -lt $cut) { $cut = $RunStartUtc.ToUniversalTime() }
    $files = New-Object System.Collections.ArrayList
    $unreadable = 0
    $stack = New-Object System.Collections.Stack
    foreach ($r in $Roots) { if ($r -and (Test-Path -LiteralPath $r)) { $stack.Push((Get-Item -LiteralPath $r -Force)) } }
    while ($stack.Count -gt 0) {
        $d = $stack.Pop()
        try { $kids = @($d.GetFileSystemInfos()) } catch { $unreadable++; continue }
        foreach ($k in $kids) {
            if (($k.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { continue }   # never follow links / junctions
            if ($k -is [IO.DirectoryInfo]) { $stack.Push($k); continue }
            if ($k.LastWriteTimeUtc -lt $cut) { [void]$files.Add($k) }
        }
    }
    $bytes = [int64]0; foreach ($f in $files) { $bytes += [int64]$f.Length }
    return [pscustomobject]@{ Files = $files.ToArray(); Bytes = $bytes; Unreadable = $unreadable; CutoffUtc = $cut }
}

function Remove-AutTempFiles {
    # Deletes one by one; locked files get skipped.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][object[]]$Files)
    Assert-AutWriteAllowed -Context $Context -What 'temp cleanup'
    $deleted = 0; $freed = [int64]0; $locked = 0
    $samples = New-Object System.Collections.ArrayList   # first 20 skipped files + why, for the log
    foreach ($f in $Files) {
        try { $len = [int64]$f.Length; [IO.File]::Delete($f.FullName); $deleted++; $freed += $len }
        catch { $locked++; if ($samples.Count -lt 20) { [void]$samples.Add([ordered]@{ file = $f.FullName; reason = ($_.Exception.GetType().Name + ': ' + ([string]$_.Exception.InnerException.Message + [string]$_.Exception.Message).Trim()) }) } }
    }
    return [pscustomobject]@{ Deleted = $deleted; FreedBytes = $freed; Skipped = $locked; SkippedSamples = $samples.ToArray() }
}

function Get-AutRetrimTargets {
    # Read only. Drive-lettered NTFS / ReFS volumes on internal, non-USB SSDs.
    $ErrorActionPreference = 'Stop'
    $out = New-Object System.Collections.ArrayList
    foreach ($v in @(Get-Volume | Where-Object { $_.DriveLetter -and ($_.FileSystem -eq 'NTFS' -or $_.FileSystem -eq 'ReFS') })) {
        try { $d = Get-Partition -DriveLetter $v.DriveLetter | Get-Disk } catch { continue }
        if (@('USB', 'SD', 'MMC') -contains [string]$d.BusType) { continue }
        $pd = @(Get-PhysicalDisk | Where-Object { [string]$_.DeviceId -eq [string]$d.Number }) | Select-Object -First 1
        if ($null -ne $pd -and [string]$pd.MediaType -eq 'SSD') { [void]$out.Add([string]$v.DriveLetter) }
    }
    return $out.ToArray()
}

function Invoke-AutRetrim {
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$DriveLetter)
    Assert-AutWriteAllowed -Context $Context -What ('retrim ' + $DriveLetter)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Optimize-Volume -DriveLetter $DriveLetter -ReTrim
    return [int64]$sw.ElapsedMilliseconds
}

Export-ModuleMember -Function Get-AutPowerState2, Get-AutPowerPlanAction, Set-AutPowerForRun, Restore-AutRunOnlyPowerScheme, Restore-AutRunOnlyPowerOverlay, Stop-AutSearchForRun, Restore-AutRunOnlyWSearch, Get-AutTempCandidates, Remove-AutTempFiles, Get-AutRetrimTargets, Invoke-AutRetrim
