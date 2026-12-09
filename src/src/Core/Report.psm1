# Report.psm1 - summary.json and the console summary, always built from events.jsonl
# (never kept by hand). JSON only, no HTML report.

Set-StrictMode -Version 2.0

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function New-AutSummary {
    param(
        [Parameter(Mandatory = $true)][string]$RunFolder,
        [Parameter(Mandatory = $true)][string]$RunId,
        [Parameter(Mandatory = $true)][string]$Mode,
        [Parameter(Mandatory = $true)][int]$ExitCode,
        [string]$ExitMeaning = $null
    )
    $ErrorActionPreference = 'Stop'
    $read = Read-AutEventFile -Path (Join-Path $RunFolder 'events.jsonl')
    $byKind = [ordered]@{}
    $byStage = [ordered]@{}
    $notable = New-Object System.Collections.ArrayList
    foreach ($e in $read.Events) {
        $k = [string]$e.kind
        $s = [string]$e.stage
        if ($byKind.Contains($k)) { $byKind[$k]++ } else { $byKind[$k] = 1 }
        if (-not $byStage.Contains($s)) { $byStage[$s] = [ordered]@{} }
        if ($byStage[$s].Contains($k)) { $byStage[$s][$k]++ } else { $byStage[$s][$k] = 1 }
        if ($k -eq 'error' -or $k -eq 'failed' -or ($k -eq 'skipped' -and $s -eq 'S00')) {
            [void]$notable.Add([ordered]@{ seq = $e.seq; stage = $s; kind = $k; message = $e.message })
        }
    }
    return [ordered]@{
        run_id        = $RunId
        mode          = $Mode
        exit_code     = $ExitCode
        exit_meaning  = $ExitMeaning
        written       = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        event_count   = @($read.Events).Count
        bad_log_lines = @($read.BadLines)
        by_kind       = $byKind
        by_stage      = $byStage
        notable       = @($notable.ToArray())
    }
}

function Write-AutSummary {
    # Writes summary.json, reads it back to be sure, prints the console summary.
    param([Parameter(Mandatory = $true)][string]$RunFolder, [Parameter(Mandatory = $true)]$Summary)
    $ErrorActionPreference = 'Stop'
    $path = Join-Path $RunFolder 'summary.json'
    $json = ConvertTo-Json -InputObject $Summary -Depth 10
    [IO.File]::WriteAllText($path, $json, $script:Utf8NoBom)
    $check = [IO.File]::ReadAllText($path, $script:Utf8NoBom) | ConvertFrom-Json
    if ($null -eq $check) { throw ('summary.json did not parse back: ' + $path) }

    Write-Host ''
    Write-Host '==== AutoUpdate Tool - run summary ===='
    Write-Host ('Run:   ' + $Summary.run_id + '   Mode: ' + $Summary.mode)
    Write-Host ('Exit:  ' + $Summary.exit_code + '  ' + $Summary.exit_meaning)
    Write-Host ('Events: ' + $Summary.event_count)
    foreach ($k in $Summary.by_kind.Keys) { Write-Host ('  ' + $k.PadRight(9) + ' ' + $Summary.by_kind[$k]) }
    if (@($Summary.bad_log_lines).Count -gt 0) {
        Write-Host ('Unreadable log lines (skipped): ' + (@($Summary.bad_log_lines) -join ', '))
    }
    foreach ($n in $Summary.notable) {
        $msg = [string]$n.message
        if ($msg.Length -gt 160) { $msg = $msg.Substring(0, 160) + '...' }   # display only, the file keeps it all
        Write-Host ('  [' + $n.stage + ' ' + $n.kind + '] ' + $msg)
    }
    Write-Host ('Log:   ' + (Join-Path $RunFolder 'events.jsonl'))
    Write-Host ''
    return $path
}

Export-ModuleMember -Function New-AutSummary, Write-AutSummary
