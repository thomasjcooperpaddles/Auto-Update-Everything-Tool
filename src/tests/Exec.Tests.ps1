# Exec.psm1 tests. Run by Run-Tests.ps1 (dot-sourced).
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

Invoke-AutTest 'ArgvQuote: plain word stays bare' { Assert-Equal 'abc' (ConvertTo-AutArgvQuoted -Argument 'abc') }
Invoke-AutTest 'ArgvQuote: space is quoted' { Assert-Equal '"a b"' (ConvertTo-AutArgvQuoted -Argument 'a b') }
Invoke-AutTest 'ArgvQuote: empty string is ""' { Assert-Equal '""' (ConvertTo-AutArgvQuoted -Argument '') }
Invoke-AutTest 'ArgvQuote: trailing backslash doubled' {
    Assert-Equal '"C:\dir with space\\"' (ConvertTo-AutArgvQuoted -Argument 'C:\dir with space\')
}
Invoke-AutTest 'ArgvQuote: embedded quote escaped' { Assert-Equal '"a\"b"' (ConvertTo-AutArgvQuoted -Argument 'a"b') }
Invoke-AutTest 'ArgvQuote: backslashes before quote become 2N+1' {
    Assert-Equal '"a\\\\\"b"' (ConvertTo-AutArgvQuoted -Argument 'a\\"b')
}

Invoke-AutTest 'Invoke-AutTool: arguments round-trip through a real process' {
    $fx = Join-Path $global:AutTestRoot 'tests\fixtures\echoargs.ps1'
    $in = @('plain', 'with space', 'C:\trail\', 'q"uote', 'C:\dir with space\')
    $r = Invoke-AutTool -FilePath $ps -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $fx) + $in) -Name 'echoargs' -TimeoutSec 60
    $got = @($r.StdOut -split "`r?`n" | Where-Object { $_ -ne '' })
    Assert-Equal $in.Count $got.Count ('stdout: ' + $r.StdOut + ' stderr: ' + $r.StdErr)
    for ($i = 0; $i -lt $in.Count; $i++) { Assert-Equal ('[' + $in[$i] + ']') $got[$i] }
}

Invoke-AutTest 'Invoke-AutTool: stdout and stderr captured separately, exit code kept' {
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', '[Console]::Out.WriteLine(''to-out''); [Console]::Error.WriteLine(''to-err''); exit 3') -Name 'streams' -TimeoutSec 60
    Assert-Equal 3 $r.ExitCode
    Assert-True ($r.StdOut -match 'to-out') ('stdout: ' + $r.StdOut)
    Assert-True ($r.StdErr -match 'to-err') ('stderr: ' + $r.StdErr)
    Assert-True ($r.StdOut -notmatch 'to-err') 'stderr leaked into stdout'
}

Invoke-AutTest 'Invoke-AutTool: large output is not truncated (no pipe deadlock)' {
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', '1..20000 | ForEach-Object { [Console]::Out.WriteLine(''line '' + $_); [Console]::Error.WriteLine(''err '' + $_) }') -Name 'bulk' -TimeoutSec 120
    $o = @($r.StdOut -split "`r?`n" | Where-Object { $_ -ne '' })
    $e = @($r.StdErr -split "`r?`n" | Where-Object { $_ -ne '' })
    Assert-Equal 20000 $o.Count
    Assert-Equal 20000 $e.Count
    Assert-Equal 'line 20000' $o[-1]
}

Invoke-AutTest 'Invoke-AutTool: timeout kills the process tree' {
    # The child starts a grandchild (ping) and sleeps; both must be gone.
    $marker = 'AutTestTimeout' + [guid]::NewGuid().ToString('N')
    $cmd = 'Start-Process -FilePath ping.exe -ArgumentList ''-n'',''60'',''127.0.0.1'' -WindowStyle Hidden; $env:X=''' + $marker + '''; Start-Sleep -Seconds 60'
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', $cmd) -Name 'timeout' -TimeoutSec 3
    Assert-True $r.TimedOut 'TimedOut flag not set'
    Assert-True ($r.DurationMs -lt 30000) ('took ' + $r.DurationMs + ' ms')
    Assert-Equal 0 $r.KillResult.ExitCode ('taskkill: ' + $r.KillResult.StdOut + $r.KillResult.StdErr)
}

Invoke-AutTest 'Exit codes: negative HRESULT normalised to hex' {
    $i = ConvertTo-AutExitCodeInfo -ExitCode (-1978335189)
    Assert-Equal '0x8A15002B' $i.Hex
    Assert-Equal ([uint32]2316632107) $i.UInt32
}

Invoke-AutTest 'Exit codes: map lookup by UInt32 works for an HRESULT' {
    $map = @{ ([uint32]2316632107) = 'no applicable update' }
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', 'exit -1978335189') -Name 'hresult' -TimeoutSec 60 -ExitCodeMap $map
    Assert-Equal '0x8A15002B' $r.ExitCodeHex
    Assert-Equal 'no applicable update' $r.Meaning
}

Invoke-AutTest 'Invoke-AutTool: raw output saved to artifacts' {
    $art = Join-Path $global:AutTestTemp 'artifacts'
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', 'Write-Output saved') -Name 'art' -TimeoutSec 60 -ArtifactDir $art
    Assert-True (Test-Path -LiteralPath $r.StdOutFile) 'stdout artifact missing'
    Assert-True ([IO.File]::ReadAllText($r.StdOutFile) -match 'saved') 'artifact content wrong'
}

# --- 2026-11-29 VM broken-3 re-test: a hung in-process call must not hang the run -----------
Invoke-AutTest 'Hang guard: a block that never returns is stopped at its time limit' {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-AutTimedBlock -Name 'sleeper' -TimeoutSec 3 -Block { Start-Sleep -Seconds 120; 'never' }
    Assert-True $r.TimedOut 'not reported as timed out'
    Assert-True (-not $r.Ok) 'timed-out block reported Ok'
    Assert-True ($sw.Elapsed.TotalSeconds -lt 40) ('took ' + [int]$sw.Elapsed.TotalSeconds + ' s')
    Assert-True ($r.Error -match 'sleeper did not return within 3 s') $r.Error
}
Invoke-AutTest 'Hang guard: a normal block returns its output and arguments; an error is reported, not thrown' {
    $r = Invoke-AutTimedBlock -Name 'echo' -TimeoutSec 60 -ArgumentList @(21) -Block { param($x) [pscustomobject]@{ V = $x * 2 } }
    Assert-True $r.Ok ('not ok: ' + $r.Error); Assert-Equal 42 @($r.Output)[0].V
    $e = Invoke-AutTimedBlock -Name 'thrower' -TimeoutSec 60 -Block { throw 'boom' }
    Assert-True (-not $e.TimedOut) 'error reported as timeout'
    Assert-True ([string]$e.Error -match 'boom') ('error text: ' + $e.Error)
}
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Core\Watchdog.psm1') -Force -DisableNameChecking
Invoke-AutTest 'Watchdog verdicts: done / crashed / stuck / wait; per-stage limits with settings overrides' {
    $now = [DateTime]::UtcNow
    Assert-Equal 'done' (Get-AutWatchdogVerdict -Heartbeat ([pscustomobject]@{ done = $true; stage = 'S10'; stage_start_utc = $now.ToString('o'); limit_min = 1 }) -Alive $false).Verdict
    Assert-Equal 'crashed' (Get-AutWatchdogVerdict -Heartbeat ([pscustomobject]@{ done = $false; stage = 'S04'; stage_start_utc = $now.ToString('o'); limit_min = 60 }) -Alive $false).Verdict
    Assert-Equal 'stuck' (Get-AutWatchdogVerdict -Heartbeat ([pscustomobject]@{ done = $false; stage = 'S04'; stage_start_utc = $now.AddMinutes(-70).ToString('o'); limit_min = 60 }) -Alive $true -NowUtc $now).Verdict
    Assert-Equal 'wait' (Get-AutWatchdogVerdict -Heartbeat ([pscustomobject]@{ done = $false; stage = 'S10'; stage_start_utc = $now.AddMinutes(-70).ToString('o'); limit_min = 420 }) -Alive $true -NowUtc $now).Verdict
    Assert-Equal 'wait' (Get-AutWatchdogVerdict -Heartbeat $null -Alive $true).Verdict 'no heartbeat yet'
    Assert-Equal 420 (Get-AutStageLimitMinutes -Stage 'S10' -Config $null)
    $cfg = [pscustomobject]@{ watchdog = [pscustomobject]@{ stage_minutes = [pscustomobject]@{ default = 45; S10 = 500 } } }
    Assert-Equal 500 (Get-AutStageLimitMinutes -Stage 'S10' -Config $cfg); Assert-Equal 45 (Get-AutStageLimitMinutes -Stage 'S06' -Config $cfg)
}
Invoke-AutTest 'Watchdog live (G16, throwaway process + temp folder): a stuck "tool" is stopped, the event, watchdog.json and summary.json are written' {
    $rf = Join-Path $global:AutTestTemp ('wd_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $rf | Out-Null
    $dummy = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList @('-NoProfile', '-Command', 'Start-Sleep -Seconds 300') -WindowStyle Hidden -PassThru
    $hb = [ordered]@{ pid = $dummy.Id; run_id = 'test'; stage = 'S04'; stage_start_utc = [DateTime]::UtcNow.AddMinutes(-5).ToString('o'); limit_min = 1; done = $false }
    [IO.File]::WriteAllText((Join-Path $rf 'heartbeat.json'), (ConvertTo-Json -InputObject $hb -Compress))
    [IO.File]::WriteAllText((Join-Path $rf 'events.jsonl'), '{"seq":7,"stage":"S04","module":"Snapshot","kind":"info"}' + "`n")
    $wd = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $global:AutTestRoot 'src\resume\watchdog.ps1'), '-RunFolder', $rf, '-ToolRoot', $global:AutTestRoot, '-ToolPid', [string]$dummy.Id, '-PollSec', '2') -WindowStyle Hidden -PassThru
    $ok = $wd.WaitForExit(90000)
    if (-not $ok) { Stop-Process -Id $wd.Id -Force -ErrorAction SilentlyContinue }   # presence test: cleanup
    $gone = $null -eq (Get-Process -Id $dummy.Id -ErrorAction SilentlyContinue)   # presence test
    if (-not $gone) { Stop-Process -Id $dummy.Id -Force -ErrorAction SilentlyContinue }   # presence test: cleanup
    Assert-True $ok 'watchdog did not finish within 90 s'
    Assert-True $gone 'stuck process was not stopped'
    $w = [IO.File]::ReadAllText((Join-Path $rf 'watchdog.json')) | ConvertFrom-Json
    Assert-Equal 'stuck' $w.verdict
    Assert-Equal 4 ([IO.File]::ReadAllText((Join-Path $rf 'summary.json')) | ConvertFrom-Json).exit_code
    $ev = @(Get-Content (Join-Path $rf 'events.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
    $f = @($ev | Where-Object { $_.module -eq 'Watchdog' -and $_.kind -eq 'failed' })
    Assert-Equal 1 $f.Count 'no failed watchdog event'; Assert-Equal 8 ([int]$f[0].seq) 'seq continues the log'
}

# [2026-11-30, VM broken-3 run #4] progress-aware time limit (DISM).
Invoke-AutTest 'Invoke-AutTool: keeps running past TimeoutSec while its activity file is written' {
    $f = Join-Path $env:TEMP ('aut-act-' + [guid]::NewGuid().ToString('N') + '.log')
    try {
        $cmd = '$f=''' + $f + '''; for ($i = 0; $i -lt 12; $i++) { Add-Content -LiteralPath $f -Value $i; Start-Sleep -Milliseconds 700 }; exit 0'
        $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', $cmd) -Name 'act-grow' -TimeoutSec 2 -MaxTimeoutSec 60 -IdleSec 8 -ActivityPaths @($f)
        Assert-True (-not $r.TimedOut) ('killed although still writing; ' + $r.DurationMs + ' ms')
        Assert-Equal 0 $r.ExitCode
        Assert-True ($r.ExtendedSec -gt 0) ('ExtendedSec ' + $r.ExtendedSec)
    } finally { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }   # presence test
}
# [2026-12-01, VM broken-3 run #5] DISM was killed at exactly TimeoutSec while
# CBS.log was written every minute. Two holes, one test each:
# (1) the limit can pass between the loop's "still working?" check and its
#     kill check (race): the kill now asks first. 3 rounds make a lost race
#     visible (the pre-fix code lost it 1 time in 1 with these timings).
Invoke-AutTest 'Invoke-AutTool: the extension is decided AT the kill (no race between the two checks)' {
    for ($round = 0; $round -lt 3; $round++) {
        $f = Join-Path $env:TEMP ('aut-act-' + [guid]::NewGuid().ToString('N') + '.log')
        try {
            $cmd = '$f=''' + $f + '''; for ($i = 0; $i -lt 8; $i++) { Add-Content -LiteralPath $f -Value $i; Start-Sleep -Milliseconds 600 }; exit 0'
            $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', $cmd) -Name 'act-race' -TimeoutSec 3 -MaxTimeoutSec 60 -IdleSec 8 -ActivityPaths @($f)
            Assert-True (-not $r.TimedOut) ('round ' + $round + ': killed although still writing; ' + $r.DurationMs + ' ms, ' + $r.ActivityChanges + ' change(s)')
            Assert-Equal 0 $r.ExitCode
            Assert-True ($r.ExtendedSec -gt 0) ('ExtendedSec ' + $r.ExtendedSec)
        } finally { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }   # presence test
    }
}
# (2) a tool that closes its output pipe and keeps working leaves the
#     reading loop; the wait after it now calls the same helper. A child that
#     really closes the pipe could not be made on Windows 11 26300 (a C#
#     console tool closing its std handles, even with FreeConsole, still left
#     the pipe open), so the helper is tested on its own, with a fake clock.
Invoke-AutTest 'Step-AutActivityLimit: extends while the activity file changes, stops when quiet, never past MaxMs' {
    $f = Join-Path $global:AutTestTemp ('step_' + [guid]::NewGuid().ToString('N') + '.log')
    [IO.File]::WriteAllText($f, 'a')
    $st = @{ Paths = @($f); IdleSec = 900; MaxMs = [int64]9000000; LimitMs = [int64]3600000; Sig = $null; LastMs = [int64]0; NextMs = [int64]0; Changes = 0; Samples = 0 }
    Step-AutActivityLimit -State $st -NowMs 0
    Assert-Equal 1 $st.Samples; Assert-Equal 0 $st.Changes 'the first sample is the baseline, not a change'
    [IO.File]::AppendAllText($f, 'b')
    Step-AutActivityLimit -State $st -NowMs 3000000
    Assert-Equal 1 $st.Changes; Assert-Equal ([int64]3000000) ([int64]$st.LastMs)
    Assert-Equal ([int64]3600000) ([int64]$st.LimitMs) 'no extension before the limit'
    Step-AutActivityLimit -State $st -NowMs 3600001
    Assert-True ($st.LimitMs -gt 3600001) ('not extended at the limit: ' + $st.LimitMs)
    Assert-Equal 1 $st.Changes 'not sampled again before NextMs'
    $st.LimitMs = [int64]3900000
    Step-AutActivityLimit -State $st -NowMs 3900001
    Assert-Equal ([int64]3900000) ([int64]$st.LimitMs) 'quiet for 900 s: no extension (the caller kills)'
    $st.LastMs = [int64]8999000; $st.NextMs = [int64]99999999; $st.LimitMs = [int64]8999500
    Step-AutActivityLimit -State $st -NowMs 8999600
    Assert-Equal ([int64]9000000) ([int64]$st.LimitMs) 'capped at MaxMs'
    $st.LimitMs = [int64]9000000
    Step-AutActivityLimit -State $st -NowMs 9000001
    Assert-Equal ([int64]9000000) ([int64]$st.LimitMs) 'past MaxMs: no extension'
}
# [2026-12-02, VM broken-3 run #6] DISM's logs went quiet for 965 s while the
# servicing worker (TiWorker) unpacked the downloaded repair payload; DISM was
# killed as idle. CPU used by the named processes now counts as activity.
Invoke-AutTest 'Step-AutActivityLimit: servicing CPU (>= CpuMinMs since the last count) keeps a log-quiet tool alive; a trickle does not' {
    $f = Join-Path $global:AutTestTemp ('stepcpu_' + [guid]::NewGuid().ToString('N') + '.log')
    [IO.File]::WriteAllText($f, 'a')
    $global:AutFakeCpu = [int64]100000
    $probe = { $global:AutFakeCpu }
    $st = @{ Paths = @($f); Procs = @('TiWorker'); CpuMs = $null; CpuMinMs = [int64]2000; CpuChanges = 0; IdleSec = 900; MaxMs = [int64]9000000; LimitMs = [int64]3600000; Sig = $null; LastMs = [int64]0; NextMs = [int64]0; Changes = 0; Samples = 0 }
    Step-AutActivityLimit -State $st -NowMs 0 -CpuProbe $probe
    Assert-Equal 0 $st.Changes 'baseline sample'; Assert-Equal ([int64]100000) ([int64]$st.CpuMs)
    $global:AutFakeCpu = [int64]101500
    Step-AutActivityLimit -State $st -NowMs 3000000 -CpuProbe $probe
    Assert-Equal 0 $st.Changes '1.5 s CPU is below CpuMinMs: not activity'
    $global:AutFakeCpu = [int64]102100
    Step-AutActivityLimit -State $st -NowMs 3500000 -CpuProbe $probe
    Assert-Equal 1 $st.Changes '2.1 s CPU in total since the baseline: activity'; Assert-Equal 1 $st.CpuChanges; Assert-Equal ([int64]3500000) ([int64]$st.LastMs)
    Step-AutActivityLimit -State $st -NowMs 3600001 -CpuProbe $probe
    Assert-True ($st.LimitMs -gt 3600001) ('log-quiet but CPU-busy tool not extended: ' + $st.LimitMs)
    $global:AutFakeCpu = [int64]50   # the worker restarted: new baseline, not activity
    $st.NextMs = [int64]0
    Step-AutActivityLimit -State $st -NowMs 3700000 -CpuProbe $probe
    Assert-Equal 1 $st.Changes 'a restarted process is a new baseline'; Assert-Equal ([int64]50) ([int64]$st.CpuMs)
    $st.LimitMs = [int64]4500000; $st.NextMs = [int64]0
    Step-AutActivityLimit -State $st -NowMs 4500001 -CpuProbe $probe
    Assert-Equal ([int64]4500000) ([int64]$st.LimitMs) 'no log change and no CPU for 1000 s: no extension (the caller kills)'
    Remove-Variable -Name AutFakeCpu -Scope Global
}
Invoke-AutTest 'Get-AutProcessCpuMs: 0 for no process, a sum for a running one' {
    Assert-Equal ([int64]0) (Get-AutProcessCpuMs -Names @('AutNoSuchProcess12345'))
    Assert-Equal ([int64]0) (Get-AutProcessCpuMs)
    $me = [Diagnostics.Process]::GetCurrentProcess().ProcessName
    Assert-True ((Get-AutProcessCpuMs -Names @($me)) -gt 0) 'own process has CPU time'
}
Invoke-AutTest 'Invoke-AutDismRestore passes the servicing processes as activity' {
    $src = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\Repair.psm1'))
    Assert-True ($src.Contains('-ActivityProcesses $procs')) 'RestoreHealth call without -ActivityProcesses'
    Assert-True ($src.Contains("@('TiWorker', 'TrustedInstaller', 'DismHost', 'svc:wuauserv', 'svc:DoSvc')")) 'servicing process list changed (run #8: the WU agent counts too; R01-B 2026-12-06: Delivery Optimization too)'
}
Invoke-AutTest 'ConvertFrom-AutScQueryExPid: PID from sc queryex text, 0 when stopped or missing' {
    $run = "SERVICE_NAME: wuauserv`r`n        TYPE               : 20  WIN32_SHARE_PROCESS`r`n        STATE              : 4  RUNNING`r`n        PID                : 1234`r`n        FLAGS              :"
    Assert-Equal 1234 (ConvertFrom-AutScQueryExPid -Text $run)
    Assert-Equal 0 (ConvertFrom-AutScQueryExPid -Text "SERVICE_NAME: x`r`n        STATE              : 1  STOPPED`r`n        PID                : 0`r`n")
    Assert-Equal 0 (ConvertFrom-AutScQueryExPid -Text '[SC] EnumQueryServicesStatus:OpenService FAILED 1060:')
    Assert-Equal 0 (ConvertFrom-AutScQueryExPid -Text '')
}
Invoke-AutTest 'Get-AutProcessCpuMs: svc:<name> reads the hosting process (live, read only); missing service = 0' {
    Assert-Equal 0 (Get-AutServicePid -Name 'AutNoSuchService12345')
    Assert-Equal ([int64]0) (Get-AutProcessCpuMs -Names @('svc:AutNoSuchService12345'))
    # Schedule (Task Scheduler) always runs; unelevated callers can usually
    # not read a service host's CPU time, so only "no error, >= 0" is checked.
    Assert-True ((Get-AutServicePid -Name 'Schedule') -gt 0) 'Task Scheduler service has a PID'
    Assert-True ((Get-AutProcessCpuMs -Names @('svc:Schedule', 'svc:Schedule')) -ge 0) 'svc: name read without error'
}
Invoke-AutTest 'Invoke-AutTool: a quiet tool is still killed (idle limit), not kept to MaxTimeoutSec' {
    $f = Join-Path $env:TEMP ('aut-act-' + [guid]::NewGuid().ToString('N') + '.log')
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', 'Start-Sleep -Seconds 30') -Name 'act-quiet' -TimeoutSec 2 -MaxTimeoutSec 40 -IdleSec 3 -ActivityPaths @($f)
    Assert-True $r.TimedOut 'not timed out'
    Assert-True ($r.DurationMs -lt 15000) ('ran ' + $r.DurationMs + ' ms')
}
Invoke-AutTest 'Watchdog verdict: ElapsedMin (stopwatch) wins over a wall clock that jumped' {
    $now = [DateTime]::UtcNow
    $hb = [pscustomobject]@{ done = $false; stage = 'S08'; stage_start_utc = $now.AddMinutes(-200).ToString('o'); limit_min = 180 }
    Assert-Equal 'wait' (Get-AutWatchdogVerdict -Heartbeat $hb -Alive $true -NowUtc $now -ElapsedMin 20).Verdict 'clock jumped 3 h forward'
    Assert-Equal 'stuck' (Get-AutWatchdogVerdict -Heartbeat $hb -Alive $true -NowUtc $now -ElapsedMin 181).Verdict
    Assert-Equal 'stuck' (Get-AutWatchdogVerdict -Heartbeat $hb -Alive $true -NowUtc $now).Verdict 'wall clock still used without ElapsedMin'
}
