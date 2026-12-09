# S14.psm1 - deep cleanup, only when the S13 gate passed. cleanmgr with the tool's own
# StateFlags profile (default deny, removed after), DISM component cleanup (never
# the base-reset switch, and skipped if a CU went in this run), defrag of internal HDDs only.
# Free space is recorded after each step.

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $art = Join-Path $Context.RunFolder 'artifacts'
    $gate = $null
    if ($Context.ContainsKey('CleanupGate')) { $gate = $Context['CleanupGate'] }
    if ($null -eq $gate -or -not $gate.Allowed) {
        $why = $(if ($null -eq $gate) { 'S13 gate did not run' } else { 'S13 gate failed: ' + (@($gate.Reasons) -join ' | ') })
        Write-AutEvent -Stage 'S14' -Module 'Cleanup' -Kind 'skipped' -Target 'deep cleanup' -Message $why | Out-Null
        return
    }
    $free0 = Get-AutFreeBytes
    # Each step is its own check, so one throwing doesn't stop the next.
    $chk = @{ Stage = 'S14'; Context = $Context }

    # cleanmgr
    Invoke-AutCheck @chk -Module 'Cleanup' -Name 'cleanmgr' -Block {
    $prof = Get-AutCleanmgrProfile -ToolRoot $Context.ToolRoot
    $n = [int]$prof.profile
    $flag = 'StateFlags' + $n.ToString('0000')
    $handlers = @(Get-AutCleanmgrHandlers -ProfileNumber $n)
    $clash = @($handlers | Where-Object { $_.HasProfile })
    if ($clash.Count -gt 0) {
        Write-AutEvent -Stage 'S14' -Module 'Cleanup' -Kind 'skipped' -Target 'cleanmgr' -After @($clash | ForEach-Object { $_.Name }) -Message ($flag + ' already exists on ' + $clash.Count + ' handler(s) (left by an earlier run or another tool): cleanmgr not run; remove the values or change the profile number') | Out-Null
    } else {
        $plan = @(Get-AutCleanmgrPlan -Handlers @($handlers | ForEach-Object { $_.Name }) -CleanProfile $prof -IncludeGateOnly ([bool]$gate.IncludePreviousInstallations))
        $on = @($plan | Where-Object { $_.Value -eq 2 } | ForEach-Object { $_.Name })
        try {
            $null = Set-AutCleanmgrProfile -Context $Context -Plan $plan -ProfileNumber $n
            Write-AutEvent -Stage 'S14' -Module 'Cleanup' -Kind 'touched' -Target 'cleanmgr profile' -After $plan -Revert ('remove ' + $flag + ' (done below)') -Message ('profile ' + $n + ': ' + $on.Count + ' handler(s) on: ' + ($on -join ', ')) | Out-Null
            $r = Invoke-AutCleanmgr -Context $Context -ProfileNumber $n -TimeoutSec ([int]$prof.cleanmgr_timeout_sec) -IdleKillSec ([int]$prof.cleanmgr_idle_kill_sec)
            $hung = $(if ($r.StoppedHungCleanmgr) { ' (hung at 100%: cleanmgr stopped, dismhost left alone)' } else { '' })
            Write-AutEvent -Stage 'S14' -Module 'Cleanup' -Kind $(if ($r.Result -eq 'Done') { 'fixed' } else { 'failed' }) -Target 'cleanmgr' -ExitCode $r.ExitCode -DurationMs ([int64]$r.DurationSec * 1000) -Message ('cleanmgr /sagerun:' + $n + ' ' + $r.Result + $hung) | Out-Null
        } finally {
            $left = @(Remove-AutCleanmgrProfile -Context $Context -ProfileNumber $n)
            $lm = $(if ($left.Count -eq 0) { $flag + ' removed from every handler and verified' } else { 'could not remove ' + $flag + ' from: ' + ($left -join ', ') })
            Write-AutEvent -Stage 'S14' -Module 'Cleanup' -Kind $(if ($left.Count -eq 0) { 'touched' } else { 'failed' }) -Target 'cleanmgr profile' -Message $lm | Out-Null
        }
    }
    } | Out-Null
    $free1 = Get-AutFreeBytes

    # DISM component cleanup
    if ($gate.SkipComponentCleanup) {
        Write-AutEvent -Stage 'S14' -Module 'Cleanup' -Kind 'skipped' -Target 'StartComponentCleanup' -Message 'cumulative update installed this run' | Out-Null
    } else {
        Invoke-AutCheck @chk -Module 'Cleanup' -Name 'component cleanup' -Block {
            $d = Invoke-AutComponentCleanup -Context $Context -ArtifactDir $art -TimeoutSec (Get-AutToolTimeout -Config $Context.Config -Tool 'dism')
            $dk = $(if (-not $d.Ran) { 'info' } elseif ($d.ExitCode -eq 0) { 'fixed' } else { 'failed' })
            Write-AutEvent -Stage 'S14' -Module 'Cleanup' -Kind $dk -Target 'StartComponentCleanup' -Before $d.Before -After $d.After -ExitCode $d.ExitCode -Revert 'none needed: without the base reset every update stays uninstallable' -Message $d.Detail | Out-Null
        } | Out-Null
    }
    $free2 = Get-AutFreeBytes

    # Defrag internal HDDs only
    $stick = -1
    try { $stick = [int](Get-Partition -DriveLetter ($Context.ToolRoot.Substring(0, 1))).DiskNumber } catch { $stick = -1 }
    $rows = @(Invoke-AutCheck @chk -Module 'Defrag' -Name 'defrag inputs' -Default @() -Block { , @(Get-AutDefragInputs) } | Where-Object { $null -ne $_ })
    foreach ($row in $rows) {
        $e = Test-AutDefragEligible -Row $row -StickDiskNumber $stick
        if (-not $e.Eligible) { Write-AutEvent -Stage 'S14' -Module 'Defrag' -Kind 'skipped' -Target ($row.DriveLetter + ':') -After $row -Message $e.Reason | Out-Null; continue }
        Invoke-AutCheck @chk -Module 'Defrag' -Name ('defrag ' + $row.DriveLetter + ':') -Block {
            $x = Invoke-AutDefrag -Context $Context -DriveLetter $row.DriveLetter -ArtifactDir $art
            Write-AutEvent -Stage 'S14' -Module 'Defrag' -Kind $(if ($x.Ran) { 'touched' } else { 'info' }) -Target ($row.DriveLetter + ':') -After $row -Evidence $x.Evidence -Message $x.Detail | Out-Null
        } | Out-Null
    }
    $free3 = Get-AutFreeBytes
    $res = [ordered]@{ free_before = $free0; after_cleanmgr = $free1; after_dism = $free2; after_defrag = $free3; freed_bytes = ($free3 - $free0) }
    $Context['CleanupResult'] = $res
    Write-AutEvent -Stage 'S14' -Module 'Cleanup' -Kind 'info' -Target ($env:SystemDrive) -After $res -Message ('freed ' + [math]::Round(($free3 - $free0) / 1GB, 2) + ' GB on ' + $env:SystemDrive) | Out-Null
}

Export-ModuleMember -Function Invoke-Stage
