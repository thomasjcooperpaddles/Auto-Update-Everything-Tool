# Rules.psm1 - the repair rules: load them, match them to what S03 found, and run the
# guardrails that decide what's allowed to auto-fix (scope section 9). Rules are JSON
# data naming a detector and a fixer from fixed lists (rules\schema.json). Everything
# here is pure; the fixes themselves run in S08, one at a time.

Set-StrictMode -Version 2.0

# Repair order. Time first, then DNS (operator: lots depends on the clock, and every
# web service needs DNS) - those two run right after the S04 restore point - then the
# rest bottom-up.
$script:Layers = @('time', 'dns', 'hardware', 'storage', 'os_integrity', 'services', 'drivers', 'network', 'apps')

function Get-AutRuleSchema {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    return ([IO.File]::ReadAllText((Join-Path $ToolRoot 'rules\schema.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json)
}

function Test-AutRuleValid {
    # -> error strings; none = valid.
    param([Parameter(Mandatory = $true)]$Rule, [Parameter(Mandatory = $true)]$Schema)
    $e = New-Object System.Collections.ArrayList
    $n = @(Get-AutPropertyNames $Rule)
    foreach ($f in 'id', 'title', 'layer', 'tier', 'detect', 'preconditions', 'touches', 'fix', 'verify', 'revert', 'sources') {
        if ($n -notcontains $f) { [void]$e.Add('missing field ' + $f) }
    }
    if ($e.Count -gt 0) { return $e.ToArray() }
    if (@($Schema.layers) -notcontains $Rule.layer) { [void]$e.Add('unknown layer ' + $Rule.layer) }
    if (@('auto', 'report') -notcontains $Rule.tier) { [void]$e.Add('unknown tier ' + $Rule.tier) }
    if (@($Schema.detector_types) -notcontains $Rule.detect.type) { [void]$e.Add('unknown detector ' + $Rule.detect.type) }
    if (@($Schema.fixer_types) -notcontains $Rule.fix.type) { [void]$e.Add('unknown fixer ' + $Rule.fix.type) }
    if (@($Schema.verifier_types) -notcontains $Rule.verify.type) { [void]$e.Add('unknown verifier ' + $Rule.verify.type) }
    if (@($Schema.revert_types) -notcontains $Rule.revert.type) { [void]$e.Add('unknown revert ' + $Rule.revert.type) }
    foreach ($p in @($Rule.preconditions)) { if (@($Schema.preconditions) -notcontains $p) { [void]$e.Add('unknown precondition ' + $p) } }
    if ($Rule.tier -eq 'auto' -and $Rule.fix.type -eq 'none') { [void]$e.Add('auto tier needs a fixer') }
    if ($Rule.fix.type -ne 'none' -and $Rule.verify.type -eq 'none') { [void]$e.Add('a fixer needs a verifier (guardrail 5)') }
    if (@($Rule.sources).Count -eq 0) { [void]$e.Add('rule needs at least one source') }
    return $e.ToArray()
}

function Import-AutRules {
    # Every rules\*.json except schema.json. Bad rules get dropped and reported.
    # -> { Rules; Errors }.
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $ErrorActionPreference = 'Stop'
    $schema = Get-AutRuleSchema -ToolRoot $ToolRoot
    $rules = New-Object System.Collections.ArrayList
    $errs = New-Object System.Collections.ArrayList
    $ids = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $ToolRoot 'rules') -Filter '*.json' -File | Where-Object { $_.Name -ne 'schema.json' } | Sort-Object Name)) {
        try { $doc = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8) | ConvertFrom-Json } catch { [void]$errs.Add($f.Name + ': ' + $_.Exception.Message); continue }
        foreach ($r in @($doc.rules)) {
            $v = @(Test-AutRuleValid -Rule $r -Schema $schema)
            if ($v.Count -gt 0) { [void]$errs.Add($f.Name + ' ' + [string]$r.id + ': ' + ($v -join '; ')); continue }
            if ($ids.ContainsKey($r.id)) { [void]$errs.Add($f.Name + ': duplicate rule id ' + $r.id); continue }
            $ids[$r.id] = $true
            [void]$rules.Add($r)
        }
    }
    return [pscustomobject]@{ Rules = $rules.ToArray(); Errors = $errs.ToArray() }
}

function Get-AutFinding {
    # Missing key -> Default. StrictMode throws on $hashtable.MissingKey.
    param([hashtable]$Findings, [string]$Key, $Default = $null)
    if ($null -ne $Findings -and $Findings.ContainsKey($Key)) { return $Findings[$Key] }
    return $Default
}

function Get-AutParam {
    param($Params, [string]$Name, $Default = $null)
    if ($null -ne $Params -and @(Get-AutPropertyNames $Params) -contains $Name) { return $Params.$Name }
    return $Default
}

function Get-AutTimeSyncProblems {
    # -> reasons time sync can't work; none = fine. Windows defaults on a home PC:
    # W32Time Manual (trigger start), Type NTP, time.windows.com,0x9.
    param($TimeSync)
    $out = New-Object System.Collections.ArrayList
    if ($null -eq $TimeSync) { return @() }
    $n = @(Get-AutPropertyNames $TimeSync)
    $st = $(if ($n -contains 'StartType') { [string]$TimeSync.StartType } else { '' })
    $ty = $(if ($n -contains 'Type') { [string]$TimeSync.Type } else { '' })
    $ns = $(if ($n -contains 'NtpServer') { [string]$TimeSync.NtpServer } else { '' })
    if ($st -eq 'Disabled') { [void]$out.Add('W32Time service Disabled') }
    if ($ty -eq 'NoSync') { [void]$out.Add('time sync turned off (W32Time Type NoSync)') }
    if (($ty -eq 'NTP' -or $ty -eq 'AllSync') -and -not $ns.Trim()) { [void]$out.Add('no time server configured (W32Time NtpServer empty)') }
    return $out.ToArray()
}

function Invoke-AutRuleMatch {
    # Matches rules to the S03 findings -> @( { RuleId; Instance; Detail } ). A '*' rule
    # only catches what no explicit rule of the same detector already caught.
    param([object[]]$Rules = @(), [Parameter(Mandatory = $true)][hashtable]$Findings)
    $out = New-Object System.Collections.ArrayList
    $explicitServices = @{}
    $explicitCodes = @{}
    foreach ($r in $Rules) {
        if ($r.detect.type -eq 'service_stopped') { foreach ($nm in @(Get-AutParam $r.detect.params 'names' @())) { if ($nm -ne '*') { $explicitServices[[string]$nm] = $true } } }
        if ($r.detect.type -eq 'device_code') { foreach ($c in @(Get-AutParam $r.detect.params 'codes' @())) { if ([string]$c -ne '*') { $explicitCodes[[int]$c] = $true } } }
    }
    foreach ($r in $Rules) {
        $p = $r.detect.params
        switch ($r.detect.type) {
            'service_stopped' {
                $names = @(Get-AutParam $p 'names' @())
                foreach ($s in @(Get-AutFinding $Findings 'Services' @())) {
                    $hit = $false
                    if ($names -contains '*') { $hit = -not $explicitServices.ContainsKey([string]$s.Name) }
                    else { foreach ($nm in $names) { if ([string]::Equals([string]$nm, [string]$s.Name, [StringComparison]::OrdinalIgnoreCase)) { $hit = $true } } }
                    if ($hit) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = [string]$s.Name; Detail = ($s.Name + ' ' + $s.State + ' exit ' + $s.ExitCode) }) }
                }
            }
            'service_disabled' {
                $names = @(Get-AutParam $p 'names' @())
                foreach ($s in @(Get-AutFinding $Findings 'DisabledServices' @())) {
                    foreach ($nm in $names) { if ([string]::Equals([string]$nm, [string]$s.Name, [StringComparison]::OrdinalIgnoreCase)) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = [string]$s.Name; Detail = ($s.Name + ' start type Disabled (' + $s.State + ')') }) } }
                }
            }
            'device_code' {
                $codes = @(Get-AutParam $p 'codes' @())
                $excl = @(Get-AutParam $p 'exclude' @() | ForEach-Object { [int]$_ })
                foreach ($d in @(Get-AutFinding $Findings 'Devices' @())) {
                    if ($d.Severity -ne 'Problem') { continue }
                    $hit = $false
                    if ($codes -contains '*') { $hit = (-not $explicitCodes.ContainsKey([int]$d.Code)) -and ($excl -notcontains [int]$d.Code) }
                    else { foreach ($c in $codes) { if ([int]$c -eq [int]$d.Code) { $hit = $true } } }
                    if ($hit) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = [string]$d.PnpDeviceId; Detail = ($d.Name + ' Code ' + $d.Code + ' ' + $d.CodeName) }) }
                }
            }
            'wu_hresult' {
                $want = @(Get-AutParam $p 'hresults' @() | ForEach-Object { ([string]$_).ToUpperInvariant() })
                $hits = @(Get-AutFinding $Findings 'WuEntries' @() | Where-Object { $want -contains ([string]$_.HResultHex).ToUpperInvariant() })
                if ($hits.Count -ge [int](Get-AutParam $p 'min' 1)) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = 'wu'; Detail = ('' + $hits.Count + ' update result(s) ' + ($want -join ',')) }) }
            }
            'wu_hresult_family' {
                $fams = @(Get-AutParam $p 'families' @())
                $hits = @(Get-AutFinding $Findings 'WuEntries' @() | Where-Object { $_.ResultCode -ge 4 -and $fams -contains $_.Family })
                if ($hits.Count -ge [int](Get-AutParam $p 'min' 1)) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = 'wu'; Detail = ('' + $hits.Count + ' failed update(s) in ' + ($fams -join ',')) }) }
            }
            'event_count' {
                $prov = [string](Get-AutParam $p 'provider' '')
                $id = [int](Get-AutParam $p 'id' 0)
                $n = @(Get-AutFinding $Findings 'Events' @() | Where-Object { $_.ProviderName -eq $prov -and [int]$_.Id -eq $id }).Count
                if ($n -ge [int](Get-AutParam $p 'min' 1)) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = ($prov + ':' + $id); Detail = ('' + $n + ' event(s)') }) }
            }
            'unexpected_shutdowns' {
                $n = [int](Get-AutFinding $Findings 'UnexpectedShutdowns' 0)
                if ($n -ge [int](Get-AutParam $p 'min' 1)) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = 'power'; Detail = ('' + $n + ' unexpected shutdown(s)') }) }
            }
            'bugcheck_present' {
                $n = [int](Get-AutFinding $Findings 'Bugchecks' 0)
                if ($n -gt 0) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = 'bugcheck'; Detail = ('' + $n + ' bugcheck(s)') }) }
            }
            'clock_offset_over' {
                if ($null -ne (Get-AutFinding $Findings 'ClockOffsetSec') -and [math]::Abs([double](Get-AutFinding $Findings 'ClockOffsetSec')) -gt [double](Get-AutParam $p 'seconds' 60)) {
                    [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = 'clock'; Detail = ('offset ' + [string](Get-AutFinding $Findings 'ClockOffsetSec') + ' s') })
                }
            }
            'time_sync_broken' {
                $t = Get-AutFinding $Findings 'TimeSync'
                if ($null -ne $t) {
                    $why = @(Get-AutTimeSyncProblems -TimeSync $t)
                    if ($why.Count -gt 0) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = 'W32Time'; Detail = ($why -join '; ') }) }
                }
            }
            'internet_offline' { if ([bool](Get-AutFinding $Findings 'Offline' $false)) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = 'internet'; Detail = 'connectivity probe failed' }) } }
            'system_space_low' { if ([bool](Get-AutFinding $Findings 'LowSystemSpace' $false)) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = 'C:'; Detail = 'below minimum' }) } }
            'flag' {
                $fl = [string](Get-AutParam $p 'flag' '')
                if ($null -ne (Get-AutFinding $Findings 'Flags') -and (Get-AutFinding $Findings 'Flags').ContainsKey($fl) -and [bool](Get-AutFinding $Findings 'Flags')[$fl]) { [void]$out.Add([pscustomobject]@{ RuleId = $r.id; Instance = $fl; Detail = ('flag ' + $fl) }) }
            }
            default { }
        }
    }
    return $out.ToArray()
}

function Resolve-AutTouches {
    # '{pnp}' / '{instance}' become the matched instance, so two devices (or two
    # services) don't count as overlapping.
    param([object[]]$Touches = @(), [string]$Instance)
    return @($Touches | ForEach-Object { ([string]$_).Replace('{pnp}', $Instance).Replace('{instance}', $Instance) })
}

function Get-AutFixPlan {
    # The guardrails (scope 9): decides per match whether it may auto-fix.
    # -> @( { RuleId; Title; Layer; Tier; Instance; Detail; Touches; WillRun; Status } ),
    # sorted bottom-up by layer. Named RuleMatches because $Matches is PowerShell's.
    param([object[]]$Rules = @(), [object[]]$RuleMatches = @(), [Parameter(Mandatory = $true)][hashtable]$State, [object[]]$History = @())
    $byId = @{}
    foreach ($r in $Rules) { $byId[$r.id] = $r }
    $entries = New-Object System.Collections.ArrayList
    foreach ($m in $RuleMatches) {
        $r = $byId[$m.RuleId]
        if ($null -eq $r) { continue }
        [void]$entries.Add([pscustomobject]@{
            RuleId = $r.id; Title = $r.title; Layer = $r.layer; Tier = $r.tier; Instance = $m.Instance; Detail = $m.Detail
            Touches = @(Resolve-AutTouches -Touches @($r.touches) -Instance $m.Instance); WillRun = $false; Status = $null
            Preconditions = @($r.preconditions); FixType = [string]$r.fix.type; ThenSfc = [bool](Get-AutParam $r.fix.params 'then_sfc' $false); CoveredBy = $null
        })
    }
    # Same repair, one run. A broken System32 file that's a hard link into WinSxS sets
    # off BOTH the DISM rule and the sfc rule. Both touch component_store, so the overlap
    # guardrail blocked both and nothing got fixed - even though both want the exact
    # same repair. Now auto entries with the same instance-free fixer and the same
    # touches run once (the one that also runs sfc wins); the others are "covered" and
    # S12 still checks each. Different fixers on one component still block each other.
    $instanceFree = @('dism_restorehealth', 'wu_component_reset', 'time_resync', 'dns_flush', 'winsock_reset', 'defender_update', 'temp_cleanup')
    $groups = @{}
    foreach ($e in $entries) {
        if ($e.Tier -ne 'auto' -or $instanceFree -notcontains $e.FixType) { continue }
        $k = $e.FixType + '|' + ((@($e.Touches) | Sort-Object) -join ',')
        if (-not $groups.ContainsKey($k)) { $groups[$k] = New-Object System.Collections.ArrayList }
        [void]$groups[$k].Add($e)
    }
    foreach ($k in @($groups.Keys)) {
        $g = @($groups[$k]); if ($g.Count -lt 2) { continue }
        $primary = @($g | Where-Object { $_.ThenSfc }) + @($g) | Select-Object -First 1
        foreach ($e in $g) { if (-not [object]::ReferenceEquals($e, $primary)) { $e.CoveredBy = $primary.RuleId } }
    }
    # Overlapping touches among auto rules -> none of them auto-fixed.
    $touchCount = @{}
    foreach ($e in $entries) { if ($e.Tier -eq 'auto' -and $null -eq $e.CoveredBy) { foreach ($t in $e.Touches) { if ($touchCount.ContainsKey($t)) { $touchCount[$t]++ } else { $touchCount[$t] = 1 } } } }
    foreach ($e in $entries) {
        if ($e.Tier -ne 'auto') { $e.Status = 'report only (tier)'; continue }   # guardrail 8
        if ($null -ne $e.CoveredBy) { $e.Status = ('covered: the same repair (' + $e.FixType + ') runs once for rule ' + $e.CoveredBy + '; S12 verifies this one too'); continue }
        $prior = @($History | Where-Object { $_.rule_id -eq $e.RuleId -and $_.instance -eq $e.Instance -and $_.result -eq 'fixed' })
        if ($prior.Count -gt 0) { $e.Status = 'RECURRING: fixed in an earlier run and back again; report only'; continue }   # guardrail 6
        $failedBefore = @($History | Where-Object { $_.rule_id -eq $e.RuleId -and $_.instance -eq $e.Instance -and $_.result -eq 'failed' })
        if ($failedBefore.Count -gt 0) { $e.Status = 'failed in an earlier run on this machine; report only'; continue }   # guardrail 5 memory
        $shared = @($e.Touches | Where-Object { $touchCount[$_] -gt 1 })
        if ($shared.Count -gt 0) { $e.Status = ('overlap: another fault touches ' + ($shared -join ',') + '; none auto-fixed'); continue }
        $failedPre = $null
        foreach ($p in $e.Preconditions) {
            $ok = $true
            switch ($p) {
                'online' { $ok = -not [bool]$State.Offline }
                'not_report_only' { $ok = -not [bool]$State.ReportOnly }
                'ac_power' { $ok = [bool]$State.AcPowerOk }
                'no_pending_reboot' { $ok = -not [bool]$State.PendingReboot }
                'wu_working' { $ok = [bool]$State.WuWorking }
                default { $ok = $false }
            }
            if (-not $ok) { $failedPre = $p; break }
        }
        if ($null -ne $failedPre) { $e.Status = ('skipped: precondition ' + $failedPre + ' not met'); continue }   # guardrail 1
        if ([bool]$State.WriteBlocked) { $e.Status = 'skipped: write stages refused by preflight'; continue }
        $e.WillRun = $true
        if ($State.Mode -eq 'Audit') { $e.Status = 'would run (audit mode)' } else { $e.Status = 'will run' }
    }
    # Bottom-up by layer, original order inside a layer.
    $i = 0
    $sorted = @($entries | ForEach-Object { $i++; [pscustomobject]@{ o = $_; l = [array]::IndexOf($script:Layers, $_.Layer); n = $i } } | Sort-Object l, n | ForEach-Object { $_.o })
    return $sorted
}

function Test-AutKillSwitch {
    # Stop all repairs after N failures.
    param([int]$Failures, [int]$Limit)
    return ($Failures -ge $Limit)
}

function Get-AutFixHistory {
    param([Parameter(Mandatory = $true)][string]$StateDir)
    $r = Read-AutStateFile -Path (Join-Path $StateDir 'fixes.json')
    if (-not $r.Exists -or $r.Corrupt -or $null -eq $r.Data) { return @() }
    $out = @()
    foreach ($x in @($r.Data)) { $out += $x }
    return $out
}

function Add-AutFixHistory {
    # Records one fix result (fixed / failed / reverted / pending_restart) on the stick.
    param([Parameter(Mandatory = $true)][string]$StateDir, [Parameter(Mandatory = $true)][string]$RunId, [Parameter(Mandatory = $true)][string]$RuleId, [string]$Instance, [ValidateSet('fixed', 'failed', 'reverted', 'pending_restart')][string]$Result)
    $list = New-Object System.Collections.ArrayList
    foreach ($x in @(Get-AutFixHistory -StateDir $StateDir)) { [void]$list.Add($x) }
    [void]$list.Add([ordered]@{ ts = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'); run_id = $RunId; rule_id = $RuleId; instance = $Instance; result = $Result })
    Write-AutStateFile -Path (Join-Path $StateDir 'fixes.json') -Data @($list.ToArray()) | Out-Null
}

Export-ModuleMember -Function Get-AutParam, Get-AutFinding, Get-AutRuleSchema, Get-AutTimeSyncProblems, Test-AutRuleValid, Import-AutRules, Invoke-AutRuleMatch, Resolve-AutTouches, Get-AutFixPlan, Test-AutKillSwitch, Get-AutFixHistory, Add-AutFixHistory
