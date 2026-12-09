# Firewall.psm1 - fixes up firewall rules after app updates ("open if new, blocked if
# already blocked"), and turns a switched-off Windows Firewall back on.
#   - inventory in bulk: rules + application filters (+ port filters) from
#     ActiveStore, joined in memory on InstanceID (~3 s for 1,546 rules).
#   - block always beats allow, so a block gets DISABLED (never deleted - it can come
#     back) and an allow added. Program rules need full paths, no wildcards.
#   - netsh advfirewall import swaps the WHOLE policy, so undo is per rule instead.
#   - our rules: name prefix "AutoUpdateTool-", group "AutoUpdateTool".
#   - inbound is only ever copied from the old path; a new inbound allow is never made.

Set-StrictMode -Version 2.0

$script:Group = 'AutoUpdateTool'
$script:Prefix = 'AutoUpdateTool-'

function ConvertTo-AutProgramKey {
    param([string]$Program)
    if ([string]::IsNullOrEmpty($Program) -or $Program -eq 'Any' -or $Program -eq 'System') { return $null }
    return ([Environment]::ExpandEnvironmentVariables($Program)).ToLowerInvariant()
}

function Get-AutFirewallInventory {
    # One row per rule with its program and ports.
    $ErrorActionPreference = 'Stop'
    $rules = @(Get-NetFirewallRule -PolicyStore ActiveStore)
    $app = @{}; foreach ($f in @(Get-NetFirewallApplicationFilter -PolicyStore ActiveStore)) { $app[[string]$f.InstanceID] = [string]$f.Program }
    # Port filters need admin ("Access is denied" otherwise); rules and program
    # filters don't. Without admin it still works, just with PortsKnown = $false.
    $port = @{}; $portsKnown = $true
    try { foreach ($f in @(Get-NetFirewallPortFilter -PolicyStore ActiveStore)) { $port[[string]$f.InstanceID] = $f } } catch { $portsKnown = $false }
    $out = New-Object System.Collections.ArrayList
    foreach ($r in $rules) {
        $id = [string]$r.InstanceID
        $prog = $null; if ($app.ContainsKey($id)) { $prog = $app[$id] }
        $pf = $null; if ($port.ContainsKey($id)) { $pf = $port[$id] }
        [void]$out.Add([pscustomobject]@{
            Name = [string]$r.Name; DisplayName = [string]$r.DisplayName; Direction = [string]$r.Direction; Action = [string]$r.Action
            Enabled = ([string]$r.Enabled -eq 'True'); Profile = [string]$r.Profile; Group = [string]$r.Group
            Program = $prog; ProgramKey = (ConvertTo-AutProgramKey -Program $prog)
            Protocol = $(if ($pf) { [string]$pf.Protocol } else { 'Any' }); LocalPort = $(if ($pf) { @($pf.LocalPort | ForEach-Object { [string]$_ }) } else { @('Any') }); RemotePort = $(if ($pf) { @($pf.RemotePort | ForEach-Object { [string]$_ }) } else { @('Any') })
            Source = [string]$r.PolicyStoreSourceType; PortsKnown = $portsKnown
        })
    }
    return $out.ToArray()
}

function Find-AutNewPath {
    # Finds the old exe in the app's new install folder by file name (versioned folders
    # change, file names don't). Finder is a scriptblock so tests can fake it.
    param([Parameter(Mandatory = $true)][string]$OldPath, [string]$OldLocation, [string]$NewLocation, [scriptblock]$Finder = { param($root, $name) @(Get-ChildItem -LiteralPath $root -Recurse -File -Filter $name -ErrorAction SilentlyContinue | Select-Object -First 1 | ForEach-Object { $_.FullName }) })   # presence test (missing folder = no match)
    if ([string]::IsNullOrEmpty($NewLocation)) { return $null }
    $name = [IO.Path]::GetFileName($OldPath)
    $hit = @(& $Finder $NewLocation $name)
    if ($hit.Count -gt 0) { return [string]$hit[0] }
    return $null
}

function Get-AutFirewallPlan {
    # Pure. Cases A-D. Changes = @( { Id; IsNew; Pairs = @( { Old; New } ) } ) with full
    # exe paths; Before = S04's record, After = now.
    param([object[]]$Changes = @(), [object[]]$Before = @(), [object[]]$After = @())
    $acts = New-Object System.Collections.ArrayList
    foreach ($c in $Changes) {
        foreach ($p in @($c.Pairs)) {
            $newKey = ConvertTo-AutProgramKey -Program $p.New
            if ($null -eq $newKey) { continue }
            $newRules = @($After | Where-Object { $_.ProgramKey -eq $newKey -and $_.Enabled })
            $newBlocks = @($newRules | Where-Object { $_.Action -eq 'Block' })
            if ($c.IsNew -or [string]::IsNullOrEmpty($p.Old)) {
                # Case C: brand-new app with a block -> outbound allow only.
                foreach ($b in @($newBlocks | Where-Object { $_.Direction -eq 'Outbound' })) {
                    [void]$acts.Add([pscustomobject]@{ Case = 'C'; Action = 'Disable'; App = $c.Id; Program = $p.New; FromRule = $b.Name; Direction = 'Outbound'; Profile = $b.Profile; Protocol = $b.Protocol; LocalPort = $b.LocalPort; RemotePort = $b.RemotePort; Why = 'new app: outbound block disabled ("open if new")' })
                    [void]$acts.Add([pscustomobject]@{ Case = 'C'; Action = 'CreateAllow'; App = $c.Id; Program = $p.New; FromRule = $b.Name; Direction = 'Outbound'; Profile = $b.Profile; Protocol = 'Any'; LocalPort = @('Any'); RemotePort = @('Any'); Why = 'new app: outbound allow' })
                }
                continue
            }
            $oldKey = ConvertTo-AutProgramKey -Program $p.Old
            $oldRules = @($Before | Where-Object { $_.ProgramKey -eq $oldKey -and $_.Enabled })
            $oldBlocks = @($oldRules | Where-Object { $_.Action -eq 'Block' })
            $oldAllows = @($oldRules | Where-Object { $_.Action -eq 'Allow' })
            if ($oldBlocks.Count -gt 0) {
                # Case B: the user blocked the old path -> keep that.
                foreach ($ob in $oldBlocks) {
                    $already = @($newBlocks | Where-Object { $_.Direction -eq $ob.Direction }).Count -gt 0
                    if (-not $already) { [void]$acts.Add([pscustomobject]@{ Case = 'B'; Action = 'CreateBlock'; App = $c.Id; Program = $p.New; FromRule = $ob.Name; Direction = $ob.Direction; Profile = $ob.Profile; Protocol = $ob.Protocol; LocalPort = $ob.LocalPort; RemotePort = $ob.RemotePort; Why = 'old path was blocked: block mirrored to the new path' }) }
                }
                continue
            }
            if ($newBlocks.Count -gt 0) {
                # Case A: the block showed up with the new versioned path.
                foreach ($nb in $newBlocks) {
                    $mirror = @($oldAllows | Where-Object { $_.Direction -eq $nb.Direction })
                    if ($mirror.Count -gt 0) {
                        [void]$acts.Add([pscustomobject]@{ Case = 'A'; Action = 'Disable'; App = $c.Id; Program = $p.New; FromRule = $nb.Name; Direction = $nb.Direction; Profile = $nb.Profile; Protocol = $nb.Protocol; LocalPort = $nb.LocalPort; RemotePort = $nb.RemotePort; Why = 'block appeared on the new versioned path; old path was allowed' })
                        foreach ($m in $mirror) {
                            # An allow with unreadable ports would get copied WIDER - never.
                            if ((@(Get-AutPropertyNames $m) -contains 'PortsKnown') -and -not [bool]$m.PortsKnown) { continue }
                            [void]$acts.Add([pscustomobject]@{ Case = 'A'; Action = 'CreateAllow'; App = $c.Id; Program = $p.New; FromRule = $m.Name; Direction = $m.Direction; Profile = $m.Profile; Protocol = $m.Protocol; LocalPort = $m.LocalPort; RemotePort = $m.RemotePort; Why = 'old allow mirrored to the new path' })
                        }
                    } elseif ($nb.Direction -eq 'Outbound') {
                        # Old path had no rule: outbound only, never a new inbound allow.
                        [void]$acts.Add([pscustomobject]@{ Case = 'A'; Action = 'Disable'; App = $c.Id; Program = $p.New; FromRule = $nb.Name; Direction = 'Outbound'; Profile = $nb.Profile; Protocol = $nb.Protocol; LocalPort = $nb.LocalPort; RemotePort = $nb.RemotePort; Why = 'outbound block on the new path; old path had no rule' })
                        [void]$acts.Add([pscustomobject]@{ Case = 'A'; Action = 'CreateAllow'; App = $c.Id; Program = $p.New; FromRule = $nb.Name; Direction = 'Outbound'; Profile = $nb.Profile; Protocol = 'Any'; LocalPort = @('Any'); RemotePort = @('Any'); Why = 'outbound allow for the new path' })
                    }
                }
            }
            # Case D: no rules for either path -> nothing to do.
        }
    }
    return $acts.ToArray()
}

function Invoke-AutFirewallAction {
    # Applies ONE plan action.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$Action)
    Assert-AutWriteAllowed -Context $Context -What ('firewall ' + $Action.Action + ' for ' + $Action.Program)
    $ErrorActionPreference = 'Stop'
    try {
        if ($Action.Action -eq 'Disable') {
            Disable-NetFirewallRule -Name $Action.FromRule
            return [pscustomobject]@{ Ok = $true; RuleName = $Action.FromRule; Revert = ('Enable-NetFirewallRule -Name ' + $Action.FromRule); Error = $null }
        }
        $name = $script:Prefix + [guid]::NewGuid().ToString()
        $p = @{ Name = $name; DisplayName = ('AutoUpdateTool ' + $Action.Action.Replace('Create', '') + ' ' + [IO.Path]::GetFileName($Action.Program)); Group = $script:Group; Program = $Action.Program; Direction = $Action.Direction; Action = $(if ($Action.Action -eq 'CreateAllow') { 'Allow' } else { 'Block' }); Enabled = 'True' }
        if ($Action.Profile -and $Action.Profile -ne 'Any') { $p.Profile = $Action.Profile }
        if ($Action.Protocol -and $Action.Protocol -ne 'Any') {
            $p.Protocol = $Action.Protocol
            if (@($Action.LocalPort) -notcontains 'Any') { $p.LocalPort = @($Action.LocalPort) }
            if (@($Action.RemotePort) -notcontains 'Any') { $p.RemotePort = @($Action.RemotePort) }
        }
        New-NetFirewallRule @p | Out-Null
        return [pscustomobject]@{ Ok = $true; RuleName = $name; Revert = ('Remove-NetFirewallRule -Name ' + $name); Error = $null }
    } catch {
        return [pscustomobject]@{ Ok = $false; RuleName = $null; Revert = $null; Error = $_.Exception.Message }
    }
}

function Get-AutFirewallManagers {
    # Third-party firewall managers (just a warning in the report).
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $ErrorActionPreference = 'Stop'
    $cfg = [IO.File]::ReadAllText((Join-Path $ToolRoot 'config\firewall-managers.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
    $procs = @(Get-Process | ForEach-Object { ([string]$_.ProcessName + '.exe').ToLowerInvariant() })
    $svcs = @(Get-Service | ForEach-Object { ([string]$_.Name).ToLowerInvariant() })
    $found = New-Object System.Collections.ArrayList
    foreach ($m in @($cfg.managers)) {
        $hit = (@($m.processes | Where-Object { $procs -contains ([string]$_).ToLowerInvariant() }).Count -gt 0) -or (@($m.services | Where-Object { $svcs -contains ([string]$_).ToLowerInvariant() }).Count -gt 0)
        if ($hit) { [void]$found.Add([pscustomobject]@{ Name = [string]$m.name; Note = [string]$m.note }) }
    }
    return $found.ToArray()
}

# Profile state. A messed-up VM with Windows Firewall OFF on every profile got no
# event at all - we only looked at rules. Now OFF is reported in S03 and switched back
# on in S11, unless Group Policy set it or another firewall is registered in Security
# Center. Turning it ON is the safe direction; the undo is logged per profile.
function Get-AutFirewallProfileState {
    # Read only. PolicyEnabled = $null (no Group Policy value) or the policy's 0/1.
    # Reads the SharedAccess FirewallPolicy key (~40 ms) - the cold Get-NetFirewallProfile
    # took 10-14 s a run on the VM (55 s once). The cmdlet is the fallback.
    $ErrorActionPreference = 'Stop'
    $map = [ordered]@{ Domain = 'DomainProfile'; Private = 'StandardProfile'; Public = 'PublicProfile' }
    $local = @{}
    foreach ($n in $map.Keys) {
        $k = 'HKLM:\SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\' + $map[$n]
        $v = $null
        if (Test-Path -LiteralPath $k) { $v = (Get-Item -LiteralPath $k).GetValue('EnableFirewall') }
        if ($null -eq $v) { $local = $null; break }
        $local[$n] = ([int]$v -ne 0)
    }
    if ($null -eq $local) { $local = @{}; foreach ($p in @(Get-NetFirewallProfile)) { $local[[string]$p.Name] = ([string]$p.Enabled -eq 'True') } }
    $out = New-Object System.Collections.ArrayList
    foreach ($n in $map.Keys) {
        if (-not $local.ContainsKey($n)) { continue }
        $pol = $null
        $k = 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsFirewall\' + $map[$n]
        if (Test-Path -LiteralPath $k) { $v = (Get-Item -LiteralPath $k).GetValue('EnableFirewall'); if ($null -ne $v) { $pol = [int]$v } }
        [void]$out.Add([pscustomobject]@{ Name = [string]$n; Enabled = (Get-AutFirewallEffectiveEnabled -Local ([bool]$local[$n]) -Policy $pol); PolicyEnabled = $pol })
    }
    return $out.ToArray()
}

function Get-AutFirewallEffectiveEnabled {
    # Pure. Group Policy wins over the local setting (the local value alone isn't
    # what's actually in force).
    param([bool]$Local, $Policy = $null)
    if ($null -ne $Policy) { return ([int]$Policy -ne 0) }
    return $Local
}

function Get-AutThirdPartyFirewalls {
    # Read only. Other firewalls in Security Center. @() where there's no Security
    # Center (Server).
    try { $fp = @(Get-CimInstance -Namespace 'root\SecurityCenter2' -ClassName FirewallProduct -ErrorAction Stop) } catch { return @() }
    return @($fp | Where-Object { [string]$_.displayName -notmatch '(?i)^Windows (Defender )?Firewall' } | ForEach-Object { [string]$_.displayName })
}

function Get-AutFirewallProfilePlan {
    # Pure. Enable / Report / None per profile.
    param([object[]]$Profiles = @(), [string[]]$ThirdParty = @(), [object[]]$Managers = @())
    $out = New-Object System.Collections.ArrayList
    foreach ($p in $Profiles) {
        if ($p.Enabled) { [void]$out.Add([pscustomobject]@{ Name = $p.Name; Action = 'None'; Why = 'on' }); continue }
        if ($null -ne $p.PolicyEnabled -and [int]$p.PolicyEnabled -eq 0) { [void]$out.Add([pscustomobject]@{ Name = $p.Name; Action = 'Report'; Why = 'OFF by Group Policy (EnableFirewall=0): the tool does not override policy' }); continue }
        if (@($ThirdParty).Count -gt 0) { [void]$out.Add([pscustomobject]@{ Name = $p.Name; Action = 'Report'; Why = ('OFF, and another firewall is registered in Security Center (' + (@($ThirdParty) -join ', ') + '): left to it') }); continue }
        if (@($Managers).Count -gt 0) { [void]$out.Add([pscustomobject]@{ Name = $p.Name; Action = 'Report'; Why = ('OFF, and a firewall manager is running (' + (@($Managers | ForEach-Object { $_.Name }) -join ', ') + '): left to it') }); continue }
        [void]$out.Add([pscustomobject]@{ Name = $p.Name; Action = 'Enable'; Why = 'OFF with no policy and no other firewall: the machine has no firewall on this profile' })
    }
    return $out.ToArray()
}

function Enable-AutFirewallProfile {
    # Turns one profile on and reads it back.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Name)
    Assert-AutWriteAllowed -Context $Context -What ('turn on Windows Firewall profile ' + $Name)
    try {
        Set-NetFirewallProfile -Name $Name -Enabled True -ErrorAction Stop
        $now = [string](Get-NetFirewallProfile -Name $Name -ErrorAction Stop).Enabled
        return [pscustomobject]@{ Ok = ($now -eq 'True'); Revert = ('Set-NetFirewallProfile -Name ' + $Name + ' -Enabled False'); Error = $(if ($now -ne 'True') { 'read back Enabled=' + $now } else { $null }) }
    } catch { return [pscustomobject]@{ Ok = $false; Revert = $null; Error = $_.Exception.Message } }
}

Export-ModuleMember -Function ConvertTo-AutProgramKey, Get-AutFirewallInventory, Find-AutNewPath, Get-AutFirewallPlan, Invoke-AutFirewallAction, Get-AutFirewallManagers, Get-AutFirewallProfileState, Get-AutFirewallEffectiveEnabled, Get-AutThirdPartyFirewalls, Get-AutFirewallProfilePlan, Enable-AutFirewallProfile
