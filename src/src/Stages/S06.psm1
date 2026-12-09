# S06.psm1 - basic performance: temp cleanup, power plan for the run, SSD retrim,
# pause indexing. Each one logs how long it took (the gains are unproven, so repeat
# runs can show if they're worth it). The four are independent - one failing doesn't
# stop the others or the later stages.

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $chk = @{ Stage = 'S06'; Module = 'Performance'; Context = $Context }

    # Temp cleanup: count first, then delete.
    Invoke-AutCheck @chk -Name 'temp cleanup' -Block {
        $start = [DateTime]::UtcNow
        if ($Context.ContainsKey('RunStartUtc') -and $null -ne $Context['RunStartUtc']) { $start = [datetime]$Context['RunStartUtc'] }
        $roots = @($env:TEMP, (Join-Path $env:SystemRoot 'Temp'))
        $cand = Get-AutTempCandidates -Roots $roots -RunStartUtc $start
        Write-AutEvent -Stage 'S06' -Module 'Performance' -Kind 'found' -Target ($roots -join '; ') -After ([ordered]@{ files = @($cand.Files).Count; bytes = $cand.Bytes; unreadable_folders = $cand.Unreadable; cutoff_utc = $cand.CutoffUtc.ToString('o') }) -Message ('dry-run count: ' + @($cand.Files).Count + ' temp file(s), ' + [math]::Round($cand.Bytes / 1MB, 1) + ' MB') | Out-Null
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $del = Remove-AutTempFiles -Context $Context -Files @($cand.Files)
        Write-AutEvent -Stage 'S06' -Module 'Performance' -Kind 'touched' -Target 'temp' -After $del -DurationMs ([int64]$sw.ElapsedMilliseconds) -Revert 'none (deleted temp files)' -Message ('deleted ' + $del.Deleted + ', freed ' + [math]::Round($del.FreedBytes / 1MB, 1) + ' MB, ' + $del.Skipped + ' locked/skipped') | Out-Null
    } | Out-Null

    # Power plan / overlay (S01 already made sure a laptop is on the charger).
    Invoke-AutCheck @chk -Name 'power plan for the run' -Block {
        $ps = Get-AutPowerState2
        $act = Get-AutPowerPlanAction -State $ps
        $res = Set-AutPowerForRun -Context $Context -State $ps -Action $act
        Write-AutEvent -Stage 'S06' -Module 'Performance' -Kind $(if ($res.Ok) { 'touched' } else { 'failed' }) -Target 'power' -Before ([ordered]@{ scheme = $ps.ActiveScheme; overlay = $ps.ActualOverlay; modern_standby = $ps.ModernStandby; overlay_error = $ps.OverlayError }) -After $act -Revert 'restored at S15' -Message ($act.Reason + ' - ' + $res.Detail) | Out-Null
    } | Out-Null

    # Retrim internal SSDs, one check per drive.
    $targets = @(Invoke-AutCheck @chk -Name 'retrim targets' -Default @() -Block { , @(Get-AutRetrimTargets) } | Where-Object { $_ })
    foreach ($d in $targets) {
        Invoke-AutCheck @chk -Name ('retrim ' + $d + ':') -Block {
            $ms = Invoke-AutRetrim -Context $Context -DriveLetter $d
            Write-AutEvent -Stage 'S06' -Module 'Performance' -Kind 'touched' -Target ($d + ':') -DurationMs $ms -Method 'Optimize-Volume -ReTrim' -Revert 'none needed' -Message 'retrim done' | Out-Null
        } | Out-Null
    }

    # Pause indexing for the run (S15 starts it again).
    Invoke-AutCheck @chk -Name 'pause Windows Search' -Block {
        $w = Stop-AutSearchForRun -Context $Context
        Write-AutEvent -Stage 'S06' -Module 'Performance' -Kind 'touched' -Target 'WSearch' -Revert 'started again at S15' -Message $w | Out-Null
    } | Out-Null
}

Export-ModuleMember -Function Invoke-Stage
