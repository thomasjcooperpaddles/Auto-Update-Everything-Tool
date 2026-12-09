# S15.psm1 - finalize, always runs.
#   - stopped for a restart: arm the resume (task + resume.json) and say RESTART -
#     never "shut down", Fast Startup doesn't finish updates. Run-only settings stay.
#   - run done: put run-only settings back, remove the resume task and
#     C:\ProgramData\AutoUpdateTool, mark resume.json complete.
#   - then the decision queue (unanswered ones stay on the stick), summary, lock.
# In -Audit the only writes are stick files.

Set-StrictMode -Version 2.0

function Get-AutCtx { param([hashtable]$C, [string]$K, $D = $null) if ($C.ContainsKey($K) -and $null -ne $C[$K]) { return $C[$K] } return $D }

function Restore-AutRunOnlySettings {
    param([hashtable]$Context)
    foreach ($s in @(Get-AutCtx $Context 'RunOnlySettings' @())) {
        try {
            $what = $null
            switch ([string]$s.kind) {
                'RestoreFrequency' { $what = Restore-AutRestoreFrequency -Context $Context -Data $s.data }
                default {
                    $fn = 'Restore-AutRunOnly' + [string]$s.kind
                    if ($null -ne (Get-Command -Name $fn -ErrorAction SilentlyContinue)) { $what = & $fn -Context $Context -Data $s.data }   # presence test
                    else { $what = 'no restorer for ' + $s.kind }
                }
            }
            Write-AutEvent -Stage 'S15' -Module 'Finalize' -Kind 'touched' -Target ([string]$s.kind) -Before $s.data -Message ('run-only setting restored: ' + $what) | Out-Null
        } catch {
            Write-AutEvent -Stage 'S15' -Module 'Finalize' -Kind 'failed' -Target ([string]$s.kind) -Before $s.data -Message ('could not restore: ' + $_.Exception.Message) | Out-Null
        }
    }
}

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $auto = ($Context.Mode -eq 'Auto')
    $hasState = -not [string]::IsNullOrEmpty((Get-AutCtx $Context 'StateDir' ''))

    if ($auto -and $hasState) {
        if ([bool](Get-AutCtx $Context 'StopForRestart' $false)) {
            $r = Register-AutResume -Context $Context -NextStage ([string]$Context.NextStage)
            Write-AutEvent -Stage 'S15' -Module 'Resume' -Kind $(if ($r.Ok) { 'touched' } else { 'failed' }) -Target 'AutoUpdateTool-Resume' -Revert 'Unregister-ScheduledTask AutoUpdateTool-Resume' -Message ($r.Reason) | Out-Null
            Write-Host ''
            Write-Host ('Restart required: ' + (@($Context.RebootReasons) -join '; '))
            if ($r.Ok) { Write-Host 'Use Start > Power > RESTART (not Shut down). The run continues after you sign in, with the stick inserted.' }
            else { Write-Host ('The automatic resume could not be armed (' + $r.Reason + '). Restart, then run the tool again with -Auto.') }
        } elseif ([string](Get-AutCtx $Context 'ResumeAction' '') -eq 'Wait') {
            Write-Host 'Not resumed: the computer has not restarted since the run asked for it. Use Restart (not Shut down).'
        } elseif ([bool](Get-AutCtx $Context 'Refused' $false) -or [bool](Get-AutCtx $Context 'WriteBlocked' $false)) {
            # Refused at a gate (say a resumed run on battery): the run ISN'T done, so a
            # pending resume stays armed.
            Write-AutEvent -Stage 'S15' -Module 'Resume' -Kind 'info' -Target 'resume' -Message 'run refused at a gate: any pending resume stays armed; run-only settings unchanged' | Out-Null
        } else {
            # Done (or aborted / report-only / orphan / gave up) - tidy up.
            Restore-AutRunOnlySettings -Context $Context
            $removed = @(Unregister-AutResume -Context $Context)
            if ($removed.Count -gt 0) { Write-AutEvent -Stage 'S15' -Module 'Resume' -Kind 'touched' -Target 'resume' -After $removed -Message ('removed: ' + ($removed -join ', ')) | Out-Null }
            if (@(Get-AutCtx $Context 'RebootReasons' @()).Count -gt 0) {
                Write-Host ''
                Write-Host ('Restart recommended: ' + (@($Context.RebootReasons) -join '; ') + '. Use Restart (not Shut down).')
            }
        }
    }

    # Decision queue
    if ($hasState) {
        $old = @(Read-AutPendingDecisions -StateDir $Context.StateDir)
        $new = @(Get-AutCtx $Context 'DecisionQueue' @())
        $all = New-Object System.Collections.ArrayList
        $seen = @{}
        foreach ($x in @($old) + @($new)) { if ($null -ne $x -and -not $seen.ContainsKey([string]$x.id)) { $seen[[string]$x.id] = $true; [void]$all.Add($x) } }
        $nonInteractive = -not [Environment]::UserInteractive -or [bool](Get-AutCtx $Context 'StopForRestart' $false)
        $q = Show-AutDecisionQueue -Context $Context -Items @($all.ToArray()) -NonInteractive:$nonInteractive
        foreach ($a in $q.Answered) {
            if ([string]$a.Item.id -like 'winbindex:*' -and $a.Answer -eq 'Trust') {
                $tp = Join-Path $Context.StateDir 'trusted.json'
                $t = Read-AutStateFile -Path $tp
                $list = New-Object System.Collections.ArrayList
                if ($t.Exists -and -not $t.Corrupt) { foreach ($h in @($t.Data)) { [void]$list.Add($h) } }
                [void]$list.Add(([string]$a.Item.id).Substring(10))
                Write-AutStateFile -Path $tp -Data @($list.ToArray()) | Out-Null
            }
        }
        Save-AutPendingDecisions -StateDir $Context.StateDir -Items @($q.Pending)
        if (@($q.Pending).Count -gt 0) { Write-AutEvent -Stage 'S15' -Module 'Queue' -Kind 'info' -Target 'queue.json' -Message ('' + @($q.Pending).Count + ' decision(s) left for the next run') | Out-Null }
    }

    $lock = Get-AutCtx $Context 'LockFile'
    if ($null -ne $lock -and (Test-Path -LiteralPath $lock)) {
        Remove-Item -LiteralPath $lock
        Write-AutEvent -Stage 'S15' -Module 'Guard' -Kind 'touched' -Target $lock -Before 'present' -After 'removed' -Message 'single-instance lock released' | Out-Null
    }
    Write-AutEvent -Stage 'S15' -Module 'Report' -Kind 'info' -Target 'summary.json' -ExitCode $Context.ExitCode -Message ('finalizing: exit ' + $Context.ExitCode + ' ' + $Context.ExitMeaning) | Out-Null
    $summary = New-AutSummary -RunFolder $Context.RunFolder -RunId $Context.RunId -Mode $Context.Mode -ExitCode $Context.ExitCode -ExitMeaning $Context.ExitMeaning
    # Before/after numbers, verify verdict, cleanup results.
    if ($Context.ContainsKey('MeasurementsAfter') -and $null -ne $Context['MeasurementsAfter'] -and $null -ne (Get-Command -Name Get-AutMeasurementDeltas -ErrorAction SilentlyContinue)) {   # presence test
        $summary['measurements'] = [ordered]@{ before = $Context.MeasurementsBefore; after = $Context['MeasurementsAfter']; delta = (Get-AutMeasurementDeltas -Before $Context.MeasurementsBefore -After $Context['MeasurementsAfter']) }
    }
    if ($Context.ContainsKey('Verify') -and $null -ne $Context['Verify']) { $summary['verify'] = $Context['Verify'].Verdict }
    if ($Context.ContainsKey('CleanupGate') -and $null -ne $Context['CleanupGate']) { $summary['cleanup_gate'] = [ordered]@{ allowed = $Context['CleanupGate'].Allowed; reasons = @($Context['CleanupGate'].Reasons); windows_old = $Context['CleanupGate'].WindowsOldNote } }
    if ($Context.ContainsKey('CleanupResult') -and $null -ne $Context['CleanupResult']) { $summary['cleanup'] = $Context['CleanupResult'] }
    # Checks and stages that failed and got skipped while the run carried on.
    $cf = @(); if ($Context.ContainsKey('CheckFailures') -and $null -ne $Context['CheckFailures']) { $cf = @($Context['CheckFailures']) }
    $sf = @(); if ($Context.ContainsKey('StageFailures') -and $null -ne $Context['StageFailures']) { $sf = @($Context['StageFailures']) }
    $summary['check_failures'] = $cf
    $summary['stage_failures'] = $sf
    Write-AutSummary -RunFolder $Context.RunFolder -Summary $summary | Out-Null
}

Export-ModuleMember -Function Invoke-Stage
