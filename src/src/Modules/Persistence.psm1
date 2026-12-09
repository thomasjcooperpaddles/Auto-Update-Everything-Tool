# Persistence.psm1 - report-only look at everything that starts itself: services,
# scheduled tasks, Run / RunOnce keys (machine, WOW64, every loaded user), Windows\load,
# Startup folders, WMI subscriptions, Winlogon, IFEO debuggers + SilentProcessExit,
# AppInit_DLLs, BootExecute, browser extensions. Flags a suspicious command line, a
# target in a user-writable folder, or a missing target (unsigned is the signature
# audit's job). Changes nothing.

Set-StrictMode -Version 2.0

function Get-AutPersistenceHeuristics {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    return ([IO.File]::ReadAllText((Join-Path $ToolRoot 'config\persistence-heuristics.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json)
}

function Get-AutUserHives {
    # Loaded user hives (S-1-5-21-..., not _Classes). Reads the names only -
    # Get-ChildItem on HKEY_USERS opens every subkey and fails without admin.
    $out = New-Object System.Collections.ArrayList
    foreach ($n in [Microsoft.Win32.Registry]::Users.GetSubKeyNames()) {
        if ($n -match '^S-1-5-21-[\d-]+$') { [void]$out.Add([pscustomobject]@{ Sid = $n; Root = ('Registry::HKEY_USERS\' + $n) }) }
    }
    return $out.ToArray()
}

# Non-admin groups whose write ACE makes a folder "user-writable". Users isn't enough:
# C:\Users\Public\* gives Modify to INTERACTIVE / SERVICE / BATCH instead, so a Run
# entry planted in C:\Users\Public\Libraries slipped past until these were added.
$script:WritableSids = @('S-1-5-32-545', 'S-1-5-11', 'S-1-1-0', 'S-1-5-4', 'S-1-5-6', 'S-1-5-3')   # Users, Authenticated Users, Everyone, INTERACTIVE, SERVICE, BATCH

function Test-AutFolderWritableByUsers {
    # True when a non-admin group has an Allow ACE with write rights. (A path prefix
    # alone flagged ProgramData\Microsoft\Windows Defender, which is locked down.)
    param([Parameter(Mandatory = $true)][string]$Folder)
    $dir = $Folder
    while ($dir -and -not (Test-Path -LiteralPath $dir)) { $dir = Split-Path -Parent $dir }
    if (-not $dir) { return $false }
    try { $acl = Get-Acl -LiteralPath $dir } catch { return $false }
    # Write bits ONLY. A mask made from Modify / FullControl has READ bits in it too, so
    # plain ReadAndExecute (0x1200A9) used to match. 0x2 WriteData, 0x4 AppendData,
    # 0x40000 ChangePermissions, 0x80000 TakeOwnership, 0x10000000 GENERIC_ALL,
    # 0x40000000 GENERIC_WRITE.
    $writeMask = [int64](0x2 -bor 0x4 -bor 0x40000 -bor 0x80000 -bor 0x10000000 -bor 0x40000000)
    foreach ($r in $acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        if ($r.AccessControlType -ne 'Allow') { continue }
        if ($script:WritableSids -notcontains $r.IdentityReference.Value) { continue }
        $bits = [int64]([uint32]([BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$r.FileSystemRights), 0)))
        if (($bits -band $writeMask) -ne 0) { return $true }
    }
    return $false
}

function Test-AutUserWritablePath {
    # Profile folders (AppData, Downloads, Desktop, Temp) count as writable outright;
    # anything else under the listed prefixes is checked by its ACL.
    param([string]$Path, [string[]]$Prefixes = @())
    if ([string]::IsNullOrEmpty($Path) -or $Path -notmatch '^[A-Za-z]:\\') { return $false }
    if ($Path.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0) { return $false }   # Split-Path/Get-Acl would throw
    if ($Path -match '(?i)\\Users\\[^\\]+\\(AppData|Downloads|Desktop)\\') { return $true }
    $tmp = [Environment]::ExpandEnvironmentVariables('%TEMP%').TrimEnd('\')
    if ($tmp -and $Path.StartsWith($tmp + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
    foreach ($p in $Prefixes) {
        $e = [Environment]::ExpandEnvironmentVariables($p).TrimEnd('\')
        if ($e -and $Path.StartsWith($e + '\', [StringComparison]::OrdinalIgnoreCase)) {
            return (Test-AutFolderWritableByUsers -Folder (Split-Path -Parent $Path))
        }
    }
    return $false
}

function Get-AutCommandFlags {
    # Pure. The reasons one command line / target looks off.
    param([AllowEmptyString()][string]$Command, [string]$Target, $Heuristics, [bool]$TargetExists = $true)
    $r = New-Object System.Collections.ArrayList
    foreach ($h in @($Heuristics.suspicious_command_patterns)) {
        if ([string]$Command -match ('(?i)' + [string]$h.pattern)) { [void]$r.Add([string]$h.reason) }
    }
    if (Test-AutUserWritablePath -Path $Target -Prefixes @($Heuristics.user_writable_prefixes)) { [void]$r.Add('target in a user-writable folder') }
    if (-not [string]::IsNullOrEmpty($Target) -and -not $TargetExists) { [void]$r.Add('target file is missing') }
    return $r.ToArray()
}

function New-AutPersistItem {
    param([string]$Location, [string]$Name, [string]$Command, $Heuristics, [string]$RunAs = $null)
    $target = ConvertFrom-AutCommandLinePath -CommandLine $Command
    $exists = $true
    if ($null -ne $target -and $target -match '^[A-Za-z]:\\') {
        # Never throws on odd task / Run text: a path we can't test counts as missing.
        $exists = $false
        if (Test-AutPathSyntax -Path $target) { try { $exists = [bool](Test-Path -LiteralPath $target -ErrorAction Stop) } catch { $exists = $false } }
    }
    return [pscustomobject]@{ Location = $Location; Name = $Name; Command = $Command; Target = $target; RunAs = $RunAs; Flags = @(Get-AutCommandFlags -Command $Command -Target $target -Heuristics $Heuristics -TargetExists $exists) }
}

function Get-AutRegistryValues {
    # Values of one key; missing key = empty.
    param([Parameter(Mandatory = $true)][string]$Key)
    if (-not (Test-Path -LiteralPath $Key)) { return @() }
    $item = Get-Item -LiteralPath $Key
    return @($item.GetValueNames() | ForEach-Object { [pscustomobject]@{ Name = $_; Data = [string]$item.GetValue($_) } })
}

function Get-AutPersistence {
    # Returns { Items = @(); Errors = @() }.
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $ErrorActionPreference = 'Stop'
    $h = Get-AutPersistenceHeuristics -ToolRoot $ToolRoot
    $items = New-Object System.Collections.ArrayList
    $errs = New-Object System.Collections.ArrayList
    # Errors keep the item name, exception type and line, so they can be fixed.
    $try = { param($what, $sb) try { & $sb } catch { $ln = $(if ($null -ne $_.InvocationInfo) { ' [' + $_.Exception.GetType().Name + ' at ' + (Split-Path -Leaf ([string]$_.InvocationInfo.ScriptName)) + ':' + $_.InvocationInfo.ScriptLineNumber + ']' } else { '' }); [void]$errs.Add($what + ': ' + ([string]$_.Exception.Message).Trim() + $ln) } }

    # Run-type keys, machine and per user.
    $runSub = @('Software\Microsoft\Windows\CurrentVersion\Run', 'Software\Microsoft\Windows\CurrentVersion\RunOnce', 'Software\Microsoft\Windows\CurrentVersion\RunOnceEx', 'Software\Microsoft\Windows\CurrentVersion\Policies\Explorer\Run')
    $roots = @([pscustomobject]@{ Label = 'HKLM'; Root = 'Registry::HKEY_LOCAL_MACHINE' }, [pscustomobject]@{ Label = 'HKLM-WOW64'; Root = 'Registry::HKEY_LOCAL_MACHINE\Software\WOW6432Node' })
    foreach ($u in @(Get-AutUserHives)) { $roots += [pscustomobject]@{ Label = ('HKU\' + $u.Sid); Root = $u.Root } }
    foreach ($rt in $roots) {
        foreach ($s in $runSub) {
            $sub = $s
            if ($rt.Label -eq 'HKLM-WOW64') { $sub = $s -replace '^Software\\', '' }
            $key = $rt.Root + '\' + $sub
            & $try $key { foreach ($v in @(Get-AutRegistryValues -Key $key)) { & $try ($key + ' value ' + $v.Name) { [void]$items.Add((New-AutPersistItem -Location ($rt.Label + '\' + $sub) -Name $v.Name -Command $v.Data -Heuristics $h)) } } }
        }
    }
    foreach ($u in @(Get-AutUserHives)) {
        $k = $u.Root + '\Software\Microsoft\Windows NT\CurrentVersion\Windows'
        & $try $k { foreach ($v in @(Get-AutRegistryValues -Key $k | Where-Object { $_.Name -eq 'load' -and $_.Data })) { [void]$items.Add((New-AutPersistItem -Location ('HKU\' + $u.Sid + '\Windows\load') -Name 'load' -Command $v.Data -Heuristics $h)) } }
        $w = $u.Root + '\Software\Microsoft\Windows NT\CurrentVersion\Winlogon'
        & $try $w { foreach ($v in @(Get-AutRegistryValues -Key $w | Where-Object { @('Shell', 'Userinit') -contains $_.Name -and $_.Data })) { [void]$items.Add((New-AutPersistItem -Location ('HKU\' + $u.Sid + '\Winlogon') -Name $v.Name -Command $v.Data -Heuristics $h)) } }
    }

    # Winlogon (machine). Anything but Shell=explorer.exe / Userinit=...\userinit.exe gets flagged.
    foreach ($wk in 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows NT\CurrentVersion\Winlogon') {
        & $try $wk {
            foreach ($v in @(Get-AutRegistryValues -Key $wk | Where-Object { @('Shell', 'Userinit') -contains $_.Name })) {
                $it = New-AutPersistItem -Location $wk -Name $v.Name -Command $v.Data -Heuristics $h
                $default = ($v.Name -eq 'Shell' -and $v.Data -match '^(?i)explorer\.exe$') -or ($v.Name -eq 'Userinit' -and $v.Data -match '(?i)^[a-z]:\\windows\\system32\\userinit\.exe,?$')
                if (-not $default) { $it.Flags = @($it.Flags) + 'non-default Winlogon value' }
                [void]$items.Add($it)
            }
            $nk = Join-Path $wk 'Notify'
            if (Test-Path -LiteralPath $nk) { foreach ($c in @(Get-ChildItem -LiteralPath $nk)) { [void]$items.Add([pscustomobject]@{ Location = $nk; Name = $c.PSChildName; Command = $null; Target = $null; RunAs = $null; Flags = @('Winlogon Notify package') }) } }
        }
    }

    # IFEO debuggers + SilentProcessExit.
    foreach ($ik in 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows NT\CurrentVersion\Image File Execution Options') {
        & $try $ik { foreach ($c in @(Get-ChildItem -LiteralPath $ik)) { & $try ($ik + '\' + $c.PSChildName) { $d = $c.GetValue('Debugger'); if ($d) { $it = New-AutPersistItem -Location ($ik + '\' + $c.PSChildName) -Name 'Debugger' -Command ([string]$d) -Heuristics $h; $it.Flags = @($it.Flags) + 'IFEO debugger set'; [void]$items.Add($it) } } } }
    }
    $spe = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SilentProcessExit'
    & $try $spe { if (Test-Path -LiteralPath $spe) { foreach ($c in @(Get-ChildItem -LiteralPath $spe)) { $m = $c.GetValue('MonitorProcess'); [void]$items.Add([pscustomobject]@{ Location = $spe; Name = $c.PSChildName; Command = [string]$m; Target = (ConvertFrom-AutCommandLinePath -CommandLine ([string]$m)); RunAs = $null; Flags = @('SilentProcessExit monitor') }) } } }

    # AppInit_DLLs (ignored by Windows when Secure Boot is on).
    foreach ($ak in 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Windows', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows NT\CurrentVersion\Windows') {
        & $try $ak { $v = Get-ItemProperty -LiteralPath $ak; $n = @(Get-AutPropertyNames $v); if ($n -contains 'AppInit_DLLs' -and -not [string]::IsNullOrWhiteSpace([string]$v.AppInit_DLLs)) { [void]$items.Add([pscustomobject]@{ Location = $ak; Name = 'AppInit_DLLs'; Command = [string]$v.AppInit_DLLs; Target = $null; RunAs = $null; Flags = @('AppInit_DLLs set (LoadAppInit_DLLs=' + $(if ($n -contains 'LoadAppInit_DLLs') { $v.LoadAppInit_DLLs } else { 'absent' }) + ')') }) } }
    }

    # BootExecute (default is "autocheck autochk *").
    & $try 'BootExecute' { $be = @((Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager').BootExecute); foreach ($b in $be) { if ([string]$b -notmatch '^(?i)autocheck autochk \*$') { [void]$items.Add([pscustomobject]@{ Location = 'Session Manager\BootExecute'; Name = 'BootExecute'; Command = [string]$b; Target = $null; RunAs = $null; Flags = @('non-default BootExecute entry') }) } } }

    # Startup folders.
    $sfs = @([Environment]::GetFolderPath('CommonStartup'), [Environment]::GetFolderPath('Startup'))
    foreach ($sf in ($sfs | Where-Object { $_ -and (Test-Path -LiteralPath $_) })) {
        & $try $sf { foreach ($f in @(Get-ChildItem -LiteralPath $sf -File -Force | Where-Object { $_.Name -ne 'desktop.ini' })) { & $try ($sf + '\' + $f.Name) { [void]$items.Add((New-AutPersistItem -Location $sf -Name $f.Name -Command $f.FullName -Heuristics $h)) } } }
    }

    # Scheduled tasks (exec actions). Each task gets its own try - one task's action
    # text threw "Illegal characters in path" and took the whole task scan with it.
    & $try 'scheduled tasks' {
        foreach ($t in @(Get-ScheduledTask)) {
            & $try ('task ' + $t.TaskPath + $t.TaskName) {
                foreach ($a in @($t.Actions)) {
                    if (@(Get-AutPropertyNames $a) -contains 'Execute' -and $a.Execute) {
                        # Execute is the program path alone and Task Scheduler ignores
                        # quotes in it, so strip them and re-quote (an AWCC task had a stray one).
                        $cmd = '"' + ([string]$a.Execute).Replace('"', '') + '"'; if ($a.Arguments) { $cmd = $cmd + ' ' + [string]$a.Arguments }
                        $it = New-AutPersistItem -Location ('Task ' + $t.TaskPath + $t.TaskName) -Name $t.TaskName -Command $cmd -Heuristics $h -RunAs ([string]$t.Principal.UserId)
                        if ($t.TaskPath -like '\Microsoft\*' -and @($it.Flags).Count -eq 0) { continue }   # inbox tasks only when flagged
                        # Windows tasks whose program an update removed
                        # (MusNotification.exe etc): listed, but marked harmless.
                        $winDir = $env:SystemRoot.TrimEnd('\') + '\'
                        if ($t.TaskPath -like '\Microsoft\Windows\*' -and $null -ne $it.Target -and ([string]$it.Target).StartsWith($winDir, [StringComparison]::OrdinalIgnoreCase) -and @($it.Flags).Count -eq 1 -and $it.Flags[0] -eq 'target file is missing') {
                            $it.Flags = @('target file is missing (inbox Windows task left behind after Windows removed its program; harmless)')
                        }
                        [void]$items.Add($it)
                    }
                }
            }
        }
    }

    # Services outside System32 / Program Files get listed (the signature audit checks them all).
    & $try 'services' {
        foreach ($s in @(Get-CimInstance -ClassName Win32_Service | Where-Object { $_.StartMode -ne 'Disabled' })) {
            & $try ('service ' + [string]$s.Name) {
                $it = New-AutPersistItem -Location 'Service' -Name ([string]$s.Name) -Command ([string]$s.PathName) -Heuristics $h -RunAs ([string]$s.StartName)
                if (@($it.Flags).Count -gt 0 -or ($null -ne $it.Target -and $it.Target -notmatch '(?i)^[a-z]:\\(windows|program files)')) { [void]$items.Add($it) }
            }
        }
    }

    # WMI event subscriptions - all listed, since legit tools use them too.
    & $try 'WMI subscriptions' {
        $defaults = @($h.wmi_default_consumers)
        $nd = @{ Count = 0 }   # a hashtable, because the per-consumer block runs in a child scope
        foreach ($c in @(Get-CimInstance -Namespace 'root/subscription' -ClassName __EventConsumer)) {
            & $try ('WMI consumer ' + [string]$c.Name) {
                $cmd = $null
                foreach ($p in 'CommandLineTemplate', 'ScriptText', 'ExecutablePath') { if (@(Get-AutPropertyNames $c) -contains $p -and $c.$p) { $cmd = [string]$c.$p; break } }
                $it = New-AutPersistItem -Location ('WMI consumer ' + $c.CimClass.CimClassName) -Name ([string]$c.Name) -Command $cmd -Heuristics $h
                # Inbox ones ("SCM Event Log Consumer") are listed, not flagged.
                if ($defaults -notcontains [string]$c.Name) { $it.Flags = @($it.Flags) + 'WMI event consumer'; $nd.Count++ }
                [void]$items.Add($it)
            }
        }
        $nb = @(Get-CimInstance -Namespace 'root/subscription' -ClassName __FilterToConsumerBinding).Count
        if ($nb -gt 0) { [void]$items.Add([pscustomobject]@{ Location = 'WMI'; Name = '__FilterToConsumerBinding'; Command = ('' + $nb + ' binding(s)'); Target = $null; RunAs = $null; Flags = @($(if ($nd.Count -gt 0) { 'WMI bindings with non-default consumers' })) | Where-Object { $_ } }) }
    }

    # Browser extensions (current user's profiles).
    $ext = @(
        @{ B = 'Chrome'; P = (Join-Path $env:LOCALAPPDATA 'Google\Chrome\User Data') },
        @{ B = 'Edge'; P = (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\User Data') }
    )
    foreach ($e in $ext) {
        if (-not (Test-Path -LiteralPath $e.P)) { continue }
        & $try ($e.B + ' extensions') { foreach ($prof in @(Get-ChildItem -LiteralPath $e.P -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'Extensions') })) { foreach ($x in @(Get-ChildItem -LiteralPath (Join-Path $prof.FullName 'Extensions') -Directory)) { & $try ($e.B + ' extension ' + $x.Name) { [void]$items.Add([pscustomobject]@{ Location = ($e.B + ' ' + $prof.Name); Name = $x.Name; Command = $null; Target = $x.FullName; RunAs = $null; Flags = @() }) } } } }
    }
    $ff = Join-Path $env:APPDATA 'Mozilla\Firefox\Profiles'
    if (Test-Path -LiteralPath $ff) {
        & $try 'Firefox extensions' { foreach ($prof in @(Get-ChildItem -LiteralPath $ff -Directory)) { $j = Join-Path $prof.FullName 'extensions.json'; if (Test-Path -LiteralPath $j) { $d = [IO.File]::ReadAllText($j) | ConvertFrom-Json; foreach ($a in @($d.addons)) { [void]$items.Add([pscustomobject]@{ Location = ('Firefox ' + $prof.Name); Name = [string]$a.id; Command = $null; Target = $null; RunAs = $null; Flags = @() }) } } } }
    }

    return [pscustomobject]@{ Items = $items.ToArray(); Errors = $errs.ToArray() }
}

Export-ModuleMember -Function Get-AutPersistenceHeuristics, Get-AutUserHives, Test-AutFolderWritableByUsers, Test-AutUserWritablePath, Get-AutCommandFlags, New-AutPersistItem, Get-AutRegistryValues, Get-AutPersistence
