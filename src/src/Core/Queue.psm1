# Queue.psm1 - the Decision Queue: questions for the operator collected during the
# run, asked as a numbered menu at S15, answers logged as kind=decision. Anything
# left unanswered sits in queue.json on the stick and comes up again next run.

Set-StrictMode -Version 2.0

function Add-AutDecision {
    # Adds one item (skipped if the id is already queued). Returns the item.
    param(
        [Parameter(Mandatory = $true)][hashtable]$Context,
        [Parameter(Mandatory = $true)][string]$Id,
        [Parameter(Mandatory = $true)][string]$Stage,
        [Parameter(Mandatory = $true)][string]$Question,
        [Parameter(Mandatory = $true)][string[]]$Options,
        [Parameter(Mandatory = $true)][string]$Default,
        $Evidence = $null
    )
    if ($Options -notcontains $Default) { throw ('Decision ' + $Id + ': default "' + $Default + '" is not one of the options.') }
    if (-not $Context.ContainsKey('DecisionQueue') -or $null -eq $Context['DecisionQueue']) { $Context['DecisionQueue'] = New-Object System.Collections.ArrayList }
    foreach ($x in $Context.DecisionQueue) { if ($x.id -eq $Id) { return $x } }
    $item = [ordered]@{ id = $Id; created = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ'); run_id = $Context.RunId; stage = $Stage; question = $Question; options = @($Options); default = $Default; evidence = $Evidence }
    [void]$Context.DecisionQueue.Add($item)
    Write-AutEvent -Stage $Stage -Module 'Queue' -Kind 'info' -Target $Id -After $item -Message ('decision queued: ' + $Question) | Out-Null
    return $item
}

function Read-AutPendingDecisions {
    # Unanswered items from earlier runs.
    param([Parameter(Mandatory = $true)][string]$StateDir)
    $r = Read-AutStateFile -Path (Join-Path $StateDir 'queue.json')
    if (-not $r.Exists -or $r.Corrupt -or $null -eq $r.Data) { return @() }
    $out = @()
    foreach ($x in @($r.Data)) { $out += $x }
    return $out
}

function Save-AutPendingDecisions {
    param([Parameter(Mandatory = $true)][string]$StateDir, [object[]]$Items = @())
    Write-AutStateFile -Path (Join-Path $StateDir 'queue.json') -Data @($Items) | Out-Null
}

function Get-AutAnswer {
    # Typed reply -> option: blank = default, 1..N = that option, exact text = it,
    # 'skip' = $null (stays pending), anything else = 'invalid'.
    param([AllowEmptyString()][string]$Reply, [Parameter(Mandatory = $true)][string[]]$Options, [Parameter(Mandatory = $true)][string]$Default)
    $t = ([string]$Reply).Trim()
    if ($t.Length -eq 0) { return $Default }
    if ($t -ieq 'skip') { return $null }
    $n = 0
    if ([int]::TryParse($t, [ref]$n)) { if ($n -ge 1 -and $n -le $Options.Count) { return $Options[$n - 1] }; return 'invalid' }
    foreach ($o in $Options) { if ($o -ieq $t) { return $o } }
    return 'invalid'
}

function Show-AutDecisionQueue {
    # Numbered menu at S15; -NonInteractive leaves everything pending.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [object[]]$Items = @(), [switch]$NonInteractive)
    $answered = New-Object System.Collections.ArrayList
    $pending = New-Object System.Collections.ArrayList
    if ($Items.Count -eq 0) { return [pscustomobject]@{ Answered = @(); Pending = @() } }
    Write-Host ''
    Write-Host ('==== Decision Queue: ' + $Items.Count + ' item(s) ====')
    foreach ($it in $Items) {
        if ($NonInteractive) { [void]$pending.Add($it); continue }
        Write-Host ''
        Write-Host ('[' + $it.id + '] ' + $it.question)
        $opts = @($it.options)
        for ($i = 0; $i -lt $opts.Count; $i++) { Write-Host ('  ' + ($i + 1) + ') ' + $opts[$i] + $(if ($opts[$i] -eq $it.default) { '   (default: press Enter)' } else { '' })) }
        Write-Host '  type "skip" to decide later'
        $ans = 'invalid'
        $tries = 0
        while ($ans -eq 'invalid' -and $tries -lt 3) { $ans = Get-AutAnswer -Reply (Read-Host 'Choice') -Options $opts -Default ([string]$it.default); $tries++ }
        if ($null -eq $ans -or $ans -eq 'invalid') { [void]$pending.Add($it); continue }
        Write-AutEvent -Stage 'S15' -Module 'Queue' -Kind 'decision' -Target ([string]$it.id) -After ([ordered]@{ answer = $ans }) -Message ('operator answered: ' + $ans) | Out-Null
        [void]$answered.Add([pscustomobject]@{ Item = $it; Answer = $ans })
    }
    return [pscustomobject]@{ Answered = $answered.ToArray(); Pending = $pending.ToArray() }
}

Export-ModuleMember -Function Add-AutDecision, Read-AutPendingDecisions, Save-AutPendingDecisions, Get-AutAnswer, Show-AutDecisionQueue
