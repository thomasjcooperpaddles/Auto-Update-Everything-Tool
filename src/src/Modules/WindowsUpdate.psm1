# WindowsUpdate.psm1 - Windows Update through the WUA COM API.
#   - search "IsInstalled=0 and IsHidden=0" (+ Type='Software' / 'Driver').
#   - Microsoft Update (Office etc): AddService2('7971f918-...', 7, ''), then
#     ServerSelection 3 + ServiceID. Registering counts as a write.
#   - feature upgrades have no classification GUID, so it's the category NAME
#     "Upgrades" plus a title pattern (the 26H2 enablement package is "Upgrades").
#     Excluded by default (D-05). Optional / preview: BrowseOnly or "Preview".
#   - firmware / BIOS via WU drivers: excluded by driver class, title or UEFI\ id.
#   - the downloader / installer refuse REMOTE callers (E_ACCESSDENIED) - local only.

Set-StrictMode -Version 2.0

$script:ResultNames = @{ 0 = 'NotStarted'; 1 = 'InProgress'; 2 = 'Succeeded'; 3 = 'SucceededWithErrors'; 4 = 'Failed'; 5 = 'Aborted' }
$script:MicrosoftUpdateServiceId = '7971f918-a847-4430-9279-4a52d1efe18d'

function Get-AutResultName { param([int]$Code) if ($script:ResultNames.ContainsKey($Code)) { return $script:ResultNames[$Code] } return ('Unknown' + $Code) }

function ConvertTo-AutUpdateRecord {
    # COM IUpdate -> a plain record (also handy for test fixtures).
    param([Parameter(Mandatory = $true)]$Update)
    $cats = @(); foreach ($c in $Update.Categories) { $cats += [string]$c.Name }
    $kbs = @(); foreach ($k in $Update.KBArticleIDs) { $kbs += ('KB' + [string]$k) }
    $rb = $null; try { $rb = [int]$Update.InstallationBehavior.RebootBehavior } catch { $rb = $null }
    # CanRequestUserInput updates can sit waiting for a click (an unattended run would
    # hang), so they're skipped; Impact 2 = exclusive, installed on its own.
    $ui = $false; try { $ui = [bool]$Update.InstallationBehavior.CanRequestUserInput } catch { $ui = $false }
    $imp = $null; try { $imp = [int]$Update.InstallationBehavior.Impact } catch { $imp = $null }
    $rec = [ordered]@{
        UpdateId = [string]$Update.Identity.UpdateID; Title = [string]$Update.Title; KBs = $kbs; Categories = $cats
        Type = [int]$Update.Type; BrowseOnly = [bool]$Update.BrowseOnly; IsMandatory = [bool]$Update.IsMandatory
        EulaAccepted = [bool]$Update.EulaAccepted; MaxDownloadSize = [int64]$Update.MaxDownloadSize; RebootBehavior = $rb
        CanRequestUserInput = $ui; Impact = $imp
        DriverClass = $null; DriverHardwareID = $null; DriverProvider = $null; DriverModel = $null; DriverVerDate = $null
    }
    if ([int]$Update.Type -eq 2) {
        foreach ($f in 'DriverClass', 'DriverHardwareID', 'DriverProvider', 'DriverModel') { try { $rec[$f] = [string]$Update.$f } catch { $rec[$f] = $null } }
        try { $rec.DriverVerDate = ([datetime]$Update.DriverVerDate).ToString('yyyy-MM-dd') } catch { $rec.DriverVerDate = $null }
    }
    return [pscustomobject]$rec
}

function Search-AutUpdates {
    # Type 'All' = one search for software AND drivers (records carry Type 1 / 2).
    param([ValidateSet('Software', 'Driver', 'All')][string]$Type = 'Software', [switch]$MicrosoftUpdate)
    $ErrorActionPreference = 'Stop'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        $s = New-Object -ComObject Microsoft.Update.Session
        $s.ClientApplicationID = 'AutoUpdateTool'
        $sr = $s.CreateUpdateSearcher()
        if ($MicrosoftUpdate) { $sr.ServerSelection = 3; $sr.ServiceID = $script:MicrosoftUpdateServiceId }
        $crit = "IsInstalled=0 and IsHidden=0"; if ($Type -ne 'All') { $crit += " and Type='" + $Type + "'" }
        $res = $sr.Search($crit)
        $src = $(if ($MicrosoftUpdate) { 'Microsoft Update' } else { 'default (Windows Update / WSUS)' })
        $recs = New-Object System.Collections.ArrayList
        foreach ($u in $res.Updates) { [void]$recs.Add((ConvertTo-AutUpdateRecord -Update $u)) }
        return [pscustomobject]@{ Ok = $true; Records = $recs.ToArray(); Raw = $res.Updates; ResultCode = [int]$res.ResultCode; Error = $null; DurationMs = [int64]$sw.ElapsedMilliseconds; Source = $src }
    } catch {
        $hr = $null; try { $hr = ('0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$_.Exception.HResult), 0)) } catch { $hr = $null }
        return [pscustomobject]@{ Ok = $false; Records = @(); Raw = $null; ResultCode = $null; Error = ($_.Exception.GetType().Name + ' ' + $hr + ': ' + ([string]$_.Exception.Message).Trim()); DurationMs = [int64]$sw.ElapsedMilliseconds; Source = $null }
    }
}

function Get-AutUpdateDecision {
    # Pure. Include or not. Feature upgrades and optional / preview are out unless
    # allowed; firmware / BIOS drivers never.
    param([Parameter(Mandatory = $true)]$Record, [switch]$AllowFeature, [switch]$AllowOptional)
    $t = [string]$Record.Title
    $cats = @($Record.Categories)
    if ([int]$Record.Type -eq 2) {
        if ([string]$Record.DriverClass -match '^(?i)firmware$') { return [pscustomobject]@{ Include = $false; Reason = 'firmware driver class (B8: never)' } }
        if ($t -match '(?i)\b(BIOS|firmware|UEFI)\b') { return [pscustomobject]@{ Include = $false; Reason = 'BIOS/firmware title (B8: never)' } }
        if ([string]$Record.DriverHardwareID -match '^(?i)UEFI\\') { return [pscustomobject]@{ Include = $false; Reason = 'UEFI hardware id (B8: never)' } }
    }
    $isFeature = ($cats -contains 'Upgrades') -or ($t -match '(?i)feature update|enablement package|Windows 11, version \d\dH\d')
    if ($isFeature -and -not $AllowFeature) { return [pscustomobject]@{ Include = $false; Reason = 'feature upgrade (excluded by default, D-05)' } }
    $isOptional = [bool]$Record.BrowseOnly -or ($t -match '(?i)\bpreview\b')
    if ($isOptional -and -not $AllowOptional) { return [pscustomobject]@{ Include = $false; Reason = 'optional / preview update (excluded by default)' } }
    # Software only: WUA flags almost every DRIVER update CanRequestUserInput (6 of 7
    # on the G16) even though Windows installs them silently every day - skipping
    # those would kill driver updates altogether.
    if ([int]$Record.Type -ne 2 -and (@(Get-AutPropertyNames $Record) -contains 'CanRequestUserInput') -and [bool]$Record.CanRequestUserInput) { return [pscustomobject]@{ Include = $false; Reason = 'can ask for user input during install (unattended run would wait): install it by hand' } }
    return [pscustomobject]@{ Include = $true; Reason = 'included' }
}

function Get-AutWuResultClass {
    # Pure. installed / deferred / failed. Deferred = Windows is already servicing and
    # needs a restart: the result says so, or it's NotStarted / InProgress / 0x80240035
    # / 0x80240016 while a restart is pending. (On the VM, Windows' own updater had
    # staged the same CU in the background.)
    param([Parameter(Mandatory = $true)]$Result, [bool]$ServicingPending = $false)
    $code = [int]$Result.ResultCode
    if ($code -eq 2 -or $code -eq 3) { return 'installed' }
    $def = $null; if (@($Result.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'Deferred') { $def = $Result.Deferred }
    if (-not [string]::IsNullOrEmpty([string]$def)) { return 'deferred' }
    if ($ServicingPending -and ($code -eq 0 -or $code -eq 1 -or [string]$Result.HResult -eq '0x80240035' -or [string]$Result.HResult -eq '0x80240016')) { return 'deferred' }
    return 'failed'
}

function Test-AutServicingPending {
    # Pure. Is Windows servicing waiting on a restart?
    param($PendingReboot)
    if ($null -eq $PendingReboot) { return $false }
    foreach ($b in @($PendingReboot.Blocking)) { if ([string]$b -match '^(CBS RebootPending|CBS PackagesPending|Windows Update RebootRequired)') { return $true } }
    return $false
}

function Install-AutUpdates {
    # Downloads + installs the chosen updates.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$ComUpdates, [string[]]$UpdateIds = @())
    Assert-AutWriteAllowed -Context $Context -What 'Windows Update install'
    $ErrorActionPreference = 'Stop'
    # Exclusive updates (Impact 2) go alone and first; download results are kept per
    # update; errors keep their HRESULT.
    try {
        $s = New-Object -ComObject Microsoft.Update.Session
        $s.ClientApplicationID = 'AutoUpdateTool'
        $excl = New-Object System.Collections.ArrayList; $norm = New-Object System.Collections.ArrayList
        foreach ($u in $ComUpdates) {
            if ($UpdateIds -notcontains [string]$u.Identity.UpdateID) { continue }
            if (-not $u.EulaAccepted) { $u.AcceptEula() }
            $imp = $null; try { $imp = [int]$u.InstallationBehavior.Impact } catch { $imp = $null }
            if ($imp -eq 2) { [void]$excl.Add($u) } else { [void]$norm.Add($u) }
        }
        if (($excl.Count + $norm.Count) -eq 0) { return [pscustomobject]@{ Ok = $true; RebootRequired = $false; OverallResult = 'nothing selected'; Results = @(); Error = $null; NeedsRerun = $false; Batches = @(); Waits = @() } }
        $batches = New-Object System.Collections.ArrayList
        foreach ($x in $excl) { [void]$batches.Add([pscustomobject]@{ Name = 'exclusive'; Updates = @($x) }) }
        if ($norm.Count -gt 0) { [void]$batches.Add([pscustomobject]@{ Name = 'normal'; Updates = @($norm.ToArray()) }) }
        $out = New-Object System.Collections.ArrayList
        $waits = New-Object System.Collections.ArrayList
        $reboot = $false; $overall = @()
        foreach ($b in $batches) {
            $coll = New-Object -ComObject Microsoft.Update.UpdateColl
            foreach ($u in $b.Updates) { [void]$coll.Add($u) }
            $d = $s.CreateUpdateDownloader(); $d.Updates = $coll
            $dres = $d.Download()
            $i = $s.CreateUpdateInstaller(); $i.Updates = $coll
            # Only call Install while IsBusy is false. On the VM Windows' own updater was
            # installing the same CU in the background and our call got 0x80240035 /
            # NotStarted. So wait (up to 45 min), and if Windows already wants a restart
            # first, don't call Install at all - the batch waits for after the restart.
            $sw = [Diagnostics.Stopwatch]::StartNew()
            while ([bool]$i.IsBusy -and $sw.Elapsed.TotalMinutes -lt 45) { Start-Sleep -Seconds 30 }
            $busyAfter = [bool]$i.IsBusy
            $rbBefore = $false; try { $rbBefore = [bool]$i.RebootRequiredBeforeInstallation } catch { $rbBefore = $false }
            [void]$waits.Add([pscustomobject]@{ Batch = $b.Name; BusyWaitSec = [int]$sw.Elapsed.TotalSeconds; StillBusy = $busyAfter; RebootRequiredBeforeInstallation = $rbBefore })
            if ($rbBefore -or $busyAfter) {
                $overall += $(if ($rbBefore) { 'deferred (restart required before installation)' } else { 'deferred (installer still busy after 45 min)' })
                for ($n = 0; $n -lt $coll.Count; $n++) {
                    $u = $coll.Item($n)
                    $kbs = @(); foreach ($k in $u.KBArticleIDs) { $kbs += ('KB' + [string]$k) }
                    [void]$out.Add([pscustomobject]@{ Title = [string]$u.Title; KBs = $kbs; Batch = $b.Name; ResultCode = 0; ResultName = 'NotStarted'; HResult = $null; DownloadResult = $null; DownloadHResult = $null; RebootRequired = $false; SizeBytes = [int64]$u.MaxDownloadSize; Deferred = $(if ($rbBefore) { 'restart required before installation' } else { 'installer busy' }) })
                }
                continue
            }
            $res = $i.Install()
            if ([bool]$res.RebootRequired) { $reboot = $true }
            $overall += (Get-AutResultName -Code ([int]$res.ResultCode))
            for ($n = 0; $n -lt $coll.Count; $n++) {
                $ur = $res.GetUpdateResult($n)
                $dr = $null; try { $dr = $dres.GetUpdateResult($n) } catch { $dr = $null }
                $u = $coll.Item($n)
                $kbs = @(); foreach ($k in $u.KBArticleIDs) { $kbs += ('KB' + [string]$k) }
                $hr = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$ur.HResult), 0)
                $dhr = $null; if ($null -ne $dr) { $dhr = ('0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$dr.HResult), 0)) }
                [void]$out.Add([pscustomobject]@{ Title = [string]$u.Title; KBs = $kbs; Batch = $b.Name; ResultCode = [int]$ur.ResultCode; ResultName = (Get-AutResultName -Code ([int]$ur.ResultCode)); HResult = ('0x{0:X8}' -f $hr); DownloadResult = $(if ($null -ne $dr) { Get-AutResultName -Code ([int]$dr.ResultCode) } else { $null }); DownloadHResult = $dhr; RebootRequired = [bool]$ur.RebootRequired; SizeBytes = [int64]$u.MaxDownloadSize; Deferred = $null })
            }
        }
        $needsRerun = @($out | Where-Object { $_.HResult -eq '0x8024200D' }).Count -gt 0   # needs another download
        return [pscustomobject]@{ Ok = $true; RebootRequired = $reboot; OverallResult = ($overall -join ', '); Results = $out.ToArray(); Error = $null; NeedsRerun = $needsRerun; Batches = @($batches | ForEach-Object { $_.Name + ' (' + @($_.Updates).Count + ')' }); Waits = $waits.ToArray() }
    } catch {
        $hr = $null; try { $hr = ('0x{0:X8}' -f [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$_.Exception.HResult), 0)) } catch { $hr = $null }
        return [pscustomobject]@{ Ok = $false; RebootRequired = $false; Results = @(); Error = ($_.Exception.GetType().Name + ' ' + $hr + ': ' + ([string]$_.Exception.Message).Trim()); NeedsRerun = $false; OverallResult = 'exception'; Batches = @(); Waits = @() }
    }
}

function Test-AutMicrosoftUpdateRegistered {
    # Read only. Is Microsoft Update registered?
    try {
        $sm = New-Object -ComObject Microsoft.Update.ServiceManager
        foreach ($svc in $sm.Services) { if ([string]$svc.ServiceID -eq $script:MicrosoftUpdateServiceId) { return $true } }
    } catch { }
    return $false
}

function Register-AutMicrosoftUpdate {
    # Opt in to Microsoft Update.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'Microsoft Update service registration'
    $sm = New-Object -ComObject Microsoft.Update.ServiceManager
    foreach ($svc in $sm.Services) { if ([string]$svc.ServiceID -eq $script:MicrosoftUpdateServiceId) { return 'already registered' } }
    [void]$sm.AddService2($script:MicrosoftUpdateServiceId, 7, '')
    return 'registered'
}

# A CU that downloaded fine ended "NotStarted 0x00000000" after 55 min with nothing
# else in our log. Windows writes the real reason to the System log
# (WindowsUpdateClient 20 = failed with its code, 19 = ok, 43/44 = started), so those
# get attached to every update that didn't install.
function Get-AutWuClientEvents {
    # Read only. Since = local time. @() if the log can't be read.
    param([Parameter(Mandatory = $true)][datetime]$Since)
    try { $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WindowsUpdateClient'; StartTime = $Since } -ErrorAction Stop) } catch { return @() }
    return @($ev | ForEach-Object { [pscustomobject]@{ TimeUtc = $_.TimeCreated.ToUniversalTime().ToString('o'); Id = [int]$_.Id; Message = ([string]$_.Message -replace '\s+', ' ').Trim() } })
}

function Select-AutWuEventsForUpdate {
    # Pure. Events whose message names one of the update's KBs.
    param([object[]]$Events = @(), [string[]]$KBs = @())
    return @($Events | Where-Object { $m = [string]$_.Message; @($KBs | Where-Object { $_ -and $m -match [regex]::Escape([string]$_) }).Count -gt 0 })
}

Export-ModuleMember -Function Get-AutWuClientEvents, Select-AutWuEventsForUpdate, Get-AutWuResultClass, Test-AutServicingPending, Get-AutResultName, ConvertTo-AutUpdateRecord, Search-AutUpdates, Get-AutUpdateDecision, Install-AutUpdates, Register-AutMicrosoftUpdate, Test-AutMicrosoftUpdateRegistered
