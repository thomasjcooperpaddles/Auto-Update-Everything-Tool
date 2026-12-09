# S04.psm1 - snapshot, the first write stage. Nothing else writes unless the restore
# point is made AND verified here, and the before-state exports all worked. Any
# failure sets Context.Aborted (exit 3).

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $rp = New-AutVerifiedRestorePoint -Context $Context
    # How long we waited for Windows' own servicing to go quiet first.
    foreach ($w in @($(if ($Context.ContainsKey('RestorePointWaits')) { $Context['RestorePointWaits'] } else { @() }))) {
        if ($null -eq $w) { continue }
        Write-AutEvent -Stage 'S04' -Module 'Snapshot' -Kind 'info' -Target 'servicing quiet' -After $w -Message ('before the ' + $w.before + ': ' + $(if ($w.waited_sec -gt 0) { 'waited ' + $w.waited_sec + ' s (' + $w.why + ')' } else { 'no wait needed' }) + $(if (-not $w.quiet) { '; still busy at the limit, tried anyway' } else { '' })) | Out-Null
    }
    foreach ($c in $rp.Changes) { Write-AutEvent -Stage 'S04' -Module 'Snapshot' -Kind 'touched' -Target $c.Target -Before $c.Before -After $c.After -Revert $c.Revert -Message 'changed for the snapshot' | Out-Null }
    if (-not $rp.Ok) {
        $Context.Aborted = $true
        $Context.AbortReason = ('restore point could not be created and verified: ' + $rp.Reason)
        Write-AutEvent -Stage 'S04' -Module 'Snapshot' -Kind 'failed' -Target 'restore point' -Method 'Checkpoint-Computer MODIFY_SETTINGS + Get-ComputerRestorePoint' -Message ('ABORT all write stages: ' + $rp.Reason) | Out-Null
        return
    }
    Write-AutEvent -Stage 'S04' -Module 'Snapshot' -Kind 'touched' -Target 'restore point' -After ([ordered]@{ sequence = $rp.Sequence }) -Method 'Checkpoint-Computer MODIFY_SETTINGS' -Revert 'System Restore to this point' -Message $rp.Reason | Out-Null
    $wg = $null
    if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Tooling')) { $wg = $Context.Preflight.Tooling.winget_path }
    $ex = Export-AutSnapshot -Context $Context -WingetPath $wg
    foreach ($i in $ex.Items) { Write-AutEvent -Stage 'S04' -Module 'Snapshot' -Kind $(if ($i.Ok) { 'info' } else { 'failed' }) -Target $i.Name -Evidence $i.Path -Message ($(if ($i.Ok) { 'exported' } else { 'EXPORT FAILED' }) + ' ' + $i.Detail) | Out-Null }
    Write-AutEvent -Stage 'S04' -Module 'Snapshot' -Kind 'info' -Target 'snapshot manifest' -Evidence $ex.Manifest -Message ('' + $ex.FileCount + ' file(s) hashed; manifest parses=' + $ex.ManifestOk) | Out-Null
    if (@($ex.Items | Where-Object { -not $_.Ok }).Count -gt 0 -or -not $ex.ManifestOk) {
        $Context.Aborted = $true
        $Context.AbortReason = 'a snapshot export failed: the before-state is incomplete'
        Write-AutEvent -Stage 'S04' -Module 'Snapshot' -Kind 'failed' -Target 'snapshot' -Message ('ABORT all later write stages: ' + $Context.AbortReason) | Out-Null
        return
    }
    $Context.SnapshotOk = $true   # the ONLY place this gets set - the orchestrator gates every write stage on it
    # Time first, then DNS (the user's call): right after the snapshot, since the DNS
    # undo needs snapshot\dns_before.json, and before any other write stage.
    if ($null -ne (Get-Command -Name Invoke-AutFoundationRepairs -ErrorAction SilentlyContinue)) {   # presence test (some unit tests don't load Repair)
        Invoke-AutCheck -Stage 'S04' -Module 'Repair' -Name 'time and DNS repair (first)' -Context $Context -Block { Invoke-AutFoundationRepairs -Context $Context -Stage 'S04' } | Out-Null
    }
}

Export-ModuleMember -Function Invoke-Stage
