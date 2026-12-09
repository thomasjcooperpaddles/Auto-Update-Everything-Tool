# watchdog.ps1 - the run's watchdog (the why is in src\Core\Watchdog.psm1). Started at
# S00 through WMI so it's not in the tool's process tree. Ends when the run's done,
# after it has dealt with a crash / stuck run, or after 24 h at most.
param(
    [Parameter(Mandatory = $true)][string]$RunFolder,
    [Parameter(Mandatory = $true)][string]$ToolRoot,
    [Parameter(Mandatory = $true)][int]$ToolPid,
    [int]$PollSec = 30
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0
Import-Module (Join-Path $ToolRoot 'src\Core\Watchdog.psm1') -Force -DisableNameChecking
$hbPath = Join-Path $RunFolder 'heartbeat.json'
$evPath = Join-Path $RunFolder 'events.jsonl'
$utf8 = New-Object Text.UTF8Encoding($false)
$log = Join-Path $RunFolder 'watchdog.log'
function Write-WdLog([string]$t) { try { [IO.File]::AppendAllText($log, ([DateTime]::UtcNow.ToString('o') + ' ' + $t + "`r`n"), $utf8) } catch { } }
function Read-Heartbeat { if (-not (Test-Path -LiteralPath $hbPath)) { return $null }; try { return ([IO.File]::ReadAllText($hbPath) | ConvertFrom-Json) } catch { return $null } }
function Add-WdEvent([string]$Stage, [string]$Kind, [string]$Target, [string]$Message, $After) {
    # Same line format as Write-AutEvent (the tool is gone by now, so no write race).
    $seq = 0
    try { $last = @(Get-Content -LiteralPath $evPath -Tail 1); if ($last.Count -gt 0) { $seq = [int](($last[0] | ConvertFrom-Json).seq) } } catch { }
    $runId = ''; $hb = Read-Heartbeat; if ($null -ne $hb) { $runId = [string]$hb.run_id }
    $e = [ordered]@{ ts = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ'); run_id = $runId; seq = $seq + 1; stage = $Stage; module = 'Watchdog'; kind = $Kind; target = $Target; before = $null; after = $After; method = $null; exit_code = $null; duration_ms = $null; evidence = $null; revert = $null; rule_id = $null; message = $Message }
    try { [IO.File]::AppendAllText($evPath, ((ConvertTo-Json -InputObject $e -Compress -Depth 6) + "`n"), $utf8) } catch { Write-WdLog ('event write failed: ' + $_.Exception.Message) }
}

Write-WdLog ('watchdog started for PID ' + $ToolPid + ', poll ' + $PollSec + ' s')
# The run itself fixes the clock (time_resync once moved it 3 h), so stage time is a
# stopwatch from when this watchdog first saw the stage, not wall-clock stamps.
$life = [Diagnostics.Stopwatch]::StartNew()
$stageKey = $null; $stageSw = $null; $stageOffsetMin = 0.0
$v = $null
while ($life.Elapsed.TotalHours -lt 24) {
    Start-Sleep -Seconds $PollSec
    $alive = $null -ne (Get-Process -Id $ToolPid -ErrorAction SilentlyContinue)   # presence test
    $hb = Read-Heartbeat
    $elapsed = -1.0
    if ($null -ne $hb -and $hb.stage_start_utc) {
        $k = [string]$hb.stage + '|' + [string]$hb.stage_start_utc
        if ($k -ne $stageKey) {
            $stageKey = $k; $stageSw = [Diagnostics.Stopwatch]::StartNew()
            $stageOffsetMin = 0.0
            try { $st = [DateTime]::Parse([string]$hb.stage_start_utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime(); $stageOffsetMin = [math]::Max(0.0, [math]::Min(([DateTime]::UtcNow - $st).TotalMinutes, [double]$PollSec / 60.0 + 1.0)) } catch { }
        }
        $elapsed = $stageOffsetMin + $stageSw.Elapsed.TotalMinutes
    }
    $v = Get-AutWatchdogVerdict -Heartbeat $hb -Alive $alive -ElapsedMin $elapsed
    if ($v.Verdict -eq 'done') { Write-WdLog 'run finished: watchdog exits'; exit 0 }
    if ($v.Verdict -eq 'crashed' -or $v.Verdict -eq 'stuck') { break }
}
if ($null -eq $v -or $v.Verdict -eq 'wait') { Write-WdLog '24 h limit reached: watchdog exits'; exit 0 }

$stage = $(if ($null -ne $hb -and $hb.stage) { [string]$hb.stage } else { 'S00' })
Write-WdLog ($v.Verdict + ': ' + $v.Why)
$killed = $null
if ($v.Verdict -eq 'stuck') {
    # Stop the tool and everything it started (we're not in that tree).
    $r = & (Join-Path $env:SystemRoot 'System32\taskkill.exe') /PID $ToolPid /T /F 2>&1
    $killed = (($r | ForEach-Object { [string]$_ }) -join ' | ')
    Start-Sleep -Seconds 5
    Write-WdLog ('taskkill: ' + $killed)
}
Add-WdEvent -Stage $stage -Kind 'failed' -Target 'run' -Message ('WATCHDOG: ' + $v.Why + $(if ($killed) { '; the tool was stopped' } else { '' }) + '. Run-only settings are put back; the log so far is kept. Restart the PC and run the tool again.') -After ([ordered]@{ verdict = $v.Verdict; stage = $stage; taskkill = $killed })

# Put the run-only settings back (power plan, Windows Search, restore-point frequency).
$restored = New-Object System.Collections.ArrayList
$roPath = Join-Path $RunFolder 'runonly.json'
if (Test-Path -LiteralPath $roPath) {
    try {
        foreach ($m in 'Log', 'Guard', 'Exec') { Import-Module (Join-Path $ToolRoot ('src\Core\' + $m + '.psm1')) -Force -DisableNameChecking }
        foreach ($m in 'Snapshot', 'Performance') { Import-Module (Join-Path $ToolRoot ('src\Modules\' + $m + '.psm1')) -Force -DisableNameChecking }
        $ctx = @{ Mode = 'Auto'; RunFolder = $RunFolder; RunId = $(if ($hb) { [string]$hb.run_id } else { '' }) }
        # Assign first: 5.1 ConvertFrom-Json emits a JSON array as ONE object, so
        # @(... | ConvertFrom-Json) looped once over everything and restored nothing.
        $roItems = [IO.File]::ReadAllText($roPath) | ConvertFrom-Json
        foreach ($s in @($roItems)) {
            if ($null -eq $s) { continue }
            $what = $null
            try {
                switch ([string]$s.kind) {
                    'RestoreFrequency' { $what = Restore-AutRestoreFrequency -Context $ctx -Data $s.data }
                    default { $fn = 'Restore-AutRunOnly' + [string]$s.kind; if ($null -ne (Get-Command -Name $fn -ErrorAction SilentlyContinue)) { $what = & $fn -Context $ctx -Data $s.data } else { $what = 'no restorer' } }   # presence test
                }
            } catch { $what = 'FAILED: ' + $_.Exception.Message }
            [void]$restored.Add(([string]$s.kind + ': ' + $what))
        }
    } catch { [void]$restored.Add('restore failed: ' + $_.Exception.Message) }
}
Add-WdEvent -Stage $stage -Kind 'touched' -Target 'run-only settings' -Message ('WATCHDOG: run-only settings put back: ' + $(if ($restored.Count -gt 0) { $restored -join '; ' } else { 'none recorded' })) -After @($restored)
[IO.File]::WriteAllText((Join-Path $RunFolder 'watchdog.json'), (ConvertTo-Json -InputObject ([ordered]@{ verdict = $v.Verdict; why = $v.Why; stage = $stage; utc = [DateTime]::UtcNow.ToString('o'); taskkill = $killed; restored = @($restored) }) -Depth 4), $utf8)
$sm = Join-Path $RunFolder 'summary.json'
if (-not (Test-Path -LiteralPath $sm)) { [IO.File]::WriteAllText($sm, (ConvertTo-Json -InputObject ([ordered]@{ exit_code = 4; exit_meaning = ('internal error: ' + $v.Why + ' (watchdog)'); watchdog = $v.Verdict; stage = $stage }) -Depth 3), $utf8) }
Write-WdLog 'done'
exit 0
