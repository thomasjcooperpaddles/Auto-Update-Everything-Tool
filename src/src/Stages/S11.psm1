# S11.psm1 - firewall. Turns back on any Windows Firewall profile that's off, then
# moves allow rules for apps S10 updated into a new folder (S04 recorded the rules
# before). Every rule made or disabled gets logged with its own undo.

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    foreach ($m in @(Get-AutFirewallManagers -ToolRoot $Context.ToolRoot)) {
        Write-AutEvent -Stage 'S11' -Module 'Firewall' -Kind 'found' -Target $m.Name -Message ('WARNING: firewall manager present; it may re-create its own rules. ' + $m.Note) | Out-Null
    }
    # Profiles that are OFF - checked before the rule step, which bails early when no app moved.
    $chk = @{ Context = $Context; Stage = 'S11'; Module = 'Firewall' }
    Invoke-AutCheck @chk -Name 'firewall profiles' -Block {
        $plan = @(Get-AutFirewallProfilePlan -Profiles @(Get-AutFirewallProfileState) -ThirdParty @(Get-AutThirdPartyFirewalls) -Managers @(Get-AutFirewallManagers -ToolRoot $Context.ToolRoot))
        foreach ($pp in @($plan | Where-Object { $_.Action -ne 'None' })) {
            if ($pp.Action -eq 'Report') { Write-AutEvent -Stage 'S11' -Module 'Firewall' -Kind 'found' -Target ('firewall profile ' + $pp.Name) -After $pp -Message ('Windows Firewall ' + $pp.Name + ': ' + $pp.Why) | Out-Null; continue }
            $r = Enable-AutFirewallProfile -Context $Context -Name $pp.Name
            Write-AutEvent -Stage 'S11' -Module 'Firewall' -Kind $(if ($r.Ok) { 'fixed' } else { 'failed' }) -Target ('firewall profile ' + $pp.Name) -Before ([ordered]@{ enabled = $false }) -After ([ordered]@{ enabled = $r.Ok }) -Method 'Set-NetFirewallProfile -Enabled True' -Revert $r.Revert -Message ('Windows Firewall ' + $pp.Name + ' was OFF (' + $pp.Why + '): ' + $(if ($r.Ok) { 'turned on and read back' } else { 'could not turn on: ' + $r.Error })) | Out-Null
        }
        if (@($plan | Where-Object { $_.Action -ne 'None' }).Count -eq 0) { Write-AutEvent -Stage 'S11' -Module 'Firewall' -Kind 'info' -Target 'firewall profiles' -After $plan -Message 'Windows Firewall on for every profile' | Out-Null }
    }
    $changes = @()
    if ($Context.ContainsKey('AppChanges') -and $null -ne $Context['AppChanges']) { $changes = @($Context['AppChanges']) }
    if ($changes.Count -eq 0) { Write-AutEvent -Stage 'S11' -Module 'Firewall' -Kind 'info' -Target 'firewall' -Message 'no apps changed install path this run: nothing to reconcile' | Out-Null; return }
    $before = @()
    if ($Context.ContainsKey('FirewallBefore') -and $null -ne $Context['FirewallBefore']) { $before = @($Context['FirewallBefore']) }
    $after = @(Get-AutFirewallInventory)
    $planInput = New-Object System.Collections.ArrayList
    foreach ($c in $changes) {
        $pairs = New-Object System.Collections.ArrayList
        if ($c.OldLocation) {
            $prefix = ([string]$c.OldLocation).TrimEnd('\').ToLowerInvariant() + '\'
            $olds = @($before | Where-Object { $_.ProgramKey -and $_.ProgramKey.StartsWith($prefix) } | ForEach-Object { $_.Program } | Select-Object -Unique)
            foreach ($o in $olds) {
                $n = Find-AutNewPath -OldPath $o -OldLocation $c.OldLocation -NewLocation $c.NewLocation
                if ($null -ne $n -and $n -ne $o) { [void]$pairs.Add([pscustomobject]@{ Old = $o; New = $n }) }
            }
        }
        [void]$planInput.Add([pscustomobject]@{ Id = $c.Id; IsNew = [bool]$c.IsNew; Pairs = $pairs.ToArray() })
    }
    $plan = @(Get-AutFirewallPlan -Changes $planInput.ToArray() -Before $before -After $after)
    if ($plan.Count -eq 0) { Write-AutEvent -Stage 'S11' -Module 'Firewall' -Kind 'info' -Target 'firewall' -Message ('' + $changes.Count + ' changed app(s); no rule changes needed (case D)') | Out-Null; return }
    foreach ($a in $plan) {
        $r = Invoke-AutFirewallAction -Context $Context -Action $a
        Write-AutEvent -Stage 'S11' -Module 'Firewall' -Kind $(if ($r.Ok) { 'touched' } else { 'failed' }) -Target $a.Program -Before $a.FromRule -After $a -Method ($a.Action + ' (case ' + $a.Case + ')') -Revert $r.Revert -Message ($a.Why + $(if ($r.Ok) { '' } else { ': ' + $r.Error })) | Out-Null
    }
}

Export-ModuleMember -Function Invoke-Stage
