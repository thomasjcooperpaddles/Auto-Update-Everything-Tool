# OemDrivers.psm1 - maker driver TOOLS (the fallback - OemPacks.psm1 goes first).
# Drivers only, never BIOS / firmware. Every tool is optional; no tool = Windows
# Update drivers.
#   Dell DCU 5.x: /scan, then /applyUpdates -updateType=driver -reboot=disable.
#       ALWAYS scan again after apply - some updates take a few rounds.
#   Lenovo Thin Installer: /CM -search A -action INSTALL -packagetypes 2 ...
#       3010 = restart; there's no documented install-success code.
#   HP HPIA 5.3.x: /Operation:Analyze /Action:Install /Category:Drivers /Silent ...
#   Undo: pnputil won't force a lower-ranked driver back, so re-adding the export
#       does nothing. Delete the NEW package with /uninstall, /scan-devices, then
#       check the device is back on its old INF.

Set-StrictMode -Version 2.0

$script:DellCodes = @{ 0 = 'success'; 1 = 'reboot required'; 2 = 'unknown application error'; 3 = 'system is not Dell'; 4 = 'not run as administrator'; 5 = 'reboot pending from a previous operation'; 6 = 'another DCU instance is running'; 7 = 'model not supported by the catalog'; 8 = 'no update filters'; 500 = 'no updates found'; 501 = 'scan error'; 502 = 'scan cancelled'; 503 = 'download failed'; 1000 = 'apply: error retrieving result'; 1001 = 'apply cancelled'; 1002 = 'apply: download failed'; 3000 = 'Dell Client Management Service not running'; 3004 = 'DCU is updating itself' }
$script:LenovoCodes = @{ 0 = 'completed (no documented install-success code)'; 1 = 'error'; 3010 = 'reboot required'; 10000 = 'no applicable updates'; 10001 = 'applicable updates found'; 20000 = 'all downloaded'; 20001 = 'some downloads failed'; 20002 = 'none downloaded'; 20003 = 'nothing applicable' }
$script:HpCodes = @{ 0 = 'success'; 256 = 'no recommendations'; 257 = 'no recommendations selected'; 3010 = 'installed, reboot required'; 3011 = 'SoftPaq not auto-installable: skipped'; 3020 = 'one or more installs failed'; 4096 = 'platform not supported'; 4097 = 'invalid parameters'; 4098 = 'no internet connection'; 4102 = 'TLS 1.2+ required'; 4103 = 'remote request incomplete'; 4104 = 'no supported OS reference file'; 8192 = 'operation failed' }

function Get-AutOemRoute {
    # Pure. Maker from S01 -> Dell | Lenovo | HP | Other.
    param([string]$Manufacturer)
    $m = [string]$Manufacturer
    if ($m -match '(?i)^dell') { return 'Dell' }
    if ($m -match '(?i)^lenovo') { return 'Lenovo' }
    if ($m -match '(?i)^(hp|hewlett)') { return 'HP' }
    return 'Other'
}

function Get-AutOemCodeMap {
    param([ValidateSet('Dell', 'Lenovo', 'HP')][string]$Route)
    switch ($Route) { 'Dell' { return $script:DellCodes } 'Lenovo' { return $script:LenovoCodes } 'HP' { return $script:HpCodes } }
}

function ConvertTo-AutOemOutcome {
    # Pure. Route + exit code -> updated / none / unsupported / failed / busy.
    param([Parameter(Mandatory = $true)][string]$Route, [Parameter(Mandatory = $true)][int]$ExitCode)
    $map = Get-AutOemCodeMap -Route $Route
    $meaning = $(if ($map.ContainsKey($ExitCode)) { $map[$ExitCode] } else { 'undocumented code ' + $ExitCode })
    $o = 'failed'; $rb = $false; $fb = $true
    switch ($Route) {
        'Dell' {
            if ($ExitCode -eq 0) { $o = 'updated'; $fb = $false }
            elseif ($ExitCode -eq 1) { $o = 'updated'; $rb = $true; $fb = $false }
            elseif ($ExitCode -eq 500) { $o = 'none'; $fb = $false }
            elseif ($ExitCode -eq 3 -or $ExitCode -eq 7) { $o = 'unsupported' }
            elseif ($ExitCode -eq 5 -or $ExitCode -eq 6 -or $ExitCode -eq 3004) { $o = 'busy' }
        }
        'Lenovo' {
            if ($ExitCode -eq 0) { $o = 'updated'; $fb = $false }
            elseif ($ExitCode -eq 3010) { $o = 'updated'; $rb = $true; $fb = $false }
            elseif ($ExitCode -eq 10001) { $o = 'updated'; $fb = $false }   # scan found updates -> go on to install
            elseif ($ExitCode -eq 10000 -or $ExitCode -eq 20003) { $o = 'none'; $fb = $false }
        }
        'HP' {
            if ($ExitCode -eq 0) { $o = 'updated'; $fb = $false }
            elseif ($ExitCode -eq 3010) { $o = 'updated'; $rb = $true; $fb = $false }
            elseif ($ExitCode -eq 256 -or $ExitCode -eq 257) { $o = 'none'; $fb = $false }
            elseif ($ExitCode -eq 4096 -or $ExitCode -eq 4104) { $o = 'unsupported' }
            elseif ($ExitCode -eq 3020) { $o = 'failed'; $rb = $true }
        }
    }
    return [pscustomobject]@{ Outcome = $o; Reboot = $rb; FallbackToWu = $fb; Meaning = $meaning }
}

function Get-AutOemTool {
    # Read only. Finds the tool for a route.
    param([Parameter(Mandatory = $true)][string]$ToolRoot, [Parameter(Mandatory = $true)][string]$Route)
    switch ($Route) {
        'Dell' {
            foreach ($p in @((Join-Path ${env:ProgramFiles} 'Dell\CommandUpdate\dcu-cli.exe'), (Join-Path ${env:ProgramFiles(x86)} 'Dell\CommandUpdate\dcu-cli.exe'))) {
                if (Test-Path -LiteralPath $p) { return [pscustomobject]@{ Present = $true; Path = $p; Installer = $null; Note = 'installed DCU' } }
            }
            $inst = @(Get-ChildItem -LiteralPath (Join-Path $ToolRoot 'tools\oem\dell') -Filter 'Dell-Command-Update*.exe' -File -ErrorAction SilentlyContinue)   # presence test (its .NET runtime is a separate file)
            if ($inst.Count -gt 0) { return [pscustomobject]@{ Present = $false; Path = $null; Installer = $inst[0].FullName; Note = 'DCU not installed; installer carried on the stick' } }
            return [pscustomobject]@{ Present = $false; Path = $null; Installer = $null; Note = 'DCU not installed and not on the stick' }
        }
        'Lenovo' {
            $p = Join-Path $ToolRoot 'tools\oem\lenovo\ThinInstaller.exe'
            if (Test-Path -LiteralPath $p) { return [pscustomobject]@{ Present = $true; Path = $p; Installer = $null; Note = 'Thin Installer (portable) on the stick' } }
            return [pscustomobject]@{ Present = $false; Path = $null; Installer = $null; Note = 'Thin Installer not on the stick' }
        }
        'HP' {
            $p = Join-Path $ToolRoot 'tools\oem\hp\HPImageAssistant.exe'
            if (Test-Path -LiteralPath $p) { return [pscustomobject]@{ Present = $true; Path = $p; Installer = $null; Note = 'HPIA (extracted) on the stick' } }
            return [pscustomobject]@{ Present = $false; Path = $null; Installer = $null; Note = 'HPIA not on the stick' }
        }
        default { return [pscustomobject]@{ Present = $false; Path = $null; Installer = $null; Note = 'no OEM tool for this maker: Windows Update drivers only' } }
    }
}

function Get-AutOemArguments {
    # Pure. The driver-only command line for Scan or Apply.
    param([Parameter(Mandatory = $true)][string]$Route, [ValidateSet('Scan', 'Apply')][string]$Phase, [Parameter(Mandatory = $true)][string]$WorkDir)
    switch ($Route) {
        'Dell' {
            if ($Phase -eq 'Scan') { return @('/scan', '-updateType=driver', ('-report=' + (Join-Path $WorkDir 'dcu_report.xml')), ('-outputLog=' + (Join-Path $WorkDir 'dcu_scan.log'))) }
            return @('/applyUpdates', '-updateType=driver', '-reboot=disable', ('-outputLog=' + (Join-Path $WorkDir 'dcu_apply.log')))
        }
        'Lenovo' {
            $act = $(if ($Phase -eq 'Scan') { 'SCAN' } else { 'INSTALL' })
            return @('/CM', '-search', 'A', '-action', $act, '-packagetypes', '2', '-includerebootpackages', '0,3', '-noreboot', '-noicon', '-log', $WorkDir)
        }
        'HP' {
            $act = $(if ($Phase -eq 'Scan') { 'List' } else { 'Install' })
            return @('/Operation:Analyze', ('/Action:' + $act), '/Category:Drivers', '/Selection:All', '/Silent', '/Noninteractive', ('/ReportFolder:' + (Join-Path $WorkDir 'report')), ('/SoftpaqDownloadFolder:' + (Join-Path $WorkDir 'softpaqs')))
        }
    }
}

function Install-AutDellCommandUpdate {
    # Silent install of the carried DCU installer (only if settings.json allows it).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Installer, [string]$ArtifactDir)
    Assert-AutWriteAllowed -Context $Context -What 'Dell Command | Update install'
    $log = Join-Path $ArtifactDir 'dcu_install.log'
    return Invoke-AutTool -FilePath $Installer -ArgumentList @('/s', ('/l=' + $log)) -Name 'dcu-install' -TimeoutSec 1800 -ArtifactDir $ArtifactDir
}

function Invoke-AutOemRun {
    # One scan or apply with the route's tool.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Route, [Parameter(Mandatory = $true)][string]$ToolPath, [ValidateSet('Scan', 'Apply')][string]$Phase, [Parameter(Mandatory = $true)][string]$WorkDir, [string]$ArtifactDir, [int]$TimeoutSec = 3600)
    if ($Phase -eq 'Apply') { Assert-AutWriteAllowed -Context $Context -What ('OEM driver apply (' + $Route + ')') }
    if (-not (Test-Path -LiteralPath $WorkDir)) { New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null }
    $r = Invoke-AutTool -FilePath $ToolPath -ArgumentList @(Get-AutOemArguments -Route $Route -Phase $Phase -WorkDir $WorkDir) -Name ('oem-' + $Route.ToLowerInvariant() + '-' + $Phase.ToLowerInvariant()) -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir
    $code = $(if ($null -eq $r.ExitCode -or [string]$r.ExitCode -eq '') { -1 } else { [int]$r.ExitCode })
    $o = $(if ($r.TimedOut) { [pscustomobject]@{ Outcome = 'failed'; Reboot = $false; FallbackToWu = $true; Meaning = 'timed out' } } else { ConvertTo-AutOemOutcome -Route $Route -ExitCode $code })
    return [pscustomobject]@{ Exit = $code; Outcome = $o; Evidence = $r.StdOutFile }
}

function Get-AutDeviceDrivers {
    # Read only. Per device: id, hardware id, INF, version, problem code.
    $ErrorActionPreference = 'Stop'
    $prob = @{}
    foreach ($e in @(Get-CimInstance -ClassName Win32_PnPEntity)) { if ($e.DeviceID) { $prob[[string]$e.DeviceID] = [int]$e.ConfigManagerErrorCode } }
    $out = New-Object System.Collections.ArrayList
    foreach ($d in @(Get-CimInstance -ClassName Win32_PnPSignedDriver)) {
        if (-not $d.DeviceID) { continue }
        $id = [string]$d.DeviceID
        [void]$out.Add([pscustomobject]@{ DeviceID = $id; DeviceName = [string]$d.DeviceName; HardwareId = [string]$d.HardWareID; InfName = [string]$d.InfName; DriverVersion = [string]$d.DriverVersion; DeviceClass = [string]$d.DeviceClass; Problem = $(if ($prob.ContainsKey($id)) { $prob[$id] } else { 0 }) })
    }
    return $out.ToArray()
}

function Compare-AutDeviceDrivers {
    # Pure. Changed = INF or version differs. Regressed = changed AND the device now
    # has a problem code it didn't have before.
    param([object[]]$Before = @(), [object[]]$After = @())
    $b = @{}; foreach ($x in $Before) { $b[[string]$x.DeviceID] = $x }
    $changed = New-Object System.Collections.ArrayList
    $regressed = New-Object System.Collections.ArrayList
    foreach ($a in $After) {
        $k = [string]$a.DeviceID
        if (-not $b.ContainsKey($k)) { continue }
        $o = $b[$k]
        if ([string]$o.InfName -eq [string]$a.InfName -and [string]$o.DriverVersion -eq [string]$a.DriverVersion) { continue }
        $row = [pscustomobject]@{ DeviceID = $k; DeviceName = $a.DeviceName; HardwareId = $a.HardwareId; OldInf = $o.InfName; NewInf = $a.InfName; OldVersion = $o.DriverVersion; NewVersion = $a.DriverVersion; OldProblem = [int]$o.Problem; NewProblem = [int]$a.Problem }
        [void]$changed.Add($row)
        # Code 14 (needs a restart) is normal straight after a driver update.
        if ([int]$a.Problem -ne 0 -and [int]$a.Problem -ne 14 -and [int]$o.Problem -eq 0) { [void]$regressed.Add($row) }
    }
    return [pscustomobject]@{ Changed = $changed.ToArray(); Regressed = $regressed.ToArray() }
}

function Test-AutWuDriverAlreadyUpdated {
    # Pure. Skip a WU driver for hardware the maker drivers already updated this run.
    param($Record, [string[]]$UpdatedHardwareIds = @())
    $h = [string]$Record.DriverHardwareID
    if ([string]::IsNullOrEmpty($h)) { return $false }
    foreach ($u in $UpdatedHardwareIds) { if ($u -and $h.Equals($u, [StringComparison]::OrdinalIgnoreCase)) { return $true } }
    return $false
}

function Undo-AutDriverUpdate {
    # Undo one regressed device: delete the new package (/uninstall), rescan, and
    # check it's back on its old INF.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$Row, [string]$ArtifactDir)
    Assert-AutWriteAllowed -Context $Context -What ('driver revert ' + $Row.DeviceName)
    if ([string]$Row.NewInf -eq [string]$Row.OldInf) { return [pscustomobject]@{ Ok = $false; Detail = ('same package ' + $Row.NewInf + ' before and after: not deleted (manual rollback in Device Manager)') } }
    if ([string]$Row.NewInf -notmatch '^(?i)oem\d+\.inf$') { return [pscustomobject]@{ Ok = $false; Detail = ('new driver ' + $Row.NewInf + ' is an inbox INF: not deleted (manual rollback in Device Manager)') } }
    $pnp = Join-Path $env:SystemRoot 'System32\pnputil.exe'
    $d = Invoke-AutTool -FilePath $pnp -ArgumentList @('/delete-driver', $Row.NewInf, '/uninstall') -Name ('pnputil-revert-' + $Row.NewInf) -TimeoutSec 300 -ArtifactDir $ArtifactDir
    $s = Invoke-AutTool -FilePath $pnp -ArgumentList @('/scan-devices') -Name 'pnputil-scan' -TimeoutSec 300 -ArtifactDir $ArtifactDir
    $now = @(Get-AutDeviceDrivers | Where-Object { $_.DeviceID -eq $Row.DeviceID })
    $back = ($now.Count -gt 0 -and [string]$now[0].InfName -eq [string]$Row.OldInf)
    $detail = 'delete exit ' + $d.ExitCode + ', scan exit ' + $s.ExitCode + '; device now on ' + $(if ($now.Count -gt 0) { $now[0].InfName + ' ' + $now[0].DriverVersion } else { 'nothing (device not found)' })
    if (-not $back) { $detail += '; NOT back on ' + $Row.OldInf + ': reinstall it from the S04 driver export (pnputil /add-driver <folder>\*.inf /install)' }
    return [pscustomobject]@{ Ok = $back; Detail = $detail }
}

Export-ModuleMember -Function Get-AutOemRoute, Get-AutOemCodeMap, ConvertTo-AutOemOutcome, Get-AutOemTool, Get-AutOemArguments, Install-AutDellCommandUpdate, Invoke-AutOemRun, Get-AutDeviceDrivers, Compare-AutDeviceDrivers, Test-AutWuDriverAlreadyUpdated, Undo-AutDriverUpdate
