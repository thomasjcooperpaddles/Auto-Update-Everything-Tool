# Bugs found in the 2026-12-08 read-through of every file (comment + bug-check pass).
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Core\Watchdog.psm1') -Force -DisableNameChecking

Invoke-AutTest 'Watchdog command line survives a stick-root tool folder (F:\) and paths with spaces' {
    # Builds the real command line, then lets a real child process parse it back.
    $echo = Join-Path $global:AutTestTemp 'echoargs-wd.ps1'
    [IO.File]::WriteAllText($echo, "param([string]`$RunFolder, [string]`$ToolRoot, [int]`$ToolPid, [int]`$PollSec)`r`n'RF=' + `$RunFolder; 'TR=' + `$ToolRoot; 'PID=' + `$ToolPid; 'POLL=' + `$PollSec`r`n", [Text.Encoding]::ASCII)
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    foreach ($case in @(@('F:\', 'F:\logs\RUN 1'), @('C:\My Stick\AutoUpdateTool', 'C:\My Stick\AutoUpdateTool\logs\HOST_20261208-010101'))) {
        $cmd = Get-AutWatchdogCommandLine -PowerShell $ps -Script $echo -RunFolder $case[1] -ToolRoot $case[0] -ToolPid 1234 -PollSec 30
        $argPart = $cmd.Substring((ConvertTo-AutArgvQuoted -Argument $ps).Length).Trim()
        # Run the exact argument string the watchdog gets.
        $psi = New-Object Diagnostics.ProcessStartInfo; $psi.FileName = $ps; $psi.Arguments = $argPart; $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.CreateNoWindow = $true
        $p = [Diagnostics.Process]::Start($psi); $out = $p.StandardOutput.ReadToEnd(); $p.WaitForExit()
        Assert-True ($out -match [regex]::Escape('TR=' + $case[0])) ('ToolRoot came back wrong: ' + $out)
        Assert-True ($out -match [regex]::Escape('RF=' + $case[1])) ('RunFolder came back wrong: ' + $out)
        Assert-True ($out -match 'PID=1234' -and $out -match 'POLL=30') ('numbers: ' + $out)
    }
}

Invoke-AutTest 'No script wraps a ConvertFrom-Json pipeline in @() and loops it (5.1 gives the whole array as ONE item)' {
    # watchdog.ps1 did this with runonly.json: after a crash it "restored" one odd item
    # and put none of the run-only settings back. Reading a property off the result
    # (.entries) is fine; unrolling with ForEach-Object { $_ } is fine.
    $j = '[{"kind":"A"},{"kind":"B"}]'
    $n = 0; foreach ($s in @($j | ConvertFrom-Json)) { $n++ }
    Assert-Equal 1 $n 'the trap is real on this PowerShell'
    $bad = New-Object System.Collections.ArrayList
    foreach ($f in @(Get-ChildItem -LiteralPath $global:AutTestRoot -Recurse -File -Include '*.ps1', '*.psm1' | Where-Object { $_.FullName -notmatch '\\tests\\' })) {
        $i = 0
        foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
            $i++
            if ($line -match '@\(.*\|\s*ConvertFrom-Json\s*\)(?!\s*\.)' -and $line -notmatch '^\s*#') { [void]$bad.Add($f.Name + ':' + $i) }
        }
    }
    Assert-Equal 0 $bad.Count ('@(... | ConvertFrom-Json) without unrolling: ' + ($bad -join ', '))
}

Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Norton.psm1') -Force -DisableNameChecking
Invoke-AutTest 'Norton uninstall arguments keep quoted paths whole and survive %ProgramFiles% strings' {
    # The old code split on spaces and cut at the expanded exe length.
    $a = @(Get-AutUninstallArguments -CommandLine '"C:\Program Files\Norton\InstStub.exe" /X /ARP /LOG "C:\My Logs\n.log"')
    Assert-Equal 4 $a.Count ('quoted: ' + ($a -join '|'))
    Assert-Equal 'C:\My Logs\n.log' $a[3] 'quoted path with a space is one argument'
    $b = @(Get-AutUninstallArguments -CommandLine '%ProgramFiles%\Norton\InstStub.exe /X /ARP')
    Assert-Equal '/X|/ARP' ($b -join '|') 'env-var path'
    $c = @(Get-AutUninstallArguments -CommandLine 'MsiExec.exe /X{0C55C096-0F1D-4F28-AAA2-85EF591126E7}')
    Assert-Equal '/X{0C55C096-0F1D-4F28-AAA2-85EF591126E7}' ($c -join '|') 'msiexec'
    Assert-Equal 0 @(Get-AutUninstallArguments -CommandLine '"C:\x\un.exe"').Count 'no arguments'
}

Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Signatures.psm1') -Force -DisableNameChecking
Invoke-AutTest 'sigcheck CSV: Verified column is found with or without quoted fields' {
    $q = "`"Path`"`t`"Verified`"`t`"Date`"`r`n`"c:\x\a.exe`"`t`"Signed`"`t`"1:00 2026-01-01`""
    Assert-Equal 'Signed' (ConvertFrom-AutSigcheckCsv -Text $q) 'quoted fields'
    Assert-Equal 'Unsigned' (ConvertFrom-AutSigcheckCsv -Text "Path`tVerified`r`nc:\x\a.exe`tUnsigned") 'plain fields'
    Assert-True ($null -eq (ConvertFrom-AutSigcheckCsv -Text 'nothing useful')) 'one line'
}

Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Winget.psm1') -Force -DisableNameChecking
Invoke-AutTest 'winget E_ABORT retry that cannot start gives a failed result, never a throw' {
    # Fake winget: answers 0x80004004 (E_ABORT, App Installer being replaced), then renames
    # itself away so the retry can't start - before the fix that retry threw.
    $d = Join-Path $global:AutTestTemp ('fakewg_' + [guid]::NewGuid().ToString('N').Substring(0, 6))
    New-Item -ItemType Directory -Path $d | Out-Null
    $f = Join-Path $d 'wg.cmd'
    [IO.File]::WriteAllText($f, "@(goto) 2>nul & ren `"%~f0`" gone.cmd & exit /b -2147467260`r`n", [Text.Encoding]::ASCII)
    $threw = $false; $r = $null
    try { $r = Invoke-AutWingetCall -WingetPath $f -ArgumentList @('list') -Name 'winget-eabort-test' -TimeoutSec 30 -ArtifactDir $d -RetryPauseSec 0 } catch { $threw = $true; $msg = $_.Exception.Message }
    Assert-True (-not $threw) ('must not throw: ' + $(if ($threw) { $msg } else { '' }))
    Assert-True $r.Retried 'retried once'
    Assert-Equal '0x80070780' $r.ExitCodeHex 'the retry is a start failure'
    Assert-True ($r.RetryNote -match 'E_ABORT') $r.RetryNote
}

Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Snapshot.psm1') -Force -DisableNameChecking
Invoke-AutTest 'DNS undo that fails throws instead of reporting "reverted"' {
    # An interface index that doesn't exist: nothing can change, the reset just fails.
    # Before the fix that failure was a quiet warning and the undo said "reset to DHCP".
    $threw = $false
    try { $null = Restore-AutDns -Context @{ Mode = 'Auto' } -Entries @([pscustomobject]@{ InterfaceIndex = 2147480000; Mode = 'DHCP'; Servers = @() }) } catch { $threw = $true }
    Assert-True $threw 'a failed DNS undo must throw so the caller logs REVERT FAILED'
}

Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Repair.psm1') -Force -DisableNameChecking
Invoke-AutTest 'Repair undo steps throw on a failed write instead of reporting success (stub cmdlets: nothing real is touched)' {
    # Stubs live inside the Repair module's own scope, so they shadow the real cmdlets
    # for it alone - no service or registry value is touched even when run elevated -
    # and re-importing the module afterwards throws them away.
    $m = Get-Module -Name Repair
    & $m {
        $script:AutStubStarts = 0
        function script:Stop-Service { [CmdletBinding()] param([Parameter(ValueFromRemainingArguments = $true)]$Rest) Write-Error 'access denied (test stub)' }
        function script:Start-Service { [CmdletBinding()] param([Parameter(ValueFromRemainingArguments = $true)]$Rest) $script:AutStubStarts++ }
        function script:Set-ItemProperty { [CmdletBinding()] param([Parameter(ValueFromRemainingArguments = $true)]$Rest) Write-Error 'access denied (test stub)' }
    }
    try {
        $t1 = $false; try { Restore-AutWuReset -Context @{ Mode = 'Auto' } -Data ([ordered]@{ suffix = '.aut-test'; renamed = @() }) } catch { $t1 = $true }
        Assert-True $t1 'WU reset undo must throw when a service will not stop'
        Assert-Equal 3 (& $m { $script:AutStubStarts }) 'the three services are started again anyway'
        $t2 = $false; try { Set-AutPhaseLimits -MaxPos 5 -MaxNeg 5 } catch { $t2 = $true }
        Assert-True $t2 'putting the clock-correction limit back must throw when the write fails'
    } finally {
        Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Repair.psm1') -Force -DisableNameChecking
    }
}
