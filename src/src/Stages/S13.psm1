# S13.psm1 - cleanup gate, read only. Logs every condition with its value and sets
# Context.CleanupGate (S14 only runs if Allowed). Fails SAFE: if Windows.old or the
# gate can't be read, no deep cleanup and Windows.old stays.

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $art = Join-Path $Context.RunFolder 'artifacts'
    $chk = @{ Stage = 'S13'; Module = 'Cleanup'; Context = $Context }
    $Context['CleanupGate'] = [pscustomobject]@{ Allowed = $false; Reasons = @('cleanup gate not computed'); Conditions = [ordered]@{}; SkipComponentCleanup = $true; WindowsOldNote = 'Windows.old kept' }
    $verdict = $null
    if ($Context.ContainsKey('Verify') -and $null -ne $Context['Verify']) { $verdict = $Context['Verify'].Verdict }
    # From the run carry file, so it survives a restart.
    $installed = @(Invoke-AutCheck @chk -Name 'run carry WuInstalled' -Default 'FAILED' -Block { , @(Get-AutRunCarryItems -Context $Context -Name 'WuInstalled' | Where-Object { $_ }) } | Where-Object { $null -ne $_ })
    if ($installed.Count -eq 1 -and $installed[0] -is [string] -and $installed[0] -eq 'FAILED') {
        Write-AutEvent -Stage 'S13' -Module 'Cleanup' -Kind 'skipped' -Target 'deep cleanup' -Message 'gate failed, deep cleanup not run: the list of updates installed this run could not be read. Windows.old kept.' | Out-Null
        return
    }
    # Updates S10 left for the restart (Windows installs them) - they only count for
    # conditions 2 and 5. Unreadable = fail safe, same as above.
    $deferredWu = @(Invoke-AutCheck @chk -Name 'run carry WuDeferred' -Default 'FAILED' -Block { , @(Get-AutRunCarryItems -Context $Context -Name 'WuDeferred' | Where-Object { $_ }) } | Where-Object { $null -ne $_ })
    if ($deferredWu.Count -eq 1 -and $deferredWu[0] -is [string] -and $deferredWu[0] -eq 'FAILED') {
        Write-AutEvent -Stage 'S13' -Module 'Cleanup' -Kind 'skipped' -Target 'deep cleanup' -Message 'gate failed, deep cleanup not run: the list of updates deferred to the restart could not be read. Windows.old kept.' | Out-Null
        return
    }
    $wo = Invoke-AutCheck @chk -Name 'Windows.old state' -Block {
        $w = Get-AutWindowsOldState -ArtifactDir $art
        Write-AutEvent -Stage 'S13' -Module 'Cleanup' -Kind 'found' -Target 'Windows.old' -Method 'Test-Path; CreationTime; DISM /Online /Get-OSUninstallWindow' -ExitCode $w.DismExit -Evidence $w.Evidence -After $w -Message ('exists=' + $w.Exists + ', created=' + $w.CreatedUtc + ', days since=' + $w.DaysSince + ', window=' + $w.WindowDays + ', open=' + $w.Open) | Out-Null
        $w
    }
    if ($null -eq $wo) {
        Write-AutEvent -Stage 'S13' -Module 'Cleanup' -Kind 'skipped' -Target 'deep cleanup' -Message 'gate failed, deep cleanup not run: Windows.old state could not be read. Windows.old kept.' | Out-Null
        return
    }
    $gate = Invoke-AutCheck @chk -Name 'cleanup gate' -Block { Get-AutCleanupGate -Verdict $verdict -Installed $installed -HealthPassed (-not $Context.ReportOnly) -WindowsOld $wo -Deferred $deferredWu }
    if ($null -eq $gate) {
        Write-AutEvent -Stage 'S13' -Module 'Cleanup' -Kind 'skipped' -Target 'deep cleanup' -Message 'gate failed, deep cleanup not run: the gate could not be computed. Windows.old kept.' | Out-Null
        return
    }
    $Context['CleanupGate'] = $gate
    foreach ($k in @($gate.Conditions.Keys)) {
        Write-AutEvent -Stage 'S13' -Module 'Cleanup' -Kind 'info' -Target $k -After ([ordered]@{ value = $gate.Conditions[$k] }) -Message ($k + ' = ' + $gate.Conditions[$k]) | Out-Null
    }
    if ($gate.SkipComponentCleanup) { Write-AutEvent -Stage 'S13' -Module 'Cleanup' -Kind 'info' -Target 'StartComponentCleanup' -Message 'a cumulative update was installed this run: component cleanup is skipped this run (its uninstallability is kept)' | Out-Null }
    $msg = $(if ($gate.Allowed) { 'gate passed: deep cleanup allowed' } else { 'gate failed, deep cleanup not run: ' + (@($gate.Reasons) -join ' | ') })
    Write-AutEvent -Stage 'S13' -Module 'Cleanup' -Kind $(if ($gate.Allowed) { 'info' } else { 'skipped' }) -Target 'deep cleanup' -After $gate -Message ($msg + '. ' + $gate.WindowsOldNote) | Out-Null
}

Export-ModuleMember -Function Invoke-Stage
