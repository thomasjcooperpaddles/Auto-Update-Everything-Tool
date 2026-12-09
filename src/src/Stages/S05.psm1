# S05.psm1 - Norton removal. One removal step per run, each followed by a restart (the
# run stops and picks up again after). Interactive uninstallers are announced, and the
# tool never types anything into them. After the last step we check Defender came back.

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $n = Get-AutNortonProducts -ToolRoot $Context.ToolRoot
    if (-not $n.Present) {
        $d = Get-AutDefenderState
        Write-AutEvent -Stage 'S05' -Module 'Norton' -Kind 'skipped' -Target 'Norton' -After $d -Message ('no Norton product present; Defender mode ' + $d.Mode) | Out-Null
        if ($Context.ContainsKey('NortonRemovalStarted') -and [bool]$Context['NortonRemovalStarted']) {
            # Removal's done - make sure Defender actually came back.
            if (-not (Test-AutDefenderActive -State $d)) { Write-AutEvent -Stage 'S05' -Module 'Defender' -Kind 'failed' -Target 'Defender' -After $d -Message 'CRITICAL: Defender did not return to Normal mode after Norton removal (report only; no policy keys are deleted)' | Out-Null }
            $stale = @($n.Wsc | Where-Object { $_.DisplayName -match '^Norton' })
            if ($stale.Count -gt 0) { Write-AutEvent -Stage 'S05' -Module 'Norton' -Kind 'info' -Target 'SecurityCenter2' -After $stale -Message 'WARNING: a stale Norton entry remains in Security Center (known WSC behaviour; not a failure)' | Out-Null }
        }
        return
    }
    $step = Get-AutNortonRemovalStep -Products @($n.Products)
    if ($null -eq $step) {
        Write-AutEvent -Stage 'S05' -Module 'Norton' -Kind 'found' -Target 'Norton services' -After $n.Services -Message 'Norton services remain without an uninstall entry: run the Norton 360 Remover manually (report only)' | Out-Null
        return
    }
    Write-AutEvent -Stage 'S05' -Module 'Norton' -Kind 'info' -Target $step.Product.DisplayName -After $step -Message ('removing: ' + $step.Reason + '. NOTE: Norton Password Manager / cloud backup data lives in the Norton account, not on this PC.') | Out-Null
    if ($step.Interactive) { Write-Host ''; Write-Host ('ACTION NEEDED: complete the ' + $step.Product.DisplayName + ' uninstall window that opens now. ' + $step.Reason) }
    $Context['NortonRemovalStarted'] = $true
    $r = Invoke-AutNortonRemovalStep -Context $Context -Step $step
    Write-AutEvent -Stage 'S05' -Module 'Norton' -Kind 'touched' -Target $step.Product.DisplayName -Method ($step.Method + ': ' + $step.Command) -ExitCode $r.ExitCode -Evidence $r.Evidence -Revert 'reinstall from the Norton account' -Message ('uninstaller finished (exit ' + $r.ExitCode + $(if ($r.TimedOut) { ', TIMED OUT' } else { '' }) + '); a restart is required [D]') | Out-Null
    # Every Norton step needs a restart: S15 arms the resume AT S05, so the next run
    # removes the next product or does the final check.
    if (-not $Context.ContainsKey('RebootReasons') -or $null -eq $Context['RebootReasons']) { $Context['RebootReasons'] = New-Object System.Collections.ArrayList }
    [void]$Context['RebootReasons'].Add('Norton removal: ' + $step.Product.DisplayName)
    $Context['RepeatStageAfterRestart'] = 'S05'
}

Export-ModuleMember -Function Invoke-Stage
