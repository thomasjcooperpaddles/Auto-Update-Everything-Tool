# Log.psm1 - events.jsonl (the real log, one JSON object per line) and console.txt.
# Every line gets its own write + Flush($true), so a crash or power cut loses at most
# a half-written last line [AppendAllText alone only reaches the OS cache]. Readers skip it.

Set-StrictMode -Version 2.0

$script:LogPath = $null
$script:RunId   = $null
$script:Seq     = 0
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:TranscriptOn = $false

# Allowed 'kind' values (scope 10.2).
$script:Kinds = @('found','touched','fixed','failed','skipped','decision','info','error')

function ConvertTo-AutText {
    # $null and "" stay $null (logged as JSON null); anything else -> string.
    param($Value)
    if ($null -eq $Value) { return $null }
    $s = [string]$Value
    if ($s.Length -eq 0) { return $null }
    return $s
}

function Get-AutLogPath { return $script:LogPath }
function Get-AutRunId   { return $script:RunId }

function Read-AutEventFile {
    # -> { Events; BadLines }. A broken or half-written line is skipped, never fatal.
    param([Parameter(Mandatory = $true)][string]$Path)
    $ErrorActionPreference = 'Stop'
    $events = New-Object System.Collections.ArrayList
    $bad = New-Object System.Collections.ArrayList
    if (-not (Test-Path -LiteralPath $Path)) {
        return [pscustomobject]@{ Events = @(); BadLines = @() }
    }
    $lines = [IO.File]::ReadAllLines($Path, $script:Utf8NoBom)
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $line = $lines[$i]
        if ([string]::IsNullOrWhiteSpace($line)) { [void]$bad.Add($i + 1); continue }
        try {
            $obj = $line | ConvertFrom-Json
            if ($null -eq $obj) { [void]$bad.Add($i + 1) } else { [void]$events.Add($obj) }
        } catch {
            [void]$bad.Add($i + 1)
        }
    }
    return [pscustomobject]@{ Events = $events.ToArray(); BadLines = $bad.ToArray() }
}

function Start-AutLog {
    # Opens events.jsonl in RunFolder. If it's already there (the elevated child carrying
    # on the parent's run) seq picks up from the highest one in the file.
    param(
        [Parameter(Mandatory = $true)][string]$RunFolder,
        [Parameter(Mandatory = $true)][string]$RunId
    )
    $ErrorActionPreference = 'Stop'
    if (-not (Test-Path -LiteralPath $RunFolder)) {
        New-Item -ItemType Directory -Path $RunFolder | Out-Null
    }
    $script:LogPath = Join-Path $RunFolder 'events.jsonl'
    $script:RunId = $RunId
    $script:Seq = 0
    $existing = Read-AutEventFile -Path $script:LogPath
    foreach ($e in $existing.Events) {
        if (@($e.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'seq') {
            $s = [int]$e.seq
            if ($s -gt $script:Seq) { $script:Seq = $s }
        }
    }
    return $script:LogPath
}

function Write-AutEvent {
    # Appends one event line and forces it to disk. Returns the seq written.
    param(
        [Parameter(Mandatory = $true)][string]$Stage,
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$Kind,
        # Untyped on purpose: a [string] param turns $null into "", and empty fields
        # got logged as "" instead of null.
        $Target = $null,
        $Before = $null,
        $After = $null,
        $Method = $null,
        $ExitCode = $null,
        $DurationMs = $null,
        $Evidence = $null,
        $Revert = $null,
        $RuleId = $null,
        $Message = $null
    )
    $ErrorActionPreference = 'Stop'
    if ($null -eq $script:LogPath) { throw 'Write-AutEvent called before Start-AutLog.' }
    if ($script:Kinds -notcontains $Kind) { throw ('Invalid event kind: ' + $Kind) }

    $script:Seq++
    # Plain values only (piped cmdlet objects drag extra ETS properties along). ts is
    # pre-formatted because 5.1 ConvertTo-Json writes a DateTime as /Date(ms)/.
    $evt = [ordered]@{
        ts          = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
        run_id      = $script:RunId
        seq         = $script:Seq
        stage       = $Stage
        module      = $Module
        kind        = $Kind
        target      = (ConvertTo-AutText $Target)
        before      = $Before
        after       = $After
        method      = (ConvertTo-AutText $Method)
        exit_code   = $ExitCode
        duration_ms = $DurationMs
        evidence    = (ConvertTo-AutText $Evidence)
        revert      = (ConvertTo-AutText $Revert)
        rule_id     = (ConvertTo-AutText $RuleId)
        message     = (ConvertTo-AutText $Message)
    }
    # -Depth 10: the 5.1 default of 2 silently truncates nested objects.
    $json = ConvertTo-Json -InputObject $evt -Depth 10 -Compress
    $bytes = $script:Utf8NoBom.GetBytes($json + "`n")

    $fs = New-Object System.IO.FileStream($script:LogPath, [System.IO.FileMode]::Append, [System.IO.FileAccess]::Write, [System.IO.FileShare]::Read)
    try {
        $fs.Write($bytes, 0, $bytes.Length)
        $fs.Flush($true)   # flushToDisk: past the OS cache to the medium
    } finally {
        $fs.Dispose()
    }
    return $script:Seq
}

function ConvertTo-AutErrorDetail {
    # Everything useful out of an ErrorRecord: exception chain + HRESULTs, error id,
    # category, target, script + line, stack.
    param([Parameter(Mandatory = $true)]$ErrorRecord)
    $chain = New-Object System.Collections.ArrayList
    $e = $ErrorRecord.Exception
    $guard = 0
    while ($null -ne $e -and $guard -lt 10) {
        $hr = $null; try { $hr = ('0x{0:X8}' -f $e.HResult) } catch { $hr = $null }
        $nat = $null; if ($e -is [System.ComponentModel.Win32Exception]) { $nat = $e.NativeErrorCode }
        [void]$chain.Add([ordered]@{ type = $e.GetType().FullName; message = ([string]$e.Message).Trim(); hresult = $hr; native_error = $nat })
        $e = $e.InnerException; $guard++
    }
    $ii = $ErrorRecord.InvocationInfo
    $target = $null
    if ($null -ne $ErrorRecord.TargetObject) { $target = [string]$ErrorRecord.TargetObject; if ($target.Length -gt 500) { $target = $target.Substring(0, 500) + '...' } }
    $stack = [string]$ErrorRecord.ScriptStackTrace
    return [ordered]@{
        exception_chain = $chain.ToArray()
        fully_qualified_id = [string]$ErrorRecord.FullyQualifiedErrorId
        category = [string]$ErrorRecord.CategoryInfo
        target_object = $target
        script = $(if ($null -ne $ii -and $ii.ScriptName) { Split-Path -Leaf ([string]$ii.ScriptName) } else { $null })
        line = $(if ($null -ne $ii) { [int]$ii.ScriptLineNumber } else { $null })
        line_text = $(if ($null -ne $ii -and $ii.Line) { $t = ([string]$ii.Line).Trim(); if ($t.Length -gt 300) { $t.Substring(0, 300) + '...' } else { $t } } else { $null })
        command = $(if ($null -ne $ii -and $null -ne $ii.MyCommand) { [string]$ii.MyCommand.Name } else { $null })
        script_stack = @($stack -split "`r?`n" | Where-Object { $_ } | Select-Object -First 12)
    }
}

function Invoke-AutCheck {
    # Runs one independent check. If it throws: log the full error, count it in
    # Context.CheckFailures, return $Default and keep going (one failure never stops
    # the other scans). Only wrap sections that don't depend on each other.
    param(
        [Parameter(Mandatory = $true)][string]$Stage,
        [Parameter(Mandatory = $true)][string]$Module,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][scriptblock]$Block,
        $Default = $null,
        [hashtable]$Context = $null,
        [switch]$Quiet
    )
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $out = & $Block
        $sw.Stop()
        if (-not $Quiet) { try { Write-AutEvent -Stage $Stage -Module $Module -Kind 'info' -Target $Name -DurationMs ([int64]$sw.ElapsedMilliseconds) -Message ('check done: ' + $Name + ' (' + $sw.ElapsedMilliseconds + ' ms)') | Out-Null } catch { } }
        return $out
    } catch {
        $sw.Stop()
        $d = $null; try { $d = ConvertTo-AutErrorDetail -ErrorRecord $_ } catch { $d = [ordered]@{ detail_error = $_.Exception.Message } }
        $where = ''
        if ($null -ne $d -and $d.Contains('script') -and $d['script']) { $where = ' (' + $d['script'] + ':' + $d['line'] + ')' }
        $msg = $Name + ' failed after ' + $sw.ElapsedMilliseconds + ' ms, continuing with the other checks: ' + ([string]$_.Exception.Message).Trim() + $where
        try { Write-AutEvent -Stage $Stage -Module $Module -Kind 'error' -Target $Name -DurationMs ([int64]$sw.ElapsedMilliseconds) -After $d -Message $msg | Out-Null } catch { Write-Warning $msg }
        if ($null -ne $Context) {
            if (-not $Context.ContainsKey('CheckFailures') -or $null -eq $Context['CheckFailures']) { $Context['CheckFailures'] = New-Object System.Collections.ArrayList }
            [void]$Context['CheckFailures'].Add([ordered]@{ stage = $Stage; check = $Name; error = ([string]$_.Exception.Message).Trim(); where = $where.Trim(' ()'); detail = $d })
        }
        return $Default
    }
}

function Set-AutStageFailSafe {
    # After a stage throws, leave the run in a safe state for what's left: a write stage
    # = no more writes, S01 = writes refused, S02 = report only, S12/S13 = no deep cleanup.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$StageId, [bool]$IsWrite = $false)
    if ($IsWrite) {
        $Context.Aborted = $true
        $Context.AbortReason = $StageId + ' failed unexpectedly'
        return 'writes aborted for the rest of the run'
    }
    switch ($StageId) {
        'S01' {
            if ($null -eq $Context.WriteBlockReasons) { $Context.WriteBlockReasons = New-Object System.Collections.ArrayList }
            [void]$Context.WriteBlockReasons.Add('preflight failed unexpectedly: safety checks are unknown')
            $Context.WriteBlocked = $true
            return 'write stages refused'
        }
        'S02' {
            $Context.ReportOnly = $true
            $Context.ReportOnlyReasons = @(@($Context.ReportOnlyReasons | Where-Object { $_ }) + 'health gate failed unexpectedly: disk health unknown')
            return 'report-only run'
        }
        'S12' {
            $Context['Verify'] = [pscustomobject]@{ Verdict = [pscustomobject]@{ Clean = $false; Reasons = @('verify failed unexpectedly') }; Classified = @(); EventClasses = @() }
            return 'verify not clean (deep cleanup stays off)'
        }
        'S13' {
            $Context['CleanupGate'] = [pscustomobject]@{ Allowed = $false; Reasons = @('cleanup gate failed unexpectedly'); Conditions = [ordered]@{}; SkipComponentCleanup = $true; WindowsOldNote = 'Windows.old kept' }
            return 'deep cleanup not allowed (Windows.old kept)'
        }
        default { return 'none needed (read-only stage; its findings are missing from this run)' }
    }
}

function Start-AutTranscript {
    # console.txt is just a convenience copy. New file each run: with -Append, 5.1
    # falls back to ASCII on a BOM-less file.
    param([Parameter(Mandatory = $true)][string]$RunFolder)
    $ErrorActionPreference = 'Stop'
    $p = Join-Path $RunFolder 'console.txt'
    Start-Transcript -LiteralPath $p | Out-Null
    $script:TranscriptOn = $true
    return $p
}

function Stop-AutTranscript {
    if ($script:TranscriptOn) {
        try { Stop-Transcript | Out-Null } catch { Write-Warning ('Stop-Transcript failed: ' + $_.Exception.Message) }
        $script:TranscriptOn = $false
    }
}

Export-ModuleMember -Function Start-AutLog, Write-AutEvent, Read-AutEventFile, Get-AutLogPath, Get-AutRunId, Start-AutTranscript, Stop-AutTranscript, Invoke-AutCheck, Set-AutStageFailSafe, ConvertTo-AutErrorDetail
