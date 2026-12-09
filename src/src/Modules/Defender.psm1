# Defender.psm1 - signature update + quick scan.
#   - state from Get-MpComputerStatus. Passive, or off because another AV is
#     registered -> S07 skips (Defender wouldn't act on anything anyway).
#   - signature age in HOURS from AntivirusSignatureLastUpdated (AntivirusSignatureAge
#     is whole days, and 65535 means never).
#   - update chain: Update-MpSignature -> -UpdateSource MMPC -> MpCmdRun from the
#     newest Platform folder, re-reading the age after each.
#   - the tool never adds an action on a detection, and never changes a Defender
#     setting (Tamper Protection would quietly block that anyway).

Set-StrictMode -Version 2.0

function Get-AutDefenderState {
    # Read only.
    try {
        $s = Get-MpComputerStatus -ErrorAction Stop
        $upd = $null; $age = $null
        if ($null -ne $s.AntivirusSignatureLastUpdated) { $upd = ([datetime]$s.AntivirusSignatureLastUpdated).ToUniversalTime(); $age = [math]::Round(([DateTime]::UtcNow - $upd).TotalHours, 1) }
        return [pscustomobject]@{ Ok = $true; Mode = [string]$s.AMRunningMode; ServiceEnabled = [bool]$s.AMServiceEnabled; AvEnabled = [bool]$s.AntivirusEnabled; RealTime = [bool]$s.RealTimeProtectionEnabled; SigUpdatedUtc = $upd; SigAgeHours = $age; QuickScanEndUtc = $(if ($s.QuickScanEndTime) { ([datetime]$s.QuickScanEndTime).ToUniversalTime() } else { $null }); Error = $null }
    } catch {
        return [pscustomobject]@{ Ok = $false; Mode = $null; ServiceEnabled = $false; AvEnabled = $false; RealTime = $false; SigUpdatedUtc = $null; SigAgeHours = $null; QuickScanEndUtc = $null; Error = $_.Exception.Message }
    }
}

function Test-AutDefenderActive {
    # Pure. Defender is the active AV only in Normal mode with AV on.
    param([Parameter(Mandatory = $true)]$State)
    return ($State.Ok -and $State.Mode -eq 'Normal' -and $State.AvEnabled)
}

function Test-AutSignatureFresh {
    # Pure. Under MaxHours; null = never updated = not fresh.
    param($AgeHours, [int]$MaxHours = 24)
    return ($null -ne $AgeHours -and [double]$AgeHours -lt $MaxHours)
}

function Get-AutMpCmdRunPath {
    $root = Join-Path $env:ProgramData 'Microsoft\Windows Defender\Platform'
    $d = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending) | Select-Object -First 1   # presence test
    if ($null -ne $d -and (Test-Path -LiteralPath (Join-Path $d.FullName 'MpCmdRun.exe'))) { return (Join-Path $d.FullName 'MpCmdRun.exe') }
    $legacy = Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe'
    if (Test-Path -LiteralPath $legacy) { return $legacy }
    return $null
}

function Update-AutDefenderSignatures {
    # Tries each update method until the signatures are fresh.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'Defender signature update'
    $steps = New-Object System.Collections.ArrayList
    $try = {
        param($method, $sb)
        $err = $null; try { & $sb } catch { $err = $_.Exception.Message }
        $st = Get-AutDefenderState
        [void]$steps.Add([pscustomobject]@{ Method = $method; Ok = ($null -eq $err); AgeHoursAfter = $st.SigAgeHours; Error = $err })
        return (Test-AutSignatureFresh -AgeHours $st.SigAgeHours)
    }
    if (& $try 'Update-MpSignature' { Update-MpSignature -ErrorAction Stop }) { return [pscustomobject]@{ Fresh = $true; Steps = $steps.ToArray() } }
    if (& $try 'Update-MpSignature -UpdateSource MMPC' { Update-MpSignature -UpdateSource MMPC -ErrorAction Stop }) { return [pscustomobject]@{ Fresh = $true; Steps = $steps.ToArray() } }
    $mp = Get-AutMpCmdRunPath
    if ($null -ne $mp) {
        $fresh = & $try 'MpCmdRun -SignatureUpdate -MMPC' { $r = Invoke-AutTool -FilePath $mp -ArgumentList @('-SignatureUpdate', '-MMPC') -Name 'mpcmdrun-sigupdate' -TimeoutSec 900; if ($r.ExitCode -ne 0) { throw ('MpCmdRun exit ' + $r.ExitCode) } }
        return [pscustomobject]@{ Fresh = $fresh; Steps = $steps.ToArray() }
    }
    return [pscustomobject]@{ Fresh = $false; Steps = $steps.ToArray() }
}

function Start-AutDefenderScanBackground {
    # The quick scan (20 min on the VM) starts in S07 and S12 collects it, so S08-S11
    # get on with things while Defender scans.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'Defender quick scan'
    $start = [DateTime]::UtcNow
    try { return [pscustomobject]@{ Job = (Start-MpScan -ScanType QuickScan -AsJob); StartUtc = $start; Error = $null } }
    catch { return [pscustomobject]@{ Job = $null; StartUtc = $start; Error = $_.Exception.Message } }
}

# Scan outcome by Scan ID. Defender's Operational log: 1000 = started, 1001 = finished,
# 1002 = stopped early, all linked by one Scan ID. A restart ends a scan with NO end
# event and nothing resumes it. The field names are the event's XML data names (not
# translated - checked on a real PC). Scheduled maintenance scans (trigger index 55)
# start and get skipped all the time; they're not ours, so they're left out.
function Get-AutDefenderScanEvents {
    # Read only. Oldest first.
    param([Parameter(Mandatory = $true)][datetime]$SinceUtc)
    $out = New-Object System.Collections.ArrayList
    $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1000, 1001, 1002; StartTime = $SinceUtc.ToLocalTime() } -ErrorAction SilentlyContinue)   # presence test: no events = empty
    foreach ($e in $ev) {
        $d = @{}
        try { foreach ($x in @(([xml]$e.ToXml()).Event.EventData.Data)) { $d[[string]$x.Name] = [string]$x.'#text' } } catch { }
        $sid = $(if ($d.ContainsKey('Scan ID')) { $d['Scan ID'] } else { $m = [regex]::Match([string]$e.Message, '\{[0-9A-Fa-f-]{36}\}'); $(if ($m.Success) { $m.Value } else { '' }) })
        [void]$out.Add([pscustomobject]@{ Id = [int]$e.Id; TimeUtc = $e.TimeCreated.ToUniversalTime(); ScanId = $sid; ParamIndex = $(if ($d.ContainsKey('Scan Parameters Index')) { [string]$d['Scan Parameters Index'] } else { '' }); TriggerIndex = $(if ($d.ContainsKey('Scan Trigger Index')) { [string]$d['Scan Trigger Index'] } else { '' }); Trigger = $(if ($d.ContainsKey('Scan Trigger')) { [string]$d['Scan Trigger'] } else { '' }); StopReason = $(if ($d.ContainsKey('Stop Reason')) { [string]$d['Stop Reason'] } else { '' }) })
    }
    return @($out.ToArray() | Sort-Object TimeUtc)
}

function Get-AutDefenderScanVerdict {
    # Pure. The newest quick scan that isn't a maintenance scan:
    # completed / stopped / cut_by_restart / running / none.
    param([object[]]$Events = @(), $LastBootUtc = $null)
    $starts = @($Events | Where-Object { $_.Id -eq 1000 -and $_.ScanId -and $_.ParamIndex -ne '2' -and $_.ParamIndex -ne '3' -and $_.TriggerIndex -ne '55' })
    if ($starts.Count -eq 0) { return [pscustomobject]@{ Outcome = 'none'; ScanId = $null; StartUtc = $null; EndUtc = $null; StopReason = $null; Detail = 'no quick scan start (event 1000) since the scan was started' } }
    $s = $starts[-1]
    $end = @($Events | Where-Object { ($_.Id -eq 1001 -or $_.Id -eq 1002) -and $_.ScanId -eq $s.ScanId }) | Select-Object -Last 1
    if ($null -ne $end -and $end.Id -eq 1001) { return [pscustomobject]@{ Outcome = 'completed'; ScanId = $s.ScanId; StartUtc = $s.TimeUtc; EndUtc = $end.TimeUtc; StopReason = $null; Detail = 'event 1001 (finished) for scan ' + $s.ScanId } }
    if ($null -ne $end) { return [pscustomobject]@{ Outcome = 'stopped'; ScanId = $s.ScanId; StartUtc = $s.TimeUtc; EndUtc = $end.TimeUtc; StopReason = $end.StopReason; Detail = 'event 1002 (stopped before it finished) for scan ' + $s.ScanId + $(if ($end.StopReason) { ': ' + $end.StopReason } else { '' }) } }
    if ($null -ne $LastBootUtc -and ([datetime]$LastBootUtc) -gt $s.TimeUtc) { return [pscustomobject]@{ Outcome = 'cut_by_restart'; ScanId = $s.ScanId; StartUtc = $s.TimeUtc; EndUtc = $null; StopReason = $null; Detail = 'scan ' + $s.ScanId + ' started ' + $s.TimeUtc.ToString('o') + ', the PC restarted at ' + ([datetime]$LastBootUtc).ToString('o') + ' with no end event: the restart ended it' } }
    return [pscustomobject]@{ Outcome = 'running'; ScanId = $s.ScanId; StartUtc = $s.TimeUtc; EndUtc = $null; StopReason = $null; Detail = 'scan ' + $s.ScanId + ' started ' + $s.TimeUtc.ToString('o') + ' and has no end event yet: still running' }
}

function Get-AutLastBootUtc {
    # Read only. Newest "OS started" event (Kernel-General 12); no WMI, it's slow under load.
    try {
        $e = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-General'; Id = 12 } -MaxEvents 1 -ErrorAction Stop)
        if ($e.Count -gt 0) { return $e[0].TimeCreated.ToUniversalTime() }
    } catch { }
    return $null
}

function Wait-AutDefenderScanEnd {
    # Read only. A scan that's still running gets waited for, never started twice.
    param([Parameter(Mandatory = $true)][datetime]$SinceUtc, [int]$TimeoutSec = 3600, [int]$PollSec = 15)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $boot = Get-AutLastBootUtc
    while ($true) {
        $v = Get-AutDefenderScanVerdict -Events @(Get-AutDefenderScanEvents -SinceUtc $SinceUtc) -LastBootUtc $boot
        if ($v.Outcome -ne 'running' -or $sw.Elapsed.TotalSeconds -ge $TimeoutSec) { return $v }
        Start-Sleep -Seconds $PollSec
    }
}

function Start-AutDefenderQuickScan {
    # Start + wait in one call (for direct use and tests).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [int]$TimeoutSec = 3600)
    $b = Start-AutDefenderScanBackground -Context $Context
    return (Complete-AutDefenderScan -Scan $b -TimeoutSec $TimeoutSec)
}

function Complete-AutDefenderScan {
    # Waits (at most TimeoutSec from the scan's start) and confirms it finished. With
    # no job (lost over a restart, or never started) it goes by Defender's own records.
    param([Parameter(Mandatory = $true)]$Scan, [int]$TimeoutSec = 3600)
    $start = [datetime]$Scan.StartUtc
    if ($start.Kind -ne [DateTimeKind]::Utc) { $start = $start.ToUniversalTime() }
    try {
        $job = $Scan.Job; $timedOut = $false; $jobError = $Scan.Error
        $jobState = $(if ($null -eq $job) { $(if ($Scan.Error) { 'NotStarted' } else { 'Lost' }) } else { $null })
        if ($null -ne $job) {
            $left = [int][Math]::Max(30, $TimeoutSec - ([DateTime]::UtcNow - $start).TotalSeconds)
            $done = Wait-Job -Job $job -Timeout $left
            $timedOut = ($null -eq $done)
            $jobState = [string]$job.State
            if ($jobState -eq 'Failed') { try { $jobError = [string]$job.ChildJobs[0].JobStateInfo.Reason.Message } catch { $jobError = 'job failed (no reason recorded)' } }
            if ($timedOut) { Stop-Job -Job $job }
            Remove-Job -Job $job -Force
        }
        # Fiddly one: on the VM the scan finished (event 1001) 6 s before we read the
        # status and QuickScanEndTime hadn't caught up - so re-read for up to 2 min.
        # Fallback is event 1001 since the start, but only when the job itself ended
        # Completed (1001 gets logged for every scan type, scheduled ones too).
        $completed = $false; $confirmedBy = $null; $endUtc = $null
        $sw = [Diagnostics.Stopwatch]::StartNew()
        do {
            $st = Get-AutDefenderState
            $endUtc = $st.QuickScanEndUtc
            if ($null -ne $endUtc -and $endUtc -ge $start.AddMinutes(-1)) { $completed = $true; $confirmedBy = 'QuickScanEndTime'; break }
            if ($timedOut -or $jobState -eq 'NotStarted') { break }
            Start-Sleep -Seconds 10
        } while ($sw.Elapsed.TotalSeconds -lt 120)
        if (-not $completed -and -not $timedOut -and ($jobState -eq 'Completed' -or $jobState -eq 'Lost')) {
            try {
                $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Microsoft-Windows-Windows Defender/Operational'; Id = 1001; StartTime = $start.ToLocalTime().AddMinutes(-1) } -MaxEvents 5 -ErrorAction Stop)
                if ($ev.Count -gt 0) { $completed = $true; $confirmedBy = 'job Completed + event 1001 at ' + $ev[0].TimeCreated.ToUniversalTime().ToString('o') + ' (' + ((([string]$ev[0].Message) -split "`n" | Where-Object { $_ -match 'Scan (Type|Parameters)' }) -join '; ').Trim() + ')' }
            } catch { $confirmedBy = 'no event 1001 since the start (' + $_.Exception.Message + ')' }
        } elseif (-not $completed) { $confirmedBy = 'not confirmed: job ' + $jobState + $(if ($timedOut) { ' (timed out)' } else { '' }) }
        $threats = @(Get-MpThreatDetection -ErrorAction SilentlyContinue | Where-Object { $null -ne $_.InitialDetectionTime -and ([datetime]$_.InitialDetectionTime).ToUniversalTime() -ge $start } | ForEach-Object { [pscustomobject]@{ ThreatID = [string]$_.ThreatID; Resources = @($_.Resources); ActionSuccess = [bool]$_.ActionSuccess; ThreatStatusID = [int]$_.ThreatStatusID; Detected = ([datetime]$_.InitialDetectionTime).ToUniversalTime().ToString('o') } })   # presence test: no detections = empty
        return [pscustomobject]@{ Completed = $completed; TimedOut = $timedOut; Threats = $threats; Error = $jobError; JobState = $jobState; ConfirmedBy = $confirmedBy; StartUtc = $start.ToString('o'); QuickScanEndUtc = $(if ($endUtc) { $endUtc.ToString('o') } else { $null }) }
    } catch {
        return [pscustomobject]@{ Completed = $false; TimedOut = $false; Threats = @(); Error = $_.Exception.Message; JobState = $null; ConfirmedBy = $null; StartUtc = $start.ToString('o'); QuickScanEndUtc = $null }
    }
}

Export-ModuleMember -Function Get-AutDefenderScanEvents, Get-AutDefenderScanVerdict, Get-AutLastBootUtc, Wait-AutDefenderScanEnd, Start-AutDefenderScanBackground, Complete-AutDefenderScan, Get-AutDefenderState, Test-AutDefenderActive, Test-AutSignatureFresh, Get-AutMpCmdRunPath, Update-AutDefenderSignatures, Start-AutDefenderQuickScan
