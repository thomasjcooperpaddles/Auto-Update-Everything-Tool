# Guard.psm1 tests (read-only; unelevated).
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

Invoke-AutTest 'Guard: dev mode needs BOTH the file and the switch' {
    $root = Join-Path $global:AutTestTemp ('dm_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $root 'dev') | Out-Null
    Assert-True (-not (Test-AutDevMode -ToolRoot $root -SwitchGiven $true).Enabled) 'switch only'
    [IO.File]::WriteAllText((Join-Path $root 'dev\DEV_MODE'), 'x')
    Assert-True (-not (Test-AutDevMode -ToolRoot $root -SwitchGiven $false).Enabled) 'file only'
    Assert-True ((Test-AutDevMode -ToolRoot $root -SwitchGiven $true).Enabled) 'both'
}
Invoke-AutTest 'Guard: system drive is refused as not-USB / boot' {
    $u = Test-AutRunningFromUsb -Path ($env:SystemDrive + '\')
    Assert-True (-not $u.IsUsb) ('reason: ' + $u.Reason)
    Assert-True ($u.BusType -ne $null) 'BusType not read'
}
Invoke-AutTest 'Guard: UNC path is refused' {
    $u = Test-AutRunningFromUsb -Path '\\server\share\AutoUpdateTool'
    Assert-True (-not $u.IsUsb) 'UNC accepted'
}
Invoke-AutTest 'Guard: Test-AutElevated returns a boolean' {
    Assert-True ((Test-AutElevated) -is [bool]) 'not bool'
}
Invoke-AutTest 'Guard: Win32Exception 1223 is found inside a wrapped exception' {
    $inner = New-Object System.ComponentModel.Win32Exception(1223)
    $outer = New-Object System.InvalidOperationException('wrapped', $inner)
    $w = Find-AutWin32Exception -Exception $outer
    Assert-Equal 1223 $w.NativeErrorCode
}
Invoke-AutTest 'Guard: second instance cannot take a held mutex' {
    $name = 'Global\AutoUpdateTool-Test-' + [guid]::NewGuid().ToString('N')
    $mine = Enter-AutSingleInstance -Name $name
    try {
        Assert-True $mine.Owned 'first did not own'
        $code = '$c=$false; $m=New-Object System.Threading.Mutex($false,''' + $name + ''',[ref]$c); if ($m.WaitOne(0)) { exit 10 } else { exit 20 }'
        $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', $code) -Name 'mutex' -TimeoutSec 60
        Assert-Equal 20 $r.ExitCode ('other process got the mutex; stderr: ' + $r.StdErr)
    } finally {
        Exit-AutSingleInstance -Instance $mine
    }
}
Invoke-AutTest 'Guard: abandoned mutex (killed owner) is taken and flagged' {
    $name = 'Global\AutoUpdateTool-Test-' + [guid]::NewGuid().ToString('N')
    # Keep a handle open so the kernel object survives the owner's death
    # (a named mutex is destroyed when its last handle closes).
    $keep = New-Object System.Threading.Mutex($false, $name)
    try {
        $code = '$c=$false; $m=New-Object System.Threading.Mutex($false,''' + $name + ''',[ref]$c); [void]$m.WaitOne(0); [Environment]::Exit(0)'
        Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', $code) -Name 'abandon' -TimeoutSec 60 | Out-Null
        $i = Enter-AutSingleInstance -Name $name
        try {
            Assert-True $i.Owned 'not owned'
            Assert-True $i.Abandoned 'abandonment not flagged'
        } finally { Exit-AutSingleInstance -Instance $i }
    } finally { $keep.Dispose() }
}
# A0.3 without a UAC prompt: the starter is simulated (no process is started,
# nothing is elevated). Shapes match what Start-Process did on the G16.
$cancelText = (New-Object System.ComponentModel.Win32Exception(1223)).Message
Invoke-AutTest 'Guard A0.3: declined prompt (5.1 shape: message only, no inner) -> Declined -> exit 2' {
    $s = { param($exe, $a) throw (New-Object System.InvalidOperationException(('This command cannot be run due to the error: ' + $cancelText))) }
    $r = Invoke-AutSelfElevate -ScriptPath 'C:\x\AutoUpdate.ps1' -ArgumentString '-Audit' -Starter $s
    Assert-Equal 'Declined' $r.Outcome; Assert-Equal 1223 $r.NativeErrorCode
    Assert-Equal 2 (Get-AutElevationExit -Result $r)
}
Invoke-AutTest 'Guard A0.3: declined prompt (wrapped Win32Exception 1223) -> Declined' {
    $s = { param($exe, $a) throw (New-Object System.InvalidOperationException('wrapped', (New-Object System.ComponentModel.Win32Exception(1223)))) }
    Assert-Equal 'Declined' (Invoke-AutSelfElevate -ScriptPath 'C:\x\a.ps1' -Starter $s).Outcome
}
Invoke-AutTest 'Guard A0.3: another start error -> Failed -> exit 4, never Declined' {
    $s = { param($exe, $a) throw (New-Object System.InvalidOperationException('wrapped', (New-Object System.ComponentModel.Win32Exception(2)))) }
    $r = Invoke-AutSelfElevate -ScriptPath 'C:\x\a.ps1' -Starter $s
    Assert-Equal 'Failed' $r.Outcome; Assert-Equal 2 $r.NativeErrorCode
    Assert-Equal 4 (Get-AutElevationExit -Result $r)
}
Invoke-AutTest 'Guard: child exit code relayed; an empty exit code is Failed (4), never 0' {
    $ok = Invoke-AutSelfElevate -ScriptPath 'C:\x\a.ps1' -Starter { param($exe, $a) [pscustomobject]@{ ExitCode = 5 } }
    Assert-Equal 'Elevated' $ok.Outcome; Assert-Equal 5 (Get-AutElevationExit -Result $ok)
    $none = Invoke-AutSelfElevate -ScriptPath 'C:\x\a.ps1' -Starter { param($exe, $a) [pscustomobject]@{ ExitCode = $null } }
    Assert-Equal 'Failed' $none.Outcome; Assert-Equal 4 (Get-AutElevationExit -Result $none)
}
Invoke-AutTest 'Guard: starter receives powershell.exe and the quoted -File argument' {
    $script:seen = $null
    Invoke-AutSelfElevate -ScriptPath 'C:\a b\AutoUpdate.ps1' -ArgumentString '-Audit' -Starter { param($exe, $a) $script:seen = @($exe, $a); [pscustomobject]@{ ExitCode = 0 } } | Out-Null
    Assert-True ($script:seen[0] -like '*\System32\WindowsPowerShell\v1.0\powershell.exe') ('exe: ' + $script:seen[0])
    Assert-Equal '-NoProfile -ExecutionPolicy Bypass -File "C:\a b\AutoUpdate.ps1" -Audit' $script:seen[1]
}
Invoke-AutTest 'Guard: UAC policy - silent elevation and UAC off are flagged; default prompts' {
    Assert-True (Get-AutUacPolicy -Values @{ EnableLUA = 1; ConsentPromptBehaviorAdmin = 0 }).Silent 'cpba 0'
    Assert-True (Get-AutUacPolicy -Values @{ EnableLUA = 0; ConsentPromptBehaviorAdmin = 5 }).Silent 'lua 0'
    $d = Get-AutUacPolicy -Values @{ EnableLUA = 1; ConsentPromptBehaviorAdmin = 5 }
    Assert-True ($d.Prompts -and -not $d.Silent) 'default'
    Assert-True (Get-AutUacPolicy -Values @{}).Prompts 'absent values = Windows defaults'
}
Invoke-AutTest 'Guard: UAC policy live read (read-only)' {
    $u = Get-AutUacPolicy
    Assert-True $u.Ok $u.Reason
    Assert-True ($u.Silent -is [bool]) 'Silent not bool'
}
Invoke-AutTest 'Guard: Assert-AutWriteAllowed blocks Audit, allows Auto' {
    Assert-Throws { Assert-AutWriteAllowed -Context @{ Mode = 'Audit' } -What 'test' } -Like 'WRITE-BLOCKED*'
    Assert-AutWriteAllowed -Context @{ Mode = 'Auto' } -What 'test'
}
