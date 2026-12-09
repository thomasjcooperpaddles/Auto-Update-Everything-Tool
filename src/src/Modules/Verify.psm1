# Verify.psm1 - S12's sorting, plus the run carry file. Key = rule id + instance.
#   in S03 only = FIXED, in both = UNCHANGED, in S12 only = NEW, and fixed this run
#   (S08) but back again = REGRESSED.
# Event groups: S03 looks at 30 days, S12 at the run only; a provider/id seen during
# the run that S03 never saw = NEW.

Set-StrictMode -Version 2.0

$script:CriticalLayers = @('storage', 'os_integrity')   # hardware is S02's health gate's job

function Get-AutFindingKey {
    param($Match)
    return ([string]$Match.RuleId + '|' + [string]$Match.Instance)
}

function Compare-AutFindingSets {
    # Pure. FixedThisRun = 'rule|instance' keys S08 fixed and verified this run.
    param([object[]]$Before = @(), [object[]]$After = @(), [string[]]$FixedThisRun = @())
    $b = @{}; foreach ($m in $Before) { $b[(Get-AutFindingKey $m)] = $m }
    $a = @{}; foreach ($m in $After) { $a[(Get-AutFindingKey $m)] = $m }
    $out = New-Object System.Collections.ArrayList
    foreach ($k in $b.Keys) {
        $cls = $(if ($a.ContainsKey($k)) { $(if ($FixedThisRun -contains $k) { 'REGRESSED' } else { 'UNCHANGED' }) } else { 'FIXED' })
        $src = $(if ($a.ContainsKey($k)) { $a[$k] } else { $b[$k] })
        [void]$out.Add([pscustomobject]@{ Key = $k; RuleId = [string]$src.RuleId; Instance = [string]$src.Instance; Class = $cls; Detail = [string]$src.Detail })
    }
    foreach ($k in $a.Keys) {
        if ($b.ContainsKey($k)) { continue }
        $cls = $(if ($FixedThisRun -contains $k) { 'REGRESSED' } else { 'NEW' })
        [void]$out.Add([pscustomobject]@{ Key = $k; RuleId = [string]$a[$k].RuleId; Instance = [string]$a[$k].Instance; Class = $cls; Detail = [string]$a[$k].Detail })
    }
    return @($out.ToArray() | Sort-Object Class, Key)
}

function Compare-AutEventGroups {
    # Pure. NEW, RECURRING or BENIGN for each event group seen during the run. Benign
    # = config\event-benign.json (events Microsoft says are harmless) - Firewall 2042
    # after a CU restart used to show up NEW and block S14.
    param([object[]]$Before = @(), [object[]]$After = @(), [object[]]$Benign = @())
    $seen = @{}
    foreach ($g in $Before) { $seen[([string]$g.Provider + '|' + [string]$g.Id)] = $true }
    $ok = @{}
    foreach ($b in $Benign) { if ($null -ne $b) { $ok[([string]$b.provider + '|' + [string]$b.id)] = $true } }
    $out = New-Object System.Collections.ArrayList
    foreach ($g in $After) {
        $k = [string]$g.Provider + '|' + [string]$g.Id
        $cls = $(if ($ok.ContainsKey($k)) { 'BENIGN' } elseif ($seen.ContainsKey($k)) { 'RECURRING' } else { 'NEW' })
        [void]$out.Add([pscustomobject]@{ Provider = [string]$g.Provider; Id = [int]$g.Id; Count = [int]$g.Count; Class = $cls })
    }
    return $out.ToArray()
}

function Get-AutBenignEvents {
    # Missing or unreadable file -> nothing counts as benign (the safe side).
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $p = Join-Path $ToolRoot 'config\event-benign.json'
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    try { return @(([IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) | ConvertFrom-Json).events) } catch { return @() }
}

function Get-AutVerifyVerdict {
    # Pure. CriticalOpen = a finding still there after the run in storage / OS integrity.
    param([object[]]$Classified = @(), [object[]]$EventClasses = @(), [object[]]$Rules = @())
    $layer = @{}; foreach ($r in $Rules) { $layer[[string]$r.id] = [string]$r.layer }
    $new = @($Classified | Where-Object { $_.Class -eq 'NEW' })
    $reg = @($Classified | Where-Object { $_.Class -eq 'REGRESSED' })
    $crit = @($Classified | Where-Object { $_.Class -ne 'FIXED' -and $layer.ContainsKey($_.RuleId) -and $script:CriticalLayers -contains $layer[$_.RuleId] })
    $newEv = @($EventClasses | Where-Object { $_.Class -eq 'NEW' })
    $reasons = New-Object System.Collections.ArrayList
    if ($new.Count -gt 0) { [void]$reasons.Add('' + $new.Count + ' NEW finding(s): ' + (@($new | ForEach-Object { $_.Key }) -join ', ')) }
    if ($reg.Count -gt 0) { [void]$reasons.Add('' + $reg.Count + ' REGRESSED finding(s): ' + (@($reg | ForEach-Object { $_.Key }) -join ', ')) }
    if ($newEv.Count -gt 0) { [void]$reasons.Add('' + $newEv.Count + ' NEW error event group(s) during the run: ' + (@($newEv | ForEach-Object { $_.Provider + '/' + $_.Id }) -join ', ')) }
    if ($crit.Count -gt 0) { [void]$reasons.Add('' + $crit.Count + ' unresolved critical finding(s): ' + (@($crit | ForEach-Object { $_.Key }) -join ', ')) }
    return [pscustomobject]@{ Clean = ($reasons.Count -eq 0); New = ($new.Count + $newEv.Count); Regressed = $reg.Count; CriticalOpen = $crit.Count; Reasons = $reasons.ToArray() }
}

function Get-AutRunCarry {
    # Things later stages need after a restart (same run folder): S03's before-state
    # from the FIRST leg, what S08 fixed, what S10 installed. $null when absent.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Name)
    $r = Read-AutStateFile -Path (Join-Path $Context.RunFolder 'carry.json')
    if (-not $r.Exists -or $null -eq $r.Data) { return $null }
    if (@(Get-AutPropertyNames $r.Data) -notcontains $Name) { return $null }
    return , @(ConvertTo-AutFlatCarry -Items @($r.Data.$Name))
}

function Get-AutRunCarryItems {
    # Same, as plain pipeline items. Use THIS inside @(...) - @(Get-AutRunCarry ...)
    # nests the array in 5.1 (bit us three times on the VM).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Name)
    $v = Get-AutRunCarry -Context $Context -Name $Name
    if ($null -ne $v) { foreach ($x in $v) { if ($null -ne $x) { $x } } }
}

function ConvertTo-AutFlatCarry {
    # Pure. One flat list. 5.1 saved a nested array (from read-modify-append) as
    # { value; Count }, and S13 then died on a missing .Title under StrictMode - so
    # nested arrays and those wrappers get unrolled here.
    param([object[]]$Items = @())
    $out = New-Object System.Collections.ArrayList
    foreach ($x in $Items) {
        if ($null -eq $x) { continue }
        if ($x -is [System.Collections.IList] -and -not ($x -is [string])) { foreach ($y in @(ConvertTo-AutFlatCarry -Items @($x))) { [void]$out.Add($y) }; continue }
        $names = @(); if ($x -is [System.Management.Automation.PSCustomObject]) { $names = @($x.PSObject.Properties | ForEach-Object { $_.Name }) }
        if ($names.Count -eq 2 -and $names -contains 'value' -and $names -contains 'Count') { foreach ($y in @(ConvertTo-AutFlatCarry -Items @($x.value))) { [void]$out.Add($y) }; continue }
        [void]$out.Add($x)
    }
    return $out.ToArray()   # items, not one array - callers wrap with @()
}

function Set-AutRunCarry {
    # Writes one carry value, always as a flat list.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Name, [object[]]$Value = @())
    $p = Join-Path $Context.RunFolder 'carry.json'
    $r = Read-AutStateFile -Path $p
    $h = [ordered]@{}
    if ($r.Exists -and $null -ne $r.Data) { foreach ($x in $r.Data.PSObject.Properties) { $h[$x.Name] = $x.Value } }
    $h[$Name] = [object[]]@(ConvertTo-AutFlatCarry -Items @($Value))
    Write-AutStateFile -Path $p -Data $h | Out-Null
}

function Add-AutRunCarry {
    # Appends to one carry list (keeps what earlier legs of the run added).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Name, [object[]]$Items = @())
    $all = New-Object System.Collections.ArrayList
    $prev = Get-AutRunCarry -Context $Context -Name $Name
    if ($null -ne $prev) { foreach ($x in $prev) { [void]$all.Add($x) } }
    foreach ($x in @(ConvertTo-AutFlatCarry -Items $Items)) { [void]$all.Add($x) }
    Set-AutRunCarry -Context $Context -Name $Name -Value $all.ToArray()
}

function Get-AutMeasurementDeltas {
    # Pure. after - before for every number both sides have.
    param($Before, $After)
    $out = [ordered]@{}
    if ($null -eq $Before -or $null -eq $After) { return $out }
    $bn = @($(if ($Before -is [System.Collections.IDictionary]) { $Before.Keys } else { Get-AutPropertyNames $Before }))
    foreach ($k in $bn) {
        $b = $(if ($Before -is [System.Collections.IDictionary]) { $Before[$k] } else { $Before.$k })
        $hasA = $(if ($After -is [System.Collections.IDictionary]) { $After.Contains($k) } else { @(Get-AutPropertyNames $After) -contains $k })
        if (-not $hasA) { continue }
        $a = $(if ($After -is [System.Collections.IDictionary]) { $After[$k] } else { $After.$k })
        if ($null -eq $a -or $null -eq $b -or $a -is [bool] -or $b -is [bool]) { continue }
        $da = 0.0; $db = 0.0
        if ([double]::TryParse([string]$a, [ref]$da) -and [double]::TryParse([string]$b, [ref]$db)) { $out[[string]$k] = $da - $db }
    }
    return $out
}

Export-ModuleMember -Function Get-AutBenignEvents, Get-AutMeasurementDeltas, Get-AutRunCarry, Get-AutRunCarryItems, Set-AutRunCarry, Add-AutRunCarry, ConvertTo-AutFlatCarry, Get-AutFindingKey, Compare-AutFindingSets, Compare-AutEventGroups, Get-AutVerifyVerdict
