# break.ps1 - runs INSIDE the test VM, elevated (AUT-Runner). Dev only.
# Each variant is a different kind of messed-up PC - broken enough to cause problems,
# not so broken it won't boot. Every fault gets applied, checked, and written to
# C:\aut\broken.json with what the tool SHOULD do about it, so a cycle can be checked
# against the list. Boot-critical files, the auttest account, Guest Additions and the
# AUT-Runner task are never touched (the harness needs them).
#
#   1 neglected + "debloated": WU and BITS disabled, Defender signatures gone, System
#     Restore off, privacy at its worst, 1 GB of old temp junk, startup clutter.
#   2 network hijack (offline): dead static DNS, dead WinHTTP + user proxy, firewall off.
#   3 tampered but online: hosts blocks WU downloads and redirects a bank site, W32Time
#     disabled (clock 2 h back via the VM's BIOS offset), an SFC-protected file
#     corrupted, a device the user disabled (must be left alone).
#   4 live faults (snapshot taken while running): Auto services stopped.
#   5 clock + DNS: time sync off, BIOS clock 2 days ahead, the network's DNS blocked.
#   Most common first from here (docs\TEST_ROUNDS_2026-12-06.md):
#   6 Windows Update stuck: corrupt DataStore.edb, junk in the download cache, a
#     "restart required" flag that never clears.
#   7 WU blocked by policy: dead WSUS server, auto updates off, updates paused.
#   8 disk almost full: C: down to ~12 GB free (minimum is 20).
#   9 "optimizer" damage: Spooler, Audio, Search, SysMain disabled; page file off.
#  10 security weakened: Defender real-time off, SmartScreen off, UAC off.
#  11 crashes: one blue screen and two power cuts (done by the host).
#  12 device problem: the HD Audio driver disabled (host adds an HD Audio controller).
# Normal-machine scenarios, applied after the older apps:
#  21 three older apps start at logon (running while the tool updates them).
#  22 winget's own "winget" source removed for the user.
#  23 one older app pinned in winget + Store auto-updates off by policy.
param([Parameter(Mandatory = $true)][int]$Variant)
$ErrorActionPreference = 'Continue'
$faults = New-Object System.Collections.ArrayList
function Add-Fault {
    param([string]$Id, [string]$What, [string]$Expect, [scriptblock]$Do, [scriptblock]$Check)
    $err = $null; $ok = $false; $seen = $null
    try { & $Do 2>&1 | Out-Null } catch { $err = $_.Exception.Message }
    try { $seen = & $Check; $ok = [bool]$seen } catch { if (-not $err) { $err = 'check: ' + $_.Exception.Message } }
    [void]$faults.Add([ordered]@{ id = $Id; what = $What; expect = $Expect; applied = $ok; seen = [string]$seen; error = $err })
    Write-Host ($Id + ': applied=' + $ok + $(if ($err) { ' error=' + $err } else { '' }))
}
function Set-Reg([string]$Path, [string]$Name, $Value, [string]$Type = 'DWord') {
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -Path $Path -Force | Out-Null }
    New-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -PropertyType $Type -Force | Out-Null
}
function Get-Reg([string]$Path, [string]$Name) { (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name }

if ($Variant -eq 1) {
    Add-Fault 'wu-service-disabled' 'wuauserv start type Disabled, stopped (what "debloat" tools do)' 'detect + re-enable (Manual) so Windows Update works; at least report it clearly' {
        Stop-Service wuauserv -Force; & sc.exe config wuauserv start= disabled } { (Get-Service wuauserv).StartType -eq 'Disabled' }
    Add-Fault 'bits-disabled' 'BITS start type Disabled, stopped' 'detect + re-enable (Manual); report' {
        Stop-Service BITS -Force; & sc.exe config BITS start= disabled } { (Get-Service BITS).StartType -eq 'Disabled' }
    Add-Fault 'defender-signatures-removed' 'MpCmdRun -RemoveDefinitions -All' 'S03 flag defender.signature_old; S07 updates signatures' {
        & (Join-Path $env:ProgramFiles 'Windows Defender\MpCmdRun.exe') -RemoveDefinitions -All } { $s = Get-MpComputerStatus; 'sig ' + $s.AntivirusSignatureVersion + ' age ' + $s.AntivirusSignatureAge }
    Add-Fault 'system-restore-off' 'System Protection off on C:, all shadow copies deleted' 'S04 turns protection on, creates + verifies a restore point (or aborts writes, exit 3)' {
        Disable-ComputerRestore -Drive 'C:\'; & vssadmin.exe delete shadows /all /quiet } { @(Get-ComputerRestorePoint).Count -eq 0 }
    Add-Fault 'privacy-worst' 'AllowTelemetry=3 policy, advertising ID on, Bing search on, program tracking on, DiagTrack Automatic, DO mode 3 (internet peers)' 'S09 sets each to the tool value, logs before/after/revert' {
        Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry' 3
        Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\AdvertisingInfo' 'Enabled' 1
        Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' 'BingSearchEnabled' 1
        Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' 'Start_TrackProgs' 1
        Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' 'DODownloadMode' 3
        & sc.exe config DiagTrack start= auto } { (Get-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection' 'AllowTelemetry') -eq 3 }
    Add-Fault 'temp-junk' '2 x 500 files x 1 MB in C:\Windows\Temp and the user TEMP, dated 90 days back' 'S06 temp cleanup removes them (files older than 48 h)' {
        $old = (Get-Date).AddDays(-90); $buf = New-Object byte[] (1MB)
        foreach ($root in @((Join-Path $env:SystemRoot 'Temp\aut-junk'), 'C:\Users\auttest\AppData\Local\Temp\aut-junk')) {
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            for ($i = 0; $i -lt 500; $i++) { $f = Join-Path $root ('junk' + $i + '.tmp'); [IO.File]::WriteAllBytes($f, $buf); (Get-Item $f).LastWriteTime = $old }
        } } { @(Get-ChildItem (Join-Path $env:SystemRoot 'Temp\aut-junk')).Count -eq 500 }
    Add-Fault 'startup-clutter' 'HKCU Run + HKLM Run + logon task, all from user-writable folders (copies of notepad.exe)' 'S03 persistence audit reports all three (report only, never removed)' {
        $p1 = 'C:\Users\Public\Libraries\updsvc.exe'; $p2 = 'C:\Users\auttest\AppData\Roaming\SysHelper\helper.exe'; $p3 = 'C:\Users\auttest\AppData\Local\Temp\tasksvc.exe'
        foreach ($p in $p1, $p2, $p3) { New-Item -ItemType Directory -Path (Split-Path $p) -Force | Out-Null; Copy-Item (Join-Path $env:SystemRoot 'System32\notepad.exe') $p -Force }
        Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' 'AdobeUpdateHelper' ('"' + $p1 + '" /silent') 'String'
        Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' 'SysHelper' ('"' + $p2 + '"') 'String'
        $a = New-ScheduledTaskAction -Execute $p3; $t = New-ScheduledTaskTrigger -AtLogOn
        Register-ScheduledTask -TaskName 'GoogleUpdateTaskUserCore' -Action $a -Trigger $t -Force | Out-Null } { [bool](Get-ScheduledTask -TaskName 'GoogleUpdateTaskUserCore') }
}
elseif ($Variant -eq 2) {
    $ad = @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' })
    Add-Fault 'dns-dead' ('static DNS 10.255.255.1/.2 on ' + (($ad | ForEach-Object { $_.Name }) -join ',')) 'S01/S03 report offline with the DNS cause; S09 DNS rule replaces a dead resolver or reports it (D-02); never leaves it worse' {
        foreach ($a in $ad) { Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses @('10.255.255.1', '10.255.255.2') }; Clear-DnsClientCache } { @(Get-DnsClientServerAddress -AddressFamily IPv4 | Where-Object { $_.ServerAddresses -contains '10.255.255.1' }).Count -gt 0 }
    Add-Fault 'winhttp-proxy-dead' 'netsh winhttp set proxy 127.0.0.1:8899' 'S03 tamper audit reports the WinHTTP proxy (report only)' {
        & netsh.exe winhttp set proxy proxy-server="127.0.0.1:8899" bypass-list="<local>" } { (& netsh.exe winhttp show proxy | Out-String) -match '8899' }
    Add-Fault 'user-proxy-dead' 'HKCU Internet Settings ProxyEnable=1 ProxyServer=127.0.0.1:8899' 'report (user proxy breaks browsers and the Store)' {
        Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' 'ProxyEnable' 1
        Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' 'ProxyServer' '127.0.0.1:8899' 'String' } { (Get-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' 'ProxyEnable') -eq 1 }
    Add-Fault 'firewall-off' 'Windows Firewall disabled on Domain, Private, Public' 'detect + report at least (Windows Firewall is on the never-weaken floor); turning it back on is the safe direction' {
        Set-NetFirewallProfile -All -Enabled False } { @(Get-NetFirewallProfile | Where-Object { -not $_.Enabled }).Count -eq 3 }
}
elseif ($Variant -eq 3) {
    Add-Fault 'hosts-hijack' 'hosts: 0.0.0.0 for WU download hosts, a bank site redirected to 203.0.113.7' 'S03 tamper audit reports every entry; WU downloads fail -> S10 reports a cause, not just a code' {
        $h = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
        $add = "`r`n0.0.0.0 download.windowsupdate.com`r`n0.0.0.0 dl.delivery.mp.microsoft.com`r`n0.0.0.0 tlu.dl.delivery.mp.microsoft.com`r`n203.0.113.7 www.paypal.com`r`n"
        [IO.File]::AppendAllText($h, $add); Clear-DnsClientCache } { ([IO.File]::ReadAllText((Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'))) -match 'paypal' }
    Add-Fault 'w32time-disabled' 'W32Time Disabled (the BIOS clock offset of -2 h is set by the host on this snapshot)' 'S03 clock offset > 60 s -> rule net-clock-offset -> time_resync (must handle a Disabled W32Time)' {
        Stop-Service W32Time -Force; & sc.exe config W32Time start= disabled } { (Get-Service W32Time).StartType -eq 'Disabled' }
    Add-Fault 'sfc-file-corrupt' 'C:\Windows\System32\calc.exe: ownership taken, 4 KB appended (SFC-protected, not boot critical)' 'S03 sfc /verifyonly reports a violation -> os-system-files-corrupt -> DISM RestoreHealth + sfc /scannow; S12 FIXED' {
        $f = Join-Path $env:SystemRoot 'System32\calc.exe'
        & takeown.exe /f $f | Out-Null; & icacls.exe $f /grant '*S-1-5-32-544:F' | Out-Null
        $fs = [IO.File]::Open($f, 'Append'); $b = New-Object byte[] 4096; (New-Object Random).NextBytes($b); $fs.Write($b, 0, $b.Length); $fs.Close() } { (Get-Item (Join-Path $env:SystemRoot 'System32\calc.exe')).Length }
    $dev = Get-PnpDevice -PresentOnly | Where-Object { $_.Class -eq 'Mouse' -and $_.FriendlyName -match 'PS/2' } | Select-Object -First 1
    Add-Fault 'device-disabled-by-user' ('disabled: ' + $(if ($dev) { $dev.FriendlyName + ' ' + $dev.InstanceId } else { 'no PS/2 mouse found' })) 'Code 22 = the user disabled it: excluded from every device rule, must be left alone' {
        if ($dev) { Disable-PnpDevice -InstanceId $dev.InstanceId -Confirm:$false } } { if ($dev) { (Get-PnpDevice -InstanceId $dev.InstanceId).Status -ne 'OK' } else { $false } }
}
elseif ($Variant -eq 4) {
    foreach ($s in 'CryptSvc', 'Spooler', 'Themes') {
        # CryptSvc is trigger-started, so Windows started it again before S03 and the
        # rule rightly didn't match. It's the only core service that can be stopped at
        # all; the service_start fix itself is covered by the rule-engine unit tests.
        $exp = $(if ($s -eq 'CryptSvc') { 'running again by S03 (trigger start): no rule, nothing touched, running at post-check; if still stopped at S03: core rule svc-core-stopped -> service_start, S12 FIXED' } else { 'report rule svc-other-auto-stopped (report only)' })
        Add-Fault ('svc-stopped-' + $s) ($s + ' (Auto) stopped while running') $exp ([scriptblock]::Create("Stop-Service -Name $s -Force")) ([scriptblock]::Create("(Get-Service -Name $s).Status -eq 'Stopped'"))
    }
}
elseif ($Variant -eq 5) {
    # Clock far off with time sync switched off, AND a dead network DNS (the network
    # itself works - 8.8.8.8 answers).
    Add-Fault 'time-sync-off' 'W32Time Type NoSync (time sync switched off), service stopped; the host sets the BIOS clock 2 days AHEAD on this snapshot (over the 15 h correction limit of a stand-alone PC)' 'S01 offset measured through the NIST IP although DNS is dead; S03 time-sync-broken + net-clock-offset (one repair); FIRST repair after the S04 restore point: time servers 129.6.15.28/129.6.15.29/time.windows.com, limit widened for the resync and put back; S12 FIXED' {
        Stop-Service W32Time -Force; Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' 'Type' 'NoSync' 'String'
        # The +2 day offset was gone 27 s after boot - Secure Time Seeding (TLS time
        # data) is the suspect, so it's switched off here, like some tweak guides do.
        Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Config' 'UtilizeSslTimeData' 0 } { (Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters' 'Type') -eq 'NoSync' -and (Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Config' 'UtilizeSslTimeData') -eq 0 }
    $net = @(Get-NetAdapter | Where-Object { $_.Status -eq 'Up' })
    $dnsIps = @($net | ForEach-Object { (Get-DnsClientServerAddress -InterfaceIndex $_.ifIndex -AddressFamily IPv4).ServerAddresses } | Where-Object { $_ -and $_ -notin @('8.8.8.8', '8.8.4.4') } | Select-Object -Unique)
    Add-Fault 'network-dns-dead' ('outbound firewall block of DNS (UDP+TCP 53) to the network''s own DNS ' + ($dnsIps -join ', ') + ' (a router whose DNS died)') 'S01 offline (DNS); S04 DNS step right AFTER the time fix: the network DNS does not answer, 8.8.8.8 does -> adapter set to 8.8.8.8, 8.8.4.4, read back, names resolve; online again before S05; repairs that waited for the internet run in S08' {
        foreach ($p in 'UDP', 'TCP') { New-NetFirewallRule -DisplayName ('Block DNS ' + $p + ' (aut break 5)') -Direction Outbound -Action Block -Protocol $p -RemotePort 53 -RemoteAddress $dnsIps | Out-Null }
        Clear-DnsClientCache } { @(Get-NetFirewallRule -DisplayName 'Block DNS * (aut break 5)' -ErrorAction SilentlyContinue).Count -eq 2 -and $dnsIps.Count -gt 0 }   # presence test (no rule = not applied)
}
elseif ($Variant -eq 6) {
    Add-Fault 'wu-datastore-corrupt' 'C:\Windows\SoftwareDistribution\DataStore\DataStore.edb overwritten with 2 MB of random bytes (WU services stopped first)' 'S03 WU errors in the datastore family -> wu-datastore-errors -> WU component reset (Microsoft 3-service procedure) in S08; S10 scan + install work afterwards; at least a clear cause, never a silent pass' {
        foreach ($s in 'UsoSvc', 'wuauserv', 'BITS', 'DoSvc') { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }   # presence test (some may not run)
        Start-Sleep -Seconds 3
        $f = Join-Path $env:SystemRoot 'SoftwareDistribution\DataStore\DataStore.edb'
        $b = New-Object byte[] (2MB); (New-Object Random).NextBytes($b); [IO.File]::WriteAllBytes($f, $b) } { (Get-Item (Join-Path $env:SystemRoot 'SoftwareDistribution\DataStore\DataStore.edb')).Length -eq 2MB }
    Add-Fault 'wu-download-junk' '300 x 1 MB files in SoftwareDistribution\Download\aut-junk, dated 90 days back' 'removed by the WU component reset or the cleanup; space reported' {
        $root = Join-Path $env:SystemRoot 'SoftwareDistribution\Download\aut-junk'; New-Item -ItemType Directory -Path $root -Force | Out-Null
        $old = (Get-Date).AddDays(-90); $buf = New-Object byte[] (1MB)
        for ($i = 0; $i -lt 300; $i++) { $f = Join-Path $root ('pkg' + $i + '.cab'); [IO.File]::WriteAllBytes($f, $buf); (Get-Item $f).LastWriteTime = $old } } { @(Get-ChildItem (Join-Path $env:SystemRoot 'SoftwareDistribution\Download\aut-junk')).Count -eq 300 }
    Add-Fault 'reboot-flag-stuck' 'HKLM ...\WindowsUpdate\Auto Update\RebootRequired key with a value (a restart flag that never clears)' 'the tool restarts at most as configured, sees the flag again and REPORTS it as stuck instead of restarting in a loop; the run finishes' {
        Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' '{aut-break-6}' 1 } { Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired' }
}
elseif ($Variant -eq 7) {
    $wu = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    Add-Fault 'wu-policy-dead-wsus' 'policy WUServer/WUStatusServer = http://wsus.invalid:8530, AU\UseWUServer=1 (an ex-office PC whose update server is gone)' 'S03/S10 name the cause (update server policy points to a server that does not answer) instead of only an error code; never a silent "no updates"' {
        Set-Reg $wu 'WUServer' 'http://wsus.invalid:8530' 'String'; Set-Reg $wu 'WUStatusServer' 'http://wsus.invalid:8530' 'String'; Set-Reg ($wu + '\AU') 'UseWUServer' 1 } { (Get-Reg ($wu + '\AU') 'UseWUServer') -eq 1 }
    Add-Fault 'wu-policy-auto-off' 'policy AU\NoAutoUpdate=1 (automatic updates off)' 'reported; the tool''s own update scan still runs' {
        Set-Reg ($wu + '\AU') 'NoAutoUpdate' 1 } { (Get-Reg ($wu + '\AU') 'NoAutoUpdate') -eq 1 }
    Add-Fault 'wu-paused' 'updates paused for 35 days (UX\Settings PauseUpdatesExpiryTime / PauseQualityUpdates / PauseFeatureUpdates)' 'reported as paused; the tool does not pretend the PC is up to date' {
        $ux = 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'; $now = [DateTime]::UtcNow; $end = $now.AddDays(35)
        foreach ($n in 'PauseUpdatesStartTime', 'PauseQualityUpdatesStartTime', 'PauseFeatureUpdatesStartTime') { Set-Reg $ux $n $now.ToString('yyyy-MM-ddTHH:mm:ssZ') 'String' }
        foreach ($n in 'PauseUpdatesExpiryTime', 'PauseQualityUpdatesEndTime', 'PauseFeatureUpdatesEndTime') { Set-Reg $ux $n $end.ToString('yyyy-MM-ddTHH:mm:ssZ') 'String' } } { [bool](Get-Reg 'HKLM:\SOFTWARE\Microsoft\WindowsUpdate\UX\Settings' 'PauseUpdatesExpiryTime') }
}
elseif ($Variant -eq 8) {
    Add-Fault 'disk-almost-full' 'C:\ProgramData\AutFill\cache.bin sized so about 12 GB stays free (tool minimum 20 GB)' 'S01 low space -> rule space-system-low (report); WU software skipped with that reason; cleanup frees what it may; nothing crashes; user files untouched' {
        $d = Join-Path $env:ProgramData 'AutFill'; New-Item -ItemType Directory -Path $d -Force | Out-Null
        $free = (Get-PSDrive -Name C).Free; $size = [int64]($free - 12GB)
        if ($size -gt 1GB) { & fsutil.exe file createnew (Join-Path $d 'cache.bin') $size | Out-Null } } { [Math]::Round((Get-PSDrive -Name C).Free / 1GB, 1) -lt 20 }
}
elseif ($Variant -eq 9) {
    foreach ($s in 'Spooler', 'Audiosrv', 'WSearch', 'SysMain') {
        Add-Fault ('svc-disabled-' + $s) ($s + ' start type Disabled and stopped (an "optimizer" tool did it)') 'detected and reported with what stops working (printing / sound / search / prefetch); re-enabled only where a rule allows' ([scriptblock]::Create("Stop-Service -Name $s -Force; & sc.exe config $s start= disabled")) ([scriptblock]::Create("(Get-Service -Name $s).StartType -eq 'Disabled'"))
    }
    Add-Fault 'pagefile-off' 'automatic page file off and every page file removed (after the restart: no page file)' 'reported (out-of-memory crashes, no crash dumps); the run must not die from low memory' {
        $cs = Get-CimInstance Win32_ComputerSystem; Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $false }
        Get-CimInstance Win32_PageFileSetting | Remove-CimInstance } { (-not (Get-CimInstance Win32_ComputerSystem).AutomaticManagedPagefile) -and @(Get-CimInstance Win32_PageFileSetting).Count -eq 0 }
}
elseif ($Variant -eq 10) {
    Add-Fault 'defender-realtime-off' 'Set-MpPreference -DisableRealtimeMonitoring $true (Tamper Protection may refuse: then not applied)' 'S03/S07 report real-time protection off; turned back on (the safe direction) or a clear report' {
        Set-MpPreference -DisableRealtimeMonitoring $true } { (Get-MpPreference).DisableRealtimeMonitoring -eq $true }
    Add-Fault 'smartscreen-off' 'policy System\EnableSmartScreen=0' 'reported' {
        Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableSmartScreen' 0 } { (Get-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\System' 'EnableSmartScreen') -eq 0 }
    Add-Fault 'uac-off' 'EnableLUA=0 (UAC off; packaged apps such as winget may refuse to start after the restart)' 'reported; winget/Store failures named with this cause, not just an error code' {
        Set-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA' 0 } { (Get-Reg 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' 'EnableLUA') -eq 0 }
}
elseif ($Variant -eq 11) {
    # The crash and power cuts are done by the host (New-AutBrokenSnapshot.ps1); here
    # just the crash settings they rely on.
    Add-Fault 'crash-settings' 'CrashControl: AutoReboot=1, CrashDumpEnabled=7 (automatic) so the blue screen leaves a dump and restarts' 'host then: 1 blue screen (wininit killed) + 2 power cuts -> S03 bsod-recent + sys-unexpected-shutdowns (report only); the S02 health gate must not stop the run for them' {
        Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' 'AutoReboot' 1; Set-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' 'CrashDumpEnabled' 7 } { (Get-Reg 'HKLM:\SYSTEM\CurrentControlSet\Control\CrashControl' 'AutoReboot') -eq 1 }
}
elseif ($Variant -eq 12) {
    $hda = @(Get-PnpDevice -PresentOnly | Where-Object { $_.Class -eq 'MEDIA' -or $_.FriendlyName -match 'High Definition Audio' })
    Add-Fault 'audio-driver-disabled' ('HdAudAddService (HD Audio function driver) start Disabled; devices: ' + (($hda | ForEach-Object { $_.FriendlyName }) -join ', ')) 'after the restart the audio device has a problem code: S03 lists it; the device rule rescans / offers a driver or reports; never worse' {
        & sc.exe config HdAudAddService start= disabled } { (& sc.exe qc HdAudAddService | Out-String) -match 'DISABLED' -and $hda.Count -gt 0 }
}
# Pass 2: common home-PC faults inside the scope, each with what the tool should do.
elseif ($Variant -eq 13) {
    Add-Fault 'winget-missing' 'App Installer (winget) removed for the test user: Remove-AppxPackage Microsoft.DesktopAppInstaller' 'S01 tooling: winget not found -> baseline / winget sections report it by name (not a crash); the Store scan may bring App Installer back; nothing else fails because of it' {
        Get-AppxPackage -Name Microsoft.DesktopAppInstaller | Remove-AppxPackage } { $null -eq (Get-AppxPackage -Name Microsoft.DesktopAppInstaller) }
}
elseif ($Variant -eq 14) {
    Add-Fault 'defender-defs-removed' 'MpCmdRun -RemoveDefinitions -All (Defender signatures wiped back to the engine baseline)' 'S03 reports the signature age; S07 update chain (Update-MpSignature -> MMPC -> MpCmdRun) brings them back; the quick scan then runs' {
        $mp = @(Get-ChildItem (Join-Path $env:ProgramData 'Microsoft\Windows Defender\Platform') -Directory | Sort-Object Name -Descending)[0].FullName + '\MpCmdRun.exe'
        & $mp -RemoveDefinitions -All | Out-Null } { $s = Get-MpComputerStatus; ($null -eq $s.AntivirusSignatureLastUpdated) -or ($s.AntivirusSignatureAge -gt 3) -or ([string]$s.AntivirusSignatureVersion -match '^1\.1\.') }
}
elseif ($Variant -eq 15) {
    Add-Fault 'startup-junk' '12 HKCU\Run entries and 4 scheduled tasks that start programs which no longer exist (uninstalled apps left them)' 'S03 persistence audit lists them (report only, #13: nothing deleted); no crash on missing targets' {
        for ($i = 1; $i -le 12; $i++) { Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' ('OldUpdater' + $i) ('"C:\Program Files\GoneApp' + $i + '\updater.exe" /silent') 'String' }
        for ($i = 1; $i -le 4; $i++) { $a = New-ScheduledTaskAction -Execute ('C:\Program Files\GoneApp' + $i + '\helper.exe'); Register-ScheduledTask -TaskName ('GoneAppHelper' + $i) -Action $a -Trigger (New-ScheduledTaskTrigger -AtLogOn) -Force | Out-Null } } { @(Get-ScheduledTask -TaskName 'GoneAppHelper*' -ErrorAction SilentlyContinue).Count -eq 4 }   # presence test (none = not applied)
}
elseif ($Variant -eq 16) {
    Add-Fault 'disk-junk' '6 GB of 45-day-old files in the user TEMP, 3 GB in C:\Windows\Temp, 1 GB of old memory dumps in C:\Windows\LiveKernelReports' 'S06 / S14 cleanup frees the temp folders (space before/after measured); the dumps are reported or cleaned by Disk Cleanup; nothing outside the cleanup lists is touched' {
        $old = (Get-Date).AddDays(-45)
        foreach ($t in @(@($env:TEMP, 6), @((Join-Path $env:SystemRoot 'Temp'), 3), @((Join-Path $env:SystemRoot 'LiveKernelReports'), 1))) {
            $d = Join-Path $t[0] 'aut-junk'; New-Item -ItemType Directory -Path $d -Force | Out-Null
            for ($i = 0; $i -lt [int]$t[1]; $i++) { $f = Join-Path $d ('junk' + $i + '.tmp'); & fsutil.exe file createnew $f 1073741824 | Out-Null; (Get-Item $f).LastWriteTime = $old; (Get-Item $f).CreationTime = $old }
        } } { (@(Get-ChildItem (Join-Path $env:TEMP 'aut-junk') -File).Count -eq 6) }
}
elseif ($Variant -eq 17) {
    Add-Fault 'store-install-service-off' 'Microsoft Store Install Service (InstallService) start Disabled and stopped' 'S10 Store step fails or finds nothing: the failure is named (service disabled), not a silent success; re-enabled only if a rule allows' {
        Stop-Service InstallService -Force; & sc.exe config InstallService start= disabled | Out-Null } { (& sc.exe qc InstallService | Out-String) -match 'DISABLED' }
}
elseif ($Variant -eq 18) {
    Add-Fault 'wmi-off' 'Windows Management Instrumentation (Winmgmt) start Disabled (after the restart WMI/CIM does not answer)' 'every CIM-based check fails FAST and is logged; the run does not hang (time limits) and ends with a clear report; a rule may set Winmgmt back to Automatic' {
        & sc.exe config Winmgmt start= disabled | Out-Null } { (& sc.exe qc Winmgmt | Out-String) -match 'DISABLED' }
}
elseif ($Variant -eq 21) {
    $cands = @('VideoLAN\VLC\vlc.exe', 'Notepad++\notepad++.exe', '7-Zip\7zFM.exe', 'Audacity\Audacity.exe', 'paint.net\paintdotnet.exe', 'KeePass Password Safe 2\KeePass.exe', 'Greenshot\Greenshot.exe', 'LibreOffice\program\soffice.exe', 'Mozilla Firefox\firefox.exe')
    $found = @(foreach ($c in $cands) { foreach ($pf in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) { $p = Join-Path $pf $c; if (Test-Path -LiteralPath $p) { $p; break } } }) | Select-Object -First 3
    Add-Fault 'apps-running-at-logon' ('HKCU Run starts these older apps at logon: ' + ($found -join '; ')) 'S10 sees them running (P3.7): defers them to the end of S10 and skips + reports any still open (scope #3 / B11: never closes an app); no installer hangs; the others still update; versions verified after' {
        $i = 0; foreach ($p in $found) { $i++; Set-Reg 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' ('AutTestApp' + $i) ('"' + $p + '"') 'String' } } { $found.Count -ge 2 }
}
elseif ($Variant -eq 22) {
    $wg = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    Add-Fault 'winget-source-removed' 'winget source remove --name winget (the main package source is gone for this user)' 'S10 finds the source missing and resets it (winget source reset --force) or reports it; baseline installs and upgrades then work' {
        & $wg source remove --name winget --disable-interactivity | Out-Null } { -not ((& $wg source list --disable-interactivity | Out-String) -match '(?m)^winget\s') }
}
elseif ($Variant -eq 23) {
    $wg = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\winget.exe'
    $pin = $null
    # 5.1 ConvertFrom-Json sends a JSON array as ONE object, so Where-Object passed the
    # whole array and $pin.id was every id. ForEach-Object { $_ } unrolls it.
    if (Test-Path -LiteralPath 'C:\aut\apps-plan.json') { $pin = @([IO.File]::ReadAllText('C:\aut\apps-plan.json') | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_.older }) | Select-Object -First 1 }
    Add-Fault 'winget-pin' ('winget pin add --blocking for ' + $(if ($pin) { $pin.id + ' ' + $pin.version } else { 'no older app found' })) 'the pinned app is NOT upgraded and is reported as pinned (not failed); every other app updates' {
        if ($pin) { & $wg pin add --id $pin.id --blocking --accept-source-agreements --disable-interactivity | Out-Null } } { if ($pin) { (& $wg pin list --disable-interactivity | Out-String) -match [regex]::Escape($pin.id) } else { $false } }
    Add-Fault 'store-autoupdate-off' 'policy WindowsStore\AutoDownload=2 (Store automatic updates off)' 'S10 Store update step still triggers updates or reports that it cannot (research P4: the scan returns 0 even when auto-update is off): never a silent success' {
        Set-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore' 'AutoDownload' 2 } { (Get-Reg 'HKLM:\SOFTWARE\Policies\Microsoft\WindowsStore' 'AutoDownload') -eq 2 }
}
$doc = [ordered]@{ variant = $Variant; utc = [DateTime]::UtcNow.ToString('o'); build = [Environment]::OSVersion.Version.ToString(); faults = @($faults.ToArray()) }
[IO.File]::WriteAllText('C:\aut\broken.json', (ConvertTo-Json -InputObject $doc -Depth 5))
if (@($faults | Where-Object { -not $_.applied }).Count -gt 0) { exit 1 }
exit 0
