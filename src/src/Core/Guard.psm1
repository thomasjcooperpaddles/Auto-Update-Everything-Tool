# Guard.psm1 - launch guards: admin rights, USB stick only, dev mode, one copy at a
# time, and the one check every write goes through (Assert-AutWriteAllowed).
# Notes from testing:
#   - admin test is by SID S-1-5-32-544 so it works in any language
#   - USB = MSFT_Disk BusType USB and not boot/system; "removable" isn't trusted,
#     firmware reports whatever it likes there
#   - the elevated copy starts in System32, so everything uses absolute paths

Set-StrictMode -Version 2.0

function Test-AutElevated {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
}

function Find-AutWin32Exception {
    # Digs through InnerException until it finds a Win32Exception.
    param($Exception)
    $e = $Exception
    while ($null -ne $e) {
        if ($e -is [System.ComponentModel.Win32Exception]) { return $e }
        $e = $e.InnerException
    }
    return $null
}

function Invoke-AutSelfElevate {
    # Starts an elevated copy of the tool and waits for it.
    # -> { Outcome = Elevated|Declined|Failed; ExitCode; ErrorType; NativeErrorCode; Message }.
    # $Starter is a test seam: on the G16 UAC never prompts, so a "declined" prompt
    # can only be tested with a fake starter.
    param(
        [Parameter(Mandatory = $true)][string]$ScriptPath,
        [AllowEmptyString()][string]$ArgumentString = '',
        [scriptblock]$Starter = $null
    )
    $ErrorActionPreference = 'Stop'
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $quotedScript = ConvertTo-AutArgvQuoted -Argument $ScriptPath
    $all = '-NoProfile -ExecutionPolicy Bypass -File ' + $quotedScript
    if (-not [string]::IsNullOrEmpty($ArgumentString)) { $all = $all + ' ' + $ArgumentString }
    if ($null -eq $Starter) { $Starter = { param($exe, $argString) Start-Process -FilePath $exe -ArgumentList $argString -Verb RunAs -Wait -PassThru } }
    try {
        $p = & $Starter $ps $all
        # Start-Process can hand back no exit code. Never pass that on as 0 (success).
        if ($null -eq $p -or $null -eq $p.ExitCode) {
            return [pscustomobject]@{ Outcome = 'Failed'; ExitCode = $null; ErrorType = $null; NativeErrorCode = $null; Message = 'elevated child finished but its exit code could not be read' }
        }
        return [pscustomobject]@{ Outcome = 'Elevated'; ExitCode = [int]$p.ExitCode; ErrorType = $null; NativeErrorCode = $null; Message = $null }
    } catch {
        $w = Find-AutWin32Exception -Exception $_.Exception
        $type = $_.Exception.GetType().FullName
        # 5.1's Start-Process throws an InvalidOperationException WITHOUT the
        # Win32Exception inside, only its message - so match Windows' own text for
        # error 1223 too (same source, so it's right in any language).
        $cancelText = (New-Object System.ComponentModel.Win32Exception(1223)).Message
        $declined = ($null -ne $w -and $w.NativeErrorCode -eq 1223) -or $_.Exception.Message.Contains($cancelText)
        if ($declined) {
            return [pscustomobject]@{ Outcome = 'Declined'; ExitCode = $null; ErrorType = $type; NativeErrorCode = 1223; Message = $_.Exception.Message }
        }
        $native = $null
        if ($null -ne $w) { $native = $w.NativeErrorCode }
        return [pscustomobject]@{ Outcome = 'Failed'; ExitCode = $null; ErrorType = $type; NativeErrorCode = $native; Message = $_.Exception.Message }
    }
}

function Get-AutElevationExit {
    # Declined -> 2 (refused), Failed -> 4 (internal error), Elevated -> the child's code.
    param([Parameter(Mandatory = $true)]$Result)
    switch ([string]$Result.Outcome) {
        'Declined' { return 2 }
        'Elevated' { if ($null -ne $Result.ExitCode) { return [int]$Result.ExitCode } else { return 4 } }
        default    { return 4 }
    }
}

function Get-AutUacPolicy {
    # Will an admin see a UAC prompt? ConsentPromptBehaviorAdmin 0 = no prompt,
    # 5 = the default; EnableLUA 0 = UAC off altogether.
    param([hashtable]$Values = $null)
    if ($null -eq $Values) {
        $Values = @{}
        try {
            $v = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -ErrorAction Stop
            foreach ($n in 'EnableLUA', 'ConsentPromptBehaviorAdmin', 'PromptOnSecureDesktop') {
                if (@(Get-AutPropertyNames $v) -contains $n) { $Values[$n] = [int]$v.$n }
            }
        } catch { return [pscustomobject]@{ Ok = $false; Prompts = $null; Silent = $null; Values = $Values; Reason = ('UAC policy unreadable: ' + $_.Exception.Message) } }
    }
    $lua = $(if ($Values.ContainsKey('EnableLUA')) { $Values['EnableLUA'] } else { 1 })
    $cpba = $(if ($Values.ContainsKey('ConsentPromptBehaviorAdmin')) { $Values['ConsentPromptBehaviorAdmin'] } else { 5 })
    if ($lua -eq 0) { return [pscustomobject]@{ Ok = $true; Prompts = $false; Silent = $true; Values = $Values; Reason = 'UAC is off (EnableLUA=0): no prompt, every admin process runs elevated' } }
    if ($cpba -eq 0) { return [pscustomobject]@{ Ok = $true; Prompts = $false; Silent = $true; Values = $Values; Reason = 'UAC elevates administrators without prompting (ConsentPromptBehaviorAdmin=0)' } }
    return [pscustomobject]@{ Ok = $true; Prompts = $true; Silent = $false; Values = $Values; Reason = ('UAC prompts administrators (ConsentPromptBehaviorAdmin=' + $cpba + ')') }
}

function Test-AutRunningFromUsb {
    # Returns { IsUsb; DriveLetter; BusType; IsBoot; IsSystem; FriendlyName; Reason }.
    param([Parameter(Mandatory = $true)][string]$Path)
    $ErrorActionPreference = 'Stop'
    $result = [ordered]@{ IsUsb = $false; DriveLetter = $null; BusType = $null; IsBoot = $null; IsSystem = $null; FriendlyName = $null; Reason = $null }
    if ($Path.StartsWith('\\')) {
        $result.Reason = 'path is a UNC/network path'
        return [pscustomobject]$result
    }
    $qual = Split-Path -Path $Path -Qualifier
    $letter = $qual.TrimEnd(':')
    $result.DriveLetter = $letter
    try {
        $disk = Get-Partition -DriveLetter $letter | Get-Disk
    } catch {
        $result.Reason = ('could not map drive ' + $letter + ': to a disk: ' + $_.Exception.Message)
        return [pscustomobject]$result
    }
    $result.BusType = [string]$disk.BusType
    $result.IsBoot = [bool]$disk.IsBoot
    $result.IsSystem = [bool]$disk.IsSystem
    $result.FriendlyName = [string]$disk.FriendlyName
    if ($result.BusType -ne 'USB') {
        $result.Reason = ('drive ' + $letter + ': is on bus ' + $result.BusType + ', not USB')
    } elseif ($result.IsBoot -or $result.IsSystem) {
        $result.Reason = ('drive ' + $letter + ': is a boot/system disk')
    } else {
        $result.IsUsb = $true
        $result.Reason = 'USB, not boot/system'
    }
    return [pscustomobject]$result
}

function Test-AutDevMode {
    # Dev mode needs BOTH the dev\DEV_MODE file and the -DevMode switch.
    param([Parameter(Mandatory = $true)][string]$ToolRoot, [bool]$SwitchGiven)
    $file = Test-Path -LiteralPath (Join-Path $ToolRoot 'dev\DEV_MODE')
    return [pscustomobject]@{ Enabled = ($file -and $SwitchGiven); FilePresent = $file; SwitchGiven = $SwitchGiven }
}

function Enter-AutSingleInstance {
    # -> { Owned; Abandoned; Mutex }. Owned false = another copy is running, so don't
    # call Exit-AutSingleInstance.
    param([string]$Name = 'Global\AutoUpdateTool')
    $ErrorActionPreference = 'Stop'
    $created = $false
    $m = New-Object System.Threading.Mutex($false, $Name, [ref]$created)
    $owned = $false
    $abandoned = $false
    try {
        $owned = $m.WaitOne(0)
    } catch [System.Threading.AbandonedMutexException] {
        # The last run crashed or got killed while holding it. Fine, it's ours now.
        $owned = $true
        $abandoned = $true
    }
    if (-not $owned) { $m.Dispose(); $m = $null }
    return [pscustomobject]@{ Owned = $owned; Abandoned = $abandoned; Mutex = $m }
}

function Exit-AutSingleInstance {
    param($Instance)
    if ($null -ne $Instance -and $Instance.Owned -and $null -ne $Instance.Mutex) {
        try { $Instance.Mutex.ReleaseMutex() } catch { Write-Warning ('ReleaseMutex failed: ' + $_.Exception.Message) }
        $Instance.Mutex.Dispose()
    }
}

function Assert-AutWriteAllowed {
    # THE audit-mode check. Every function that changes anything calls this first.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [string]$What = 'a change')
    if ($Context.Mode -ne 'Auto') {
        throw ('WRITE-BLOCKED: ' + $What + ' refused, run mode is ' + $Context.Mode + '.')
    }
}

Export-ModuleMember -Function Test-AutElevated, Invoke-AutSelfElevate, Test-AutRunningFromUsb, Test-AutDevMode, Enter-AutSingleInstance, Exit-AutSingleInstance, Assert-AutWriteAllowed, Find-AutWin32Exception, Get-AutElevationExit, Get-AutUacPolicy
