# live-sidecar.ps1 - runs INSIDE the test VM, elevated, beside the tool (dev only), so
# problems show up while a run is going instead of hours later. Every 30 s: the tool's
# stage, new events, servicing / WU CPU, CBS.log and dism.log growth. Writes
# C:\aut\live\live.log (mirrored by the host) and status.json:
#   STAGE <s>          the tool started a stage
#   EVENT / ALERT ...  fixed / failed / error events, killed tools
#   ALERT STALL ...    no event, no servicing log write and < 1 s servicing CPU for
#                      5 min (repeats every 5 min), with who IS busy
#   TICK ...           every 5 min: stage, CPU top, log growth
# Probes: a C:\aut\live\cmd\<name>.ps1 runs once in the background (elevated, 300 s
# limit) and its output lands in C:\aut\live\done\<name>.out.txt.
# Stops when C:\aut\live\STOP exists; the logon-trigger task brings it back after a restart.
$ErrorActionPreference = 'Continue'
$root = 'C:\aut\live'; $cmdDir = Join-Path $root 'cmd'; $doneDir = Join-Path $root 'done'
foreach ($d in @($root, $cmdDir, $doneDir, (Join-Path $root 'inbox'))) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }
$log = Join-Path $root 'live.log'
$utf8 = New-Object Text.UTF8Encoding($false)
function Add-LiveLine([string]$t) { try { [IO.File]::AppendAllText($log, ([DateTime]::Now.ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $t + "`r`n"), $utf8) } catch { } }
function Get-Short([string]$t, [int]$n) { $t = ($t -replace '\s+', ' ').Trim(); if ($t.Length -gt $n) { return $t.Substring(0, $n) } return $t }
function Get-CpuSnap {
    $s = @{}
    foreach ($n in @('TiWorker', 'TrustedInstaller', 'DismHost', 'Dism', 'wuaucltcore', 'MoUsoCoreWorker', 'MsMpEng', 'sfc')) {
        foreach ($p in @(Get-Process -Name $n -ErrorAction SilentlyContinue)) {   # presence test
            try { $s[$n] = [int64]$(if ($s.ContainsKey($n)) { $s[$n] } else { 0 }) + [int64]$p.TotalProcessorTime.TotalMilliseconds } catch { }
        }
    }
    # sc.exe, not CIM: Win32_Service took 10-22 s a call under S08 load.
    foreach ($svn in @('wuauserv', 'UsoSvc', 'BITS', 'DoSvc')) {
        try {
            $m = [regex]::Match(((& (Join-Path $env:SystemRoot 'System32\sc.exe') queryex $svn) -join "`n"), '(?m)^\s*PID\s*:\s*(\d+)\s*$')
            if ($m.Success -and [int]$m.Groups[1].Value -gt 0) { $p = Get-Process -Id ([int]$m.Groups[1].Value) -ErrorAction SilentlyContinue; if ($null -ne $p) { $s['svc:' + $svn] = [int64]$p.TotalProcessorTime.TotalMilliseconds } }   # presence test
        } catch { }
    }
    return $s
}
function Get-CpuDelta([hashtable]$a, [hashtable]$b) {
    $rows = foreach ($k in @($b.Keys)) { $x = [int64]$b[$k]; $y = $(if ($a.ContainsKey($k)) { [int64]$a[$k] } else { [int64]0 }); $dd = $(if ($x -ge $y) { $x - $y } else { $x }); [pscustomobject]@{ N = $k; D = $dd } }
    return @(@($rows) | Where-Object { $_ } | Sort-Object D -Descending)
}
function Get-LastLine([string]$p) {
    try {
        $fs = New-Object IO.FileStream($p, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
        try { $n = [int][math]::Min($fs.Length, 4096); [void]$fs.Seek(-$n, [IO.SeekOrigin]::End); $buf = New-Object byte[] $n; $r = $fs.Read($buf, 0, $n) } finally { $fs.Dispose() }
        $lines = @(([Text.Encoding]::UTF8.GetString($buf, 0, $r) -split "`r?`n") | Where-Object { $_.Trim() })
        if ($lines.Count -gt 0) { return $lines[-1] }
    } catch { }
    return ''
}
function Get-Len([string]$p) { try { $i = New-Object IO.FileInfo($p); if ($i.Exists) { return [int64]$i.Length } } catch { } return [int64]-1 }

Add-LiveLine ('SIDECAR start pid ' + $PID + ' user ' + [Security.Principal.WindowsIdentity]::GetCurrent().Name + ' boot ' + (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('s'))
$cbs = Join-Path $env:SystemRoot 'Logs\CBS\CBS.log'; $dism = Join-Path $env:SystemRoot 'Logs\DISM\dism.log'
$lastStage = $null; $evFile = $null; $evOffset = [int64]0; $evCount = 0; $doneSeen = $false
$cpuPrev = Get-CpuSnap; $cbsPrev = Get-Len $cbs; $dismPrev = Get-Len $dism
$cpuWin = @{}; $cbsWin = [int64]0; $dismWin = [int64]0; $evWin = 0
$idleSec = 0; $tick = 0; $jobs = @{}
while (-not (Test-Path -LiteralPath (Join-Path $root 'STOP'))) {
    $tick++
    # The tool's run folder, heartbeat and new events
    $stage = ''; $limit = $null; $done = $false
    try {
        $rf = Get-ChildItem -LiteralPath 'C:\AutoUpdateTool\logs' -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime | Select-Object -Last 1   # presence test (no run yet)
        if ($null -ne $rf) {
            $hbp = Join-Path $rf.FullName 'heartbeat.json'
            if (Test-Path -LiteralPath $hbp) { $hb = [IO.File]::ReadAllText($hbp) | ConvertFrom-Json; $stage = [string]$hb.stage; $limit = $hb.limit_min; $done = [bool]$hb.done }
            $evp = Join-Path $rf.FullName 'events.jsonl'
            if ($evFile -ne $evp) { $evFile = $evp; $evOffset = [int64]0; Add-LiveLine ('RUN folder ' + $rf.Name) }
            if (Test-Path -LiteralPath $evp) {
                $fs = New-Object IO.FileStream($evp, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
                try { if ($fs.Length -gt $evOffset) { [void]$fs.Seek($evOffset, [IO.SeekOrigin]::Begin); $n = [int]($fs.Length - $evOffset); $buf = New-Object byte[] $n; $r = 0; while ($r -lt $n) { $k = $fs.Read($buf, $r, $n - $r); if ($k -le 0) { break }; $r += $k }; $txt = [Text.Encoding]::UTF8.GetString($buf, 0, $r); $cut = $txt.LastIndexOf("`n"); if ($cut -ge 0) { $txt = $txt.Substring(0, $cut + 1); $evOffset += [int64]$utf8.GetByteCount($txt) } else { $txt = '' } } else { $txt = '' } } finally { $fs.Dispose() }
                foreach ($line in @($txt -split "`n" | Where-Object { $_.Trim() })) {
                    $evCount++; $evWin++
                    try { $e = $line | ConvertFrom-Json } catch { continue }
                    $msg = Get-Short ([string]$e.message) 300
                    if ($e.kind -eq 'failed' -or $e.kind -eq 'error') { Add-LiveLine ('ALERT EVENT ' + $e.stage + ' ' + $e.kind + ' ' + $e.target + ' :: ' + $msg) }
                    elseif ($e.kind -eq 'fixed') { Add-LiveLine ('EVENT ' + $e.stage + ' fixed ' + $e.target + ' :: ' + (Get-Short $msg 160)) }
                    elseif ($e.stage -eq 'EXEC' -and $null -ne $e.after) {
                        $a = $e.after
                        $killed = $false; try { $killed = [bool]$a.killed -or [bool]$a.timed_out } catch { }
                        if ($killed) { Add-LiveLine ('ALERT EXEC killed ' + $e.target + ' after ' + [int]($e.duration_ms / 1000) + ' s :: ' + (Get-Short ($a | ConvertTo-Json -Compress) 300)) }
                        elseif ([int64]$e.duration_ms -ge 60000) { Add-LiveLine ('EXEC ' + $e.target + ' ' + [int]($e.duration_ms / 1000) + ' s exit ' + $a.exit_hex) }
                    }
                    elseif ($msg -match '^check done: .*\((\d+) ms\)' -and [int64]$Matches[1] -ge 20000) { Add-LiveLine ('SLOW ' + $e.stage + ' ' + $msg) }
                }
            }
        }
    } catch { Add-LiveLine ('SIDECAR read error: ' + $_.Exception.Message) }
    if ($stage -ne $lastStage) { if ($stage) { Add-LiveLine ('STAGE ' + $stage + ' (limit ' + $limit + ' min)') }; $lastStage = $stage; $idleSec = 0 }
    if ($done -and -not $doneSeen) { Add-LiveLine ('RUN DONE (heartbeat done=true, ' + $evCount + ' events seen)'); $doneSeen = $true }
    if (-not $done) { $doneSeen = $false }
    # Servicing activity
    $cpuNow = Get-CpuSnap; $dl = @(Get-CpuDelta $cpuPrev $cpuNow); $cpuPrev = $cpuNow
    foreach ($x in $dl) { $cpuWin[$x.N] = [int64]$(if ($cpuWin.ContainsKey($x.N)) { $cpuWin[$x.N] } else { 0 }) + $x.D }
    $cbsNow = Get-Len $cbs; $dismNow = Get-Len $dism
    $cbsGrow = $(if ($cbsNow -ge $cbsPrev -and $cbsPrev -ge 0) { $cbsNow - $cbsPrev } else { [int64]0 }); $dismGrow = $(if ($dismNow -ge $dismPrev -and $dismPrev -ge 0) { $dismNow - $dismPrev } else { [int64]0 })
    $cbsPrev = $cbsNow; $dismPrev = $dismNow; $cbsWin += $cbsGrow; $dismWin += $dismGrow
    $svcCpu = [int64](@($dl | Where-Object { $_.N -ne 'MsMpEng' } | ForEach-Object { $_.D }) | Measure-Object -Sum).Sum
    $active = ($evWin -gt 0 -or $cbsGrow -gt 0 -or $dismGrow -gt 0 -or $svcCpu -ge 1000)
    if ($active -or $done -or -not $stage) { $idleSec = 0 } else { $idleSec += 30 }
    $evWin = 0
    $top = (@($dl | Where-Object { $_.D -ge 100 } | Select-Object -First 4 | ForEach-Object { $_.N + ' ' + $_.D }) -join ', ')
    if ($idleSec -ge 300 -and ($idleSec % 300) -eq 0) {
        $wu = ''
        try { $wu = (@(Get-WinEvent -LogName 'Microsoft-Windows-WindowsUpdateClient/Operational' -MaxEvents 3 -ErrorAction Stop | ForEach-Object { $_.TimeCreated.ToString('HH:mm:ss') + ' ' + $_.Id + ' ' + (Get-Short ([string]$_.Message) 90) }) -join ' || ') } catch { $wu = 'n/a' }
        Add-LiveLine ('ALERT STALL ' + $idleSec + ' s in ' + $stage + ': no event, no CBS/dism write, servicing cpu ' + $svcCpu + ' ms/30 s; busy: ' + $(if ($top) { $top } else { 'nothing' }) + '; CBS last: ' + (Get-Short (Get-LastLine $cbs) 160) + '; WU: ' + $wu)
    }
    if (($tick % 10) -eq 0) {
        $wtop = (@(@($cpuWin.Keys | ForEach-Object { [pscustomobject]@{ N = $_; D = [int64]$cpuWin[$_] } }) | Sort-Object D -Descending | Where-Object { $_.D -ge 500 } | Select-Object -First 5 | ForEach-Object { $_.N + ' ' + [int]($_.D / 1000) + 's' }) -join ', ')
        Add-LiveLine ('TICK ' + $stage + ' events ' + $evCount + ' | cpu/5min: ' + $(if ($wtop) { $wtop } else { 'quiet' }) + ' | CBS +' + [int]($cbsWin / 1024) + ' KB, dism +' + [int]($dismWin / 1024) + ' KB | CBS last: ' + (Get-Short (Get-LastLine $cbs) 120))
        $cpuWin = @{}; $cbsWin = [int64]0; $dismWin = [int64]0
    }
    try { [IO.File]::WriteAllText((Join-Path $root 'status.json'), (ConvertTo-Json -Compress -InputObject ([ordered]@{ guest_local = [DateTime]::Now.ToString('o'); guest_utc = [DateTime]::UtcNow.ToString('o'); stage = $stage; done = $done; events = $evCount; idle_sec = $idleSec; cpu_30s = $top; cbs_len = $cbsNow; dism_len = $dismNow })), $utf8) } catch { }
    # Probes run in the background and get collected on later ticks - waiting on one
    # (up to 300 s) blocked every TICK and STALL line and hid a DISM stall for 20 min.
    foreach ($c in @(Get-ChildItem -LiteralPath $cmdDir -Filter '*.ps1' -ErrorAction SilentlyContinue)) {   # presence test
        $name = $c.BaseName
        if ($jobs.ContainsKey($name)) { continue }
        $j = Start-Job -FilePath $c.FullName
        Move-Item -LiteralPath $c.FullName -Destination (Join-Path $doneDir ($name + '.ps1')) -Force
        $jobs[$name] = @{ Job = $j; Sw = [Diagnostics.Stopwatch]::StartNew() }
        Add-LiveLine ('CMD ' + $name + ' started (' + $jobs.Count + ' running)')
    }
    foreach ($name in @($jobs.Keys)) {
        $e = $jobs[$name]; $j = $e.Job; $o = $null
        if ($j.State -ne 'Running' -and $j.State -ne 'NotStarted') { $o = (Receive-Job -Job $j 2>&1 | Out-String -Width 400) }
        elseif ($e.Sw.Elapsed.TotalSeconds -ge 300) { Stop-Job -Job $j; $o = 'TIMED OUT after 300 s' }
        if ($null -eq $o) { continue }
        Remove-Job -Job $j -Force
        [IO.File]::WriteAllText((Join-Path $doneDir ($name + '.out.txt')), $o, $utf8)
        Add-LiveLine ('CMD ' + $name + ' done in ' + [int]$e.Sw.Elapsed.TotalSeconds + ' s (' + $o.Length + ' chars)')
        $jobs.Remove($name)
    }
    Start-Sleep -Seconds 30
}
Add-LiveLine 'SIDECAR stop (STOP file)'
