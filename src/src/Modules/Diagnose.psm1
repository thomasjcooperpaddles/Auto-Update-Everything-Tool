# Diagnose.psm1 - S03's read-only collectors: error events, reliability records,
# Device Manager problems, WU history, stopped services, blue screens, before/after
# numbers. Things seen on the G16: reliability records take ~4 s, the boot-time event
# often isn't logged at all ("unavailable"), and the minidump folder needs admin.

Set-StrictMode -Version 2.0

# Error events
function Get-AutErrorEventSummary {
    # System + Application, Critical / Error, grouped by provider + id.
    param([int]$Days = 30, $Since = $null)
    $ErrorActionPreference = 'Stop'
    $start = (Get-Date).AddDays(-$Days)
    if ($null -ne $Since) { $start = ([datetime]$Since).ToLocalTime() }   # S12: just the run
    $groups = New-Object System.Collections.ArrayList
    $errs = New-Object System.Collections.ArrayList
    foreach ($ln in 'System', 'Application') {
        try {
            $ev = @(Get-WinEvent -FilterHashtable @{ LogName = $ln; Level = 1, 2; StartTime = $start } -ErrorAction Stop)
            foreach ($g in @($ev | Group-Object ProviderName, Id)) {
                $first = $g.Group[0]
                $last = ($g.Group | Sort-Object TimeCreated -Descending | Select-Object -First 1).TimeCreated
                [void]$groups.Add([pscustomobject]@{ Log = $ln; Provider = [string]$first.ProviderName; Id = [int]$first.Id; Count = $g.Count; Last = ([datetime]$last).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') })
            }
        } catch {
            if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { [void]$errs.Add($ln + ': ' + $_.Exception.Message) }
        }
    }
    return [pscustomobject]@{ Groups = @($groups.ToArray() | Sort-Object Count -Descending); Errors = $errs.ToArray() }
}

# Reliability records
function Get-AutReliabilitySummary {
    # In a job with a time limit: the provider can be slow, or fail outright
    # ("Provider load failure" when RacTask is off).
    param([int]$Days = 30, [int]$TimeoutSec = 120)
    $ErrorActionPreference = 'Stop'
    $dmtf = [Management.ManagementDateTimeConverter]::ToDmtfDateTime((Get-Date).AddDays(-$Days))
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $job = Start-Job -ScriptBlock {
        param($f)
        $rows = @(Get-CimInstance -ClassName Win32_ReliabilityRecords -Filter ("TimeGenerated >= '" + $f + "'") -ErrorAction Stop)
        @($rows | Group-Object SourceName | ForEach-Object { [pscustomobject]@{ Source = [string]$_.Name; Count = $_.Count } })
    } -ArgumentList $dmtf
    $done = Wait-Job -Job $job -Timeout $TimeoutSec
    $res = [ordered]@{ Ok = $false; Sources = @(); Rows = 0; DurationMs = $null; Error = $null }
    if ($null -eq $done) {
        Stop-Job -Job $job
        $res.Error = ('timed out after ' + $TimeoutSec + ' s')
    } else {
        try {
            $out = @(Receive-Job -Job $job -ErrorAction Stop)
            $res.Ok = $true
            $res.Sources = @($out | ForEach-Object { [ordered]@{ source = $_.Source; count = [int]$_.Count } })
            $res.Rows = [int](($out | Measure-Object -Property Count -Sum).Sum)
        } catch { $res.Error = $_.Exception.Message }
    }
    Remove-Job -Job $job -Force
    $res.DurationMs = [int64]$sw.ElapsedMilliseconds
    return [pscustomobject]$res
}

# Device Manager. CM_PROB_* names from Microsoft's error-code table. 45 (PHANTOM, not
# plugged in) is skipped, 22 (DISABLED) is just info.
$script:ProblemNames = @{
    1 = 'NOT_CONFIGURED'; 3 = 'OUT_OF_MEMORY'; 9 = 'INVALID_DATA'; 10 = 'FAILED_START'; 12 = 'NORMAL_CONFLICT'
    14 = 'NEED_RESTART'; 16 = 'PARTIAL_LOG_CONF'; 18 = 'REINSTALL'; 19 = 'REGISTRY'; 21 = 'WILL_BE_REMOVED'
    22 = 'DISABLED'; 24 = 'DEVICE_NOT_THERE'; 28 = 'FAILED_INSTALL'; 29 = 'HARDWARE_DISABLED'; 31 = 'FAILED_ADD'
    32 = 'DISABLED_SERVICE'; 33 = 'TRANSLATION_FAILED'; 34 = 'NO_SOFTCONFIG'; 35 = 'BIOS_TABLE'; 36 = 'IRQ_TRANSLATION_FAILED'
    37 = 'FAILED_DRIVER_ENTRY'; 38 = 'DRIVER_FAILED_PRIOR_UNLOAD'; 39 = 'DRIVER_FAILED_LOAD'; 40 = 'DRIVER_SERVICE_KEY_INVALID'
    41 = 'LEGACY_SERVICE_NO_DEVICES'; 42 = 'DUPLICATE_DEVICE'; 43 = 'FAILED_POST_START'; 44 = 'HALTED'; 45 = 'PHANTOM'
    46 = 'SYSTEM_SHUTDOWN'; 47 = 'HELD_FOR_EJECT'; 48 = 'DRIVER_BLOCKED'; 49 = 'REGISTRY_TOO_LARGE'; 50 = 'SETPROPERTIES_FAILED'
    51 = 'WAITING_ON_DEPENDENCY'; 52 = 'UNSIGNED_DRIVER'; 53 = 'USED_BY_DEBUGGER'; 54 = 'DEVICE_RESET'; 55 = 'CONSOLE_LOCKED'
    56 = 'NEED_CLASS_CONFIG'; 57 = 'GUEST_ASSIGNMENT_FAILED'
}

function Get-AutProblemName {
    param([int]$Code)
    if ($script:ProblemNames.ContainsKey($Code)) { return $script:ProblemNames[$Code] }
    return ('CODE_' + $Code)
}

function Get-AutDeviceProblems {
    # Present devices with a problem code.
    $ErrorActionPreference = 'Stop'
    $out = New-Object System.Collections.ArrayList
    foreach ($d in @(Get-CimInstance -ClassName Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -ne 0 })) {
        $code = [int]$d.ConfigManagerErrorCode
        $names = @(Get-AutPropertyNames $d)
        if ($names -contains 'Present' -and $null -ne $d.Present -and -not [bool]$d.Present) { continue }
        if ($code -eq 45) { continue }   # PHANTOM: not plugged in, nothing to fix
        $sev = 'Problem'; if ($code -eq 22) { $sev = 'Info' }
        [void]$out.Add([pscustomobject]@{
            Name = [string]$d.Name; Class = [string]$d.PNPClass; Code = $code; CodeName = (Get-AutProblemName -Code $code); Severity = $sev
            PnpDeviceId = [string]$d.PNPDeviceID; HardwareIds = @($d.HardwareID | ForEach-Object { [string]$_ }); CompatibleIds = @($d.CompatibleID | ForEach-Object { [string]$_ }); Service = [string]$d.Service
        })
    }
    return $out.ToArray()
}

# Windows Update history
function Get-AutHResultFamily {
    # Pure. Error family from Microsoft's WU error reference.
    param([Parameter(Mandatory = $true)][uint32]$HResult)
    # NOT 0x80000000: in 5.1 that literal is Int32 -2147483648, so this was always false.
    if ($HResult -lt [uint32]2147483648) { return 'success' }
    $hex = ('{0:X8}' -f $HResult)
    if ($hex -eq '80070422') { return 'service-not-running' }
    if ($hex -eq '80070020') { return 'file-in-use' }
    if ($hex -eq '80242017') { return 'servicing-stack-required' }
    if ($hex -eq '8024402C') { return 'dns-or-proxy' }
    if ($hex.StartsWith('8024')) {
        switch ($hex.Substring(4, 1)) {
            '0' { return 'general' } '1' { return 'msi' } '2' { return 'update-handler' } '3' { return 'ui' }
            '4' { return 'protocol-talker-http' } '5' { return 'redirector' } '6' { return 'download-manager-bits' }
            '7' { return 'reporter' } 'F' { return 'reporter' } '8' { return 'datastore' } '9' { return 'inventory' }
            'A' { return 'automatic-updates' } 'C' { return 'driver' } 'D' { return 'wua-setup' } 'E' { return 'expression-evaluator' }
            default { return 'wu-other' }
        }
    }
    return 'other'
}

function Get-AutWuHistory {
    # Newest first, so it stops at the first entry outside the window.
    param([int]$Days = 30)
    $ErrorActionPreference = 'Stop'
    try {
        $s = New-Object -ComObject Microsoft.Update.Session
        $sr = $s.CreateUpdateSearcher()
        $n = [int]$sr.GetTotalHistoryCount()
        $entries = New-Object System.Collections.ArrayList
        if ($n -gt 0) {
            $limit = (Get-Date).ToUniversalTime().AddDays(-$Days)
            foreach ($e in $sr.QueryHistory(0, $n)) {
                $d = ([datetime]$e.Date).ToUniversalTime()
                if ($d -lt $limit) { break }   # newest first: everything after is older
                $u = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$e.HResult), 0)
                [void]$entries.Add([pscustomobject]@{
                    Date = $d.ToString('yyyy-MM-ddTHH:mm:ssZ'); Operation = [int]$e.Operation; ResultCode = [int]$e.ResultCode
                    HResultHex = ('0x{0:X8}' -f $u); Family = (Get-AutHResultFamily -HResult $u); Title = [string]$e.Title
                })
            }
        }
        return [pscustomobject]@{ Ok = $true; Total = $n; Entries = $entries.ToArray(); Error = $null }
    } catch {
        return [pscustomobject]@{ Ok = $false; Total = 0; Entries = @(); Error = $_.Exception.Message }
    }
}

# Services
function Get-AutServiceIgnoreList {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $p = Join-Path $ToolRoot 'config\service-ignore.json'
    $j = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) | ConvertFrom-Json
    return @($j.patterns)
}

function Test-AutServiceIgnored {
    # Pure. The matching ignore entry or $null. Patterns are whole-name regexes.
    param([Parameter(Mandatory = $true)][string]$Name, [object[]]$IgnoreList = @(), [int]$ExitCode = 0)
    foreach ($i in $IgnoreList) {
        if ($Name -match ('^(?:' + [string]$i.pattern + ')$')) {
            $onlyZero = (@(Get-AutPropertyNames $i) -contains 'only_if_exit_code_zero') -and [bool]$i.only_if_exit_code_zero
            if ($onlyZero -and $ExitCode -ne 0) { return $null }
            return $i
        }
    }
    return $null
}

function Get-AutStoppedServices {
    # Auto-start services that aren't running, minus the ones that stop on purpose:
    # the ignore list, trigger-start services that exited cleanly, and delayed-start
    # ones still inside the boot grace period.
    param([Parameter(Mandatory = $true)][string]$ToolRoot, [int]$GraceMinutes = 10)
    $ErrorActionPreference = 'Stop'
    $ignore = @(Get-AutServiceIgnoreList -ToolRoot $ToolRoot)
    $boot = (Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime
    $uptimeMin = ((Get-Date) - [datetime]$boot).TotalMinutes
    $reported = New-Object System.Collections.ArrayList
    $ignored = New-Object System.Collections.ArrayList
    foreach ($s in @(Get-CimInstance -ClassName Win32_Service -Filter "StartMode='Auto' AND State<>'Running'")) {
        $delayed = $false; if (@(Get-AutPropertyNames $s) -contains 'DelayedAutoStart' -and $null -ne $s.DelayedAutoStart) { $delayed = [bool]$s.DelayedAutoStart }
        $trigger = Test-Path -LiteralPath ('HKLM:\SYSTEM\CurrentControlSet\Services\' + $s.Name + '\TriggerInfo')
        $o = [pscustomobject]@{ Name = [string]$s.Name; DisplayName = [string]$s.DisplayName; State = [string]$s.State; Delayed = $delayed; Trigger = $trigger; ExitCode = [int]$s.ExitCode; Reason = $null }
        $hit = Test-AutServiceIgnored -Name $o.Name -IgnoreList $ignore -ExitCode $o.ExitCode
        if ($null -ne $hit) { $o.Reason = ('ignore list: ' + $hit.reason); [void]$ignored.Add($o); continue }
        if ($trigger -and $o.ExitCode -eq 0) { $o.Reason = 'trigger-start service, stopped cleanly'; [void]$ignored.Add($o); continue }
        if ($delayed -and $uptimeMin -lt $GraceMinutes) { $o.Reason = ('delayed start, uptime ' + [int]$uptimeMin + ' min < ' + $GraceMinutes); [void]$ignored.Add($o); continue }
        $o.Reason = 'Auto start but not running'
        [void]$reported.Add($o)
    }
    return [pscustomobject]@{ Reported = $reported.ToArray(); Ignored = $ignored.ToArray(); UptimeMinutes = [int]$uptimeMin }
}

function Get-AutDisabledServices {
    # Start type of each named service the updates and fixes need. Lists EVERY one that
    # exists, so the log always shows them; the rules use the Disabled ones.
    param([string[]]$Names = @())
    $out = New-Object System.Collections.ArrayList
    foreach ($n in $Names) {
        $s = @(Get-CimInstance -ClassName Win32_Service -Filter ("Name='" + ($n -replace "'", '') + "'")) | Select-Object -First 1
        if ($null -ne $s) { [void]$out.Add([pscustomobject]@{ Name = [string]$s.Name; StartMode = [string]$s.StartMode; State = [string]$s.State }) }
    }
    return $out.ToArray()
}

# Blue screens (the dump analysis only runs if cdb is on the stick)
function ConvertFrom-AutBugcheckMessage {
    # Pure. Event 1001's English message, only used when EventData doesn't have the values.
    param([AllowEmptyString()][string]$Message)
    $m = [regex]::Match([string]$Message, 'bugcheck was: (0x[0-9A-Fa-f]+) \(([^)]*)\).*?saved in: (.+?\.dmp)', [Text.RegularExpressions.RegexOptions]::Singleline)
    if (-not $m.Success) { return $null }
    return [pscustomobject]@{ Code = $m.Groups[1].Value; Parameters = $m.Groups[2].Value; DumpPath = $m.Groups[3].Value.Trim() }
}

function Get-AutBugchecks {
    # Returns { Events1001 = @(); KernelPower41 = @(); Dumps = @(); DumpDirError; CrashDumpEnabled }.
    param([int]$Days = 30, $Since = $null)
    $ErrorActionPreference = 'Stop'
    $start = (Get-Date).AddDays(-$Days)
    if ($null -ne $Since) { $start = ([datetime]$Since).ToLocalTime() }   # S12: run window
    $e1001 = New-Object System.Collections.ArrayList
    $kp = New-Object System.Collections.ArrayList
    try {
        foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WER-SystemErrorReporting'; Id = 1001; StartTime = $start } -ErrorAction Stop)) {
            $p = ConvertFrom-AutBugcheckMessage -Message $e.Message
            [void]$e1001.Add([pscustomobject]@{ Time = ([datetime]$e.TimeCreated).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); Parsed = $p; Properties = @($e.Properties | ForEach-Object { [string]$_.Value }) })
        }
    } catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw } }
    try {
        foreach ($e in @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = $start } -ErrorAction Stop)) {
            $x = [xml]$e.ToXml()
            $d = @{}
            foreach ($n in @($x.Event.EventData.Data)) { if ($n -is [System.Xml.XmlElement]) { $d[$n.GetAttribute('Name')] = $n.InnerText } }
            $bc = $null
            if ($d.ContainsKey('BugcheckCode') -and $d['BugcheckCode'] -match '^\d+$') { $bc = ('0x{0:X}' -f [int64]$d['BugcheckCode']) }   # decimal in the event
            $pb = $null; if ($d.ContainsKey('PowerButtonTimestamp')) { $pb = $d['PowerButtonTimestamp'] }
            [void]$kp.Add([pscustomobject]@{ Time = ([datetime]$e.TimeCreated).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); BugcheckHex = $bc; PowerButtonHeld = ($null -ne $pb -and $pb -ne '0') })
        }
    } catch { if ($_.FullyQualifiedErrorId -notlike 'NoMatchingEventsFound*') { throw } }
    # Dumps from the CrashControl MinidumpDir, the path event 1001 names, AND the full
    # dump (DumpFile, default MEMORY.DMP). Values read carefully - a trimmed CrashControl
    # key can be missing them and StrictMode would throw.
    $cc = $null; try { $cc = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' -ErrorAction Stop } catch { $cc = $null }
    $ccn = @(Get-AutPropertyNames $cc)
    $dir = [Environment]::ExpandEnvironmentVariables($(if ($ccn -contains 'MinidumpDir') { [string]$cc.MinidumpDir } else { '%SystemRoot%\Minidump' }))
    $full = [Environment]::ExpandEnvironmentVariables($(if ($ccn -contains 'DumpFile') { [string]$cc.DumpFile } else { '%SystemRoot%\MEMORY.DMP' }))
    $enabled = $(if ($ccn -contains 'CrashDumpEnabled') { [int]$cc.CrashDumpEnabled } else { $null })
    $seen = @{}
    $list = New-Object System.Collections.ArrayList
    $addDump = { param($fi, $src) if ($null -ne $fi -and -not $seen.ContainsKey($fi.FullName.ToLowerInvariant()) -and $fi.LastWriteTime -ge $start) { $seen[$fi.FullName.ToLowerInvariant()] = $true; [void]$list.Add([pscustomobject]@{ Path = $fi.FullName; Size = $fi.Length; Time = $fi.LastWriteTime.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); Source = $src }) } }
    $dirErr = $null
    try {
        if (Test-Path -LiteralPath $dir) { foreach ($f in @(Get-ChildItem -LiteralPath $dir -Filter '*.dmp' -File -ErrorAction Stop)) { & $addDump $f 'minidump folder' } }
    } catch { $dirErr = $_.Exception.Message }
    foreach ($e in $e1001) {
        if ($null -ne $e.Parsed -and $e.Parsed.DumpPath) { try { $p = [Environment]::ExpandEnvironmentVariables([string]$e.Parsed.DumpPath); if (Test-Path -LiteralPath $p -PathType Leaf) { & $addDump (Get-Item -LiteralPath $p -Force) 'event 1001' } } catch { } }
    }
    try { if (Test-Path -LiteralPath $full -PathType Leaf) { & $addDump (Get-Item -LiteralPath $full -Force) 'full / automatic dump' } } catch { if (-not $dirErr) { $dirErr = ('full dump: ' + $_.Exception.Message) } }
    # Minidumps first (quick to analyse), the big full dump last.
    $dumps = @($list | Sort-Object @{ Expression = { if ($_.Source -eq 'full / automatic dump') { 1 } else { 0 } } }, Time -Descending)
    return [pscustomobject]@{ Events1001 = $e1001.ToArray(); KernelPower41 = $kp.ToArray(); Dumps = $dumps; DumpDir = $dir; FullDumpPath = $full; DumpDirError = $dirErr; CrashDumpEnabled = $enabled }
}

function ConvertFrom-AutAnalyzeText {
    # Pure. 'NAME:  value' lines from !analyze -v.
    param([AllowEmptyString()][string]$Text)
    $f = [ordered]@{}
    foreach ($m in [regex]::Matches([string]$Text, '(?m)^(BUGCHECK_CODE|BUGCHECK_STR|MODULE_NAME|IMAGE_NAME|FAILURE_BUCKET_ID|BUCKET_ID|PROCESS_NAME|SYMBOL_NAME):\s+(.+?)\s*$')) {
        if (-not $f.Contains($m.Groups[1].Value)) { $f[$m.Groups[1].Value] = $m.Groups[2].Value }
    }
    $f['WrongSymbols'] = ([string]$Text -match 'WRONG symbols|wrong\.symbols')
    return [pscustomobject]$f
}

function Invoke-AutDumpAnalysis {
    # Only with tools\cdb\cdb.exe on the stick (hash-checked in S01). One dump at a time,
    # hard time limit.
    param([Parameter(Mandatory = $true)][string]$ToolRoot, [Parameter(Mandatory = $true)][string]$DumpPath, [Parameter(Mandatory = $true)][string]$ArtifactDir, [int]$TimeoutSec = 300)
    $ErrorActionPreference = 'Stop'
    $cdb = Join-Path $ToolRoot 'tools\cdb\cdb.exe'
    if (-not (Test-Path -LiteralPath $cdb)) { return [pscustomobject]@{ Ran = $false; Reason = 'cdb not on the stick (needs operator-approved download, P8.10)'; Fields = $null; Evidence = $null } }
    $sym = 'srv*' + (Join-Path $ToolRoot 'tools\cdb\Symbols') + '*https://msdl.microsoft.com/download/symbols'
    $log = Join-Path $ArtifactDir ('cdb_' + [IO.Path]::GetFileNameWithoutExtension($DumpPath) + '.log')
    $r = Invoke-AutTool -FilePath $cdb -ArgumentList @('-z', $DumpPath, '-y', $sym, '-nosqm', '-noshell', '-logou', $log, '-c', '!analyze -v; q') -Name 'cdb-analyze' -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir
    return [pscustomobject]@{ Ran = $true; Reason = $null; ExitCode = $r.ExitCode; TimedOut = $r.TimedOut; Fields = (ConvertFrom-AutAnalyzeText -Text $r.StdOut); Evidence = $r.StdOutFile }
}

# Blue screen -> driver -> device: the faulting image -> its kernel driver service (by
# file name in Win32_SystemDriver.PathName) -> the devices using that service, so S10
# can update those drivers first.

function Resolve-AutBugcheckDriver {
    # Pure. $null when the image isn't a loaded kernel driver.
    param([Parameter(Mandatory = $true)][string]$Image, [object[]]$SystemDrivers = @(), [object[]]$PnpEntities = @())
    $leaf = [IO.Path]::GetFileName(([string]$Image).Trim())
    if ([string]::IsNullOrEmpty($leaf)) { return $null }
    if ($leaf -notmatch '\.') { $leaf = $leaf + '.sys' }   # MODULE_NAME has no extension
    $drv = @($SystemDrivers | Where-Object { $null -ne $_.PathName -and [IO.Path]::GetFileName(([string]$_.PathName).Trim('"')) -ieq $leaf })
    if ($drv.Count -eq 0) { return $null }
    $svc = [string]$drv[0].Name
    $devs = @($PnpEntities | Where-Object { [string]$_.Service -ieq $svc } | ForEach-Object { [pscustomobject]@{ Name = [string]$_.Name; PnpDeviceId = [string]$_.PNPDeviceID; HardwareIds = @($_.HardwareID | Where-Object { $_ } | ForEach-Object { [string]$_ }) } })
    return [pscustomobject]@{ Image = $leaf; Service = $svc; DriverPath = [string]$drv[0].PathName; Devices = $devs }
}

function Get-AutBugcheckDriverInputs {
    # Read only. Kernel drivers + PnP devices for Resolve-AutBugcheckDriver.
    $ErrorActionPreference = 'Stop'
    return [pscustomobject]@{
        SystemDrivers = @(Get-CimInstance -ClassName Win32_SystemDriver | ForEach-Object { [pscustomobject]@{ Name = [string]$_.Name; PathName = [string]$_.PathName } })
        PnpEntities = @(Get-CimInstance -ClassName Win32_PnPEntity | ForEach-Object { [pscustomobject]@{ Name = [string]$_.Name; PNPDeviceID = [string]$_.PNPDeviceID; Service = [string]$_.Service; HardwareID = @($_.HardwareID) } })
    }
}

function Test-AutUpdateLinkedToCrash {
    # Pure. Does this WU driver target a device whose driver caused a blue screen?
    param([Parameter(Mandatory = $true)]$Record, [object[]]$Links = @())
    $hw = [string]$Record.DriverHardwareID
    if ([string]::IsNullOrEmpty($hw)) { return $null }
    foreach ($l in $Links) { foreach ($d in @($l.Devices)) { foreach ($h in @($d.HardwareIds)) { if ([string]$h -ieq $hw) { return $l } } } }
    return $null
}

# Measurements
function Get-AutBootTime {
    # Boot time from Diagnostics-Performance event 100, if it's there - never guessed.
    try {
        $e = Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; Id = 100; StartTime = (Get-Date).AddDays(-30) } -MaxEvents 1 -ErrorAction Stop
        $x = [xml]$e.ToXml()
        $bt = ($x.Event.EventData.Data | Where-Object { $_.Name -eq 'BootTime' } | Select-Object -First 1).'#text'
        return [pscustomobject]@{ Available = $true; BootTimeMs = [int64]$bt; Time = ([datetime]$e.TimeCreated).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    } catch {
        return [pscustomobject]@{ Available = $false; BootTimeMs = $null; Time = $null }
    }
}

function Get-AutMeasurements {
    # The before/after set (scope 10.3).
    param([object[]]$ErrorGroups = @(), [int]$DeviceProblems = 0, [int]$FailedServices = 0)
    $ErrorActionPreference = 'Stop'
    $vols = @(Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' } | ForEach-Object { [ordered]@{ drive = ([string]$_.DriveLetter + ':'); free_bytes = [int64]$_.SizeRemaining } })
    $since7 = (Get-Date).ToUniversalTime().AddDays(-7).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $err7 = 0
    foreach ($g in $ErrorGroups) { if ([string]$g.Last -ge $since7) { $err7 += [int]$g.Count } }
    $boot = Get-AutBootTime
    return [ordered]@{
        boot_time_ms = $boot.BootTimeMs; boot_time_available = $boot.Available
        free_space = $vols; startup_entries = @(Get-CimInstance -ClassName Win32_StartupCommand).Count
        failed_services = $FailedServices; error_events_7d_approx = $err7; device_problems = $DeviceProblems
        note = 'single measurement (master 10.4); error_events_7d_approx counts groups whose last event is within 7 days'
    }
}

Export-ModuleMember -Function Get-AutErrorEventSummary, Get-AutReliabilitySummary, Get-AutProblemName, Get-AutDeviceProblems, Get-AutHResultFamily, Get-AutWuHistory, Get-AutServiceIgnoreList, Test-AutServiceIgnored, Get-AutStoppedServices, Get-AutDisabledServices, ConvertFrom-AutBugcheckMessage, Get-AutBugchecks, ConvertFrom-AutAnalyzeText, Invoke-AutDumpAnalysis, Resolve-AutBugcheckDriver, Get-AutBugcheckDriverInputs, Test-AutUpdateLinkedToCrash, Get-AutBootTime, Get-AutMeasurements
