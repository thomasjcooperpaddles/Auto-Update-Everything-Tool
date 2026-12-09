# Integrity.psm1 - read-only OS integrity check: DISM CheckHealth -> ScanHealth, then
# sfc /verifyonly. Neither tool documents its exit codes, so the verdict comes from
# DISM's ImageHealthState (same in every language) and the [SR] lines sfc adds to
# CBS.log (read from the offset noted before sfc starts, opened shared). Heads up:
# "Repairing corrupted file" in verify mode does NOT mean anything got repaired.

Set-StrictMode -Version 2.0

function Invoke-AutDismHealthCheck {
    # CheckHealth then ScanHealth in a job with a time limit.
    # ImageHealthState = Healthy / Repairable / NonRepairable.
    param([int]$TimeoutSec = 3600)
    $ErrorActionPreference = 'Stop'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $job = Start-Job -ScriptBlock {
        $c = Repair-WindowsImage -Online -CheckHealth -ErrorAction Stop
        $s = Repair-WindowsImage -Online -ScanHealth -ErrorAction Stop
        [pscustomobject]@{ Check = [string]$c.ImageHealthState; Scan = [string]$s.ImageHealthState }
    }
    $res = [ordered]@{ Ok = $false; Check = $null; Scan = $null; Error = $null; DurationMs = $null }
    if ($null -eq (Wait-Job -Job $job -Timeout $TimeoutSec)) {
        Stop-Job -Job $job
        $res.Error = ('timed out after ' + $TimeoutSec + ' s')
    } else {
        try {
            $o = Receive-Job -Job $job -ErrorAction Stop
            $res.Ok = $true; $res.Check = $o.Check; $res.Scan = $o.Scan
        } catch { $res.Error = $_.Exception.Message }
    }
    Remove-Job -Job $job -Force
    $res.DurationMs = [int64]$sw.ElapsedMilliseconds
    return [pscustomobject]$res
}

function Get-AutCbsLogLength {
    param([string]$Path = (Join-Path $env:windir 'Logs\CBS\CBS.log'))
    if (-not (Test-Path -LiteralPath $Path)) { return [int64]0 }
    return [int64](Get-Item -LiteralPath $Path).Length
}

function Read-AutCbsLogTail {
    # Text added after Offset, opened shared (TrustedInstaller may have it open).
    param([Parameter(Mandatory = $true)][int64]$Offset, [string]$Path = (Join-Path $env:windir 'Logs\CBS\CBS.log'))
    $ErrorActionPreference = 'Stop'
    if (-not (Test-Path -LiteralPath $Path)) { return [pscustomobject]@{ Text = ''; Rolled = $false } }
    $fs = New-Object System.IO.FileStream($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    try {
        $rolled = $false
        if ($fs.Length -lt $Offset) { $Offset = 0; $rolled = $true }   # the log rolled over (CbsPersist)
        [void]$fs.Seek($Offset, [IO.SeekOrigin]::Begin)
        $sr = New-Object System.IO.StreamReader($fs, [Text.Encoding]::UTF8)
        $t = $sr.ReadToEnd()
        return [pscustomobject]@{ Text = $t; Rolled = $rolled }
    } finally { $fs.Dispose() }
}

function ConvertFrom-AutSfcCbsLines {
    # Pure. [SR] lines -> what was verified and any violations.
    param([AllowEmptyString()][string]$Text)
    $sr = @(([string]$Text -split "`r?`n") | Where-Object { $_ -match '\[SR\]' })
    $viol = @($sr | Where-Object { $_ -match 'Repairing corrupted file|Cannot repair member file|Repaired file|corrupt' })
    $verified = 0
    foreach ($l in $sr) { $m = [regex]::Match($l, 'Verifying (\d+)'); if ($m.Success) { $verified += [int]$m.Groups[1].Value } }
    return [pscustomobject]@{ SrLines = $sr.Count; Verified = $verified; Violations = $viol; VerifyComplete = (@($sr | Where-Object { $_ -match 'Verify complete' }).Count -gt 0) }
}

function Test-AutKnownSfcFalsePositive {
    # Pure. Win11 24H2 before 26100.2152 flagged WebView2 files on every run (KB5044384 fixed it).
    param([int]$Build, [int]$Ubr, [string[]]$Violations = @())
    if ($Build -ne 26100 -or $Ubr -ge 2152 -or $Violations.Count -eq 0) { return $false }
    return (@($Violations | Where-Object { $_ -notmatch 'WebView' }).Count -eq 0)
}

function Invoke-AutSfcVerify {
    param([Parameter(Mandatory = $true)][string]$ArtifactDir, [int]$TimeoutSec = 3600)
    $ErrorActionPreference = 'Stop'
    $off = Get-AutCbsLogLength
    $sfc = Join-Path $env:SystemRoot 'System32\sfc.exe'
    # sfc writes UTF-16 to the console.
    $r = Invoke-AutTool -FilePath $sfc -ArgumentList @('/verifyonly') -Name 'sfc-verifyonly' -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir -Encoding Unicode
    $tail = Read-AutCbsLogTail -Offset $off
    $cbsFile = Join-Path $ArtifactDir 'cbs_sfc_window.log'
    [IO.File]::WriteAllText($cbsFile, $tail.Text, (New-Object Text.UTF8Encoding($false)))
    $parsed = ConvertFrom-AutSfcCbsLines -Text $tail.Text
    return [pscustomobject]@{ Ran = $true; ExitCode = $r.ExitCode; TimedOut = $r.TimedOut; Rolled = $tail.Rolled; Parsed = $parsed; Evidence = $cbsFile; Console = $r.StdOutFile }
}

# When to run the FULL scan (DISM ScanHealth + sfc = ~80 % of an audit run, 11.9 + 10.8
# of 28.4 min on the VM): first time on a PC, after a big change, after a long gap
# (a month in real use), or when the last one found a problem - so a repair always
# gets confirmed by a fresh full scan next run. The age counts from the last FULL
# scan, not the last run. In between, S03 runs CheckHealth (seconds) and reuses the
# last full result.

function Get-AutIntegrityFingerprint {
    # Pure. The identity fields where a change counts as "big" for the OS files.
    param($Identity)
    if ($null -eq $Identity) { return $null }
    $g = { param($n) if (@($Identity.PSObject.Properties | ForEach-Object { $_.Name }) -contains $n) { $Identity.$n } else { $null } }
    return [ordered]@{ build = [string](& $g 'Build'); edition = [string](& $g 'EditionId'); install_date = [string](& $g 'InstallDate'); model = [string](& $g 'Model'); cpu = (@(& $g 'Cpu') -join '; ') }
}

function Get-AutFullScanDecision {
    # Pure. A clean full scan from earlier in THIS run (before a restart) isn't
    # repeated - one VM run scanned twice (22 + 27 min) because the first leg scanned
    # before S04 fixed a 2-day clock error, so the record looked "from the future".
    param($Record, $Fingerprint, [datetime]$NowUtc = [DateTime]::UtcNow, [double]$MaxAgeHours = 720, [string]$RunId = '')
    if ($null -ne $Record -and -not [string]::IsNullOrEmpty($RunId) -and @($Record.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'run_id' -and [string]$Record.run_id -eq $RunId -and @($Record.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'healthy' -and [bool]$Record.healthy) {
        return [pscustomobject]@{ Full = $false; Reason = 'clean full scan earlier in this same run (before the restart): not repeated; S12 verifies at the end'; AgeHours = $null }
    }
    if ($null -eq $Record) { return [pscustomobject]@{ Full = $true; Reason = 'first time this machine is scanned (no earlier full scan on the stick)'; AgeHours = $null } }
    $names = @($Record.PSObject.Properties | ForEach-Object { $_.Name })
    $when = [datetime]::MinValue
    if ($names -contains 'scanned_utc' -and [datetime]::TryParse([string]$Record.scanned_utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]'AdjustToUniversal, AssumeUniversal', [ref]$when)) { } else { return [pscustomobject]@{ Full = $true; Reason = 'earlier full-scan record unreadable'; AgeHours = $null } }
    $age = [math]::Round(($NowUtc - $when).TotalHours, 1)
    if ($null -ne $Fingerprint -and $names -contains 'fingerprint' -and $null -ne $Record.fingerprint) {
        $changed = @()
        foreach ($k in @($Fingerprint.Keys)) {
            $old = $null; if (@($Record.fingerprint.PSObject.Properties | ForEach-Object { $_.Name }) -contains $k) { $old = [string]$Record.fingerprint.$k }
            if ([string]$Fingerprint[$k] -ne [string]$old) { $changed += ($k + ' ' + $old + ' -> ' + $Fingerprint[$k]) }
        }
        if ($changed.Count -gt 0) { return [pscustomobject]@{ Full = $true; Reason = ('machine changed since the last full scan: ' + ($changed -join '; ')); AgeHours = $age } }
    } else { return [pscustomobject]@{ Full = $true; Reason = 'earlier full-scan record has no machine fingerprint'; AgeHours = $age } }
    if (-not ($names -contains 'healthy' -and [bool]$Record.healthy)) { return [pscustomobject]@{ Full = $true; Reason = 'the last full scan found a problem (or was incomplete): scanning again'; AgeHours = $age } }
    if ($age -lt 0) { return [pscustomobject]@{ Full = $true; Reason = 'last full scan is dated in the future (clock changed)'; AgeHours = $age } }
    if ($age -ge $MaxAgeHours) { return [pscustomobject]@{ Full = $true; Reason = ('last full scan ' + $age + ' h ago (limit ' + $MaxAgeHours + ' h)'); AgeHours = $age } }
    return [pscustomobject]@{ Full = $false; Reason = ('last full scan ' + $age + ' h ago was clean (limit ' + $MaxAgeHours + ' h), machine unchanged'); AgeHours = $age }
}

function ConvertTo-AutIntegrityRecord {
    # Pure. One full scan -> the record kept on the stick. healthy only when BOTH scans
    # finished and found nothing (a known sfc false positive counts as nothing).
    param($Dism, $Sfc, $Fingerprint, [bool]$KnownFalsePositive = $false, [datetime]$NowUtc = [DateTime]::UtcNow, [string]$RunId = '')
    $viol = @(); $complete = $false
    if ($null -ne $Sfc -and $null -ne $Sfc.Parsed) { $viol = @($Sfc.Parsed.Violations); $complete = [bool]$Sfc.Parsed.VerifyComplete }
    $dOk = ($null -ne $Dism -and [bool]$Dism.Ok)
    $healthy = ($dOk -and [string]$Dism.Scan -eq 'Healthy' -and $complete -and ($viol.Count -eq 0 -or $KnownFalsePositive))
    return [ordered]@{ scanned_utc = $NowUtc.ToString('yyyy-MM-ddTHH:mm:ssZ'); run_id = $RunId; fingerprint = $Fingerprint; healthy = $healthy; dism_check = $(if ($dOk) { [string]$Dism.Check } else { $null }); dism_scan = $(if ($dOk) { [string]$Dism.Scan } else { $null }); dism_error = $(if ($null -ne $Dism) { $Dism.Error } else { 'not run' }); sfc_violations = $viol.Count; sfc_verify_complete = $complete; sfc_known_false_positive = $KnownFalsePositive }
}

function Invoke-AutDismCheckHealth {
    # CheckHealth only (seconds): corruption Windows already knows about.
    param([int]$TimeoutSec = 600)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $job = Start-Job -ScriptBlock { [string](Repair-WindowsImage -Online -CheckHealth -ErrorAction Stop).ImageHealthState }
    $res = [ordered]@{ Ok = $false; Check = $null; Error = $null; DurationMs = $null }
    if ($null -eq (Wait-Job -Job $job -Timeout $TimeoutSec)) { Stop-Job -Job $job; $res.Error = ('timed out after ' + $TimeoutSec + ' s') }
    else { try { $res.Check = [string](Receive-Job -Job $job -ErrorAction Stop); $res.Ok = $true } catch { $res.Error = $_.Exception.Message } }
    Remove-Job -Job $job -Force
    $res.DurationMs = [int64]$sw.ElapsedMilliseconds
    return [pscustomobject]$res
}

Export-ModuleMember -Function Invoke-AutDismHealthCheck, Get-AutCbsLogLength, Read-AutCbsLogTail, ConvertFrom-AutSfcCbsLines, Test-AutKnownSfcFalsePositive, Invoke-AutSfcVerify, Get-AutIntegrityFingerprint, Get-AutFullScanDecision, ConvertTo-AutIntegrityRecord, Invoke-AutDismCheckHealth
