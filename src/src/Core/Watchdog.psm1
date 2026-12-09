# Watchdog.psm1 - catches a run that's stuck or crashed.
# Why a separate process: a PowerShell / WMI / COM call that never returns can't be
# broken from inside the same process (the restore-point query once hung for over an
# hour with no CPU and no new event). How it works: the run writes heartbeat.json at
# every stage start (stage, start, limit) and done=true at the end. watchdog.ps1 is
# started through Win32_Process.Create so it isn't in the tool's process tree, reads
# the heartbeat every poll_sec and decides done / crashed / stuck. On crashed or
# stuck it logs it, writes summary.json with exit 4 if there's none, and puts back
# the run-only settings from runonly.json (power plan, Search, restore-point
# frequency). Its limits sit above the tools' own, so it only fires when it's real.

Set-StrictMode -Version 2.0

$script:DefaultStageMinutes = @{ default = 60; S03 = 150; S04 = 100; S05 = 180; S07 = 90; S08 = 300; S10 = 420; S12 = 90; S14 = 150 }

function Get-AutStageLimitMinutes {
    # watchdog.stage_minutes from settings, else the defaults above.
    param([Parameter(Mandatory = $true)][string]$Stage, $Config)
    $m = $null
    if ($null -ne $Config -and $Config.PSObject.Properties['watchdog'] -and $Config.watchdog.PSObject.Properties['stage_minutes']) {
        $sm = $Config.watchdog.stage_minutes
        if ($sm.PSObject.Properties[$Stage]) { $m = [int]$sm.$Stage } elseif ($sm.PSObject.Properties['default']) { $m = [int]$sm.default }
    }
    if ($null -eq $m) { if ($script:DefaultStageMinutes.ContainsKey($Stage)) { $m = $script:DefaultStageMinutes[$Stage] } else { $m = $script:DefaultStageMinutes['default'] } }
    return $m
}

function Write-AutHeartbeat {
    # One small file, rewritten at each stage start (and at done).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [string]$Stage, [switch]$Done)
    if (-not $Context.ContainsKey('RunFolder') -or [string]::IsNullOrEmpty([string]$Context.RunFolder)) { return }
    $hb = [ordered]@{ pid = $PID; run_id = [string]$Context.RunId; stage = $Stage; stage_start_utc = [DateTime]::UtcNow.ToString('o'); limit_min = $(if ($Stage) { Get-AutStageLimitMinutes -Stage $Stage -Config $Context.Config } else { $null }); done = [bool]$Done }
    $p = Join-Path $Context.RunFolder 'heartbeat.json'
    try { [IO.File]::WriteAllText($p + '.tmp', (ConvertTo-Json -InputObject $hb -Compress), (New-Object Text.UTF8Encoding($false))); Move-Item -LiteralPath ($p + '.tmp') -Destination $p -Force } catch { }
}

function Get-AutWatchdogVerdict {
    # -> { Verdict = wait | done | crashed | stuck; Why }. Pass ElapsedMin from a
    # stopwatch where you can: it doesn't care if the clock gets changed mid-run.
    param($Heartbeat, [bool]$Alive, [datetime]$NowUtc = [DateTime]::UtcNow, [double]$ElapsedMin = -1)
    if ($null -ne $Heartbeat -and [bool]$Heartbeat.done) { return [pscustomobject]@{ Verdict = 'done'; Why = 'run finished' } }
    $stage = $(if ($null -ne $Heartbeat) { [string]$Heartbeat.stage } else { '' })
    if (-not $Alive) { return [pscustomobject]@{ Verdict = 'crashed'; Why = ('the tool process ended without finishing' + $(if ($stage) { ' (during ' + $stage + ')' } else { '' }) + ': crash, kill or power loss of the process') } }
    if ($null -eq $Heartbeat -or -not $Heartbeat.stage_start_utc -or $null -eq $Heartbeat.limit_min) { return [pscustomobject]@{ Verdict = 'wait'; Why = 'no stage running yet' } }
    if ($ElapsedMin -ge 0) { $min = $ElapsedMin }
    else {
        $start = [DateTime]::Parse([string]$Heartbeat.stage_start_utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()
        $min = ($NowUtc - $start).TotalMinutes
    }
    if ($min -gt [double]$Heartbeat.limit_min) { return [pscustomobject]@{ Verdict = 'stuck'; Why = ($stage + ' has run ' + [int]$min + ' min, over its ' + $Heartbeat.limit_min + '-min limit (settings watchdog.stage_minutes): treated as stuck') } }
    return [pscustomobject]@{ Verdict = 'wait'; Why = ($stage + ' running ' + [int]$min + ' of ' + $Heartbeat.limit_min + ' min') }
}

function Get-AutWatchdogCommandLine {
    # Pure. The watchdog's command line, every path quoted so CommandLineToArgvW reads it back.
    param([string]$PowerShell, [string]$Script, [string]$RunFolder, [string]$ToolRoot, [int]$ToolPid, [int]$PollSec)
    return ((ConvertTo-AutArgvQuoted -Argument $PowerShell) + ' -NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File ' + (ConvertTo-AutArgvQuoted -Argument $Script) + ' -RunFolder ' + (ConvertTo-AutArgvQuoted -Argument $RunFolder) + ' -ToolRoot ' + (ConvertTo-AutArgvQuoted -Argument $ToolRoot) + ' -ToolPid ' + $ToolPid + ' -PollSec ' + $PollSec)
}

function Start-AutWatchdog {
    # Starts watchdog.ps1 outside the tool's process tree. -> { Ok; Pid; Error }.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $script = Join-Path $Context.ToolRoot 'src\resume\watchdog.ps1'
    if (-not (Test-Path -LiteralPath $script)) { return [pscustomobject]@{ Ok = $false; Pid = $null; Error = 'watchdog.ps1 missing' } }
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $poll = 30
    if ($null -ne $Context.Config -and $Context.Config.PSObject.Properties['watchdog'] -and $Context.Config.watchdog.PSObject.Properties['poll_sec']) { $poll = [int]$Context.Config.watchdog.poll_sec }
    # Quoted by the argv rules, not by hand: with the tool at a stick root, ToolRoot is
    # "F:\" and a hand-made "F:\" turns \" into an escaped quote - the watchdog never starts.
    $cmd = (Get-AutWatchdogCommandLine -PowerShell $ps -Script $script -RunFolder ([string]$Context.RunFolder) -ToolRoot ([string]$Context.ToolRoot) -ToolPid $PID -PollSec $poll)
    try {
        $r = Invoke-CimMethod -ClassName Win32_Process -MethodName Create -Arguments @{ CommandLine = $cmd } -ErrorAction Stop
        if ([int]$r.ReturnValue -ne 0) { return [pscustomobject]@{ Ok = $false; Pid = $null; Error = ('Win32_Process.Create returned ' + $r.ReturnValue) } }
        return [pscustomobject]@{ Ok = $true; Pid = [int]$r.ProcessId; Error = $null }
    } catch { return [pscustomobject]@{ Ok = $false; Pid = $null; Error = $_.Exception.Message } }
}

function Save-AutRunOnlySettings {
    # Run-only settings to disk too, so the watchdog can undo them after a crash.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    if (-not $Context.ContainsKey('RunFolder') -or [string]::IsNullOrEmpty([string]$Context.RunFolder)) { return }
    $items = @(); if ($Context.ContainsKey('RunOnlySettings') -and $null -ne $Context['RunOnlySettings']) { $items = @($Context['RunOnlySettings']) }
    try { [IO.File]::WriteAllText((Join-Path $Context.RunFolder 'runonly.json'), (ConvertTo-Json -InputObject @($items) -Depth 5), (New-Object Text.UTF8Encoding($false))) } catch { }
}

Export-ModuleMember -Function Get-AutWatchdogCommandLine, Get-AutStageLimitMinutes, Write-AutHeartbeat, Get-AutWatchdogVerdict, Start-AutWatchdog, Save-AutRunOnlySettings
