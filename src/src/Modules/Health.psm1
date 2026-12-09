# Health.psm1 - read-only disk / hardware health for S02. Things learned on the G16:
#   - Get-StorageReliabilityCounter needs admin.
#   - SMART FailurePredictStatus is "Not supported" on NVMe, so it's only a second opinion.
#   - a query naming a provider that doesn't exist (iaStorAC) fails as a whole, so
#     providers are checked first and queried one at a time.
#   - events carry language-neutral data (disk 153 Properties[0] = \Device\Harddisk<N>,
#     Ntfs 55 DriveName, Ntfs 140 VolumeId + BusType). Messages are never parsed.
#   - 1,417 disk-153 events and an Ntfs 55 were all from a USB disk that wasn't even
#     plugged in any more - so an event only fails the gate once it's pinned to a
#     CURRENT internal disk.
# Writes the battery XML to the run folder and history.json on the stick.

Set-StrictMode -Version 2.0

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# Event groups and how each id counts. Fail = one internal event fails the gate;
# Count = counted against thresholds.timeout_events_fail; Warn = reported, never fails
# on its own; Pass = handed on to S03.
$script:EventSpec = @(
    @{ Providers = @('disk'); Ids = @(7, 52); Weight = 'Fail'; Attribute = $true },
    @{ Providers = @('disk'); Ids = @(153); Weight = 'Count'; Attribute = $true },
    @{ Providers = @('disk'); Ids = @(11, 51, 157); Weight = 'Warn'; Attribute = $true },
    @{ Providers = @('storahci', 'stornvme', 'iaStorAC', 'iaStorAVC', 'iaStorVD'); Ids = @(129); Weight = 'Warn'; Attribute = $false },
    @{ Providers = @('Ntfs', 'Microsoft-Windows-Ntfs'); Ids = @(55); Weight = 'Fail'; Attribute = $true },
    @{ Providers = @('Ntfs', 'Microsoft-Windows-Ntfs'); Ids = @(98); Weight = 'FailIfError'; Attribute = $true },
    @{ Providers = @('Ntfs', 'Microsoft-Windows-Ntfs'); Ids = @(50, 57, 137, 140); Weight = 'Warn'; Attribute = $true },
    @{ Providers = @('Microsoft-Windows-WHEA-Logger'); Ids = @(18); Weight = 'Fail'; Attribute = $false },
    @{ Providers = @('Microsoft-Windows-WHEA-Logger'); Ids = @(1, 17, 19, 47); Weight = 'Warn'; Attribute = $false },
    @{ Providers = @('Microsoft-Windows-Kernel-Power'); Ids = @(41); Weight = 'Pass'; Attribute = $false },
    @{ Providers = @('EventLog'); Ids = @(6008); Weight = 'Pass'; Attribute = $false },
    @{ Providers = @('volmgr'); Ids = @(46, 161); Weight = 'Pass'; Attribute = $false }
)
$script:ExternalBus = @('USB', 'SD', 'MMC')

function Get-AutEventSpec { return $script:EventSpec }

# Disks
function Get-AutPhysicalDiskHealth {
    # One row per physical disk, with its reliability counters if they can be read.
    $ErrorActionPreference = 'Stop'
    $out = New-Object System.Collections.ArrayList
    foreach ($pd in @(Get-PhysicalDisk)) {
        $names = @(Get-AutPropertyNames $pd)
        $adapter = $null
        if ($names -contains 'AdapterSerialNumber' -and $null -ne $pd.AdapterSerialNumber) { $adapter = ([string]$pd.AdapterSerialNumber).Trim() }
        $serial = $null
        if ($null -ne $pd.SerialNumber) { $serial = ([string]$pd.SerialNumber).Trim() }
        # History key: the printed serial first, then SerialNumber.
        $key = $adapter
        if ([string]::IsNullOrEmpty($key)) { $key = $serial }
        if ([string]::IsNullOrEmpty($key)) { $key = ([string]$pd.FriendlyName + '_' + [string]$pd.Size) }
        $counters = $null
        $cErr = $null
        try {
            # -ErrorAction Stop: "access denied" here is a NON-terminating CIM error, and
            # without it the counters just came back empty with no reason.
            $rc = $pd | Get-StorageReliabilityCounter -ErrorAction Stop
            $counters = [ordered]@{}
            foreach ($f in 'Wear', 'Temperature', 'TemperatureMax', 'PowerOnHours', 'StartStopCycleCount', 'ReadErrorsTotal', 'ReadErrorsCorrected', 'ReadErrorsUncorrected', 'WriteErrorsTotal', 'WriteErrorsCorrected', 'WriteErrorsUncorrected') {
                $v = $null
                if (@(Get-AutPropertyNames $rc) -contains $f -and $null -ne $rc.$f) { $v = [int64]$rc.$f }
                $counters[$f] = $v
            }
        } catch {
            $cErr = $_.Exception.Message
        }
        $bus = [string]$pd.BusType
        [void]$out.Add([pscustomobject]@{
            DeviceId = [string]$pd.DeviceId; FriendlyName = [string]$pd.FriendlyName; BusType = $bus
            IsExternal = ($script:ExternalBus -contains $bus); MediaType = [string]$pd.MediaType
            HealthStatus = [string]$pd.HealthStatus; OperationalStatus = @($pd.OperationalStatus | ForEach-Object { [string]$_ })
            SerialNumber = $serial; AdapterSerialNumber = $adapter; HistoryKey = $key
            Counters = $counters; CountersError = $cErr
        })
    }
    return $out.ToArray()
}

function Get-AutFailurePredict {
    # Second opinion only (ATA / SCSI SMART).
    $ErrorActionPreference = 'Stop'
    try {
        $f = @(Get-CimInstance -Namespace 'root\wmi' -ClassName MSStorageDriver_FailurePredictStatus)
        $items = @($f | ForEach-Object { [pscustomobject]@{ InstanceName = [string]$_.InstanceName; PredictFailure = [bool]$_.PredictFailure; Reason = [int]$_.Reason } })
        return [pscustomobject]@{ Available = $true; Error = $null; Items = $items }
    } catch {
        return [pscustomobject]@{ Available = $false; Error = $_.Exception.Message; Items = @() }
    }
}

# Events
function ConvertTo-AutEventRecord {
    # An event record -> plain data (also handy for test fixtures).
    param([Parameter(Mandatory = $true)]$Event)
    $data = [ordered]@{}
    try {
        $x = [xml]$Event.ToXml()
        $nodes = @()
        if ($null -ne $x.Event.EventData -and $null -ne $x.Event.EventData.Data) { $nodes = @($x.Event.EventData.Data) }
        foreach ($n in $nodes) {
            if ($n -is [System.Xml.XmlElement]) {
                $nm = $n.GetAttribute('Name')
                if (-not [string]::IsNullOrEmpty($nm)) { $data[$nm] = $n.InnerText }
            }
        }
    } catch {
        $data['_xml_error'] = $_.Exception.Message
    }
    $props = @()
    if ($null -ne $Event.Properties) { $props = @($Event.Properties | ForEach-Object { [string]$_.Value }) }
    return [pscustomobject]@{
        ProviderName = [string]$Event.ProviderName; Id = [int]$Event.Id; Level = [int]$Event.Level
        TimeCreated = ([datetime]$Event.TimeCreated).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        Properties = $props; EventData = $data
    }
}

function Get-AutProviderExists {
    param([Parameter(Mandatory = $true)][string]$Name)
    try { $null = Get-WinEvent -ListProvider $Name -ErrorAction Stop; return $true } catch { return $false }
}

function Get-AutHealthEvents {
    # Health events, provider by provider.
    param([int]$Days = 30, [object[]]$Spec = $script:EventSpec)
    $ErrorActionPreference = 'Stop'
    $start = (Get-Date).AddDays(-$Days)
    $records = New-Object System.Collections.ArrayList
    $absent = New-Object System.Collections.ArrayList
    $errs = New-Object System.Collections.ArrayList
    $checked = @{}
    foreach ($g in $Spec) {
        foreach ($p in $g.Providers) {
            if (-not $checked.ContainsKey($p)) { $checked[$p] = Get-AutProviderExists -Name $p }
            if (-not $checked[$p]) { if (-not $absent.Contains($p)) { [void]$absent.Add($p) }; continue }
            try {
                $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = $p; Id = $g.Ids; StartTime = $start } -ErrorAction Stop)
                foreach ($e in $ev) { [void]$records.Add((ConvertTo-AutEventRecord -Event $e)) }
            } catch {
                # "No events" is a non-terminating error in 5.1; its ErrorId isn't
                # translated, the message is.
                if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') {
                    [void]$errs.Add($p + ': ' + $_.Exception.Message)
                }
            }
        }
    }
    return [pscustomobject]@{ Records = $records.ToArray(); ProvidersAbsent = $absent.ToArray(); Errors = $errs.ToArray() }
}

function Get-AutEventField {
    # Works on live records (ordered dictionary) and ones read back from JSON.
    param($Record, [string]$Name)
    $d = $Record.EventData
    if ($null -eq $d) { return $null }
    if ($d -is [System.Collections.IDictionary]) {
        if ($d.Contains($Name)) { return [string]$d[$Name] }
        return $null
    }
    if (@(Get-AutPropertyNames $d) -contains $Name) { return [string]$d.$Name }
    return $null
}

function Resolve-AutEventDisk {
    # Pure. Pins an event to a disk: Internal / External / Unknown. InternalDisks =
    # current internal disk numbers; LetterMap = 'X:' -> disk number.
    param([Parameter(Mandatory = $true)]$Record, [int[]]$InternalDisks = @(), [hashtable]$LetterMap = @{})
    $disk = $null
    $vol = $null
    if ($Record.ProviderName -eq 'disk' -and @($Record.Properties).Count -gt 0) {
        $m = [regex]::Match([string]$Record.Properties[0], 'Harddisk(\d+)')
        if ($m.Success) { $disk = [int]$m.Groups[1].Value }
    }
    if ($Record.ProviderName -like '*Ntfs*') {
        $bt = Get-AutEventField -Record $Record -Name 'BusType'
        if ($bt -eq '7') { return [pscustomobject]@{ Attribution = 'External'; DiskNumber = $null; Volume = (Get-AutEventField -Record $Record -Name 'VolumeId'); Why = 'event says BusType 7 (USB)' } }
        $vol = Get-AutEventField -Record $Record -Name 'DriveName'
        if ([string]::IsNullOrEmpty($vol)) { $vol = Get-AutEventField -Record $Record -Name 'VolumeId' }
        if (-not [string]::IsNullOrEmpty($vol)) {
            $k = $vol.Trim().ToUpperInvariant()
            if ($k.Length -ge 2) { $k = $k.Substring(0, 2) }
            if ($LetterMap.ContainsKey($k)) { $disk = [int]$LetterMap[$k] }
            else { return [pscustomobject]@{ Attribution = 'External'; DiskNumber = $null; Volume = $vol; Why = ('volume ' + $vol + ' is not mounted on this machine now') } }
        }
    }
    if ($null -eq $disk) { return [pscustomobject]@{ Attribution = 'Unknown'; DiskNumber = $null; Volume = $vol; Why = 'no disk or volume in the event data' } }
    if ($InternalDisks -contains $disk) { return [pscustomobject]@{ Attribution = 'Internal'; DiskNumber = $disk; Volume = $vol; Why = ('disk ' + $disk + ' is a current internal disk') } }
    return [pscustomobject]@{ Attribution = 'External'; DiskNumber = $disk; Volume = $vol; Why = ('disk ' + $disk + ' is external or not attached now') }
}

# Verdict
function Get-AutHealthVerdict {
    # Pure. Pass / Fail, with the reasons and warnings.
    param(
        [object[]]$Disks = @(),
        [object[]]$Records = @(),
        [object[]]$PredictItems = @(),
        [int[]]$InternalDisks = @(),
        [hashtable]$LetterMap = @{},
        [Parameter(Mandatory = $true)]$Thresholds,
        [object[]]$TrendFlags = @(),
        [object[]]$Spec = $script:EventSpec
    )
    $fails = New-Object System.Collections.ArrayList
    $warns = New-Object System.Collections.ArrayList
    foreach ($d in $Disks) {
        if ($d.IsExternal) { continue }
        if ($d.HealthStatus -eq 'Unhealthy') { [void]$fails.Add('internal disk ' + $d.FriendlyName + ' HealthStatus Unhealthy') }
        elseif ($d.HealthStatus -eq 'Warning') { [void]$fails.Add('internal disk ' + $d.FriendlyName + ' HealthStatus Warning') }
        if ($null -ne $d.Counters -and $null -ne $d.Counters.Wear) {
            if ($d.Counters.Wear -ge $Thresholds.wear_fail_pct) { [void]$fails.Add('internal disk ' + $d.FriendlyName + ' wear ' + $d.Counters.Wear + '% (fail at ' + $Thresholds.wear_fail_pct + ')') }
            elseif ($d.Counters.Wear -ge $Thresholds.wear_warn_pct) { [void]$warns.Add('internal disk ' + $d.FriendlyName + ' wear ' + $d.Counters.Wear + '%') }
        }
    }
    foreach ($p in $PredictItems) { if ($p.PredictFailure) { [void]$fails.Add('SMART predicts failure: ' + $p.InstanceName) } }
    foreach ($t in $TrendFlags) {
        if ($t.Severity -eq 'Critical') { [void]$fails.Add($t.Text) } else { [void]$warns.Add($t.Text) }
    }

    $summary = New-Object System.Collections.ArrayList
    foreach ($g in $Spec) {
        $matching = @($Records | Where-Object { ($g.Providers -contains $_.ProviderName) -and ($g.Ids -contains $_.Id) })
        if ($matching.Count -eq 0) { continue }
        foreach ($id in $g.Ids) {
            $evs = @($matching | Where-Object { $_.Id -eq $id })
            if ($evs.Count -eq 0) { continue }
            $internal = 0; $external = 0; $unknown = 0; $errorLevel = 0; $warnLevel = 0
            $errorInternal = 0
            foreach ($e in $evs) {
                $a = 'Unknown'
                if ($g.Attribute) { $a = (Resolve-AutEventDisk -Record $e -InternalDisks $InternalDisks -LetterMap $LetterMap).Attribution }
                switch ($a) { 'Internal' { $internal++ } 'External' { $external++ } default { $unknown++ } }
                # Levels: 1 Critical, 2 Error, 3 Warning, 4 Information.
                if ($a -ne 'External') {
                    if ($e.Level -eq 1 -or $e.Level -eq 2) { $errorLevel++; if ($a -eq 'Internal') { $errorInternal++ } }
                    elseif ($e.Level -eq 3) { $warnLevel++ }
                }
            }
            $label = ($evs[0].ProviderName + ' ' + $id)
            [void]$summary.Add([ordered]@{ event = $label; total = $evs.Count; internal = $internal; external = $external; unknown = $unknown; weight = $g.Weight })
            switch ($g.Weight) {
                'Fail' {
                    if (-not $g.Attribute -and $evs.Count -gt 0) { [void]$fails.Add($label + ' x' + $evs.Count + ' (hardware)') }
                    elseif ($internal -gt 0) { [void]$fails.Add($label + ' x' + $internal + ' on an internal disk') }
                    elseif ($unknown -gt 0) { [void]$warns.Add($label + ' x' + $unknown + ' (disk could not be identified)') }
                }
                'FailIfError' {
                    # Ntfs 98 at Information means "volume is healthy" - ignored. Error on
                    # an internal volume fails, Warning just warns.
                    if ($errorInternal -gt 0) { [void]$fails.Add($label + ' x' + $errorInternal + ' at Error level on an internal disk') }
                    elseif ($errorLevel -gt 0) { [void]$warns.Add($label + ' x' + $errorLevel + ' at Error level, disk not identified') }
                    if ($warnLevel -gt 0) { [void]$warns.Add($label + ' x' + $warnLevel + ' at Warning level (internal or unidentified)') }
                }
                'Count' {
                    if ($internal -gt $Thresholds.timeout_events_fail) { [void]$fails.Add($label + ' x' + $internal + ' on internal disks (fail above ' + $Thresholds.timeout_events_fail + ')') }
                    elseif ($internal -gt 0) { [void]$warns.Add($label + ' x' + $internal + ' on internal disks') }
                }
                'Warn' {
                    if (($internal + $unknown) -gt 0) { [void]$warns.Add($label + ' x' + ($internal + $unknown)) }
                }
                default { }
            }
        }
    }
    $gate = 'Pass'
    if ($fails.Count -gt 0) { $gate = 'Fail' }
    return [pscustomobject]@{ Gate = $gate; Fails = $fails.ToArray(); Warns = $warns.ToArray(); EventSummary = $summary.ToArray() }
}

# Trend history
$script:MonotonicFields = @('ReadErrorsTotal', 'ReadErrorsUncorrected', 'WriteErrorsTotal', 'WriteErrorsUncorrected', 'ReadErrorsCorrected', 'WriteErrorsCorrected')

function Get-AutTrendFlags {
    # Pure. Previous = earlier runs for one disk (oldest first). Any rise in an error
    # counter is flagged; read / uncorrected errors rising two runs in a row = Critical;
    # a drop = counter reset or wrap (Info).
    param([string]$DiskName, [object[]]$Previous = @(), $Current)
    $flags = New-Object System.Collections.ArrayList
    if ($null -eq $Current -or $Previous.Count -eq 0) { return $flags.ToArray() }
    $last = $Previous[$Previous.Count - 1].counters
    foreach ($f in $script:MonotonicFields) {
        $now = $null; $was = $null
        if ($Current.Contains($f)) { $now = $Current[$f] }
        if ($null -ne $last -and @(Get-AutPropertyNames $last) -contains $f) { $was = $last.$f }
        if ($null -eq $now -or $null -eq $was) { continue }
        if ([int64]$now -lt [int64]$was) { [void]$flags.Add([pscustomobject]@{ Severity = 'Info'; Text = ($DiskName + ' ' + $f + ' dropped ' + $was + ' -> ' + $now + ' (counter reset or wrap; new baseline)') }); continue }
        if ([int64]$now -gt [int64]$was) {
            $sev = 'Warn'
            if ($f -eq 'ReadErrorsUncorrected' -or $f -eq 'ReadErrorsTotal' -or $f -eq 'WriteErrorsUncorrected') {
                # Critical when it rose last time too.
                if ($Previous.Count -ge 2) {
                    $prev2 = $Previous[$Previous.Count - 2].counters
                    if ($null -ne $prev2 -and @(Get-AutPropertyNames $prev2) -contains $f -and $null -ne $prev2.$f -and [int64]$was -gt [int64]$prev2.$f) { $sev = 'Critical' }
                }
            }
            [void]$flags.Add([pscustomobject]@{ Severity = $sev; Text = ($DiskName + ' ' + $f + ' rose ' + $was + ' -> ' + $now) })
        }
    }
    return $flags.ToArray()
}

function Update-AutDiskHistory {
    # Adds this run to history.json on the stick (last 50 runs per disk) and returns
    # the trend flags.
    param([Parameter(Mandatory = $true)][string]$StateDir, [Parameter(Mandatory = $true)][string]$RunId, [object[]]$Disks = @(), [object[]]$EventSummary = @())
    $ErrorActionPreference = 'Stop'
    $path = Join-Path $StateDir 'history.json'
    $r = Read-AutStateFile -Path $path
    $hist = [ordered]@{}
    if ($r.Exists -and -not $r.Corrupt -and $null -ne $r.Data) {
        foreach ($p in $r.Data.PSObject.Properties) { $hist[$p.Name] = @($p.Value) }
    }
    $flags = New-Object System.Collections.ArrayList
    $now = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    foreach ($d in $Disks) {
        if ($d.IsExternal) { continue }
        $prev = @()
        if ($hist.Contains($d.HistoryKey)) { $prev = @($hist[$d.HistoryKey]) }
        foreach ($f in @(Get-AutTrendFlags -DiskName $d.FriendlyName -Previous $prev -Current $d.Counters)) { [void]$flags.Add($f) }
        $entry = [ordered]@{ ts = $now; run_id = $RunId; health = $d.HealthStatus; counters = $d.Counters; counters_error = $d.CountersError }
        $list = New-Object System.Collections.ArrayList
        foreach ($x in $prev) { [void]$list.Add($x) }
        [void]$list.Add($entry)
        while ($list.Count -gt 50) { $list.RemoveAt(0) }
        $hist[$d.HistoryKey] = @($list.ToArray())
    }
    $hist['_events'] = @(@($(if ($hist.Contains('_events')) { $hist['_events'] } else { @() })) + @([ordered]@{ ts = $now; run_id = $RunId; summary = @($EventSummary) }) | Select-Object -Last 50)
    Write-AutStateFile -Path $path -Data $hist | Out-Null
    return $flags.ToArray()
}

# RAM and battery: report only
function Get-AutRamReport {
    $ErrorActionPreference = 'Stop'
    $mods = @(Get-CimInstance -ClassName Win32_PhysicalMemory | ForEach-Object {
        $cfg = $null; if ($null -ne $_.ConfiguredClockSpeed -and [int]$_.ConfiguredClockSpeed -gt 0) { $cfg = [int]$_.ConfiguredClockSpeed }
        $spd = $null; if ($null -ne $_.Speed -and [int]$_.Speed -gt 0) { $spd = [int]$_.Speed }
        [pscustomobject]@{ Slot = ([string]$_.DeviceLocator).Trim(); CapacityBytes = [int64]$_.Capacity; RatedMTs = $spd; ConfiguredMTs = $cfg; PartNumber = ([string]$_.PartNumber).Trim() }
    })
    $below = @($mods | Where-Object { $null -ne $_.RatedMTs -and $null -ne $_.ConfiguredMTs -and $_.ConfiguredMTs -lt $_.RatedMTs })
    return [pscustomobject]@{ Modules = $mods; BelowRated = ($below.Count -gt 0); Note = 'Rated speed is the module SPD value Windows reports (usually JEDEC, not XMP/EXPO). Configured = rated with XMP off is not a fault.' }
}

function ConvertFrom-AutBatteryXml {
    # Pure. Design vs full-charge capacity -> wear % and a band.
    param([Parameter(Mandatory = $true)][string]$Xml, [Parameter(Mandatory = $true)]$Thresholds)
    $doc = [xml]$Xml
    $out = New-Object System.Collections.ArrayList
    $root = $doc.DocumentElement
    if ($null -eq $root) { return $out.ToArray() }
    $bats = @($root.GetElementsByTagName('Battery'))
    foreach ($b in $bats) {
        $design = $null; $full = $null; $cyc = $null
        foreach ($c in @($b.ChildNodes)) {
            if ($c.LocalName -eq 'DesignCapacity') { $design = [int64]$c.InnerText }
            elseif ($c.LocalName -eq 'FullChargeCapacity') { $full = [int64]$c.InnerText }
            elseif ($c.LocalName -eq 'CycleCount') { $t = $c.InnerText.Trim(); if ($t -match '^\d+$') { $cyc = [int]$t } }
        }
        $wear = $null; $band = 'unknown'
        if ($null -ne $design -and $design -gt 0 -and $null -ne $full) {
            $wear = [math]::Round(100 * (1 - ([double]$full / [double]$design)), 1)
            if ($wear -gt $Thresholds.battery_replace_wear_pct) { $band = 'replace' }
            elseif ($wear -ge $Thresholds.battery_worn_wear_pct) { $band = 'worn' }
            else { $band = 'ok' }
        }
        [void]$out.Add([pscustomobject]@{ DesignMWh = $design; FullMWh = $full; CycleCount = $cyc; WearPct = $wear; Band = $band })
    }
    return $out.ToArray()
}

function Get-AutBatteryReport {
    # powercfg /batteryreport /xml into the run folder.
    param([Parameter(Mandatory = $true)][string]$ArtifactDir, [Parameter(Mandatory = $true)]$Thresholds)
    $ErrorActionPreference = 'Stop'
    if (-not (Test-Path -LiteralPath $ArtifactDir)) { New-Item -ItemType Directory -Path $ArtifactDir | Out-Null }
    $x = Join-Path $ArtifactDir 'battery-report.xml'
    $pc = Join-Path $env:SystemRoot 'System32\powercfg.exe'
    $r = Invoke-AutTool -FilePath $pc -ArgumentList @('/batteryreport', '/xml', '/output', $x) -Name 'powercfg-batteryreport' -TimeoutSec 120 -ArtifactDir $ArtifactDir
    $bats = @()
    if ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $x)) {
        $bats = @(ConvertFrom-AutBatteryXml -Xml ([IO.File]::ReadAllText($x)) -Thresholds $Thresholds)
    }
    return [pscustomobject]@{ Ran = $true; ExitCode = $r.ExitCode; Path = $x; Batteries = $bats }
}

Export-ModuleMember -Function Get-AutEventSpec, Get-AutPhysicalDiskHealth, Get-AutFailurePredict, ConvertTo-AutEventRecord, Get-AutProviderExists, Get-AutHealthEvents, Resolve-AutEventDisk, Get-AutHealthVerdict, Get-AutTrendFlags, Update-AutDiskHistory, Get-AutRamReport, ConvertFrom-AutBatteryXml, Get-AutBatteryReport
