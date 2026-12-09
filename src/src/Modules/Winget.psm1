# Winget.psm1 - winget, the FIRST update source.
#   - the Microsoft.WinGet.Client module is only used if it's carried on the stick
#     (it's a Gallery download); otherwise the CLI table gets parsed. There's no JSON
#     output for list / upgrade, the headers are translated (so we anchor on the dashes
#     line), and "..." can show up in long names.
#   - flags: --id --exact --silent --accept-* --disable-interactivity. NEVER --force
#     (it overrides blocking pins).
#   - exit codes come from config\winget-codes.json (the official table).
#   - winget never closes apps, but installers can - so running apps get deferred,
#     then skipped.
#   - exit 0 isn't proof: every upgrade is checked by reading the installed version again.

Set-StrictMode -Version 2.0

# Table parsing
function ConvertFrom-AutWingetTable {
    # Pure. Parses every table in winget list / upgrade output: a header line, then a
    # line of dashes; columns start where header words start; rows end at a blank line.
    # Tables 2+ in "upgrade" output need explicit targeting (pinned / unknown).
    param([AllowEmptyString()][string]$Text)
    # Took a VM run to find: winget 1.11 draws a spinner ("\r  -\r  \\\r ...") on the SAME
    # line as the header, overwritten with CR. Deleting every CR glued the spinner onto
    # the header, the columns shifted, and "winget search" found 0 ids. A console only
    # shows what's after the last CR on a line, so keep exactly that.
    $lines = @(([string]$Text) -split "`n" | ForEach-Object { $x = ([string]$_).TrimEnd("`r"); $p = $x.LastIndexOf("`r"); if ($p -ge 0) { $x.Substring($p + 1) } else { $x } })
    $rows = New-Object System.Collections.ArrayList
    $table = -1
    for ($i = 1; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -notmatch '^-{10,}\s*$') { continue }
        $table++
        $hdr = $lines[$i - 1]
        $starts = New-Object System.Collections.ArrayList
        for ($c = 0; $c -lt $hdr.Length; $c++) {
            if ($hdr[$c] -ne ' ' -and ($c -eq 0 -or $hdr[$c - 1] -eq ' ')) {
                # A single space followed by a lowercase letter is still inside the same
                # header (translated ones like "Version disponible").
                if ($c -gt 1 -and $hdr[$c - 2] -ne ' ' -and [char]::IsLower($hdr[$c])) { continue }
                [void]$starts.Add($c)
            }
        }
        for ($j = $i + 1; $j -lt $lines.Count; $j++) {
            $l = $lines[$j]
            if ([string]::IsNullOrWhiteSpace($l)) { break }
            $vals = New-Object System.Collections.ArrayList
            for ($k = 0; $k -lt $starts.Count; $k++) {
                $s = $starts[$k]
                if ($s -ge $l.Length) { [void]$vals.Add(''); continue }
                if ($k + 1 -lt $starts.Count) { $e = [math]::Min($starts[$k + 1], $l.Length); [void]$vals.Add($l.Substring($s, $e - $s).Trim()) }
                else { [void]$vals.Add($l.Substring($s).Trim()) }
            }
            if ($vals.Count -lt 3) { continue }
            # The footer ("3 upgrades available.") comes straight after the rows with no
            # blank line - a real row has an Id with no spaces in it.
            if ([string]::IsNullOrWhiteSpace($vals[1]) -or $vals[1] -match '\s') { continue }
            $o = [ordered]@{ Name = $vals[0]; Id = $vals[1]; Version = $vals[2]; Available = $null; Source = $null; TableIndex = $table; Truncated = $false }
            if ($vals.Count -ge 5) { $o.Available = $vals[3]; $o.Source = $vals[4] }
            elseif ($vals.Count -eq 4) { $o.Source = $vals[3] }
            $o.Truncated = ([string]::Join('', @($o.Values | ForEach-Object { [string]$_ })) -match ([string][char]0x2026 + '|\.\.\.$'))
            [void]$rows.Add([pscustomobject]$o)
        }
    }
    return $rows.ToArray()
}

# Pins
function Get-AutPins {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $j = [IO.File]::ReadAllText((Join-Path $ToolRoot 'config\pins.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
    return $j
}

function Test-AutPinned {
    # Pure. Pinned, expired, or not.
    param([Parameter(Mandatory = $true)][string]$Id, [object[]]$Pins = @(), [datetime]$Now = (Get-Date))
    foreach ($p in $Pins) {
        if (-not [string]::Equals([string]$p.id, $Id, [StringComparison]::OrdinalIgnoreCase)) { continue }
        $until = $null
        if (@(Get-AutPropertyNames $p) -contains 'until' -and $p.until) { $until = [datetime]::ParseExact([string]$p.until, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture) }
        if ($null -ne $until -and $Now.Date -gt $until) { return [pscustomobject]@{ Pinned = $false; Expired = $true; Reason = ('pin expired ' + $p.until) } }
        return [pscustomobject]@{ Pinned = $true; Expired = $false; Reason = [string]$p.reason }
    }
    return [pscustomobject]@{ Pinned = $false; Expired = $false; Reason = $null }
}

# Exit codes
function Get-AutWingetCodeTable {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $j = [IO.File]::ReadAllText((Join-Path $ToolRoot 'config\winget-codes.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json
    $t = @{}
    foreach ($c in @($j.codes)) { $t[[uint32]([int64]('0x' + ([string]$c.hex).Substring(2)))] = $c }
    return $t
}

function Get-AutWingetOutcome {
    # Pure. Exit code -> name + outcome. Unknown codes are failures.
    param([Parameter(Mandatory = $true)][int]$ExitCode, [Parameter(Mandatory = $true)][hashtable]$Table)
    $u = ConvertTo-AutUInt32Code -Code $ExitCode
    if ($Table.ContainsKey($u)) { return [pscustomobject]@{ Name = [string]$Table[$u].name; Outcome = [string]$Table[$u].outcome } }
    return [pscustomobject]@{ Name = ('UNMAPPED ' + ('0x{0:X8}' -f $u)); Outcome = 'failed' }
}

# Inventory
function Test-AutWingetModuleAvailable {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    return (Test-Path -LiteralPath (Join-Path $ToolRoot 'tools\Microsoft.WinGet.Client\Microsoft.WinGet.Client.psd1'))
}

function Get-AutWingetUpgrades {
    # Module if it's carried, otherwise the CLI table.
    param([Parameter(Mandatory = $true)][string]$ToolRoot, [Parameter(Mandatory = $true)][string]$WingetPath, [string]$ArtifactDir, [int]$TimeoutSec = 300)
    $ErrorActionPreference = 'Stop'
    $moduleError = $null
    if (Test-AutWingetModuleAvailable -ToolRoot $ToolRoot) {
        try {
            Import-Module -Name (Join-Path $ToolRoot 'tools\Microsoft.WinGet.Client\Microsoft.WinGet.Client.psd1') -ErrorAction Stop
            $pk = @(Get-WinGetPackage | Where-Object { $_.IsUpdateAvailable })
            $list = @($pk | ForEach-Object { [pscustomobject]@{ Id = [string]$_.Id; Name = [string]$_.Name; Installed = [string]$_.InstalledVersion; Available = [string](@($_.AvailableVersions)[0]); Source = [string]$_.Source; Explicit = $false; Truncated = $false } })
            return [pscustomobject]@{ Method = 'Microsoft.WinGet.Client'; Ok = $true; Packages = $list; ExitCode = 0; Evidence = $null; Error = $null; ModuleError = $null }
        } catch {
            # Fall back to the CLI, but say why (the module isn't supported as SYSTEM
            # under 5.1, winget-cli #4820).
            $moduleError = ($_.Exception.GetType().Name + ': ' + ([string]$_.Exception.Message).Trim())
        }
    }
    $r = Invoke-AutWingetCall -WingetPath $WingetPath -ArgumentList @('upgrade', '--include-unknown', '--accept-source-agreements', '--disable-interactivity') -Name 'winget-upgrade-list' -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir
    $rows = @(ConvertFrom-AutWingetTable -Text $r.StdOut)
    $list = @($rows | ForEach-Object { [pscustomobject]@{ Id = $_.Id; Name = $_.Name; Installed = $_.Version; Available = $_.Available; Source = $_.Source; Explicit = ($_.TableIndex -gt 0); Truncated = $_.Truncated } })
    $ok = ($r.ExitCode -eq 0 -or $rows.Count -gt 0)
    $method = 'winget upgrade (table parse)' + $(if ($moduleError) { '; module fallback: ' + $moduleError } else { '' })
    return [pscustomobject]@{ Method = $method; Ok = $ok; Packages = $list; ExitCode = $r.ExitCode; Evidence = $r.StdOutFile; Error = $(if ($ok) { $null } else { ('exit ' + $r.ExitCodeHex + ': ' + ([string]$r.StdErr).Trim()) }); ModuleError = $moduleError }
}

function Get-AutWingetInstalledVersion {
    # Reads one package's installed version again (the "did it really upgrade" check).
    param([Parameter(Mandatory = $true)][string]$WingetPath, [Parameter(Mandatory = $true)][string]$Id, [string]$ArtifactDir)
    $r = Invoke-AutWingetCall -WingetPath $WingetPath -ArgumentList @('list', '--id', $Id, '--exact', '--accept-source-agreements', '--disable-interactivity') -Name ('winget-list-' + $Id) -TimeoutSec 300 -ArtifactDir $ArtifactDir
    $row = @(ConvertFrom-AutWingetTable -Text $r.StdOut | Where-Object { [string]::Equals($_.Id, $Id, [StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1
    if ($null -eq $row) { return $null }
    return [string]$row.Version
}

# Running-app detection
function Get-AutArpEntries {
    # Uninstall entries from HKLM (64 + 32-bit) and every loaded user hive.
    $ErrorActionPreference = 'Stop'
    $keys = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')
    foreach ($n in [Microsoft.Win32.Registry]::Users.GetSubKeyNames()) { if ($n -match '^S-1-5-21-[\d-]+$') { $keys += ('Registry::HKEY_USERS\' + $n + '\Software\Microsoft\Windows\CurrentVersion\Uninstall') } }
    $out = New-Object System.Collections.ArrayList
    foreach ($k in $keys) {
        if (-not (Test-Path -LiteralPath $k)) { continue }
        foreach ($sub in @(Get-ChildItem -LiteralPath $k)) {
            $dn = $sub.GetValue('DisplayName'); if (-not $dn) { continue }
            [void]$out.Add([pscustomobject]@{ Key = $sub.Name; DisplayName = [string]$dn; DisplayVersion = [string]$sub.GetValue('DisplayVersion'); InstallLocation = [string]$sub.GetValue('InstallLocation'); DisplayIcon = [string]$sub.GetValue('DisplayIcon'); InstallSource = [string]$sub.GetValue('InstallSource') })
        }
    }
    return $out.ToArray()
}

function Get-AutPackageLocation {
    # Pure. An install folder for a package, by its uninstall DisplayName.
    param([Parameter(Mandatory = $true)][string]$Name, [object[]]$Arp = @())
    # StartsWith, not -like: a name with [ or ] is a broken wildcard and -like throws.
    $hit = @($Arp | Where-Object { [string]::Equals([string]$_.DisplayName, $Name, [StringComparison]::OrdinalIgnoreCase) }) + @($Arp | Where-Object { ([string]$_.DisplayName).StartsWith($Name, [StringComparison]::OrdinalIgnoreCase) })
    foreach ($a in $hit) {
        if ($a.InstallLocation -and $a.InstallLocation -match '^[A-Za-z]:\\') { return $a.InstallLocation.TrimEnd('\') }
        if ($a.DisplayIcon) {
            $ic = ([string]$a.DisplayIcon).Trim('"') -replace ',\s*-?\d+$', ''
            if ($ic -match '^[A-Za-z]:\\') { return (Split-Path -Parent $ic) }
        }
    }
    return $null
}

function Get-AutRunningUnder {
    # Processes running from under Folder.
    param([Parameter(Mandatory = $true)][string]$Folder)
    $f = $Folder.TrimEnd('\') + '\'
    return @(Get-CimInstance -ClassName Win32_Process | Where-Object { $_.ExecutablePath -and ([string]$_.ExecutablePath).StartsWith($f, [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { [pscustomobject]@{ Id = [int]$_.ProcessId; Name = [string]$_.Name; Path = [string]$_.ExecutablePath } })
}

# Optional arguments by winget version. A PC that hasn't updated from the Store still
# has the INBOX winget (1.11 on build 26300), which rejects --no-progress (0x8A150002),
# so every baseline install failed. "<command> --help" lists what that build knows
# (offline, about a second); optional args only go in when listed. Unreadable help ->
# passed anyway (the old behaviour).
$script:WingetHelpCache = @{}
function Test-AutWingetOption {
    param([Parameter(Mandatory = $true)][string]$WingetPath, [Parameter(Mandatory = $true)][string]$Command, [Parameter(Mandatory = $true)][string]$Option, [string]$ArtifactDir)
    $k = $WingetPath.ToLowerInvariant() + '|' + $Command
    if (-not $script:WingetHelpCache.ContainsKey($k)) {
        $t = ''
        try { $t = [string](Invoke-AutTool -FilePath $WingetPath -ArgumentList @($Command, '--help') -Name ('winget-help-' + $Command) -TimeoutSec 60 -ArtifactDir $ArtifactDir -Encoding Utf8).StdOut } catch { $t = '' }
        $script:WingetHelpCache[$k] = $t
    }
    $t = [string]$script:WingetHelpCache[$k]
    if ($t -notmatch '--') { return $true }
    return ($t -match ('(^|[\s,])' + [regex]::Escape($Option) + '([\s,]|$)'))
}

function Get-AutWingetOptionalArgs {
    # The optional args this winget's <Command> accepts: --no-progress, plus --log <path>
    # --verbose-logs with LogPath. -KeepProgress leaves --no-progress off so the
    # progress bar stays in the output - the stall check reads it.
    param([Parameter(Mandatory = $true)][string]$WingetPath, [Parameter(Mandatory = $true)][string]$Command, [string]$LogPath, [string]$ArtifactDir, [switch]$KeepProgress)
    $out = New-Object System.Collections.ArrayList
    if (-not $KeepProgress -and (Test-AutWingetOption -WingetPath $WingetPath -Command $Command -Option '--no-progress' -ArtifactDir $ArtifactDir)) { [void]$out.Add('--no-progress') }
    if (-not [string]::IsNullOrEmpty($LogPath) -and (Test-AutWingetOption -WingetPath $WingetPath -Command $Command -Option '--log' -ArtifactDir $ArtifactDir)) {
        [void]$out.Add('--log'); [void]$out.Add($LogPath)
        if (Test-AutWingetOption -WingetPath $WingetPath -Command $Command -Option '--verbose-logs' -ArtifactDir $ArtifactDir) { [void]$out.Add('--verbose-logs') }
    }
    return $out.ToArray()
}

# One winget call, with the retries. 0x80071130 ("Fast Cache data not found") came
# both times while the Store was servicing packages (App Installer once), and the next
# call worked - MSIX blocks a package that's mid-deployment. So: wait (bounded) until
# App Installer's status is Ok, pause, run the same call once more.
$script:WingetFastCacheCode = [uint32]2147946800   # 0x80071130
$script:WingetAbortCode = [uint32]2147500036       # 0x80004004 E_ABORT

function Test-AutWingetRetryable {
    # Pure. Exit codes worth one more try: 0x80071130 and 0x80004004 (E_ABORT). K-Lite
    # ended E_ABORT "Installation abandoned" while its installer actually finished - the
    # Store was replacing App Installer (winget's own package) right then.
    param([Parameter(Mandatory = $true)]$Result)
    $u = [uint32]$Result.ExitCodeUInt32
    return ($u -eq $script:WingetFastCacheCode -or $u -eq $script:WingetAbortCode)
}

function Wait-AutAppInstallerNotQueued {
    # Read only. Waits (up to MaxSec) while the Store queue is updating App Installer,
    # so we don't start winget in the middle of the swap. Returns seconds waited.
    param([int]$MaxSec = 600, [int]$PollSec = 15)
    if ($null -eq (Get-Command -Name Get-AutStoreQueue -ErrorAction SilentlyContinue)) { return 0 }   # presence test (some unit tests don't load StoreApps)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.Elapsed.TotalSeconds -lt $MaxSec) {
        $q = Get-AutStoreQueue
        if (-not $q.Ok -or -not (Test-AutAppInstallerQueued -Items @($q.Items))) { break }
        Start-Sleep -Seconds $PollSec
    }
    return [int]$sw.Elapsed.TotalSeconds
}

function Wait-AutAppInstallerReady {
    # Read only. Waits (up to MaxSec) until App Installer's package status is Ok. Runs in
    # a timed job, since AppX cmdlets can hang while the package is being serviced.
    param([int]$MaxSec = 180, [int]$PollSec = 15)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $status = $null; $err = $null
    while ($true) {
        $left = $MaxSec - [int]$sw.Elapsed.TotalSeconds
        $j = Invoke-AutTimedBlock -Name 'App Installer package status' -TimeoutSec ([math]::Max(20, [math]::Min(60, $left))) -Block { $p = @(Get-AppxPackage -Name 'Microsoft.DesktopAppInstaller' -ErrorAction Stop) | Select-Object -First 1; if ($null -eq $p) { 'missing' } else { [string]$p.Status } }
        if ($j.Ok -and @($j.Output).Count -gt 0) { $status = [string]@($j.Output)[0]; $err = $null } else { $status = $null; $err = $(if ($j.Error) { $j.Error } else { 'no answer' }) }
        if ($status -eq 'Ok') { break }
        if ([int]$sw.Elapsed.TotalSeconds + $PollSec -ge $MaxSec) { break }
        Start-Sleep -Seconds $PollSec
    }
    return [pscustomobject]@{ Ready = ($status -eq 'Ok'); Status = $status; WaitedSec = [int]$sw.Elapsed.TotalSeconds; Error = $err }
}

function New-AutWingetStartFailure {
    # Pure. A result shaped like Invoke-AutTool's for a winget that couldn't start at all
    # (0x80070780).
    param([string]$Name, [string]$FilePath, [string]$Message)
    return [pscustomobject]@{ Name = $Name; FilePath = $FilePath; Arguments = ''; ExitCode = -2147022976; ExitCodeUInt32 = [uint32]2147944320; ExitCodeHex = '0x80070780'; Meaning = 'winget could not be started'; TimedOut = $false; StreamsIncomplete = $false; KillResult = $null; DurationMs = [int64]0; StdOut = ''; StdErr = [string]$Message; StdOutFile = $null; StdErrFile = $null; ExtendedSec = 0; StreamsClosedMs = $null; ActivityChanges = 0; Stalled = $false }
}

function Invoke-AutWingetCall {
    # One winget command through Invoke-AutTool, plus the stall limit (StallSec) and
    # the one retry for 0x80071130 / E_ABORT (or a stalled download with -RetryStalled).
    param([Parameter(Mandatory = $true)][string]$WingetPath, [string[]]$ArgumentList = @(), [Parameter(Mandatory = $true)][string]$Name, [int]$TimeoutSec = 1200, [string]$ArtifactDir, [int]$StallSec = 0, [int]$RetryPauseSec = 30, [switch]$RetryStalled)
    # winget.exe once couldn't even START ("The file cannot be accessed by the system",
    # 0x80070780) while the Store swapped App Installer - Invoke-AutTool threw, and that
    # ended the whole S10 baseline section after 997 s. Now: wait, pause, try once
    # more, and if it still won't start, a failed result for THIS call (no throw).
    $note = $null; $retried = $false; $startErr = $null
    $queued = Wait-AutAppInstallerNotQueued
    if ($queued -ge 15) { $note = ('waited ' + $queued + ' s while the Store updated App Installer (winget''s own package)') }
    $r = $null
    try { $r = Invoke-AutTool -FilePath $WingetPath -ArgumentList $ArgumentList -Name $Name -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir -Encoding Utf8 -StallSec $StallSec } catch { $startErr = $_.Exception.Message }
    if ($null -eq $r) {
        $w = Wait-AutAppInstallerReady -MaxSec 300
        if ($RetryPauseSec -gt 0) { Start-Sleep -Seconds $RetryPauseSec }
        $err2 = $null
        try { $r = Invoke-AutTool -FilePath $WingetPath -ArgumentList $ArgumentList -Name ($Name + '-retry') -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir -Encoding Utf8 -StallSec $StallSec } catch { $err2 = $_.Exception.Message }
        $note = ('winget could not start (' + $startErr + '); App Installer status ' + $(if ($w.Status) { $w.Status } else { 'unreadable (' + $w.Error + ')' }) + ' after ' + $w.WaitedSec + ' s; ' + $(if ($null -ne $r) { 'started on the retry: exit ' + $r.ExitCodeHex } else { 'still not startable: ' + $err2 }))
        if ($null -eq $r) { $r = New-AutWingetStartFailure -Name $Name -FilePath $WingetPath -Message $err2 }
        $retried = $true
    } elseif (Test-AutWingetRetryable -Result $r) {
        $w = Wait-AutAppInstallerReady
        if ($RetryPauseSec -gt 0) { Start-Sleep -Seconds $RetryPauseSec }
        # The retries must not throw either: E_ABORT means App Installer was just being
        # replaced, which is exactly when winget may not start.
        $r2 = $null; try { $r2 = Invoke-AutTool -FilePath $WingetPath -ArgumentList $ArgumentList -Name ($Name + '-retry') -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir -Encoding Utf8 -StallSec $StallSec } catch { $r2 = New-AutWingetStartFailure -Name ($Name + '-retry') -FilePath $WingetPath -Message $_.Exception.Message }
        $note = ($(if ($note) { $note + '; ' } else { '' }) + $r.ExitCodeHex + $(if ([uint32]$r.ExitCodeUInt32 -eq $script:WingetAbortCode) { ' (E_ABORT: winget was stopped, e.g. App Installer replaced by the Store)' } else { ' (Fast Cache data not found)' }) + ': App Installer status ' + $(if ($w.Status) { $w.Status } else { 'unreadable (' + $w.Error + ')' }) + ' after ' + $w.WaitedSec + ' s; retried once: exit ' + $r2.ExitCodeHex)
        $r = $r2; $retried = $true
    } elseif ($RetryStalled -and $r.Stalled) {
        $r2 = $null; try { $r2 = Invoke-AutTool -FilePath $WingetPath -ArgumentList $ArgumentList -Name ($Name + '-retry') -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir -Encoding Utf8 -StallSec $StallSec } catch { $r2 = New-AutWingetStartFailure -Name ($Name + '-retry') -FilePath $WingetPath -Message $_.Exception.Message }
        $note = ('download stalled (no progress for ' + $StallSec + ' s), stopped; retried once: exit ' + $r2.ExitCodeHex + $(if ($r2.Stalled) { ' (stalled again)' } else { '' }))
        $r = $r2; $retried = $true
    }
    Add-Member -InputObject $r -NotePropertyName 'Retried' -NotePropertyValue $retried -Force
    Add-Member -InputObject $r -NotePropertyName 'RetryNote' -NotePropertyValue $note -Force
    return $r
}

# Upgrade
function Invoke-AutWingetUpgradeOne {
    # Upgrades ONE package and checks the version really changed.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$WingetPath, [Parameter(Mandatory = $true)]$Package, [Parameter(Mandatory = $true)][hashtable]$CodeTable, [string]$ArtifactDir, [int]$TimeoutSec = 1200, [int]$StallSec = 600)
    Assert-AutWriteAllowed -Context $Context -What ('winget upgrade ' + $Package.Id)
    # $wargs, not $args: $args is an automatic variable.
    $wargs = @('upgrade', '--id', $Package.Id, '--exact', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    # Per-package verbose winget log, so a failed upgrade shows winget's own reason.
    # Optional args only when this winget build knows them.
    $wlog = $null
    if (-not [string]::IsNullOrEmpty($ArtifactDir)) { $wlog = Join-Path $ArtifactDir ('winget_' + ($Package.Id -replace '[^A-Za-z0-9_.-]', '_') + '.log') }
    $wargs += @(Get-AutWingetOptionalArgs -WingetPath $WingetPath -Command 'upgrade' -LogPath $wlog -ArtifactDir $ArtifactDir -KeepProgress)
    $r = Invoke-AutWingetCall -WingetPath $WingetPath -ArgumentList $wargs -Name ('winget-upgrade-' + $Package.Id) -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir -StallSec $StallSec -RetryStalled
    $o = Get-AutWingetOutcome -ExitCode $r.ExitCode -Table $CodeTable
    $after = Get-AutWingetInstalledVersion -WingetPath $WingetPath -Id $Package.Id -ArtifactDir $ArtifactDir
    $changed = ($null -ne $after -and $after -ne [string]$Package.Installed)
    $outcome = $o.Outcome
    if (($outcome -eq 'success' -or $outcome -eq 'success_reboot') -and -not $changed) { $outcome = 'failed_unverified' }   # exit 0 is not proof
    if ($r.TimedOut) { $outcome = $(if ($r.Stalled) { 'failed_stalled' } else { 'failed_timeout' }) }
    return [pscustomobject]@{ Id = $Package.Id; ExitCode = $r.ExitCode; Hex = $r.ExitCodeHex; Name = $o.Name; Outcome = $outcome; Before = $Package.Installed; After = $after; Verified = $changed; Evidence = $(if ($wlog -and (Test-Path -LiteralPath $wlog)) { $wlog } else { $r.StdOutFile }); RebootLikely = ($o.Outcome -eq 'success_reboot'); Note = $r.RetryNote }
}

function Get-AutWingetPlan {
    # Pure. Splits the upgrade list: truncated / pinned / unknown version (left for
    # Patch My PC) / explicit-only / upgrade.
    param([object[]]$Packages = @(), [object[]]$Pins = @(), [datetime]$Now = (Get-Date))
    $r = @{ Upgrade = New-Object System.Collections.ArrayList; Pinned = New-Object System.Collections.ArrayList; Unknown = New-Object System.Collections.ArrayList; Explicit = New-Object System.Collections.ArrayList; Truncated = New-Object System.Collections.ArrayList; ExpiredPins = New-Object System.Collections.ArrayList }
    foreach ($p in $Packages) {
        if ($p.Truncated) { [void]$r.Truncated.Add($p); continue }
        $pin = Test-AutPinned -Id $p.Id -Pins $Pins -Now $Now
        if ($pin.Expired) { [void]$r.ExpiredPins.Add($p) }
        if ($pin.Pinned) { [void]$r.Pinned.Add([pscustomobject]@{ Package = $p; Reason = $pin.Reason }); continue }
        if ([string]$p.Installed -match '^(?i)unknown$' -or [string]$p.Installed -eq '<' -or [string]$p.Installed -like '< *') { [void]$r.Unknown.Add($p); continue }
        if ($p.Explicit) { [void]$r.Explicit.Add($p); continue }
        [void]$r.Upgrade.Add($p)
    }
    return [pscustomobject]@{ Upgrade = $r.Upgrade.ToArray(); Pinned = $r.Pinned.ToArray(); Unknown = $r.Unknown.ToArray(); Explicit = $r.Explicit.ToArray(); Truncated = $r.Truncated.ToArray(); ExpiredPins = $r.ExpiredPins.ToArray() }
}

Export-ModuleMember -Function Test-AutWingetOption, Get-AutWingetOptionalArgs, ConvertFrom-AutWingetTable, Get-AutPins, Test-AutPinned, Get-AutWingetCodeTable, Get-AutWingetOutcome, Test-AutWingetModuleAvailable, Get-AutWingetUpgrades, Get-AutWingetInstalledVersion, Get-AutArpEntries, Get-AutPackageLocation, Get-AutRunningUnder, Invoke-AutWingetUpgradeOne, Get-AutWingetPlan, Test-AutWingetRetryable, Wait-AutAppInstallerReady, Invoke-AutWingetCall, New-AutWingetStartFailure, Wait-AutAppInstallerNotQueued
