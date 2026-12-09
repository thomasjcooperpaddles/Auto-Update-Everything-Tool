# S08.psm1 - advanced repair. Runs only the Fix Plan entries that passed every
# guardrail in S03, bottom-up, one at a time: fix -> verify -> undo if it failed ->
# record on the stick. Two failures trip the kill switch. Then the Driver Store
# cleanup (counted first), and the network reset last since it needs a restart.

Set-StrictMode -Version 2.0

# The per-entry logic lives in Repair.psm1 because S04's time/DNS step uses it too.

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $rules = @{}
    foreach ($r in @((Import-AutRules -ToolRoot $Context.ToolRoot).Rules)) { $rules[$r.id] = $r }
    # Failures in S04's time/DNS step count toward the same kill switch.
    $failures = [int]$(if ($Context.ContainsKey('RepairFailures') -and $null -ne $Context['RepairFailures']) { $Context['RepairFailures'] } else { 0 })
    $done = @(Get-AutFoundationDone -Context $Context)
    # Hosts lines blocking Microsoft's update hosts - normally S04 handles this.
    if ($done -notcontains 'hosts') { Invoke-AutHostsRepair -Context $Context -Stage 'S08' }
    $limit = [int]$Context.Config.kill_switch_failures
    if (-not $Context.ContainsKey('RepairFailedLayers') -or $null -eq $Context['RepairFailedLayers']) { $Context['RepairFailedLayers'] = New-Object System.Collections.ArrayList }
    foreach ($e in @($Context.FixPlan | Where-Object { $_.WillRun })) {
        if ($done -contains ([string]$e.RuleId + '|' + [string]$e.Instance)) { continue }   # already done in S04
        if (Test-AutKillSwitch -Failures $failures -Limit $limit) {
            Write-AutEvent -Stage 'S08' -Module 'Repair' -Kind 'skipped' -Target $e.Instance -RuleId $e.RuleId -Message ('kill switch: ' + $failures + ' failed fix(es) this run; all repair stopped') | Out-Null
            continue
        }
        $rule = $rules[$e.RuleId]
        if ($null -eq $rule) { continue }
        # A fixer or verifier that throws counts as one failed fix.
        $res = Invoke-AutFixPlanEntry -Context $Context -Entry $e -Rule $rule -Stage 'S08'
        if ($res -eq 'failed') { $failures++ }
    }
    $Context['RepairFailures'] = $failures
    # If a repair failed in OS integrity or storage, updates don't run at all.
    if (@($Context['RepairFailedLayers'] | Where-Object { $_ -eq 'os_integrity' -or $_ -eq 'storage' }).Count -gt 0) {
        $Context.Aborted = $true
        $Context.AbortReason = 'a repair in OS integrity/storage failed: updates and cleanup are not run (guardrail 7)'
        Write-AutEvent -Stage 'S08' -Module 'Repair' -Kind 'skipped' -Target 'later write stages' -Message $Context.AbortReason | Out-Null
        return
    }

    # Driver Store cleanup: count first, then delete without /force.
    $in = Get-AutDriverStoreInputs
    $plan = Get-AutDriverStoreDeletions -Packages @($in.Packages) -InUse @($in.InUse) -Bound @($in.Bound)
    Write-AutEvent -Stage 'S08' -Module 'DriverStore' -Kind 'found' -Target 'Driver Store' -After ([ordered]@{ delete = @($plan.Delete); keep = @($plan.Keep).Count }) -Message ('dry-run count: ' + @($plan.Delete).Count + ' old package(s) to delete, ' + @($plan.Keep).Count + ' kept (every package is in the S04 driver export)') | Out-Null
    foreach ($d in $plan.Delete) {
        $r = Remove-AutDriverPackage -Context $Context -Driver $d.Driver
        Write-AutEvent -Stage 'S08' -Module 'DriverStore' -Kind $(if ($r.Ok) { 'touched' } else { 'skipped' }) -Target $d.Driver -Before $d -ExitCode $r.ExitCode -Evidence $r.Evidence -Revert 'pnputil /add-driver <S04 export>\<folder>\*.inf /install' -Message ($(if ($r.Ok) { 'deleted' } else { 'Windows refused (in use or protected): kept' })) | Out-Null
    }

    # Network reset: LAST (needs a restart), and only if the DNS flush didn't bring the internet back.
    if ($Context.ContainsKey('NetStillOffline') -and $Context['NetStillOffline']) {
        $rid = [string]$Context['NetStillOffline']
        if (Test-AutKillSwitch -Failures $failures -Limit $limit) {
            Write-AutEvent -Stage 'S08' -Module 'Repair' -Kind 'skipped' -Target 'winsock reset' -RuleId $rid -Message ('kill switch: ' + $failures + ' failed fix(es) this run; network reset not tried') | Out-Null
            return
        }
        # If S03 already knows WHY we're offline (dead DNS / dead proxy, fixed in S09),
        # a winsock reset can't help and just costs a restart.
        $known = @()
        if ($null -ne $Context.Security -and $null -ne $Context.Security.Tamper) {
            $t = $Context.Security.Tamper
            if ($t.Contains('DnsDead')) { $known += @($t['DnsDead'] | ForEach-Object { 'dead DNS on ' + $_.Adapter }) }
            if ($t.Contains('ProxyDead')) { $known += @($t['ProxyDead'] | ForEach-Object { 'dead ' + $_.Target + ' proxy' }) }
        }
        if ($known.Count -gt 0) {
            Write-AutEvent -Stage 'S08' -Module 'Repair' -Kind 'skipped' -Target 'winsock reset' -RuleId $rid -After $known -Message ('still offline after the DNS flush, but the cause is known (' + ($known -join '; ') + '): S09 repairs it; winsock reset not needed') | Out-Null
            return
        }
        $safe = Test-AutNetworkResetSafe -Adapters @(Get-AutNetworkResetInputs)
        if (-not $safe.Safe) {
            Write-AutEvent -Stage 'S08' -Module 'Repair' -Kind 'skipped' -Target 'winsock reset' -RuleId $rid -After @($safe.Reasons) -Message ('still offline after the DNS flush; network reset NOT run (report only): ' + (@($safe.Reasons) -join '; ')) | Out-Null
            return
        }
        $w = Invoke-AutWinsockReset -Context $Context
        if ($w.Ok) {
            if (-not $Context.ContainsKey('RebootReasons') -or $null -eq $Context['RebootReasons']) { $Context['RebootReasons'] = New-Object System.Collections.ArrayList }
            [void]$Context['RebootReasons'].Add('winsock reset (no internet after a DNS flush)')
            Add-AutFixHistory -StateDir $Context.StateDir -RunId $Context.RunId -RuleId $rid -Instance 'winsock' -Result 'pending_restart'
        } else { $failures++ }
        Write-AutEvent -Stage 'S08' -Module 'Repair' -Kind $(if ($w.Ok) { 'touched' } else { 'failed' }) -Target 'winsock reset' -RuleId $rid -Method 'netsh winsock reset' -Evidence $w.Evidence -Revert 'no command-level undo: use the restore point created in S04' -Message ($w.Detail + $(if ($w.Ok) { '; takes effect after the restart, S12 re-checks the internet' } else { '' })) | Out-Null
    }
}

Export-ModuleMember -Function Invoke-Stage
