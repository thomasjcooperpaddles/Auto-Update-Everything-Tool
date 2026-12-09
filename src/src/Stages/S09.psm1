# S09.psm1 - privacy settings + DNS. Privacy uses S03's plan (S04 backed up the keys):
# apply -> read back -> log before/after/undo. A setting we applied on an earlier run
# that's gone again is logged as DRIFT (usually a feature update) and put back.
# DNS: dead DNS gets fixed, otherwise the default DNS goes on; laptops are report only
# until the user answers D-02.

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $answers = Get-AutOperatorAnswers -ToolRoot $Context.ToolRoot

    # Privacy
    $plan = @()
    if ($Context.ContainsKey('PrivacyPlan') -and $null -ne $Context['PrivacyPlan']) { $plan = @($Context['PrivacyPlan']) }
    if ($plan.Count -eq 0) {
        Write-AutEvent -Stage 'S09' -Module 'Privacy' -Kind 'skipped' -Target 'privacy' -Message 'no privacy plan from S03: nothing applied' | Out-Null
    } else {
        # Carried, so S12 only reads back when we really applied (even across a restart).
        Set-AutRunCarry -Context $Context -Name 'PrivacyApplied' -Value @('yes')
        $histPath = Join-Path $Context.StateDir 'privacy_applied.json'
        $hist = Read-AutStateFile -Path $histPath
        $applied = @{}
        if ($hist.Exists -and $null -ne $hist.Data) { foreach ($p in $hist.Data.PSObject.Properties) { $applied[$p.Name] = $p.Value } }
        $restartNote = $false
        foreach ($r in $plan) {
            if (-not $r.Apply -or $r.Compliant) { continue }
            $drift = $applied.ContainsKey($r.Id)
            try {
                $res = Set-AutPrivacyEntry -Context $Context -Entry $r.Entry
            } catch {
                Write-AutEvent -Stage 'S09' -Module 'Privacy' -Kind 'failed' -Target $r.Id -Before $r.Current -Message ($r.Id + ': ' + $_.Exception.Message) | Out-Null
                continue
            }
            $kind = $(if ($res.Ok) { 'touched' } else { 'failed' })
            $msg = $r.Id + ': ' + $(if ($res.Ok) { 'set and read back' } else { 'read-back does not match (policy or Tamper Protection may override)' })
            if ($drift) { $msg = 'DRIFT: ' + $msg + ' (applied on run ' + $applied[$r.Id] + ', found reverted; re-applied)' }
            Write-AutEvent -Stage 'S09' -Module 'Privacy' -Kind $kind -Target $r.Id -Before $res.Before -After $res.After -Method ([string]$r.Entry.kind) -Revert $res.Revert -Message $msg | Out-Null
            if ($res.Ok) {
                $applied[$r.Id] = $Context.RunId
                if ((@(Get-AutPropertyNames $r.Entry) -contains 'reboot') -and $r.Entry.reboot) { $restartNote = $true }
            }
        }
        Write-AutStateFile -Path $histPath -Data $applied | Out-Null
        if ($restartNote) {
            # Deliberately not a restart reason: it's harmless until the next restart,
            # and it mustn't stop the run before updates.
            Write-AutEvent -Stage 'S09' -Module 'Privacy' -Kind 'info' -Target 'privacy' -Message 'some privacy settings (Recall) take effect after the next restart' | Out-Null
        }
    }

    # DNS
    $isLaptop = $false
    if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Identity')) { $isLaptop = [bool]$Context.Preflight.Identity.IsLaptop }
    $snap = @()
    $snapFile = Join-Path $Context.RunFolder 'snapshot\dns_before.json'
    if (Test-Path -LiteralPath $snapFile) { $snap = @([IO.File]::ReadAllText($snapFile, [Text.Encoding]::UTF8) | ConvertFrom-Json | ForEach-Object { $_ }) }
    $laptopOk = $answers.ContainsKey('D-02') -and ($answers['D-02'] -eq 'opendns_on_laptops' -or $answers['D-02'] -eq 'tool_dns_on_laptops')
    # Dead DNS / dead proxy normally get fixed in S04; here only if that step didn't run.
    if (@(Get-AutFoundationDone -Context $Context) -notcontains 'dns') { Invoke-AutDnsRepair -Context $Context -Stage 'S09' }
    $def = Get-AutDefaultDns -Config $Context.Config
    # Each adapter is its own check, so one bad adapter doesn't stop the others (or S10).
    $adapters = @(Invoke-AutCheck -Stage 'S09' -Module 'Dns' -Name 'DNS adapter list' -Context $Context -Default @() -Block { , @(Get-AutDnsAdapters) } | Where-Object { $null -ne $_ })
    foreach ($a in $adapters) {
        Invoke-AutCheck -Stage 'S09' -Module 'Dns' -Name ('DNS ' + $a.Name) -Context $Context -Block {
            # 'return' (not 'continue') in here - it ends this adapter only.
            $v = Get-AutDnsVerdict -Servers @($a.Servers) -Gateways @($a.Gateways)
            if ($v.Local) { Write-AutEvent -Stage 'S09' -Module 'Dns' -Kind 'info' -Target $a.Name -Before $a -Message $v.Reason | Out-Null; return }
            if (Test-AutAlreadyToolDns -Servers @($a.Servers) -V4 @($def.V4) -V6 @($def.V6)) { Write-AutEvent -Stage 'S09' -Module 'Dns' -Kind 'info' -Target $a.Name -Before $a -Message ('already on the default DNS (' + (@($def.V4) -join ', ') + '): nothing to change') | Out-Null; return }
            if ($isLaptop -and -not $laptopOk) { Write-AutEvent -Stage 'S09' -Module 'Dns' -Kind 'skipped' -Target $a.Name -Before $a -Message ($v.Reason + '; laptop: report only until the operator answers D-02') | Out-Null; return }
            $entries = @($snap | Where-Object { [int]$_.InterfaceIndex -eq [int]$a.Index })
            if ($entries.Count -eq 0) { Write-AutEvent -Stage 'S09' -Module 'Dns' -Kind 'skipped' -Target $a.Name -Message 'adapter not in the S04 DNS snapshot: not changed (no way back)' | Out-Null; return }
            $targets = @(Get-AutToolDnsTargets -Config $Context.Config -GlobalIPv6 $a.GlobalIPv6)
            $res = Set-AutToolDns -Context $Context -Adapter $a -Targets $targets -SnapshotEntries $entries
            $msg = $(if ($res.Ok) { 'default DNS set, read back and verified (' + ($res.Set -join ', ') + ')' } else { 'default DNS did not verify (' + (@($res.Failures) -join '; ') + '): ' + $res.Reverted })
            if ($res.Ok -and $v.DohLost -and @($targets | Where-Object { (Get-AutDohKnown) -contains $_ }).Count -eq 0) { $msg += '. NOTE: the previous public DNS supported encrypted DNS (DoH); the new one is not on Windows'' DoH list, so DNS is now unencrypted' }
            Write-AutEvent -Stage 'S09' -Module 'Dns' -Kind $(if ($res.Ok) { 'touched' } else { 'failed' }) -Target $a.Name -Before $a.Servers -After ([ordered]@{ set = $res.Set; read_back = $res.ReadBack; failures = @($res.Failures); reverted = $res.Reverted }) -Method 'Set-DnsClientServerAddress' -Revert 'Restore-AutDns from snapshot\dns_before.json' -Message $msg | Out-Null
        } | Out-Null
    }
}

Export-ModuleMember -Function Invoke-Stage
