# Exec.psm1 - the only way the tool runs an external program (Invoke-AutTool).
# Argument array in, both streams captured in full, time limit, exit code, raw output
# saved to artifacts\. Things that bit us on 5.1 / .NET Framework:
#   - no ProcessStartInfo.ArgumentList, so arguments are quoted by the ArgvQuote rules here
#   - Process.Kill() only kills the parent: time-outs use taskkill /T /F on the whole tree
#   - exit codes are signed Int32, HRESULTs (winget) come back negative: normalise to UInt32

Set-StrictMode -Version 2.0

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function ConvertTo-AutArgvQuoted {
    # Quotes one argument so CommandLineToArgvW parses it back exactly.
    param([AllowEmptyString()][Parameter(Mandatory = $true)][string]$Argument)
    $special = [char[]]@([char]32, [char]9, [char]10, [char]11, [char]34)
    if ($Argument.Length -gt 0 -and $Argument.IndexOfAny($special) -lt 0) {
        return $Argument
    }
    $bs = [char]92   # backslash
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append([char]34)
    $i = 0
    while ($i -lt $Argument.Length) {
        $count = 0
        while ($i -lt $Argument.Length -and $Argument[$i] -eq $bs) { $count++; $i++ }
        if ($i -eq $Argument.Length) {
            # Trailing backslashes: double them so the closing quote survives.
            if ($count -gt 0) { [void]$sb.Append($bs, $count * 2) }
            break
        }
        if ($Argument[$i] -eq [char]34) {
            # Backslashes before a quote: 2N+1, then the quote.
            [void]$sb.Append($bs, $count * 2 + 1)
            [void]$sb.Append([char]34)
        } else {
            if ($count -gt 0) { [void]$sb.Append($bs, $count) }
            [void]$sb.Append($Argument[$i])
        }
        $i++
    }
    [void]$sb.Append([char]34)
    return $sb.ToString()
}

function Join-AutArguments {
    # Quotes every element and joins with single spaces.
    param([string[]]$ArgumentList)
    if ($null -eq $ArgumentList -or $ArgumentList.Count -eq 0) { return '' }
    $parts = foreach ($a in $ArgumentList) { ConvertTo-AutArgvQuoted -Argument $a }
    return ($parts -join ' ')
}

function ConvertTo-AutExitCodeInfo {
    # Signed Int32 exit code -> { Int; UInt32; Hex }.
    param([Parameter(Mandatory = $true)][int]$ExitCode)
    $u = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$ExitCode), 0)
    return [pscustomobject]@{ Int = $ExitCode; UInt32 = $u; Hex = ('0x{0:X8}' -f $u) }
}

function ConvertTo-AutUInt32Code {
    # Any exit-code form -> UInt32: signed Int32 (-1978335189), UInt32, or a
    # 5.1 hex literal (0x8A15002B parses as Int64 2316632107).
    param([Parameter(Mandatory = $true)]$Code)
    $v = [int64]$Code
    if ($v -lt 0) { $v = $v + 4294967296 }
    if ($v -lt 0 -or $v -gt 4294967295) { throw ('exit code out of range: ' + $Code) }
    return [uint32]$v
}

function Get-AutEncoding {
    param([ValidateSet('Oem', 'Utf8', 'Unicode')][string]$Name)
    switch ($Name) {
        'Utf8'    { return $script:Utf8NoBom }
        'Unicode' { return [System.Text.Encoding]::Unicode }
        default   { return [System.Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage) }
    }
}

function Stop-AutProcessTree {
    # Kills a process and its whole tree (taskkill /T /F, called directly, not via cmd).
    param([Parameter(Mandatory = $true)][int]$ProcessId)
    $ErrorActionPreference = 'Stop'
    $tk = Join-Path $env:SystemRoot 'System32\taskkill.exe'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $tk
    $psi.Arguments = Join-AutArguments -ArgumentList @('/PID', [string]$ProcessId, '/T', '/F')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync()
    $e = $p.StandardError.ReadToEndAsync()
    $p.WaitForExit()
    return [pscustomobject]@{ ExitCode = $p.ExitCode; StdOut = $o.Result; StdErr = $e.Result }
}

function Get-AutLastOutputLine {
    # Last non-empty line of console output (progress bars redraw with CR, lines end with LF).
    param([AllowEmptyString()][string]$Text)
    $parts = @(([string]$Text) -split "[`r`n]+" | Where-Object { $_.Trim().Length -gt 0 })
    if ($parts.Count -eq 0) { return '' }
    return ([string]$parts[-1]).Trim()
}

function Test-AutDownloadProgressLine {
    # True when the line ends like a download progress bar: "285 MB /  308 MB".
    # Numbers and units aren't translated, so it works in any display language.
    param([AllowEmptyString()][string]$Line)
    return ([string]$Line -match '\d+(?:[.,]\d+)?\s*[KMG]?B\s*/\s*\d+(?:[.,]\d+)?\s*[KMG]?B\s*$')
}

function Get-AutFileActivitySignature {
    # Length + last write time per path. If it changes between calls, the tool is still writing.
    param([string[]]$Paths = @())
    $parts = foreach ($x in @($Paths)) { try { $i = New-Object IO.FileInfo($x); if ($i.Exists) { [string]$i.Length + '@' + [string]$i.LastWriteTimeUtc.Ticks } else { '' } } catch { '' } }
    return (@($parts) -join '|')
}

function ConvertFrom-AutScQueryExPid {
    # PID out of "sc.exe queryex" output (field names aren't translated); 0 = not running.
    param([AllowEmptyString()][string]$Text)
    $m = [regex]::Match([string]$Text, '(?m)^\s*PID\s*:\s*(\d+)\s*$')
    if ($m.Success) { return [int]$m.Groups[1].Value }
    return 0
}

function Get-AutServicePid {
    # PID of the process hosting a service, 0 if stopped / missing. sc.exe on purpose:
    # under servicing load Win32_Service took 10-22 s per call in the VM.
    param([Parameter(Mandatory = $true)][string]$Name)
    try {
        $out = & (Join-Path $env:SystemRoot 'System32\sc.exe') queryex $Name   # sc.exe reports errors on stdout
        return (ConvertFrom-AutScQueryExPid -Text (@($out) -join "`n"))
    } catch { return 0 }
}

function Get-AutProcessCpuMs {
    # Total CPU ms of the named processes. 'svc:<name>' = the svchost hosting that service.
    # Needed because DISM sits waiting while the WU agent (svchost/wuauserv) does the real
    # work - 1406 CPU-s in 5 min while TiWorker used 2 s - and that has to count as progress.
    param([string[]]$Names = @())
    $sum = [double]0
    $seen = @{}
    foreach ($n in @($Names | Where-Object { $_ })) {
        $procs = @()
        if ($n -like 'svc:*') {
            $id = Get-AutServicePid -Name $n.Substring(4)
            if ($id -gt 0) { $procs = @(Get-Process -Id $id -ErrorAction SilentlyContinue) }   # presence test (it may have just stopped)
        } else {
            $procs = @(Get-Process -Name $n -ErrorAction SilentlyContinue)   # presence test (not running = 0)
        }
        foreach ($p in $procs) {
            if ($seen.ContainsKey([int]$p.Id)) { continue }   # one svchost may host two listed services
            $seen[[int]$p.Id] = $true
            try { $t = $p.TotalProcessorTime; if ($null -ne $t) { $sum += $t.TotalMilliseconds } } catch { }
        }
    }
    return [int64]$sum
}

function Step-AutActivityLimit {
    # One step of the progress-aware time limit. While the activity files keep changing, or
    # the listed processes keep burning CPU (CpuMinMs or more since the last change), the
    # limit keeps moving out, never past MaxMs. Took a few VM runs to get right: DISM went
    # silent in CBS.log for 965 s while TiWorker unpacked its repair payload and got killed,
    # and it also closes its output pipe mid-run, so BOTH waits in Invoke-AutTool use this.
    param([Parameter(Mandatory = $true)][hashtable]$State, [Parameter(Mandatory = $true)][int64]$NowMs, [scriptblock]$CpuProbe = $null)
    if ($NowMs -ge $State.NextMs) {
        $State.NextMs = $NowMs + [math]::Max(250, [math]::Min(30000, [int64]$State.IdleSec * 333))
        $sig = Get-AutFileActivitySignature -Paths $State.Paths
        $State.Samples++
        $changed = ($null -ne $State.Sig -and $sig -ne $State.Sig)
        $State.Sig = $sig
        if ($State.ContainsKey('Procs') -and @($State.Procs).Count -gt 0) {
            $cpu = $(if ($null -ne $CpuProbe) { [int64](& $CpuProbe) } else { Get-AutProcessCpuMs -Names @($State.Procs) })
            $min = $(if ($State.ContainsKey('CpuMinMs') -and $null -ne $State.CpuMinMs) { [int64]$State.CpuMinMs } else { [int64]2000 })
            if ($null -eq $State.CpuMs -or $cpu -lt [int64]$State.CpuMs) { $State.CpuMs = $cpu }   # baseline, or a process restarted
            elseif (($cpu - [int64]$State.CpuMs) -ge $min) {
                $State.CpuMs = $cpu
                $State.CpuChanges = [int]$(if ($State.ContainsKey('CpuChanges') -and $null -ne $State.CpuChanges) { $State.CpuChanges } else { 0 }) + 1
                $changed = $true
            }
        }
        if ($changed) { $State.LastMs = $NowMs; $State.Changes++ }
    }
    if ($NowMs -gt $State.LimitMs -and $NowMs -lt $State.MaxMs -and ($NowMs - $State.LastMs) -lt ([int64]$State.IdleSec * 1000)) {
        # Still working: look again in a minute (never past MaxTimeoutSec).
        $State.LimitMs = [math]::Min($State.MaxMs, $NowMs + [math]::Max(1000, [math]::Min(60000, [int64]$State.IdleSec * 333)))
    }
}

function Invoke-AutTool {
    # Runs FilePath with ArgumentList -> { ExitCode, ExitCodeUInt32, ExitCodeHex, Meaning,
    # TimedOut, Stalled, StreamsIncomplete, StdOut, StdErr, StdOutFile, StdErrFile, ... }.
    # ActivityPaths / ActivityProcesses + MaxTimeoutSec: a tool that's still working at
    # TimeoutSec may run on up to MaxTimeoutSec (DISM). StallSec: kill a download whose
    # progress bar stopped moving (winget). StreamsIncomplete = something else kept the
    # output pipe open after the tool exited.
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [string[]]$ArgumentList = @(),
        [Parameter(Mandatory = $true)][string]$Name,
        [int]$TimeoutSec = 1200,
        [string]$ArtifactDir = $null,
        [ValidateSet('Oem', 'Utf8', 'Unicode')][string]$Encoding = 'Oem',
        [hashtable]$ExitCodeMap = $null,
        # Seconds to keep reading after the tool itself exits.
        [int]$DrainTimeoutSec = 30,
        [string[]]$ActivityPaths = @(),
        # Process names whose CPU also counts as activity (see Step-AutActivityLimit).
        [string[]]$ActivityProcesses = @(),
        [int]$MaxTimeoutSec = 0,
        [int]$IdleSec = 900,
        # > 0: tree-kill when the last output line is a download bar and no byte has come
        # in for StallSec. Installers print nothing while they run, so they're never cut.
        [int]$StallSec = 0
    )
    $ErrorActionPreference = 'Stop'
    $argString = Join-AutArguments -ArgumentList $ArgumentList
    $enc = Get-AutEncoding -Name $Encoding

    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    $psi.Arguments = $argString
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $enc
    $psi.StandardErrorEncoding = $enc
    $psi.CreateNoWindow = $true

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = [System.Diagnostics.Process]::Start($psi)

    # Both streams are read in chunks off the raw byte stream from this thread.
    # ReadToEndAsync waits for EVERY process holding the pipe, so a tool that leaves a
    # child behind would hang us past the time-out - hence the chunked reads + drain limit.
    $readers = @(
        @{ Stream = $p.StandardOutput.BaseStream; Buffer = (New-Object byte[] 65536); Mem = (New-Object System.IO.MemoryStream); Task = $null; Done = $false },
        @{ Stream = $p.StandardError.BaseStream;  Buffer = (New-Object byte[] 65536); Mem = (New-Object System.IO.MemoryStream); Task = $null; Done = $false }
    )
    $timedOut = $false
    $kill = $null
    $streamsIncomplete = $false
    $exitedAtMs = $null
    $killedAtMs = $null
    $limitMs = [int64]$TimeoutSec * 1000
    $baseLimitMs = $limitMs
    $maxMs = [int64]$MaxTimeoutSec * 1000
    $canExtend = ((@($ActivityPaths).Count + @($ActivityProcesses).Count) -gt 0 -and $maxMs -gt $limitMs)
    $act = @{ Paths = @($ActivityPaths); Procs = @($ActivityProcesses); CpuMs = $null; CpuMinMs = [int64]2000; CpuChanges = 0; IdleSec = $IdleSec; MaxMs = $maxMs; LimitMs = $limitMs; Sig = $null; LastMs = [int64]0; NextMs = [int64]0; Changes = 0; Samples = 0 }
    $streamsClosedMs = $null
    $drainMs = [int64]$DrainTimeoutSec * 1000
    $stalled = $false
    $stall = @{ LastByteMs = [int64]0; InDownload = $false; CheckedLen = [int64]-1; NextMs = [int64]0; LastLine = '' }
    while ($true) {
        if ($canExtend -and $null -eq $exitedAtMs -and -not $timedOut) { $act.LimitMs = $limitMs; Step-AutActivityLimit -State $act -NowMs $sw.ElapsedMilliseconds; $limitMs = $act.LimitMs }
        $progress = $false
        foreach ($r in $readers) {
            if ($r.Done) { continue }
            if ($null -eq $r.Task) { $r.Task = $r.Stream.ReadAsync($r.Buffer, 0, $r.Buffer.Length) }
            if ($r.Task.IsCompleted) {
                $n = $r.Task.Result
                $r.Task = $null
                if ($n -le 0) { $r.Done = $true } else { $r.Mem.Write($r.Buffer, 0, $n); $stall.LastByteMs = $sw.ElapsedMilliseconds }
                $progress = $true
            }
        }
        if (-not ($readers | Where-Object { -not $_.Done })) { break }
        if ($null -eq $exitedAtMs -and $p.HasExited) { $exitedAtMs = $sw.ElapsedMilliseconds }
        if ($StallSec -gt 0 -and $null -eq $exitedAtMs -and -not $timedOut -and $sw.ElapsedMilliseconds -ge $stall.NextMs) {
            $stall.NextMs = $sw.ElapsedMilliseconds + 2000
            if ($readers[0].Mem.Length -ne $stall.CheckedLen) {
                # Re-read the last line only when new bytes arrived (at most every 2 s).
                $stall.CheckedLen = $readers[0].Mem.Length
                $tailLen = [int][math]::Min([int64]4096, $readers[0].Mem.Length)
                $tailBytes = New-Object byte[] $tailLen
                [Array]::Copy($readers[0].Mem.GetBuffer(), [int]($readers[0].Mem.Length - $tailLen), $tailBytes, 0, $tailLen)
                $stall.LastLine = Get-AutLastOutputLine -Text ($enc.GetString($tailBytes))
                $stall.InDownload = Test-AutDownloadProgressLine -Line $stall.LastLine
            }
            if ($stall.InDownload -and ($sw.ElapsedMilliseconds - $stall.LastByteMs) -ge ([int64]$StallSec * 1000)) {
                $timedOut = $true; $stalled = $true
                $killedAtMs = $sw.ElapsedMilliseconds
                $kill = Stop-AutProcessTree -ProcessId $p.Id
            }
        }
        if ($null -eq $exitedAtMs -and -not $timedOut -and $sw.ElapsedMilliseconds -gt $limitMs -and $canExtend) {
            # Re-check "still working?" right at the kill: the limit can pass between
            # the top of the loop and here.
            $act.LimitMs = $limitMs; Step-AutActivityLimit -State $act -NowMs $sw.ElapsedMilliseconds; $limitMs = $act.LimitMs
        }
        if ($null -eq $exitedAtMs -and -not $timedOut -and $sw.ElapsedMilliseconds -gt $limitMs) {
            $timedOut = $true
            $killedAtMs = $sw.ElapsedMilliseconds
            $kill = Stop-AutProcessTree -ProcessId $p.Id
        }
        if ($timedOut -and $null -eq $exitedAtMs -and ($sw.ElapsedMilliseconds - $killedAtMs) -gt $drainMs) {
            # The kill did not take effect: stop waiting rather than hang.
            $streamsIncomplete = $true
            break
        }
        if ($null -ne $exitedAtMs -and ($sw.ElapsedMilliseconds - $exitedAtMs) -gt $drainMs) {
            # The tool exited but something still holds its output pipe.
            $streamsIncomplete = $true
            break
        }
        if (-not $progress) { Start-Sleep -Milliseconds 25 }
    }
    if (-not $p.HasExited) {
        # Streams closed but the tool is still running (DISM does this). It gets the rest
        # of its time limit, still progress-aware, then a tree kill.
        if (-not $timedOut) { $streamsClosedMs = [int64]$sw.ElapsedMilliseconds }
        while (-not $timedOut -and -not $p.HasExited) {
            if ($canExtend) { $act.LimitMs = $limitMs; Step-AutActivityLimit -State $act -NowMs $sw.ElapsedMilliseconds; $limitMs = $act.LimitMs }
            $remainMs = [int64]($limitMs - $sw.ElapsedMilliseconds)
            if ($remainMs -le 0 -and $canExtend) { $act.LimitMs = $limitMs; Step-AutActivityLimit -State $act -NowMs $sw.ElapsedMilliseconds; $limitMs = $act.LimitMs; $remainMs = [int64]($limitMs - $sw.ElapsedMilliseconds) }
            if ($remainMs -le 0) { break }
            $stepMs = $(if ($canExtend) { [math]::Min($remainMs, 1000) } else { [math]::Min([int64][int]::MaxValue, $remainMs) })
            [void]$p.WaitForExit([int]$stepMs)
        }
        if (-not $p.HasExited -and -not $timedOut) { $timedOut = $true; $killedAtMs = $sw.ElapsedMilliseconds; $kill = Stop-AutProcessTree -ProcessId $p.Id }
        if (-not $p.HasExited) { [void]$p.WaitForExit(30000) }
    }
    if (-not $p.HasExited) {
        # Still alive after the kill and the wait: no exit code exists.
        $p.Dispose()
        throw ('EXEC: ' + $Name + ' did not exit after a tree kill (PID still running)')
    }
    $extSec = [int][math]::Max(0, ([int64]$sw.ElapsedMilliseconds - $baseLimitMs) / 1000)
    if (-not $canExtend -or $limitMs -le $baseLimitMs) { $extSec = 0 }
    $stdout = $enc.GetString($readers[0].Mem.ToArray())
    $stderr = $enc.GetString($readers[1].Mem.ToArray())
    $sw.Stop()

    $code = $p.ExitCode
    $info = ConvertTo-AutExitCodeInfo -ExitCode $code
    $meaning = $null
    if ($null -ne $ExitCodeMap) {
        foreach ($k in $ExitCodeMap.Keys) {
            # Keys can be signed Int32 (-1978335189): casting a negative to [uint32] throws.
            if ((ConvertTo-AutUInt32Code -Code $k) -eq $info.UInt32) { $meaning = [string]$ExitCodeMap[$k] }
        }
    }

    $outFile = $null
    $errFile = $null
    # No ArtifactDir given: still save the output next to the open run log.
    if ([string]::IsNullOrEmpty($ArtifactDir) -and $null -ne (Get-Command -Name Get-AutLogPath -ErrorAction SilentlyContinue)) {   # presence test (Log module not loaded in some unit tests)
        $lp = Get-AutLogPath
        if (-not [string]::IsNullOrEmpty($lp)) { $ArtifactDir = Join-Path (Split-Path -Parent $lp) 'artifacts' }
    }
    if (-not [string]::IsNullOrEmpty($ArtifactDir)) {
        if (-not (Test-Path -LiteralPath $ArtifactDir)) {
            New-Item -ItemType Directory -Path $ArtifactDir | Out-Null
        }
        $stamp = [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff')
        $safe = ($Name -replace '[^A-Za-z0-9_.-]', '_')
        $outFile = Join-Path $ArtifactDir ($stamp + '_' + $safe + '.stdout.txt')
        $errFile = Join-Path $ArtifactDir ($stamp + '_' + $safe + '.stderr.txt')
        [IO.File]::WriteAllText($outFile, $stdout, $script:Utf8NoBom)
        [IO.File]::WriteAllText($errFile, $stderr, $script:Utf8NoBom)
    }

    $p.Dispose()
    # One 'info' event per external program: command line, exit code, timing, kill facts.
    if ($null -ne (Get-Command -Name Write-AutEvent -ErrorAction SilentlyContinue) -and $null -ne (Get-Command -Name Get-AutLogPath -ErrorAction SilentlyContinue) -and -not [string]::IsNullOrEmpty((Get-AutLogPath))) {   # presence test
        try {
            $tail = $(if ([string]::IsNullOrEmpty($stderr)) { $null } else { $t = $stderr.Trim(); if ($t.Length -gt 400) { $t.Substring($t.Length - 400) } else { $t } })
            Write-AutEvent -Stage 'EXEC' -Module 'Exec' -Kind 'info' -Target $Name -Method ($FilePath + ' ' + $argString) -ExitCode $info.Int -DurationMs ([int64]$sw.ElapsedMilliseconds) -Evidence $outFile -After ([ordered]@{ exit_hex = $info.Hex; meaning = $meaning; timed_out = $timedOut; streams_incomplete = $streamsIncomplete; killed = ($null -ne $kill); stdout_bytes = $readers[0].Mem.Length; stderr_bytes = $readers[1].Mem.Length; stderr_tail = $tail; stderr_file = $errFile; extended_sec = $extSec; streams_closed_ms = $streamsClosedMs; activity_samples = $act.Samples; activity_changes = $act.Changes; activity_cpu_changes = $act.CpuChanges; last_activity_ms = $(if ($act.Changes -gt 0) { $act.LastMs } else { $null }); stalled = $stalled; stall_sec = $StallSec; stall_last_line = $(if ($stalled) { $stall.LastLine } else { $null }) }) -Message ($Name + ' exit ' + $info.Hex + ' in ' + $sw.ElapsedMilliseconds + ' ms' + $(if ($stalled) { ' (DOWNLOAD STALLED: no progress for ' + $StallSec + ' s at "' + $stall.LastLine + '", tree killed)' } elseif ($timedOut) { ' (TIMED OUT, tree killed)' } else { '' }) + $(if ($extSec -gt 0) { ' (ran ' + $extSec + ' s past its ' + $TimeoutSec + '-s limit: still working (log writes / servicing CPU))' } else { '' })) | Out-Null
        } catch { }
    }
    return [pscustomobject]@{
        Name           = $Name
        FilePath       = $FilePath
        Arguments      = $argString
        ExitCode       = $info.Int
        ExitCodeUInt32 = $info.UInt32
        ExitCodeHex    = $info.Hex
        Meaning        = $meaning
        TimedOut       = $timedOut
        StreamsIncomplete = $streamsIncomplete
        KillResult     = $kill
        DurationMs     = [int64]$sw.ElapsedMilliseconds
        StdOut         = $stdout
        StdErr         = $stderr
        StdOutFile     = $outFile
        StdErrFile     = $errFile
        ExtendedSec    = $extSec
        StreamsClosedMs = $streamsClosedMs
        ActivityChanges = $act.Changes
        Stalled        = $stalled
    }
}

# --- time limit for in-process calls --------------------------------------------------------
# PowerShell / WMI / COM calls have no time-out of their own. The restore-point query hung
# for over an hour in the VM while Windows was making its own restore point, so risky calls
# run in a background job that can be killed. The caller gets TimedOut and decides.
function Invoke-AutTimedBlock {
    # -> { Ok; TimedOut; Output; Error; Seconds }. Built-in cmdlets only inside the block
    # (the job doesn't load the tool's modules).
    param([Parameter(Mandatory = $true)][scriptblock]$Block, [object[]]$ArgumentList = @(), [Parameter(Mandatory = $true)][int]$TimeoutSec, [string]$Name = 'timed block')
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $j = Start-Job -ScriptBlock $Block -ArgumentList $ArgumentList
    $done = Wait-Job -Job $j -Timeout $TimeoutSec
    if ($null -eq $done) {
        Stop-Job -Job $j -ErrorAction SilentlyContinue; Remove-Job -Job $j -Force -ErrorAction SilentlyContinue   # presence test: a hung job is killed; nothing to keep
        return [pscustomobject]@{ Ok = $false; TimedOut = $true; Output = @(); Error = ($Name + ' did not return within ' + $TimeoutSec + ' s: stopped'); Seconds = [int]$sw.Elapsed.TotalSeconds }
    }
    $err = $null
    $out = @(Receive-Job -Job $j -ErrorAction SilentlyContinue -ErrorVariable jerr)   # presence test: job errors are returned in Error
    if ($j.State -eq 'Failed' -or @($jerr).Count -gt 0) { $err = (@($jerr | ForEach-Object { [string]$_ }) + @($(if ($j.ChildJobs.Count -gt 0 -and $j.ChildJobs[0].JobStateInfo.Reason) { [string]$j.ChildJobs[0].JobStateInfo.Reason.Message } else { @() }))) -join ' | ' }
    Remove-Job -Job $j -Force -ErrorAction SilentlyContinue   # presence test
    return [pscustomobject]@{ Ok = ($j.State -eq 'Completed'); TimedOut = $false; Output = $out; Error = $err; Seconds = [int]$sw.Elapsed.TotalSeconds }
}

Export-ModuleMember -Function Get-AutLastOutputLine, Test-AutDownloadProgressLine, Get-AutFileActivitySignature, ConvertFrom-AutScQueryExPid, Get-AutServicePid, Get-AutProcessCpuMs, Step-AutActivityLimit, Invoke-AutTimedBlock, Invoke-AutTool, ConvertTo-AutArgvQuoted, Join-AutArguments, ConvertTo-AutExitCodeInfo, ConvertTo-AutUInt32Code, Stop-AutProcessTree
