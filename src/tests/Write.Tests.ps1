# P2 snapshot / P5 firewall / P6 resume tests. Pure logic + write guards.
# NO test performs a write to the machine (every write function is called
# only in Audit mode, where it must refuse before doing anything).
foreach ($fm in 'Snapshot', 'Firewall', 'Resume', 'Tamper', 'Persistence') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }

# --- P2 restore point verification (A2.x logic) -------------------------------------------
$now = [datetime]'2026-11-26T08:00:00Z'
$pts = @([pscustomobject]@{ Sequence = 40; Description = 'Windows Update'; Created = $now.AddDays(-2) })
Invoke-AutTest 'P2 verify: new point with our description, recent, higher sequence -> verified' {
    $p = $pts + @([pscustomobject]@{ Sequence = 41; Description = 'AutoUpdateTool r1'; Created = $now.AddMinutes(-1) })
    Assert-True (Test-AutRestorePointVerified -Points $p -Description 'AutoUpdateTool r1' -PreviousMax 40 -NowUtc $now).Verified
}
Invoke-AutTest 'P2 verify: frequency-blocked call (old point returned) is NOT verified' {
    $r = Test-AutRestorePointVerified -Points $pts -Description 'AutoUpdateTool r1' -PreviousMax 40 -NowUtc $now
    Assert-True (-not $r.Verified) 'blocked call verified'
    $p2 = @([pscustomobject]@{ Sequence = 40; Description = 'AutoUpdateTool r1'; Created = $now.AddMinutes(-1) })
    Assert-True (-not (Test-AutRestorePointVerified -Points $p2 -Description 'AutoUpdateTool r1' -PreviousMax 40 -NowUtc $now).Verified) 'same sequence accepted'
}
Invoke-AutTest 'P2 verify: our point but older than 5 min -> NOT verified' {
    $p = @([pscustomobject]@{ Sequence = 41; Description = 'AutoUpdateTool r1'; Created = $now.AddMinutes(-9) })
    Assert-True (-not (Test-AutRestorePointVerified -Points $p -Description 'AutoUpdateTool r1' -PreviousMax 40 -NowUtc $now).Verified)
}
Invoke-AutTest 'P2 DNS mode: NameServer (static) wins over DhcpNameServer' {
    Assert-Equal 'Static' (ConvertTo-AutDnsMode -NameServer '1.1.1.1,8.8.8.8' -DhcpNameServer '192.168.2.3').Mode
    $d = ConvertTo-AutDnsMode -NameServer '' -DhcpNameServer '192.168.2.3 192.168.2.1'
    Assert-Equal 'DHCP' $d.Mode; Assert-Equal 2 @($d.Servers).Count
}
Invoke-AutTest 'P2 live: restore policy and frequency read (read-only)' {
    $p = Get-AutSystemRestorePolicy; Assert-True ($p.DisableSR -is [bool]) 'policy read'
    $f = Get-AutFrequencyValue; Assert-True ($f.Existed -is [bool]) 'frequency read'
}
Invoke-AutTest 'P2 live: DNS snapshot reads adapters (read-only)' {
    Assert-True (@(Get-AutDnsSnapshot).Count -ge 0) 'dns snapshot'
}
Invoke-AutTest 'P2 run-only settings: first recorded value wins (true before-state)' {
    $c = @{}
    Add-AutRunOnlySetting -Context $c -Kind 'RestoreFrequency' -Data @{ existed = $false }
    Add-AutRunOnlySetting -Context $c -Kind 'RestoreFrequency' -Data @{ existed = $true; value = 0 }
    Assert-Equal 1 $c.RunOnlySettings.Count; Assert-True (-not $c.RunOnlySettings[0].data.existed) 'overwritten'
}

# --- P5 firewall cases A-D (scope 7.1) ---------------------------------------------------------
function New-AutTestRuleRec($Name, $Prog, $Dir, $Act) { [pscustomobject]@{ Name = $Name; DisplayName = $Name; Direction = $Dir; Action = $Act; Enabled = $true; Profile = 'Any'; Group = ''; Program = $Prog; ProgramKey = (ConvertTo-AutProgramKey -Program $Prog); Protocol = 'TCP'; LocalPort = @('Any'); RemotePort = @('443'); Source = 'Local' } }
$old = 'C:\Program Files (x86)\Microsoft\EdgeWebView\Application\131.0.1\msedgewebview2.exe'
$new = 'C:\Program Files (x86)\Microsoft\EdgeWebView\Application\132.0.1\msedgewebview2.exe'
$chg = @([pscustomobject]@{ Id = 'WebView2'; IsNew = $false; Pairs = @([pscustomobject]@{ Old = $old; New = $new }) })
Invoke-AutTest 'P5 A5.1 case A: block on the new versioned path, old allowed -> disable block + mirror allow' {
    $before = @(New-AutTestRuleRec 'allow-old' $old 'Outbound' 'Allow')
    $after = @((New-AutTestRuleRec 'allow-old' $old 'Outbound' 'Allow'), (New-AutTestRuleRec 'wfc-block' $new 'Outbound' 'Block'))
    $p = @(Get-AutFirewallPlan -Changes $chg -Before $before -After $after)
    Assert-Equal 2 $p.Count
    Assert-True (@($p | Where-Object { $_.Case -eq 'A' -and $_.Action -eq 'Disable' -and $_.FromRule -eq 'wfc-block' }).Count -eq 1) 'block not disabled'
    Assert-True (@($p | Where-Object { $_.Action -eq 'CreateAllow' -and $_.RemotePort -contains '443' -and $_.Protocol -eq 'TCP' }).Count -eq 1) 'allow not mirrored with ports'
}
Invoke-AutTest 'P5 A5.2 case B: old path blocked -> block mirrored to the new path' {
    $before = @(New-AutTestRuleRec 'my-block' $old 'Outbound' 'Block')
    $p = @(Get-AutFirewallPlan -Changes $chg -Before $before -After @())
    Assert-Equal 1 $p.Count; Assert-Equal 'B' $p[0].Case; Assert-Equal 'CreateBlock' $p[0].Action
}
Invoke-AutTest 'P5 A5.3 case C: brand-new app with a block -> outbound allow only, no inbound' {
    $c = @([pscustomobject]@{ Id = 'NewApp'; IsNew = $true; Pairs = @([pscustomobject]@{ Old = $null; New = 'C:\Apps\new.exe' }) })
    $after = @((New-AutTestRuleRec 'b-out' 'C:\Apps\new.exe' 'Outbound' 'Block'), (New-AutTestRuleRec 'b-in' 'C:\Apps\new.exe' 'Inbound' 'Block'))
    $p = @(Get-AutFirewallPlan -Changes $c -Before @() -After $after)
    Assert-True (@($p | Where-Object { $_.Direction -eq 'Inbound' }).Count -eq 0) 'inbound touched'
    Assert-True (@($p | Where-Object { $_.Action -eq 'CreateAllow' -and $_.Direction -eq 'Outbound' }).Count -eq 1) 'no outbound allow'
}
Invoke-AutTest 'P5 A5.4 case D: no rules for either path -> nothing' {
    Assert-Equal 0 @(Get-AutFirewallPlan -Changes $chg -Before @() -After @()).Count
}
Invoke-AutTest 'P5 inbound is never newly allowed when the old path had no inbound rule' {
    $after = @(New-AutTestRuleRec 'in-block' $new 'Inbound' 'Block')
    Assert-Equal 0 @(Get-AutFirewallPlan -Changes $chg -Before @() -After $after).Count
}
Invoke-AutTest 'P5 new path found by file name in the new versioned folder' {
    $finder = { param($root, $name) if ($root -like '*\Application' -and $name -eq 'msedgewebview2.exe') { @('C:\Program Files (x86)\Microsoft\EdgeWebView\Application\132.0.1\msedgewebview2.exe') } else { @() } }
    Assert-Equal $new (Find-AutNewPath -OldPath $old -OldLocation 'x' -NewLocation 'C:\Program Files (x86)\Microsoft\EdgeWebView\Application' -Finder $finder)
}
Invoke-AutTest 'P5 live: inventory joins rules and program filters (read-only)' {
    $i = @(Get-AutFirewallInventory)
    Assert-True ($i.Count -gt 100) ('rules: ' + $i.Count)
    Assert-True (@($i | Where-Object { $_.ProgramKey }).Count -gt 0) 'no program keys'
}
Invoke-AutTest 'P5 live: firewall manager detection runs' {
    Assert-True (@(Get-AutFirewallManagers -ToolRoot $global:AutTestRoot).Count -ge 0) 'detection'
}

# --- P6 resume decisions --------------------------------------------------------------------
$armed = '2026-11-26T08:00:00.0000000Z'
Invoke-AutTest 'P6 resume: real restart -> resume and count it' {
    $s = [pscustomobject]@{ run_id = 'r'; resume_count = 0; armed_utc = $armed; complete = $false }
    $d = Get-AutResumeDecision -ResumeState $s -LastBootUtc ([datetime]'2026-11-26T08:05:00Z')
    Assert-Equal 'Resume' $d.Action; Assert-Equal 1 $d.NextCount
}
Invoke-AutTest 'P6 resume: no boot since arming (Fast Startup shut down / ARSO) -> Wait, not counted' {
    $s = [pscustomobject]@{ run_id = 'r'; resume_count = 1; armed_utc = $armed; complete = $false }
    $d = Get-AutResumeDecision -ResumeState $s -LastBootUtc ([datetime]'2026-11-26T07:00:00Z')
    Assert-Equal 'Wait' $d.Action; Assert-Equal 1 $d.NextCount
}
Invoke-AutTest 'P6 resume: 3 resumes used -> give up' {
    $s = [pscustomobject]@{ run_id = 'r'; resume_count = 3; armed_utc = $armed; complete = $false }
    Assert-Equal 'GiveUp' (Get-AutResumeDecision -ResumeState $s -LastBootUtc ([datetime]'2026-11-26T09:00:00Z')).Action
}
Invoke-AutTest 'P6 resume: missing or completed state -> orphan (task removes itself)' {
    Assert-Equal 'Orphan' (Get-AutResumeDecision -ResumeState $null -LastBootUtc ([datetime]'2026-11-26T09:00:00Z')).Action
    Assert-Equal 'Orphan' (Get-AutResumeDecision -ResumeState ([pscustomobject]@{ complete = $true; armed_utc = $armed; resume_count = 0 }) -LastBootUtc ([datetime]'2026-11-26T09:00:00Z')).Action
}
Invoke-AutTest 'P6 resume.ps1 parses (stays parse-clean on the stick)' {
    $t = $null; $e = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $global:AutTestRoot 'src\resume\resume.ps1'), [ref]$t, [ref]$e)
    Assert-Equal 0 @($e).Count
}
Invoke-AutTest 'P6 live: operator account read (read-only)' {
    $o = Get-AutOperatorAccount
    Assert-True ($null -ne $o.User) 'no console user'
}

# --- write guards: every write refuses in Audit before doing anything ------------------------
Invoke-AutTest 'Write guard: restore point / DNS / firewall / resume / ACL refuse in Audit' {
    $c = @{ Mode = 'Audit'; RunId = 'x' }
    Assert-Throws { New-AutVerifiedRestorePoint -Context $c } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Restore-AutRestoreFrequency -Context $c -Data @{ existed = $false } } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Restore-AutDns -Context $c -Entries @([pscustomobject]@{ InterfaceIndex = 1; Mode = 'DHCP'; Servers = @() }) } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Invoke-AutFirewallAction -Context $c -Action ([pscustomobject]@{ Action = 'Disable'; FromRule = 'x'; Program = 'y' }) } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Register-AutResume -Context $c -NextStage 'S06' } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Unregister-AutResume -Context $c } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Set-AutHardenedFolder -Context $c -Path 'C:\nope' } -Like 'WRITE-BLOCKED*'
}
