# BaselineApps.psm1 - the baseline app list (config\baseline-apps.json). The user's
# two rules: the tool installs NO new apps... except this list, which goes on every
# PC where it's missing - 7-Zip, K-Lite Codecs, latest .NET, latest Java, PowerToys,
# IrfanView, WinDirStat. "Silently; no desktop shortcut, not running on startup."
#   - present = an uninstall-registry name match (any K-Lite pack counts) or winget
#     list. Present apps are left alone here; S10's update pass keeps them current.
#   - .NET / Java: newest major winget has, for the OS architecture. Java sticks to
#     the LTS track by default.
#   - install = winget --silent --scope machine (retried without --scope for packages
#     with one scope only), then presence is checked again - exit 0 isn't proof.
#   - desktop shortcuts, Run values, Startup items and tasks are listed before and
#     after. New shortcuts / Startup items get moved to the run folder, new Run values
#     saved and deleted, new logon / boot tasks disabled (never deleted). PowerToys
#     also gets its own "Run at startup" turned off in its settings.json.

Set-StrictMode -Version 2.0

function Get-AutBaselineConfig {
    # Reads and checks baseline-apps.json; throws a CONFIG: error if it's malformed.
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $p = Join-Path $ToolRoot 'config\baseline-apps.json'
    $j = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) | ConvertFrom-Json
    foreach ($a in @($j.apps)) {
        $n = @($a.PSObject.Properties | ForEach-Object { $_.Name })
        if ($n -notcontains 'key' -or $n -notcontains 'name') { throw ('CONFIG: baseline-apps.json: every app needs key and name') }
        if ($n -notcontains 'winget_id' -and $n -notcontains 'family') { throw ('CONFIG: baseline-apps.json: ' + $a.key + ' needs winget_id or family') }
        if ($n -contains 'family' -and @('dotnet-desktop', 'temurin-jre') -notcontains [string]$a.family) { throw ('CONFIG: baseline-apps.json: ' + $a.key + ' has an unknown family ' + $a.family) }
        if ($n -contains 'track' -and @('latest', 'lts') -notcontains [string]$a.track) { throw ('CONFIG: baseline-apps.json: ' + $a.key + ' track must be latest or lts') }
    }
    return $j
}

function Get-AutOsArch {
    # Pure (env passed in). x64 / arm64 / x86 for the OS, even from a 32-bit process.
    param([string]$ProcessorArchitecture = $env:PROCESSOR_ARCHITECTURE, [string]$ProcessorArchiteW6432 = $env:PROCESSOR_ARCHITEW6432)
    $a = $(if ($ProcessorArchiteW6432) { $ProcessorArchiteW6432 } else { $ProcessorArchitecture })
    switch -Regex ([string]$a) { '^AMD64$' { return 'x64' } '^ARM64$' { return 'arm64' } default { return 'x86' } }
}

function Test-AutJavaLts {
    # Pure. Java LTS majors: 8, 11, 17, then every 4 from 21 (21, 25, 29 ...).
    param([int]$Major)
    return (@(8, 11, 17) -contains $Major -or ($Major -ge 21 -and (($Major - 21) % 4) -eq 0))
}

function Select-AutFamilyId {
    # Pure. Ids winget found -> the one to install. .NET = DesktopRuntime.<N> (LTS = even
    # N), Java = EclipseAdoptium.Temurin.<N>.JRE.
    param([string[]]$Ids = @(), [Parameter(Mandatory = $true)][string]$Family, [ValidateSet('latest', 'lts')][string]$Track = 'latest')
    $rx = $(switch ($Family) { 'dotnet-desktop' { '^Microsoft\.DotNet\.DesktopRuntime\.(\d+)$' } 'temurin-jre' { '^EclipseAdoptium\.Temurin\.(\d+)\.JRE$' } default { throw ('unknown family ' + $Family) } })
    $best = $null; $bestN = -1
    foreach ($id in $Ids) {
        $m = [regex]::Match([string]$id, $rx, 'IgnoreCase'); if (-not $m.Success) { continue }
        $n = [int]$m.Groups[1].Value
        if ($Track -eq 'lts') {
            if ($Family -eq 'dotnet-desktop' -and ($n % 2) -ne 0) { continue }
            if ($Family -eq 'temurin-jre' -and -not (Test-AutJavaLts -Major $n)) { continue }
        }
        if ($n -gt $bestN) { $bestN = $n; $best = [string]$id }
    }
    return $best
}

function Get-AutBaselinePlan {
    # Pure. install / present / unresolved per app.
    param([Parameter(Mandatory = $true)][object[]]$Apps, [hashtable]$ResolvedIds = @{}, [hashtable]$Present = @{})
    $out = New-Object System.Collections.ArrayList
    foreach ($a in $Apps) {
        $n = @($a.PSObject.Properties | ForEach-Object { $_.Name })
        $id = $(if ($n -contains 'winget_id') { [string]$a.winget_id } elseif ($ResolvedIds.ContainsKey([string]$a.key)) { [string]$ResolvedIds[[string]$a.key] } else { $null })
        $scope = $(if ($n -contains 'scope') { [string]$a.scope } else { 'machine' })
        $post = $(if ($n -contains 'post') { [string]$a.post } else { $null })
        if ([string]::IsNullOrEmpty($id)) { [void]$out.Add([pscustomobject]@{ Key = [string]$a.key; Name = [string]$a.name; Id = $null; Action = 'unresolved'; Reason = 'no winget package found for this family'; Scope = $scope; Post = $post }); continue }
        if ($Present.ContainsKey([string]$a.key) -and $Present[[string]$a.key]) { [void]$out.Add([pscustomobject]@{ Key = [string]$a.key; Name = [string]$a.name; Id = $id; Action = 'present'; Reason = [string]$Present[[string]$a.key]; Scope = $scope; Post = $post }); continue }
        [void]$out.Add([pscustomobject]@{ Key = [string]$a.key; Name = [string]$a.name; Id = $id; Action = 'install'; Reason = 'missing'; Scope = $scope; Post = $post })
    }
    return $out.ToArray()
}

function Resolve-AutFamilyId {
    # Read only. Newest winget id of a family.
    param([Parameter(Mandatory = $true)][string]$WingetPath, [Parameter(Mandatory = $true)][string]$Family, [string]$Track = 'latest', [string]$ArtifactDir)
    $prefix = $(switch ($Family) { 'dotnet-desktop' { 'Microsoft.DotNet.DesktopRuntime.' } 'temurin-jre' { 'EclipseAdoptium.Temurin.' } })
    $r = Invoke-AutWingetCall -WingetPath $WingetPath -ArgumentList @('search', '--id', $prefix, '-s', 'winget', '--accept-source-agreements', '--disable-interactivity') -Name ('winget-search-' + $Family) -TimeoutSec 300 -ArtifactDir $ArtifactDir
    $ids = @(ConvertFrom-AutWingetTable -Text $r.StdOut | ForEach-Object { [string]$_.Id })
    $id = Select-AutFamilyId -Ids $ids -Family $Family -Track $Track
    return [pscustomobject]@{ Id = $id; Candidates = $ids; Error = $(if ($id) { $null } else { 'winget search exit ' + $r.ExitCodeHex + ', ' + $ids.Count + ' id(s)' }) }
}

function Test-AutBaselinePresent {
    # Read only. Why it's present ('' = missing): uninstall entry first, then winget list.
    param([Parameter(Mandatory = $true)]$App, [string]$Id, [object[]]$Arp = @(), [string]$WingetPath, [string]$ArtifactDir)
    $n = @($App.PSObject.Properties | ForEach-Object { $_.Name })
    if ($n -contains 'present_if_arp') {
        $hit = @($Arp | Where-Object { [string]$_.DisplayName -match [string]$App.present_if_arp }) | Select-Object -First 1
        if ($null -ne $hit) { return ('installed: ' + $hit.DisplayName + ' ' + $hit.DisplayVersion) }
    }
    if ($Id -and $WingetPath) {
        $v = Get-AutWingetInstalledVersion -WingetPath $WingetPath -Id $Id -ArtifactDir $ArtifactDir
        if ($v) { return ('installed (winget): ' + $Id + ' ' + $v) }
    }
    # Java installed fine (exit 0, java.exe there) but the check right after said "not
    # found" - winget list threw 0x80071130 once under load. winget's MSI installs record
    # InstallSource ...\WinGet\<exact id>.<version>, so that entry proves THIS package.
    $byId = Find-AutArpByWingetId -Arp $Arp -Id $Id
    if ($null -ne $byId) { return ('installed (uninstall entry from winget ' + $Id + '): ' + $byId.DisplayName + ' ' + $byId.DisplayVersion) }
    return ''
}

function Find-AutArpByWingetId {
    # Pure. First uninstall entry whose InstallSource is winget's folder for exactly this id.
    param([object[]]$Arp = @(), [string]$Id)
    if ([string]::IsNullOrEmpty($Id)) { return $null }
    $rx = '(?i)\\WinGet\\' + [regex]::Escape($Id) + '\.\d[^\\]*\\?$'
    foreach ($e in @($Arp)) {
        if ($null -eq $e -or -not $e.PSObject.Properties['InstallSource']) { continue }
        if ([string]$e.InstallSource -match $rx) { return $e }
    }
    return $null
}

function Install-AutBaselineApp {
    # One silent winget install.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$WingetPath, [Parameter(Mandatory = $true)][string]$Id, [string]$Scope = 'machine', [string]$Arch, [Parameter(Mandatory = $true)][hashtable]$CodeTable, [string]$ArtifactDir, [int]$TimeoutSec = 1800, [int]$StallSec = 600)
    Assert-AutWriteAllowed -Context $Context -What ('baseline app install ' + $Id)
    $base = @('install', '--id', $Id, '--exact', '--silent', '-s', 'winget', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($Arch) { $base += @('-a', $Arch) }
    # The inbox winget (1.11) rejects --no-progress, so optional args only go in when this
    # build lists them.
    $wlog = $null
    if (-not [string]::IsNullOrEmpty($ArtifactDir)) { $wlog = Join-Path $ArtifactDir ('winget_install_' + ($Id -replace '[^A-Za-z0-9_.-]', '_') + '.log') }
    $base += @(Get-AutWingetOptionalArgs -WingetPath $WingetPath -Command 'install' -LogPath $wlog -ArtifactDir $ArtifactDir -KeepProgress)
    $note = $null
    $a1 = $base; if ($Scope) { $a1 = $base + @('--scope', $Scope) }
    # A download that shows no progress for StallSec gets stopped and retried (winget /
    # Delivery Optimization freeze - PowerToys sat at 308/308 MB for 18 min on the VM).
    $r = Invoke-AutWingetCall -WingetPath $WingetPath -ArgumentList $a1 -Name ('winget-install-' + $Id) -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir -StallSec $StallSec
    $o = Get-AutWingetOutcome -ExitCode $r.ExitCode -Table $CodeTable
    if ($r.RetryNote) { $note = $r.RetryNote }
    if ($Scope -and $o.Outcome -notlike 'success*' -and (-not $r.TimedOut -or $r.Stalled)) {
        # Some packages only publish one scope (no matching installer): once more without --scope.
        $r2 = Invoke-AutWingetCall -WingetPath $WingetPath -ArgumentList $base -Name ('winget-install-' + $Id + '-anyscope') -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir -StallSec $StallSec
        $o2 = Get-AutWingetOutcome -ExitCode $r2.ExitCode -Table $CodeTable
        $note = ($(if ($note) { $note + '; ' } else { '' }) + '--scope ' + $Scope + ' gave ' + $(if ($r.Stalled) { 'a stalled download (no progress for ' + $StallSec + ' s, stopped)' } else { $o.Name }) + '; retried without --scope: ' + $o2.Name)
        $r = $r2; $o = $o2
    }
    $outcome = $o.Outcome; if ($r.TimedOut) { $outcome = $(if ($r.Stalled) { 'failed_stalled' } else { 'failed_timeout' }) }
    return [pscustomobject]@{ Id = $Id; ExitCode = $r.ExitCode; Hex = $r.ExitCodeHex; Name = $o.Name; Outcome = $outcome; Evidence = $(if ($wlog -and (Test-Path -LiteralPath $wlog)) { $wlog } else { $r.StdOutFile }); Note = $note }
}

# Desktop shortcuts + startup entries, before and after.
function Get-AutUserProfileDirs {
    # Real user profiles (not Default / Public / service ones).
    $ErrorActionPreference = 'Stop'
    $out = @()
    foreach ($k in @(Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList')) {
        if ($k.PSChildName -notmatch '^S-1-5-21-') { continue }
        $p = [Environment]::ExpandEnvironmentVariables([string]$k.GetValue('ProfileImagePath'))
        if ($p -and (Test-Path -LiteralPath $p)) { $out += [pscustomobject]@{ Sid = $k.PSChildName; Path = $p } }
    }
    return $out
}

function Get-AutAutostartSnapshot {
    # Read only. Kinds: desktop, startupfolder, run, task.
    $ErrorActionPreference = 'Stop'
    $out = New-Object System.Collections.ArrayList
    $profiles = @(Get-AutUserProfileDirs)
    $desk = @((Join-Path $env:PUBLIC 'Desktop')) + @($profiles | ForEach-Object { Join-Path $_.Path 'Desktop' }) + @($profiles | ForEach-Object { @(Get-ChildItem -LiteralPath $_.Path -Directory -Filter 'OneDrive*' -ErrorAction SilentlyContinue | ForEach-Object { Join-Path $_.FullName 'Desktop' }) })   # presence test: no OneDrive folder is fine
    foreach ($d in $desk) { if (Test-Path -LiteralPath $d) { foreach ($f in @(Get-ChildItem -LiteralPath $d -File -Force | Where-Object { $_.Extension -match '^\.(lnk|url)$' })) { [void]$out.Add([pscustomobject]@{ Kind = 'desktop'; Key = ('desktop|' + $f.FullName.ToLowerInvariant()); Location = $d; Name = $f.Name; Data = $f.FullName }) } } }
    $sf = @((Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Startup')) + @($profiles | ForEach-Object { Join-Path $_.Path 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup' })
    foreach ($d in $sf) { if (Test-Path -LiteralPath $d) { foreach ($f in @(Get-ChildItem -LiteralPath $d -File -Force | Where-Object { $_.Name -ne 'desktop.ini' })) { [void]$out.Add([pscustomobject]@{ Kind = 'startupfolder'; Key = ('startupfolder|' + $f.FullName.ToLowerInvariant()); Location = $d; Name = $f.Name; Data = $f.FullName }) } } }
    $runKeys = @('Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce', 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\RunOnce')
    foreach ($n in [Microsoft.Win32.Registry]::Users.GetSubKeyNames()) { if ($n -match '^S-1-5-21-[\d-]+$') { $runKeys += @(('Registry::HKEY_USERS\' + $n + '\Software\Microsoft\Windows\CurrentVersion\Run'), ('Registry::HKEY_USERS\' + $n + '\Software\Microsoft\Windows\CurrentVersion\RunOnce')) } }
    foreach ($k in $runKeys) {
        if (-not (Test-Path -LiteralPath $k)) { continue }
        $item = Get-Item -LiteralPath $k
        foreach ($v in @($item.GetValueNames() | Where-Object { $_ })) { [void]$out.Add([pscustomobject]@{ Kind = 'run'; Key = ('run|' + $k.ToLowerInvariant() + '|' + $v.ToLowerInvariant()); Location = $k; Name = $v; Data = [string]$item.GetValue($v) }) }
    }
    foreach ($t in @(Get-ScheduledTask)) {
        # Trigger type from the CIM type name - some trigger entries have no CimClass
        # property and StrictMode threw on them.
        $trig = @($t.Triggers | Where-Object { $null -ne $_ } | ForEach-Object { (@($_.PSObject.TypeNames) | Where-Object { $_ -match 'MSFT_Task\w*Trigger' } | Select-Object -First 1) -replace '^.*/', '' } | Where-Object { $_ })
        [void]$out.Add([pscustomobject]@{ Kind = 'task'; Key = ('task|' + ([string]$t.TaskPath + [string]$t.TaskName).ToLowerInvariant()); Location = [string]$t.TaskPath; Name = [string]$t.TaskName; Data = (($trig -join ',') + '|' + [string]$t.State) })
    }
    return $out.ToArray()
}

function Compare-AutAutostart {
    # Pure. New since Before. Tasks only count with a logon or boot trigger.
    param([object[]]$Before = @(), [object[]]$After = @())
    $b = @{}; foreach ($x in $Before) { $b[[string]$x.Key] = $true }
    return @($After | Where-Object { -not $b.ContainsKey([string]$_.Key) -and ($_.Kind -ne 'task' -or [string]$_.Data -match 'MSFT_TaskLogonTrigger|MSFT_TaskBootTrigger') })
}

function Remove-AutNewAutostart {
    # Moves / saves+deletes / disables one new item, with its undo.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$Item, [Parameter(Mandatory = $true)][string]$BackupDir)
    Assert-AutWriteAllowed -Context $Context -What ('baseline cleanup ' + $Item.Kind + ' ' + $Item.Name)
    $ErrorActionPreference = 'Stop'
    if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
    try {
        switch ($Item.Kind) {
            { $_ -eq 'desktop' -or $_ -eq 'startupfolder' } {
                $dst = Join-Path $BackupDir ($Item.Kind + '_' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '_' + $Item.Name)
                Move-Item -LiteralPath $Item.Data -Destination $dst
                return [pscustomobject]@{ Ok = $true; Action = ('moved ' + $Item.Data + ' to the run folder'); Revert = ('move ' + $dst + ' back to ' + $Item.Location); Detail = $dst }
            }
            'run' {
                $save = Join-Path $BackupDir ('run_' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.json')
                [IO.File]::WriteAllText($save, (ConvertTo-Json -InputObject ([ordered]@{ key = $Item.Location; name = $Item.Name; data = $Item.Data })), (New-Object Text.UTF8Encoding($false)))
                Remove-ItemProperty -LiteralPath $Item.Location -Name $Item.Name
                return [pscustomobject]@{ Ok = $true; Action = ('deleted Run value ' + $Item.Name); Revert = ('re-add value ' + $Item.Name + ' = ' + $Item.Data + ' under ' + $Item.Location + ' (saved in ' + $save + ')'); Detail = $save }
            }
            'task' {
                Disable-ScheduledTask -TaskPath $Item.Location -TaskName $Item.Name | Out-Null
                return [pscustomobject]@{ Ok = $true; Action = ('disabled scheduled task ' + $Item.Location + $Item.Name); Revert = ('Enable-ScheduledTask -TaskPath ''' + $Item.Location + ''' -TaskName ''' + $Item.Name + ''''); Detail = $null }
            }
        }
        return [pscustomobject]@{ Ok = $false; Action = 'unknown kind'; Revert = $null; Detail = $Item.Kind }
    } catch {
        return [pscustomobject]@{ Ok = $false; Action = ('could not remove ' + $Item.Kind + ' ' + $Item.Name); Revert = $null; Detail = ($_.Exception.GetType().Name + ': ' + $_.Exception.Message) }
    }
}

function Set-AutPowerToysStartupOff {
    # PowerToys' own "Run at startup" ("startup": true -> false) in every profile's
    # settings.json. No file = nothing to do.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$BackupDir)
    Assert-AutWriteAllowed -Context $Context -What 'PowerToys run-at-startup off'
    $out = @()
    foreach ($p in @(Get-AutUserProfileDirs)) {
        $f = Join-Path $p.Path 'AppData\Local\Microsoft\PowerToys\settings.json'
        if (-not (Test-Path -LiteralPath $f)) { continue }
        try {
            $j = [IO.File]::ReadAllText($f) | ConvertFrom-Json
            if (@($j.PSObject.Properties | ForEach-Object { $_.Name }) -notcontains 'startup') { $out += [pscustomobject]@{ Path = $f; Ok = $false; Detail = 'no "startup" key (format changed?): the scheduled-task check still applies' }; continue }
            if (-not [bool]$j.startup) { $out += [pscustomobject]@{ Path = $f; Ok = $true; Detail = 'already off' }; continue }
            if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
            Copy-Item -LiteralPath $f -Destination (Join-Path $BackupDir ('powertoys_settings_' + $p.Sid + '.json'))
            $j.startup = $false
            [IO.File]::WriteAllText($f, (ConvertTo-Json -InputObject $j -Depth 20), (New-Object Text.UTF8Encoding($false)))
            $out += [pscustomobject]@{ Path = $f; Ok = $true; Detail = 'startup set to false (backup in the run folder)' }
        } catch { $out += [pscustomobject]@{ Path = $f; Ok = $false; Detail = ($_.Exception.GetType().Name + ': ' + $_.Exception.Message) } }
    }
    return $out
}

Export-ModuleMember -Function Get-AutBaselineConfig, Get-AutOsArch, Test-AutJavaLts, Select-AutFamilyId, Get-AutBaselinePlan, Resolve-AutFamilyId, Test-AutBaselinePresent, Find-AutArpByWingetId, Install-AutBaselineApp, Get-AutUserProfileDirs, Get-AutAutostartSnapshot, Compare-AutAutostart, Remove-AutNewAutostart, Set-AutPowerToysStartupOff
