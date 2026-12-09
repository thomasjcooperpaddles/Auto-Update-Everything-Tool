# S00.psm1 - launch guard (runs in the elevated copy). USB only unless dev mode, one
# copy at a time, machine key + state folder on the stick, enough free space on the
# stick for snapshots. Any failed gate sets Context.Refused. Touches only the stick
# and run.lock (S15 removes it and releases the mutex).

Set-StrictMode -Version 2.0

function Set-AutRefused {
    param([hashtable]$Context, [string]$Reason, [string]$Target)
    $Context.Refused = $true
    $Context.RefuseReason = $Reason
    Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'skipped' -Target $Target -Message ('refused: ' + $Reason) | Out-Null
}

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'

    # Record the elevated working folder and execution policies (handy when a launch
    # misbehaves on someone's PC).
    $pol = @(Get-ExecutionPolicy -List | ForEach-Object { [ordered]@{ scope = [string]$_.Scope; policy = [string]$_.ExecutionPolicy } })
    Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'info' -Target 'process' -Method 'Get-ExecutionPolicy -List; $PWD' -After ([ordered]@{ pwd = [string]$PWD; current_directory = [Environment]::CurrentDirectory; execution_policy = $pol; ps_version = $PSVersionTable.PSVersion.ToString() }) -Message 'elevated process started' | Out-Null

    # Dev mode = both keys, and it shouts about it every run.
    $dm = $Context.DevModeInfo
    if ($dm.Enabled) {
        Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'info' -Target 'dev\DEV_MODE' -After ([ordered]@{ file = $dm.FilePresent; switch = $dm.SwitchGiven }) -Message 'WARNING: dev mode is ON - the USB-only rule is bypassed. Never use on a release stick.' | Out-Null
    } elseif ($dm.SwitchGiven -and -not $dm.FilePresent) {
        Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'info' -Target 'dev\DEV_MODE' -Message '-DevMode was given but dev\DEV_MODE is absent: dev mode stays OFF.' | Out-Null
    }

    # USB only.
    $usb = Test-AutRunningFromUsb -Path $Context.ToolRoot
    Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'found' -Target ($usb.DriveLetter + ':') -Method 'Get-Partition -DriveLetter | Get-Disk' -After ([ordered]@{ is_usb = $usb.IsUsb; bus_type = $usb.BusType; is_boot = $usb.IsBoot; is_system = $usb.IsSystem; friendly_name = $usb.FriendlyName }) -Message $usb.Reason | Out-Null
    if (-not $usb.IsUsb) {
        if ($dm.Enabled) {
            Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'info' -Target ($usb.DriveLetter + ':') -Message 'not on USB, allowed only because dev mode is ON' | Out-Null
        } else {
            Set-AutRefused -Context $Context -Reason ('not on USB (' + $usb.Reason + ')') -Target ($usb.DriveLetter + ':')
            return
        }
    }

    # One copy at a time: mutex + a lock file with our PID.
    $inst = Enter-AutSingleInstance -Name 'Global\AutoUpdateTool'
    if (-not $inst.Owned) {
        Set-AutRefused -Context $Context -Reason 'already running (Global\AutoUpdateTool is held by another instance)' -Target 'Global\AutoUpdateTool'
        return
    }
    $Context.Instance = $inst
    if ($inst.Abandoned) {
        Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'info' -Target 'Global\AutoUpdateTool' -Message 'previous run ended without releasing the mutex (crash or kill); continuing' | Out-Null
    }
    $lock = Join-Path $Context.RunFolder 'run.lock'
    [IO.File]::WriteAllText($lock, ([string]$PID), (New-Object System.Text.UTF8Encoding($false)))
    $Context.LockFile = $lock
    Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'touched' -Target $lock -After ([string]$PID) -Revert 'deleted at S15' -Message 'single-instance lock taken' | Out-Null

    # Machine key + its state folder on the stick.
    $id = Get-AutMachineKey
    $sd = Get-AutMachineStateDir -ToolRoot $Context.ToolRoot -Identity $id
    $Context.Identity = $id
    $Context.StateDir = $sd.Path
    Write-AutEvent -Stage 'S00' -Module 'State' -Kind 'found' -Target $sd.Key -Method 'Win32_BIOS / Win32_ComputerSystemProduct' -After ([ordered]@{ source = $id.Source; manufacturer = $id.Manufacturer; model = $id.Model; state_dir = $sd.Path; created = $sd.Created }) -Message ('machine key from ' + $id.Source) | Out-Null
    if ($sd.Collision) {
        Write-AutEvent -Stage 'S00' -Module 'State' -Kind 'error' -Target $id.Key -Message ('machine key collision: a different machine already uses ' + $id.Key + '; using ' + $sd.Key) | Out-Null
    }
    if (Test-Path -LiteralPath (Join-Path $sd.Path 'resume.json')) {
        # The orchestrator already read resume.json and skipped what was done.
        Write-AutEvent -Stage 'S00' -Module 'State' -Kind 'info' -Target 'resume.json' -Message 'resume.json present: the orchestrator decides from it whether this run resumes (stages done before the restart are skipped) or starts fresh' | Out-Null
    }

    # Free space on the stick for snapshots - only matters for a write run. In dev mode
    # the tool can sit on a path with no drive letter (UNC), where Get-Volume would blow up.
    if ([string]::IsNullOrEmpty($usb.DriveLetter)) {
        Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'info' -Target $Context.ToolRoot -Message 'tool path has no drive letter: free-space check skipped' | Out-Null
        if ($Context.Mode -eq 'Auto') {
            Set-AutRefused -Context $Context -Reason 'tool path has no drive letter, so snapshot space cannot be checked' -Target $Context.ToolRoot
        }
        return
    }
    $vol = Get-Volume -DriveLetter $usb.DriveLetter
    $freeGb = [math]::Round($vol.SizeRemaining / 1GB, 2)
    $minGb = [double]$Context.Config.free_space_min_gb.stick
    Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'found' -Target ($usb.DriveLetter + ':') -Method 'Get-Volume' -After ([ordered]@{ free_gb = $freeGb; min_gb = $minGb; file_system = [string]$vol.FileSystem }) -Message 'tool drive free space' | Out-Null
    if ($freeGb -lt $minGb) {
        if ($Context.Mode -eq 'Auto') {
            Set-AutRefused -Context $Context -Reason ('tool drive has ' + $freeGb + ' GB free, needs ' + $minGb + ' GB for snapshots') -Target ($usb.DriveLetter + ':')
            return
        }
        Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'info' -Target ($usb.DriveLetter + ':') -Message 'below the snapshot free-space minimum; fine for an audit run' | Out-Null
    }
}

Export-ModuleMember -Function Invoke-Stage
