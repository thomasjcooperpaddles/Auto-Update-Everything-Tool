# Snapshot.psm1 - the verified restore point and the before-state (S04).
#   - DisableSR policy = no restore point possible = exit 3. Policy isn't overridden.
#   - there's no "System Restore is on" flag and an empty point list means nothing,
#     so the only proof is a point we created and then found. Turning protection on
#     isn't instant, hence the retry.
#   - SystemRestorePointCreationFrequency is ABSENT by default (acts like 1440 min);
#     0 lifts the limit. A blocked Checkpoint-Computer "succeeds" with a WARNING and
#     hands back the OLD point - so verify by description, age under 5 min AND a
#     sequence above the pre-run max.
#   - netsh advfirewall import replaces the whole policy, so the per-rule JSON is the
#     real undo; the .wfw is only a full-policy fallback.
#   - reg import never deletes values added later, so keys that didn't exist get recorded.

Set-StrictMode -Version 2.0

$script:SrKey = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
$script:SrPolicyKey = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\SystemRestore'

function Get-AutSystemRestorePolicy {
    # Read only.
    $r = [ordered]@{ DisableSR = $false; DisableConfig = $false }
    if (Test-Path -LiteralPath $script:SrPolicyKey) {
        $v = Get-ItemProperty -LiteralPath $script:SrPolicyKey
        $n = @(Get-AutPropertyNames $v)
        if ($n -contains 'DisableSR') { $r.DisableSR = ([int]$v.DisableSR -eq 1) }
        if ($n -contains 'DisableConfig') { $r.DisableConfig = ([int]$v.DisableConfig -eq 1) }
    }
    return [pscustomobject]$r
}

function Get-AutFrequencyValue {
    # Read only.
    if (-not (Test-Path -LiteralPath $script:SrKey)) { return [pscustomobject]@{ Existed = $false; Value = $null } }
    $v = Get-ItemProperty -LiteralPath $script:SrKey
    if (@(Get-AutPropertyNames $v) -contains 'SystemRestorePointCreationFrequency') { return [pscustomobject]@{ Existed = $true; Value = [int]$v.SystemRestorePointCreationFrequency } }
    return [pscustomobject]@{ Existed = $false; Value = $null }
}

$script:SrQueryTimeoutSec = 180     # Get-ComputerRestorePoint / Enable-ComputerRestore
$script:SrCreateTimeoutSec = 900    # Checkpoint-Computer (VSS snapshot of C:)
$script:SrLastTimeout = $null       # set when a System Restore call had to be stopped (hung)

function Get-AutRestorePoints {
    # Newest restore points; empty when none or protection is off. Under a time limit -
    # this query once hung for over an hour on the VM.
    $out = New-Object System.Collections.ArrayList
    $r = Invoke-AutTimedBlock -Name 'Get-ComputerRestorePoint' -TimeoutSec $script:SrQueryTimeoutSec -Block {
        try { @(Get-ComputerRestorePoint -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Seq = [int]$_.SequenceNumber; Desc = [string]$_.Description; Time = [string]$_.CreationTime } }) } catch { @() }
    }
    if ($r.TimedOut) { $script:SrLastTimeout = $r.Error; return @() }
    foreach ($p in @($r.Output)) {
        if ($null -eq $p -or -not $p.PSObject.Properties['Seq']) { continue }
        # Off or no points both count as "none"; creating one is the proof.
        try { [void]$out.Add([pscustomobject]@{ Sequence = [int]$p.Seq; Description = [string]$p.Desc; Created = ([Management.ManagementDateTimeConverter]::ToDateTime([string]$p.Time)).ToUniversalTime() }) } catch { }
    }
    return $out.ToArray()
}

function Test-AutRestorePointVerified {
    # Pure. Newest point is ours, under MaxAgeMinutes old, sequence above PreviousMax?
    param([object[]]$Points = @(), [Parameter(Mandatory = $true)][string]$Description, [int]$PreviousMax = 0, [datetime]$NowUtc = [DateTime]::UtcNow, [int]$MaxAgeMinutes = 5)
    $p = @($Points | Sort-Object Sequence -Descending | Select-Object -First 1)
    if ($p.Count -eq 0) { return [pscustomobject]@{ Verified = $false; Reason = 'no restore points listed' } }
    $n = $p[0]
    if ($n.Description -ne $Description) { return [pscustomobject]@{ Verified = $false; Reason = ('newest point is "' + $n.Description + '", not ours') } }
    if ($n.Sequence -le $PreviousMax) { return [pscustomobject]@{ Verified = $false; Reason = ('sequence ' + $n.Sequence + ' is not above the pre-run maximum ' + $PreviousMax + ' (blocked by the frequency limit?)') } }
    if (($NowUtc - $n.Created).TotalMinutes -gt $MaxAgeMinutes) { return [pscustomobject]@{ Verified = $false; Reason = ('newest point is older than ' + $MaxAgeMinutes + ' min') } }
    return [pscustomobject]@{ Verified = $true; Reason = ('restore point ' + $n.Sequence + ' verified') }
}

# This one took a lot of VM runs. Twice the restore point collided with Windows' OWN
# servicing (TiWorker making its own restore point for a background update): a query
# hung, then Checkpoint-Computer didn't come back in 15 min. So S04 waits (bounded)
# for servicing to go quiet first, and again before its one retry. Then a retry hung
# anyway: TiWorker had gone and IsBusy was false, but wuaucltcore / DismHost / the WU
# agent were still chewing CPU. So "busy" now includes their CPU use, and quiet has to
# hold for two checks in a row.
$script:ServicingCpuNames = @('TrustedInstaller', 'DismHost', 'wuaucltcore', 'MoUsoCoreWorker', 'svc:wuauserv')

function Test-AutServicingCpuBusy {
    # Pure. Busy when the servicing processes used MinPercent of one core over the window.
    param([int64]$DeltaMs, [int]$WindowSec, [int]$MinPercent = 20)
    if ($WindowSec -le 0) { return $false }
    return ($DeltaMs -ge ([int64]$WindowSec * 10 * $MinPercent))
}

function Test-AutServicingBusy {
    # Read only. TiWorker, WU installer IsBusy, servicing CPU.
    param([int]$CpuWindowSec = 10)
    $why = New-Object System.Collections.ArrayList
    if (@(Get-Process -Name 'TiWorker' -ErrorAction SilentlyContinue).Count -gt 0) { [void]$why.Add('TiWorker (Windows Modules Installer) is running') }   # presence test
    $b = Invoke-AutTimedBlock -Name 'WU installer IsBusy' -TimeoutSec 60 -Block { try { [bool](New-Object -ComObject Microsoft.Update.Installer).IsBusy } catch { $false } }
    if ($b.TimedOut) { [void]$why.Add('the Windows Update installer did not answer') }
    elseif (@($b.Output | Where-Object { $_ -eq $true }).Count -gt 0) { [void]$why.Add('the Windows Update installer is busy') }
    if ($CpuWindowSec -gt 0 -and $null -ne (Get-Command -Name Get-AutProcessCpuMs -ErrorAction SilentlyContinue)) {   # presence test (unit tests may load this module on its own)
        $c0 = Get-AutProcessCpuMs -Names $script:ServicingCpuNames
        Start-Sleep -Seconds $CpuWindowSec
        $d = (Get-AutProcessCpuMs -Names $script:ServicingCpuNames) - $c0
        if ($d -lt 0) { $d = 0 }   # a process ended in between
        if (Test-AutServicingCpuBusy -DeltaMs $d -WindowSec $CpuWindowSec) { [void]$why.Add('Windows Update / servicing processes are working (' + [int]($d / 1000) + ' CPU-s in ' + $CpuWindowSec + ' s)') }
    }
    return [pscustomobject]@{ Busy = ($why.Count -gt 0); Why = ($why -join '; ') }
}

function Wait-AutServicingQuiet {
    # Waits until servicing is quiet twice in a row (at most MaxMinutes), with a note in
    # the log every 5 min - a silent 20-min wait looked like a hang.
    param([int]$MaxMinutes = 20, [int]$PollSec = 20, [string]$Stage = 'S04', [string]$Purpose = 'restore point', [int]$CpuWindowSec = 10)
    $sw = [Diagnostics.Stopwatch]::StartNew(); $last = ''; $quietRuns = 0; $nextNote = 300
    $canLog = ($null -ne (Get-Command -Name Write-AutEvent -ErrorAction SilentlyContinue))   # presence test
    while ($true) {
        $t = Test-AutServicingBusy -CpuWindowSec $CpuWindowSec
        if (-not $t.Busy) {
            $quietRuns++
            if ($quietRuns -ge 2 -or $MaxMinutes -le 0) { return [pscustomobject]@{ Quiet = $true; WaitedSec = [int]$sw.Elapsed.TotalSeconds; Why = $last } }
        } else { $quietRuns = 0; $last = $t.Why }
        if ($sw.Elapsed.TotalMinutes -ge $MaxMinutes) { return [pscustomobject]@{ Quiet = ($quietRuns -gt 0); WaitedSec = [int]$sw.Elapsed.TotalSeconds; Why = $last } }
        if ($canLog -and $sw.Elapsed.TotalSeconds -ge $nextNote) {
            $nextNote += 300
            Write-AutEvent -Stage $Stage -Module 'Snapshot' -Kind 'info' -Target 'servicing quiet' -Message ('still waiting before the ' + $Purpose + ': ' + [int]$sw.Elapsed.TotalMinutes + ' of ' + $MaxMinutes + ' min (' + $last + ')') | Out-Null
        }
        Start-Sleep -Seconds $PollSec
    }
}

function New-AutVerifiedRestorePoint {
    # The whole S04 restore-point sequence.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'restore point'
    $ErrorActionPreference = 'Stop'
    $changes = New-Object System.Collections.ArrayList
    $pol = Get-AutSystemRestorePolicy
    if ($pol.DisableSR) { return [pscustomobject]@{ Ok = $false; Reason = 'System Restore is disabled by policy (DisableSR): no restore point possible'; Changes = @(); Sequence = $null } }
    $desc = 'AutoUpdateTool ' + $Context.RunId
    $script:SrLastTimeout = $null
    $prevMax = 0; foreach ($p in @(Get-AutRestorePoints)) { if ($p.Sequence -gt $prevMax) { $prevMax = $p.Sequence } }
    if ($script:SrLastTimeout) { return [pscustomobject]@{ Ok = $false; Reason = ('System Restore did not answer (' + $script:SrLastTimeout + '; VSS busy or hung). Restart, wait a few minutes, then run again'); Changes = @(); Sequence = $null } }
    # Lift the frequency limit just for our point.
    $f = Get-AutFrequencyValue
    if (-not (Test-Path -LiteralPath $script:SrKey)) { New-Item -Path $script:SrKey -Force | Out-Null }
    New-ItemProperty -LiteralPath $script:SrKey -Name 'SystemRestorePointCreationFrequency' -PropertyType DWord -Value 0 -Force | Out-Null
    $revert = $(if ($f.Existed) { 'set SystemRestorePointCreationFrequency=' + $f.Value } else { 'delete SystemRestorePointCreationFrequency' })
    [void]$changes.Add([pscustomobject]@{ Target = 'SystemRestorePointCreationFrequency'; Before = $(if ($f.Existed) { $f.Value } else { 'absent' }); After = 0; Revert = $revert })
    Add-AutRunOnlySetting -Context $Context -Kind 'RestoreFrequency' -Data ([ordered]@{ existed = $f.Existed; value = $f.Value })
    # Create; if it doesn't verify (protection may be off), turn protection on and retry.
    $attempt = 0; $ver = $null; $warn = $null
    $quiet = Wait-AutServicingQuiet -MaxMinutes 20
    $Context['RestorePointWaits'] = @([ordered]@{ before = 'first attempt'; quiet = $quiet.Quiet; waited_sec = $quiet.WaitedSec; why = $quiet.Why })
    $timeoutRetried = $false
    while ($attempt -lt 3) {
        $attempt++
        # Every call has a time limit. A Checkpoint-Computer that times out gets ONE
        # retry once servicing is quiet; a second timeout or a hung query stops here -
        # fail safe, the write stages are aborted and the reason says what to do.
        $cp = Invoke-AutTimedBlock -Name 'Checkpoint-Computer' -TimeoutSec $script:SrCreateTimeoutSec -ArgumentList @($desc) -Block {
            param($d)
            $w = $null; $e = $null
            Checkpoint-Computer -Description $d -RestorePointType MODIFY_SETTINGS -WarningVariable w -WarningAction SilentlyContinue -ErrorAction SilentlyContinue -ErrorVariable e   # presence test: warnings/errors are returned below
            [pscustomobject]@{ Warn = @($w | ForEach-Object { [string]$_ }); Err = @($e | ForEach-Object { [string]$_ }) }
        }
        if ($cp.TimedOut) {
            # One retry, after servicing goes quiet (usually it's Windows' own restore
            # point holding VSS).
            if (-not $timeoutRetried) {
                $timeoutRetried = $true
                # ...unless a VSS writer is still not stable: three runs failed on the
                # SAME lock (System Writer "[5] Waiting for completion") and the retry
                # only burned another 15-30 min before the same abort.
                $wr = $null
                try { $wr = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\vssadmin.exe') -ArgumentList @('list', 'writers') -Name 'vssadmin-writers-after-timeout' -TimeoutSec 90 -ArtifactDir (Join-Path $Context.RunFolder 'artifacts') } catch { $wr = $null }
                if ($null -ne $wr -and -not $wr.TimedOut) {
                    $ws = Get-AutVssWriterSummary -Text $wr.StdOut
                    if (Test-AutVssWriterStuck -Summary $ws) {
                        $Context['RestorePointWaits'] = @($Context['RestorePointWaits']) + @([ordered]@{ before = 'no retry: a VSS writer is still not stable'; writers = $ws; timeout = $cp.Error })
                        $script:SrLastTimeout = ($cp.Error + '; no retry: ' + $ws); break
                    }
                }
                $q2 = Wait-AutServicingQuiet -MaxMinutes 15
                $Context['RestorePointWaits'] = @($Context['RestorePointWaits']) + @([ordered]@{ before = 'retry after a timeout'; quiet = $q2.Quiet; waited_sec = $q2.WaitedSec; why = $q2.Why; timeout = $cp.Error })
                $attempt--
                continue
            }
            $script:SrLastTimeout = $cp.Error; break
        }
        $o = @($cp.Output | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Warn'] }) | Select-Object -Last 1
        $warn = $(if ($o) { @($o.Warn) } else { @() }); $cpErr = $(if ($o) { @($o.Err) } else { @() }); if ($cp.Error) { $cpErr = @($cpErr) + @($cp.Error) }
        $ver = Test-AutRestorePointVerified -Points @(Get-AutRestorePoints) -Description $desc -PreviousMax $prevMax
        if ($script:SrLastTimeout) { break }
        if ($ver.Verified) { break }
        if ($attempt -eq 1) {
            $en = Invoke-AutTimedBlock -Name 'Enable-ComputerRestore' -TimeoutSec $script:SrQueryTimeoutSec -ArgumentList @($env:SystemDrive + '\') -Block { param($drv) Enable-ComputerRestore -Drive $drv -ErrorAction Stop }
            if ($en.TimedOut) { $script:SrLastTimeout = $en.Error; break }
            [void]$changes.Add([pscustomobject]@{ Target = ('System Protection ' + $env:SystemDrive); Before = 'unverified/off'; After = 'enabled'; Revert = 'stays enabled (scope S04.1)' })
        }
        Start-Sleep -Seconds 15
    }
    # Put the frequency value back straight away, not at S15: it's machine-wide, and
    # while it's 0 every WU install this run makes its own full restore point and grabs
    # the VSS lock again. The before-value comes from the run-only record (first value
    # wins), so a resumed S04 never "restores" the 0 it set itself. S15 tries again if
    # this fails (harmless twice).
    $fb = $null; foreach ($x in @($Context['RunOnlySettings'])) { if ($null -ne $x -and $x.kind -eq 'RestoreFrequency') { $fb = $x.data; break } }
    if ($null -eq $fb) { $fb = [ordered]@{ existed = $f.Existed; value = $f.Value } }
    try { $pb = Restore-AutRestoreFrequency -Context $Context -Data $fb; [void]$changes.Add([pscustomobject]@{ Target = 'SystemRestorePointCreationFrequency'; Before = 0; After = $(if ([bool]$fb.existed) { $fb.value } else { 'absent' }); Revert = ('put back right after the restore point: ' + $pb) }) }
    catch { [void]$changes.Add([pscustomobject]@{ Target = 'SystemRestorePointCreationFrequency'; Before = 0; After = 0; Revert = ('putting it back right after the restore point failed (' + $_.Exception.Message + '); S15 puts it back') }) }
    if ($script:SrLastTimeout) {
        # Say WHICH lock: VSS writer states and the VSS / System Restore / volsnap
        # events go to the artifacts.
        $vss = Save-AutVssEvidence -ArtifactDir (Join-Path $Context.RunFolder 'artifacts') -SinceUtc ([DateTime]::UtcNow.AddHours(-2))
        return [pscustomobject]@{ Ok = $false; Reason = ('System Restore did not answer (' + $script:SrLastTimeout + '; VSS busy or hung, often while Windows Update makes its own restore point). Restart, wait a few minutes, then run again' + $(if ($vss.Summary) { '. VSS evidence: ' + $vss.Summary } else { '' })); Changes = $changes.ToArray(); Sequence = $null; VssEvidence = $vss }
    }
    $why = $(if ($null -ne $ver) { $ver.Reason } else { 'no verification' })
    if ($null -eq $ver -or -not $ver.Verified) {
        if (@($warn).Count -gt 0) { $why = $why + '; warning: ' + (@($warn | ForEach-Object { [string]$_ }) -join ' | ') }
        if (@($cpErr).Count -gt 0) { $why = $why + '; error: ' + (@($cpErr | ForEach-Object { [string]$_ }) -join ' | ') }
    }
    $seq = $null; if ($null -ne $ver -and $ver.Verified) { $seq = (@(Get-AutRestorePoints) | Sort-Object Sequence -Descending | Select-Object -First 1).Sequence }
    return [pscustomobject]@{ Ok = [bool]($null -ne $ver -and $ver.Verified); Reason = $why; Changes = $changes.ToArray(); Sequence = $seq }
}

function Get-AutVssWriterSummary {
    # Pure. "vssadmin list writers" -> a one-line summary. Its text is translated, so
    # nothing English is matched: each writer is 5 "label: value" lines (1 = name,
    # 4 = state, 5 = last error), the state starts with its number ("[1]" = stable), and
    # an error text that differs from what most writers say gets listed.
    param([AllowEmptyString()][string]$Text)
    $blocks = @(([string]$Text) -split '(?:\r?\n[ \t]*){2,}' | Where-Object { ([regex]::Matches($_, '(?m)^\s*[^:\r\n]+:[ \t]')).Count -ge 5 })
    if ($blocks.Count -eq 0) { return 'writer list not readable' }
    $rows = New-Object System.Collections.ArrayList
    foreach ($b in $blocks) {
        $vals = @([regex]::Matches($b, '(?m)^\s*[^:\r\n]+:[ \t]*(.*?)\s*$') | ForEach-Object { $_.Groups[1].Value })
        if ($vals.Count -ge 5) { [void]$rows.Add([pscustomobject]@{ Name = $vals[0].Trim("'"); State = $vals[3]; Err = $vals[4] }) }
    }
    $common = (@($rows | Group-Object Err | Sort-Object Count -Descending) | Select-Object -First 1).Name
    $bad = New-Object System.Collections.ArrayList
    foreach ($w in $rows) { if ($w.State -notmatch '^\[1\]' -or ($rows.Count -gt 2 -and $w.Err -ne $common)) { [void]$bad.Add($w.Name + ' (' + $w.State + ', ' + $w.Err + ')') } }
    return ('' + $blocks.Count + ' writer(s); ' + $(if ($bad.Count -eq 0) { 'all stable, no error' } else { 'not stable / with error: ' + (@($bad) -join '; ') }))
}

function Test-AutVssWriterStuck {
    # Pure. Does the summary name a writer that isn't stable?
    param([AllowEmptyString()][string]$Summary)
    return ([string]$Summary -match 'not stable / with error: .*\(\[(?!1\])\d+\]')
}

function Save-AutVssEvidence {
    # Read only. After a System Restore timeout: writer states plus VSS / System Restore /
    # volsnap events, to tell "VSS busy" (a writer working, Windows' own restore point)
    # from "VSS broken" (writer errors, 12289 / 8193).
    param([Parameter(Mandatory = $true)][string]$ArtifactDir, [Parameter(Mandatory = $true)][datetime]$SinceUtc)
    $files = New-Object System.Collections.ArrayList
    $parts = New-Object System.Collections.ArrayList
    try {
        $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\vssadmin.exe') -ArgumentList @('list', 'writers') -Name 'vssadmin-list-writers' -TimeoutSec 90 -ArtifactDir $ArtifactDir
        if ($r.StdOutFile) { [void]$files.Add($r.StdOutFile) }
        [void]$parts.Add($(if ($r.TimedOut) { 'vssadmin did not answer in 90 s' } else { Get-AutVssWriterSummary -Text $r.StdOut }))
    } catch { [void]$parts.Add('vssadmin failed: ' + $_.Exception.Message) }
    try {
        $since = $SinceUtc.ToLocalTime()
        $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'VSS'; StartTime = $since } -MaxEvents 50 -ErrorAction SilentlyContinue) + @(Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Microsoft-Windows-SystemRestore'; StartTime = $since } -MaxEvents 50 -ErrorAction SilentlyContinue) + @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'volsnap'; StartTime = $since } -MaxEvents 50 -ErrorAction SilentlyContinue)   # presence test: no events = empty
        $ev = @($ev | Where-Object { $null -ne $_ } | Sort-Object TimeCreated)
        if (-not (Test-Path -LiteralPath $ArtifactDir)) { New-Item -ItemType Directory -Path $ArtifactDir -Force | Out-Null }
        $p = Join-Path $ArtifactDir ('vss_events_' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss') + '.txt')
        $lines = @($ev | ForEach-Object { $_.TimeCreated.ToUniversalTime().ToString('o') + ' ' + $_.ProviderName + ' ' + $_.Id + ' ' + $_.LevelDisplayName + ': ' + (([string]$_.Message) -replace '\s+', ' ') })
        [IO.File]::WriteAllLines($p, [string[]]@($lines), (New-Object Text.UTF8Encoding($false)))
        [void]$files.Add($p)
        $ids = @($ev | Group-Object { $_.ProviderName + ' ' + $_.Id } | ForEach-Object { $_.Name + ' x' + $_.Count })
        [void]$parts.Add('' + $ev.Count + ' VSS / System Restore / volsnap event(s)' + $(if ($ids.Count -gt 0) { ': ' + ($ids -join ', ') } else { '' }))
    } catch { [void]$parts.Add('events not readable: ' + $_.Exception.Message) }
    return [pscustomobject]@{ Files = $files.ToArray(); Summary = (@($parts) -join '; ') }
}

function Add-AutRunOnlySetting {
    # Records a setting S15 has to put back.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Kind, $Data)
    if (-not $Context.ContainsKey('RunOnlySettings') -or $null -eq $Context['RunOnlySettings']) { $Context['RunOnlySettings'] = New-Object System.Collections.ArrayList }
    foreach ($x in $Context['RunOnlySettings']) { if ($x.kind -eq $Kind) { return } }   # first value wins - that's the real before-state
    [void]$Context['RunOnlySettings'].Add([ordered]@{ kind = $Kind; data = $Data })
    # Saved to disk straight away, so the watchdog can put it back even if this
    # same stage hangs later.
    if ($null -ne (Get-Command -Name Save-AutRunOnlySettings -ErrorAction SilentlyContinue)) { Save-AutRunOnlySettings -Context $Context }   # presence test (unit tests load this module on its own)
}

function Restore-AutRestoreFrequency {
    # Puts the frequency value back exactly as it was.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$Data)
    Assert-AutWriteAllowed -Context $Context -What 'restore-point frequency restore'
    if ([bool]$Data.existed) { New-ItemProperty -LiteralPath $script:SrKey -Name 'SystemRestorePointCreationFrequency' -PropertyType DWord -Value ([int]$Data.value) -Force -ErrorAction Stop | Out-Null; return ('set back to ' + $Data.value) }
    if ((Get-AutFrequencyValue).Existed) { Remove-ItemProperty -LiteralPath $script:SrKey -Name 'SystemRestorePointCreationFrequency' -ErrorAction Stop }
    return 'deleted (it did not exist before the run)'
}

# DNS before-state
function ConvertTo-AutDnsMode {
    # Pure. NameServer / DhcpNameServer -> Static or DHCP + servers.
    param([AllowEmptyString()][string]$NameServer, [AllowEmptyString()][string]$DhcpNameServer)
    $ns = @(([string]$NameServer -split '[,\s]+') | Where-Object { $_ })
    $dh = @(([string]$DhcpNameServer -split '[,\s]+') | Where-Object { $_ })
    if ($ns.Count -gt 0) { return [pscustomobject]@{ Mode = 'Static'; Servers = $ns } }
    return [pscustomobject]@{ Mode = 'DHCP'; Servers = $dh }
}

function Get-AutDnsSnapshot {
    $ErrorActionPreference = 'Stop'
    $out = New-Object System.Collections.ArrayList
    foreach ($a in @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' })) {
        $g = [string]$a.InterfaceGuid
        foreach ($fam in @(@{ F = 'IPv4'; K = ('HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\' + $g) }, @{ F = 'IPv6'; K = ('HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters\Interfaces\' + $g) })) {
            if (-not (Test-Path -LiteralPath $fam.K)) { continue }
            $v = Get-ItemProperty -LiteralPath $fam.K; $n = @(Get-AutPropertyNames $v)
            $m = ConvertTo-AutDnsMode -NameServer $(if ($n -contains 'NameServer') { [string]$v.NameServer } else { '' }) -DhcpNameServer $(if ($n -contains 'DhcpNameServer') { [string]$v.DhcpNameServer } else { '' })
            [void]$out.Add([pscustomobject]@{ InterfaceAlias = [string]$a.Name; InterfaceIndex = [int]$a.ifIndex; InterfaceGuid = $g; Family = $fam.F; Mode = $m.Mode; Servers = @($m.Servers) })
        }
    }
    return $out.ToArray()
}

function Restore-AutDns {
    # Puts one adapter's DNS back from the snapshot.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][object[]]$Entries)
    Assert-AutWriteAllowed -Context $Context -What 'DNS restore'
    $idx = [int]$Entries[0].InterfaceIndex
    $static = @($Entries | Where-Object { $_.Mode -eq 'Static' } | ForEach-Object { $_.Servers } | ForEach-Object { $_ })
    # ALWAYS reset first: with IPv4 on DHCP and IPv6 static, setting only the IPv6 list
    # left IPv4 on the new servers. -ErrorAction Stop because the stage's 'Stop' doesn't
    # reach into a module - a failed undo used to slip by and get logged as "reverted".
    Set-DnsClientServerAddress -InterfaceIndex $idx -ResetServerAddresses -ErrorAction Stop
    if ($static.Count -eq 0) { return 'reset to DHCP' }
    Set-DnsClientServerAddress -InterfaceIndex $idx -ServerAddresses $static -ErrorAction Stop
    return ('reset, then static ' + ($static -join ','))
}

# Before-state exports
function Export-AutSnapshot {
    # Writes the before-state into RunFolder\snapshot.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [string]$WingetPath)
    $ErrorActionPreference = 'Stop'
    $dir = Join-Path $Context.RunFolder 'snapshot'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
    $art = Join-Path $Context.RunFolder 'artifacts'
    $utf8 = New-Object Text.UTF8Encoding($false)
    $items = New-Object System.Collections.ArrayList
    $add = { param($n, $p, $ok, $d) [void]$items.Add([pscustomobject]@{ Name = $n; Path = $p; Ok = $ok; Detail = $d }) }
    # Each export runs on its own: one that throws is recorded as failed WITH its error
    # (S04 still aborts the writes later), and the rest still run - so you can see
    # exactly which part of the before-state is missing.
    $one = { param($n, $sb) try { & $sb } catch { [void]$items.Add([pscustomobject]@{ Name = $n; Path = $null; Ok = $false; Detail = ('threw ' + $_.Exception.GetType().Name + ': ' + ([string]$_.Exception.Message).Trim() + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')') }) } }

    & $one 'winget export' { if ($WingetPath) {
        $p = Join-Path $dir 'apps_before.json'
        $r = Invoke-AutWingetCall -WingetPath $WingetPath -ArgumentList @('export', '-o', $p, '--include-versions', '--accept-source-agreements', '--disable-interactivity') -Name 'winget-export' -TimeoutSec 600 -ArtifactDir $art   # retries 0x80071130 once
        $ok = $false; try { $ok = ($null -ne ([IO.File]::ReadAllText($p) | ConvertFrom-Json)) } catch { $ok = $false }
        $detail = 'exit ' + $r.ExitCodeHex
        if (-not $ok) {
            # winget export needs its source: with dead DNS it failed and S04 aborted
            # EVERY write stage, so an offline PC got no offline repairs at all. The
            # installed-program list from the uninstall registry is the same before-state
            # (a winget upgrade has no file-level undo anyway), so that counts instead.
            $arpPath = Join-Path $dir 'apps_before_registry.json'
            $arp = @(Get-AutArpEntries)
            [IO.File]::WriteAllText($arpPath, (ConvertTo-Json -InputObject $arp -Depth 3), $utf8)
            $ok = ($arp.Count -gt 0 -and $null -ne ([IO.File]::ReadAllText($arpPath) | ConvertFrom-Json))
            $p = $arpPath
            $detail = 'winget export failed (exit ' + $r.ExitCodeHex + ', winget source unreachable?); ' + $arp.Count + ' installed program(s) saved from the uninstall registry instead'
        }
        & $add 'winget export' $p $ok $detail
    } }
    & $one 'driver export' {
        $drv = Join-Path $dir 'drivers'; New-Item -ItemType Directory -Path $drv -Force | Out-Null
        $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\pnputil.exe') -ArgumentList @('/export-driver', '*', $drv) -Name 'pnputil-export' -TimeoutSec 1800 -ArtifactDir $art
        $sz = (@(Get-ChildItem -LiteralPath $drv -Recurse -File | Measure-Object -Property Length -Sum).Sum)
        & $add 'driver export' $drv ($r.ExitCode -eq 0) ('exit ' + $r.ExitCode + ', ' + [math]::Round([double]$sz / 1MB, 1) + ' MB')
    }
    & $one 'firewall .wfw (full-policy fallback)' {
        $wfw = Join-Path $dir 'firewall_before.wfw'
        $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\netsh.exe') -ArgumentList @('advfirewall', 'export', $wfw) -Name 'netsh-fw-export' -TimeoutSec 300 -ArtifactDir $art
        & $add 'firewall .wfw (full-policy fallback)' $wfw ((Test-Path -LiteralPath $wfw) -and $r.ExitCode -eq 0) ('exit ' + $r.ExitCode)
    }
    & $one 'firewall rules JSON (per-rule revert)' {
        $fwj = Join-Path $dir 'firewall_rules_before.json'
        $inv = @(Get-AutFirewallInventory)
        $Context.FirewallBefore = $inv
        [IO.File]::WriteAllText($fwj, (ConvertTo-Json -InputObject $inv -Depth 6), $utf8)
        & $add 'firewall rules JSON (per-rule revert)' $fwj ($inv.Count -gt 0) ('' + $inv.Count + ' rules')
    }
    & $one 'DNS per adapter' {
        $dns = Join-Path $dir 'dns_before.json'
        $snap = @(Get-AutDnsSnapshot)
        [IO.File]::WriteAllText($dns, (ConvertTo-Json -InputObject $snap -Depth 5), $utf8)
        & $add 'DNS per adapter' $dns $true ('' + $snap.Count + ' adapter/family entries')
    }
    & $one 'service start types' {
        $svc = Join-Path $dir 'services_before.json'
        $sv = @(Get-CimInstance -ClassName Win32_Service | ForEach-Object { [ordered]@{ name = [string]$_.Name; start_mode = [string]$_.StartMode; delayed = $(if (@(Get-AutPropertyNames $_) -contains 'DelayedAutoStart') { [bool]$_.DelayedAutoStart } else { $null }); state = [string]$_.State } })
        [IO.File]::WriteAllText($svc, (ConvertTo-Json -InputObject $sv -Depth 4), $utf8)
        & $add 'service start types' $svc ($sv.Count -gt 0) ('' + $sv.Count + ' services')
    }
    & $one 'power scheme' {
        $pw = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\powercfg.exe') -ArgumentList @('/getactivescheme') -Name 'powercfg-active' -TimeoutSec 60 -ArtifactDir $art
        $guid = $null; $m = [regex]::Match([string]$pw.StdOut, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'); if ($m.Success) { $guid = $m.Value }
        $pwf = Join-Path $dir 'power_before.json'
        [IO.File]::WriteAllText($pwf, (ConvertTo-Json -InputObject ([ordered]@{ active_scheme = $guid }) -Depth 3), $utf8)
        & $add 'power scheme' $pwf ($null -ne $guid) ([string]$guid)
    }
    # Registry keys a planned fix or privacy setting will touch. One try per key.
    $keys = @()
    if ($Context.ContainsKey('SnapshotRegistryKeys') -and $null -ne $Context['SnapshotRegistryKeys']) { $keys = @($Context['SnapshotRegistryKeys']) }
    $absent = New-Object System.Collections.ArrayList
    $i = 0
    foreach ($k in $keys) {
        $i++
        & $one ('reg export ' + $k) {
            $ps = 'Registry::' + $k
            if (-not (Test-Path -LiteralPath $ps)) { [void]$absent.Add($k); return }
            $out = Join-Path $dir ('reg_' + $i + '.reg')
            $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\reg.exe') -ArgumentList @('export', $k, $out, '/y') -Name ('reg-export-' + $i) -TimeoutSec 120 -ArtifactDir $art
            & $add ('reg export ' + $k) $out ($r.ExitCode -eq 0 -and (Test-Path -LiteralPath $out)) ('exit ' + $r.ExitCode + $(if ($r.ExitCode -ne 0) { ': ' + ([string]$r.StdErr).Trim() } else { '' }))
        }
    }
    & $one 'registry keys absent before' {
        $abs = Join-Path $dir 'reg_absent_before.json'
        [IO.File]::WriteAllText($abs, (ConvertTo-Json -InputObject @($absent.ToArray()) -Depth 2), $utf8)
        & $add 'registry keys absent before (undo deletes them)' $abs $true ('' + $absent.Count + ' key(s)')
    }

    # Manifest: every file with size + SHA-256, read back.
    $files = @(Get-ChildItem -LiteralPath $dir -Recurse -File | Where-Object { $_.Name -ne 'manifest.json' } | ForEach-Object { [ordered]@{ path = $_.FullName.Substring($dir.Length + 1); size = $_.Length; sha256 = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant() } })
    $mf = Join-Path $dir 'manifest.json'
    [IO.File]::WriteAllText($mf, (ConvertTo-Json -InputObject ([ordered]@{ run_id = $Context.RunId; files = $files }) -Depth 4), $utf8)
    $okMf = $null -ne ([IO.File]::ReadAllText($mf) | ConvertFrom-Json)
    return [pscustomobject]@{ Items = $items.ToArray(); Manifest = $mf; ManifestOk = $okMf; FileCount = $files.Count }
}

Export-ModuleMember -Function Get-AutVssWriterSummary, Test-AutVssWriterStuck, Save-AutVssEvidence, Test-AutServicingCpuBusy, Test-AutServicingBusy, Wait-AutServicingQuiet, Get-AutSystemRestorePolicy, Get-AutFrequencyValue, Get-AutRestorePoints, Test-AutRestorePointVerified, New-AutVerifiedRestorePoint, Add-AutRunOnlySetting, Restore-AutRestoreFrequency, ConvertTo-AutDnsMode, Get-AutDnsSnapshot, Restore-AutDns, Export-AutSnapshot
