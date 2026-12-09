# Fixes built from the 2026-12-06 research of the recurring problems
# (docs\research_2026-12-06_recurring, R01-R12). Pure logic, live child
# processes in the test temp folder, and source checks; nothing is changed
# outside the temp folder.
foreach ($fm in 'StoreApps', 'Winget') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }
$psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'

# --- R06: Windows-delivered new programs --------------------------------------------------------
Invoke-AutTest 'R06: Copilot / Microsoft 365 Copilot are Windows-delivered; other new programs are not' {
    Assert-True ([bool](Get-AutWindowsDeliveredReason -Name 'Copilot')) 'Copilot'
    Assert-True ([bool](Get-AutWindowsDeliveredReason -Name 'Microsoft Copilot')) 'Microsoft Copilot'
    Assert-True ([bool](Get-AutWindowsDeliveredReason -Name 'Microsoft 365 Copilot')) 'Microsoft 365 Copilot'
    Assert-True ($null -eq (Get-AutWindowsDeliveredReason -Name 'Notepad++ (64-bit x64)')) 'unrelated program'
    Assert-True ($null -eq (Get-AutWindowsDeliveredReason -Name 'Copilot Helper Toolbar')) 'a name that only contains Copilot'
    Assert-True ($null -eq (Get-AutWindowsDeliveredReason -Name '')) 'empty name'
}
Invoke-AutTest 'R06: a program the Store queue listed this run is Windows-delivered' {
    $fams = @('Clipchamp.Clipchamp_yxz26nhyzhsrt', 'Microsoft.WindowsCalculator_8wekyb3d8bbwe')
    Assert-True ((Get-AutWindowsDeliveredReason -Name 'Clipchamp' -StoreFamilies $fams) -match 'Clipchamp\.Clipchamp_yxz26nhyzhsrt') 'last segment'
    Assert-True ([bool](Get-AutWindowsDeliveredReason -Name 'Microsoft WindowsCalculator' -StoreFamilies $fams)) 'publisher + name'
    Assert-True ($null -eq (Get-AutWindowsDeliveredReason -Name 'VLC media player' -StoreFamilies $fams)) 'not in the queue'
}
Invoke-AutTest 'R06: S10 reports Windows-delivered new programs as info, others still failed; Store wait keeps the queue families' {
    $s10 = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S10.psm1'))
    Assert-True ($s10 -match 'Get-AutWindowsDeliveredReason -Name \$n -StoreFamilies \$fams') 'S10 uses the classifier'
    Assert-True ($s10 -match "StoreQueueFamilies'\] = @\(\`$st\.QueueFamilies\)") 'S10 keeps the families'
    Assert-True ($s10 -match "-Kind 'failed' -Target \`$n -Message \('new program appeared") 'unexplained programs stay failed'
    $w = Wait-AutStoreUpdate -State ([pscustomobject]@{ Ok = $false; ReturnValue = $null; Policy = $null; Before = @(); Q0 = $null; PreActive = 0; Sw = $null; Error = 'test' })
    Assert-Equal 0 @($w.QueueFamilies).Count
}

# --- R05: download no-progress limit ------------------------------------------------------------
$bar = ([string][char]0x2588) * 27 + ([string][char]0x2592) * 3
Invoke-AutTest 'R05: a download progress bar line is recognised; other output is not' {
    Assert-True (Test-AutDownloadProgressLine -Line ('  ' + $bar + '   285 MB /  308 MB')) 'winget bar'
    Assert-True (Test-AutDownloadProgressLine -Line '1.5 GB / 2 GB') 'GB with decimals'
    Assert-True (Test-AutDownloadProgressLine -Line '  512 KB / 1024 KB  ') 'KB, trailing blanks'
    Assert-True (-not (Test-AutDownloadProgressLine -Line 'Starting package install...')) 'install phase'
    Assert-True (-not (Test-AutDownloadProgressLine -Line 'Successfully verified installer hash')) 'hash line'
    Assert-True (-not (Test-AutDownloadProgressLine -Line '')) 'empty'
}
Invoke-AutTest 'R05: last output line follows carriage-return redraws' {
    Assert-Equal '308 MB /  308 MB' (Get-AutLastOutputLine -Text ("Downloading x`r`n  1 MB / 308 MB`r  2 MB / 308 MB`r308 MB /  308 MB`r"))
    Assert-Equal 'Successfully installed' (Get-AutLastOutputLine -Text ("  308 MB / 308 MB`r`nStarting package install...`r`nSuccessfully installed`r`n`r`n"))
    Assert-Equal '' (Get-AutLastOutputLine -Text '')
}
Invoke-AutTest 'R05: a download that stops printing is killed at StallSec and marked Stalled' {
    $r = Invoke-AutTool -FilePath $psExe -ArgumentList @('-NoProfile', '-Command', "[Console]::Out.Write('Downloading x' + [char]10 + '  5 MB / 308 MB'); [Console]::Out.Flush(); Start-Sleep -Seconds 40") -Name 'stall-test' -TimeoutSec 120 -ArtifactDir $global:AutTestTemp -Encoding Utf8 -StallSec 3
    Assert-True $r.Stalled 'Stalled'
    Assert-True $r.TimedOut 'killed'
    Assert-True ($r.DurationMs -lt 30000) ('took ' + $r.DurationMs + ' ms')
}
Invoke-AutTest 'R05: a quiet install phase (last line not a progress bar) is not cut by StallSec' {
    $r = Invoke-AutTool -FilePath $psExe -ArgumentList @('-NoProfile', '-Command', "[Console]::Out.Write('  308 MB / 308 MB' + [char]10 + 'Starting package install...' + [char]10); [Console]::Out.Flush(); Start-Sleep -Seconds 6; exit 0") -Name 'stall-test-install' -TimeoutSec 120 -ArtifactDir $global:AutTestTemp -Encoding Utf8 -StallSec 2
    Assert-True (-not $r.Stalled) 'not stalled'
    Assert-True (-not $r.TimedOut) 'not killed'
    Assert-Equal 0 $r.ExitCode
}
Invoke-AutTest 'R05: StallSec 0 (default) never kills a quiet download' {
    $r = Invoke-AutTool -FilePath $psExe -ArgumentList @('-NoProfile', '-Command', "[Console]::Out.Write('  5 MB / 308 MB'); [Console]::Out.Flush(); Start-Sleep -Seconds 4; exit 0") -Name 'stall-test-off' -TimeoutSec 120 -ArtifactDir $global:AutTestTemp -Encoding Utf8
    Assert-True (-not $r.Stalled) 'not stalled'
    Assert-Equal 0 $r.ExitCode
}
Invoke-AutTest 'R05: winget install / upgrade keep the progress bar and pass the stall limit; a stall gets a retry' {
    $b = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\BaselineApps.psm1'))
    $w = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\Winget.psm1'))
    Assert-True ($b -match "-Command 'install' -LogPath \`$wlog -ArtifactDir \`$ArtifactDir -KeepProgress") 'install keeps progress'
    Assert-True ($b -match '-not \$r\.TimedOut -or \$r\.Stalled') 'baseline retries a stalled download'
    Assert-True ($w -match "-Command 'upgrade' -LogPath \`$wlog -ArtifactDir \`$ArtifactDir -KeepProgress") 'upgrade keeps progress'
    Assert-True ($w -match '-StallSec \$StallSec -RetryStalled') 'upgrade retries a stalled download'
}

# --- R09: 0x80071130 wait + retry ---------------------------------------------------------------
Invoke-AutTest 'R09: only 0x80071130 is retryable' {
    Assert-True (Test-AutWingetRetryable -Result ([pscustomobject]@{ ExitCodeUInt32 = [uint32]2147946800 })) '0x80071130'
    Assert-True (-not (Test-AutWingetRetryable -Result ([pscustomobject]@{ ExitCodeUInt32 = [uint32]0 }))) '0'
    Assert-True (-not (Test-AutWingetRetryable -Result ([pscustomobject]@{ ExitCodeUInt32 = [uint32]2316632139 }))) '0x8A15004B'
}
Invoke-AutTest 'R09: a winget call that fails with 0x80071130 is run once more and the retry result is returned' {
    $d = Join-Path $global:AutTestTemp 'fakewinget'
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    $cmd = Join-Path $d 'winget.cmd'
    [IO.File]::WriteAllText($cmd, "@echo off`r`nif exist `"%~dp0flag`" (echo second & exit /b 0)`r`necho x> `"%~dp0flag`"`r`necho first`r`nexit /b -2147020496`r`n", [Text.Encoding]::ASCII)
    $r = Invoke-AutWingetCall -WingetPath $cmd -ArgumentList @('export') -Name 'fake-winget' -TimeoutSec 60 -ArtifactDir $global:AutTestTemp -RetryPauseSec 0
    Assert-True $r.Retried 'retried'
    Assert-Equal 0 $r.ExitCode
    Assert-True ($r.RetryNote -match '0x80071130') 'note names the code'
    Assert-True ($r.StdOut -match 'second') 'retry output'
}
Invoke-AutTest 'R09: a winget call that succeeds is not retried' {
    $d = Join-Path $global:AutTestTemp 'fakewinget2'
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    $cmd = Join-Path $d 'winget.cmd'
    [IO.File]::WriteAllText($cmd, "@echo off`r`necho ok`r`nexit /b 0`r`n", [Text.Encoding]::ASCII)
    $r = Invoke-AutWingetCall -WingetPath $cmd -ArgumentList @('list') -Name 'fake-winget-ok' -TimeoutSec 60 -ArtifactDir $global:AutTestTemp -RetryPauseSec 0
    Assert-True (-not $r.Retried) 'not retried'
    Assert-True ($null -eq $r.RetryNote) 'no note'
}
Invoke-AutTest 'R09: every winget call site goes through Invoke-AutWingetCall (except --help / --version probes)' {
    $hits = New-Object System.Collections.ArrayList
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $global:AutTestRoot 'src') -Recurse -File -Include '*.psm1')) {
        $i = 0
        foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
            $i++
            if ($line -match 'Invoke-AutTool -FilePath \$(WingetPath|wg)\b' -and $line -notmatch "'--help'|'--version'|function Invoke-AutWingetCall" -and $f.Name -ne 'Winget.psm1') { [void]$hits.Add($f.Name + ':' + $i) }
        }
    }
    $w = [IO.File]::ReadAllLines((Join-Path $global:AutTestRoot 'src\Modules\Winget.psm1'))
    $direct = @($w | Where-Object { $_ -match 'Invoke-AutTool -FilePath \$WingetPath' -and $_ -notmatch "'--help'" })
    Assert-Equal 0 $hits.Count ('direct winget calls: ' + (@($hits) -join ', '))
    Assert-Equal 4 $direct.Count 'Winget.psm1: only Invoke-AutWingetCall itself (first call, start-failure retry, 0x80071130 retry, stall retry)'
}

# --- R08: Defender scan outcome by Scan ID ------------------------------------------------------
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Defender.psm1') -Force -DisableNameChecking
$t0 = [datetime]::new(2026, 12, 6, 10, 0, 0, [DateTimeKind]::Utc)
$evOurs = [pscustomobject]@{ Id = 1000; TimeUtc = $t0.AddMinutes(1); ScanId = '{A}'; ParamIndex = '1'; TriggerIndex = '7'; Trigger = 'User'; StopReason = '' }
# The trap seen on a real PC: scheduled maintenance quick scans start (1000) and are skipped (1002) at once.
$evSchedStart = [pscustomobject]@{ Id = 1000; TimeUtc = $t0.AddMinutes(5); ScanId = '{S}'; ParamIndex = '1'; TriggerIndex = '55'; Trigger = 'Scheduled maintenance'; StopReason = '' }
$evSchedSkip = [pscustomobject]@{ Id = 1002; TimeUtc = $t0.AddMinutes(5); ScanId = '{S}'; ParamIndex = '1'; TriggerIndex = ''; Trigger = ''; StopReason = 'Scheduled scan was skipped because the last successful scan was within the last 7 days' }
Invoke-AutTest 'R08: finished / stopped / ended by a restart / still running are told apart by Scan ID' {
    $done = [pscustomobject]@{ Id = 1001; TimeUtc = $t0.AddMinutes(20); ScanId = '{A}'; ParamIndex = '1'; TriggerIndex = ''; Trigger = ''; StopReason = '' }
    $stop = [pscustomobject]@{ Id = 1002; TimeUtc = $t0.AddMinutes(9); ScanId = '{A}'; ParamIndex = '1'; TriggerIndex = ''; Trigger = ''; StopReason = 'User cancelled' }
    Assert-Equal 'completed' (Get-AutDefenderScanVerdict -Events @($evOurs, $done)).Outcome
    $v = Get-AutDefenderScanVerdict -Events @($evOurs, $stop)
    Assert-Equal 'stopped' $v.Outcome; Assert-True ($v.Detail -match 'User cancelled') 'stop reason kept'
    Assert-Equal 'cut_by_restart' (Get-AutDefenderScanVerdict -Events @($evOurs) -LastBootUtc $t0.AddMinutes(10)).Outcome
    Assert-Equal 'running' (Get-AutDefenderScanVerdict -Events @($evOurs) -LastBootUtc $t0.AddMinutes(-60)).Outcome
    Assert-Equal 'running' (Get-AutDefenderScanVerdict -Events @($evOurs)).Outcome
    Assert-Equal 'none' (Get-AutDefenderScanVerdict -Events @()).Outcome
}
Invoke-AutTest 'R08: a skipped scheduled maintenance scan is not taken for ours' {
    $v = Get-AutDefenderScanVerdict -Events @($evOurs, $evSchedStart, $evSchedSkip) -LastBootUtc $t0.AddMinutes(30)
    Assert-Equal '{A}' $v.ScanId
    Assert-Equal 'cut_by_restart' $v.Outcome
    Assert-Equal 'none' (Get-AutDefenderScanVerdict -Events @($evSchedStart, $evSchedSkip)).Outcome
}
Invoke-AutTest 'R08: live read of the Defender log and the boot time works (read only)' {
    $e = @(Get-AutDefenderScanEvents -SinceUtc ([DateTime]::UtcNow.AddDays(-3)))
    foreach ($x in $e) { Assert-True ($x.Id -in 1000, 1001, 1002) 'event id' }
    $b = Get-AutLastBootUtc
    Assert-True ($null -eq $b -or ($b -is [datetime] -and $b -lt [DateTime]::UtcNow)) 'boot time'
}
Invoke-AutTest 'R08: S12 reads the verdict before running the scan again and waits for a running scan' {
    $s12 = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S12.psm1'))
    Assert-True ($s12 -match 'Wait-AutDefenderScanEnd -SinceUtc') 'verdict read'
    Assert-True ($s12 -match "elseif \(\`$verdict\.Outcome -ne 'running'\)") 'no second scan while one runs'
}

# --- R02: restore point vs busy servicing -------------------------------------------------------
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Snapshot.psm1') -Force -DisableNameChecking
$vssText = "vssadmin 1.1 - Volume Shadow Copy Service administrative command-line tool`r`n(C) Copyright 2001-2013 Microsoft Corp.`r`n`r`n" +
    "Writer name: 'Task Scheduler Writer'`r`n   Writer Id: {d61d61c8-d73a-4eee-8cdd-f6f9786b7124}`r`n   Writer Instance Id: {1bddd48e-5052-49db-9b07-b96f96727e6b}`r`n   State: [1] Stable`r`n   Last error: No error`r`n`r`n" +
    "Writer name: 'VSS Metadata Store Writer'`r`n   Writer Id: {75dfb225-e2e4-4d39-9ac9-ffaff65ddf06}`r`n   Writer Instance Id: {088e7a7d-09a8-4cc6-a609-ad90e75ddc93}`r`n   State: [1] Stable`r`n   Last error: No error`r`n`r`n" +
    "Writer name: 'System Writer'`r`n   Writer Id: {e8132975-6f93-4464-a53e-1050253ae220}`r`n   Writer Instance Id: {7848396d-00b1-47cd-8ba9-769b7ce402d2}`r`n   State: [5] Waiting for completion`r`n   Last error: No error`r`n`r`n" +
    "Writer name: 'COM+ REGDB Writer'`r`n   Writer Id: {542da469-d3e1-473c-9f4f-7847f01fc64f}`r`n   Writer Instance Id: {7303813b-b22e-4967-87a3-4c6a42f861c4}`r`n   State: [1] Stable`r`n   Last error: Retryable error`r`n`r`n"
Invoke-AutTest 'R02-C: vssadmin writer list -> writers not stable or with an unusual error are named' {
    $s = Get-AutVssWriterSummary -Text $vssText
    Assert-True ($s -match '^4 writer\(s\)') $s
    Assert-True ($s -match "System Writer \(\[5\] Waiting for completion") $s
    Assert-True ($s -match 'COM\+ REGDB Writer \(\[1\] Stable, Retryable error\)') $s
    Assert-True ($s -notmatch 'Task Scheduler') $s
    Assert-Equal 'writer list not readable' (Get-AutVssWriterSummary -Text 'Error: access denied')
}
Invoke-AutTest 'R02-C: the writer list is read without English words (German labels)' {
    $de = ($vssText -replace 'Writer name', 'Verfassername' -replace 'State', 'Status' -replace 'Last error', 'Letzter Fehler' -replace 'No error', 'Kein Fehler' -replace 'Stable', 'Stabil')
    $s = Get-AutVssWriterSummary -Text $de
    Assert-True ($s -match '^4 writer\(s\)') $s
    Assert-True ($s -match 'System Writer') $s
    Assert-True ($s -notmatch 'Task Scheduler') $s
}
Invoke-AutTest 'R02-B: the frequency value is put back right after the restore point (before any return), from the run-only record' {
    $src = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\Snapshot.psm1'))
    $fn = $src.Substring($src.IndexOf('function New-AutVerifiedRestorePoint'))
    $fn = $fn.Substring(0, $fn.IndexOf('function Get-AutVssWriterSummary'))
    $put = $fn.IndexOf('Restore-AutRestoreFrequency -Context $Context -Data $fb')
    Assert-True ($put -gt 0) 'put back present'
    Assert-True ($put -lt $fn.IndexOf('$vss = Save-AutVssEvidence')) 'before the timeout return'
    Assert-True ($fn -match "kind -eq 'RestoreFrequency'") 'uses the run-only record'
    Assert-True ($fn -match 'Save-AutVssEvidence') 'VSS evidence on timeout'
}

# --- R07-B / R03-A ------------------------------------------------------------------------------
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Preflight.psm1') -Force -DisableNameChecking
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Dns.psm1') -Force -DisableNameChecking
Invoke-AutTest 'R07-B: run start from the run folder name; clock changes of 60 s or more are kept' {
    $u = Get-AutRunStartUtc -RunFolder 'C:\AutoUpdateTool\logs\AUT-HOME_20261204-054929'
    Assert-Equal ([datetime]::new(2026, 12, 4, 5, 49, 29, [DateTimeKind]::Local).ToUniversalTime()) $u
    Assert-True ($null -eq (Get-AutRunStartUtc -RunFolder 'C:\x\nostamp')) 'no stamp'
    $c = @([pscustomobject]@{ TimeUtc = [datetime]::UtcNow; DeltaMs = 1625 }, [pscustomobject]@{ TimeUtc = [datetime]::UtcNow; DeltaMs = -172800000 }, [pscustomobject]@{ TimeUtc = [datetime]::UtcNow; DeltaMs = 60000 })
    Assert-Equal 2 @(Select-AutClockChanges -Changes $c).Count
}
Invoke-AutTest 'R07-B: live read of clock changes works (read only); S12 reports them' {
    foreach ($x in @(Get-AutClockChanges -SinceUtc ([DateTime]::UtcNow.AddDays(-2)))) { Assert-True ($x.TimeUtc -is [datetime]) 'time'; Assert-True ($x.DeltaMs -is [double]) 'delta' }
    Assert-True ([IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S12.psm1')) -match 'Select-AutClockChanges -Changes @\(Get-AutClockChanges') 'S12'
}
Invoke-AutTest 'R03-A: the registry gateway of each connected adapter matches its active IPv4 default route (live, read only)' {
    foreach ($a in @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })) {   # presence test: no adapter = nothing to compare
        $reg = @(Get-AutRegistryGateways -InterfaceGuid ([string]$a.InterfaceGuid))
        if ($reg.Count -eq 0) { continue }
        $route = @(Get-NetRoute -InterfaceIndex $a.ifIndex -DestinationPrefix '0.0.0.0/0' -PolicyStore ActiveStore -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.NextHop })   # presence test: no route = empty
        foreach ($g in $reg) { Assert-True ($route -contains $g) ($a.Name + ': registry gateway ' + $g + ' not in the routes ' + ($route -join ',')) }
    }
    Assert-Equal 0 @(Get-AutRegistryGateways -InterfaceGuid '{00000000-0000-0000-0000-000000000000}').Count
}

# --- R12-A: arrays through powershell.exe -File --------------------------------------------------
Invoke-AutTest 'R12-A: a dev\vm script started with -File is never given a comma list for an array parameter' {
    # -File passes every argument as ONE string (about_PowerShell_exe): "-Variants 3,5"
    # would not bind as two numbers. Launches must pass one value, or the
    # script must take a string and split it (the -WaitForPids fix).
    $vm = Join-Path $global:AutTestRoot 'dev\vm'
    $arrays = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $vm -Recurse -File -Filter '*.ps1')) {
        $ast = [Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
        if ($null -eq $ast.ParamBlock) { continue }
        foreach ($p in $ast.ParamBlock.Parameters) { if ($p.StaticType.IsArray) { $arrays[$f.Name + '|' + $p.Name.VariablePath.UserPath] = $true } }
    }
    $bad = New-Object System.Collections.ArrayList
    foreach ($f in @(Get-ChildItem -LiteralPath $vm -Recurse -File -Include '*.ps1', '*.psm1')) {
        $i = 0
        foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
            $i++
            if ($line -notmatch '-File\b') { continue }
            foreach ($k in @($arrays.Keys)) {
                $script, $param = $k -split '\|'
                if ($line -notmatch [regex]::Escape($script)) { continue }
                if ($line -match ('-' + [regex]::Escape($param) + '\s+[^\s;)]*,')) { [void]$bad.Add($f.Name + ':' + $i + ' -' + $param) }
            }
        }
    }
    Assert-True ($arrays.Count -gt 0) 'array parameters found (Invoke-AutBrokenCycles -Variants)'
    Assert-Equal 0 $bad.Count ('comma lists through -File: ' + (@($bad) -join ', '))
}

# --- [Fix 2026-12-07 night, r5] winget that cannot start ---------------------------------------
Invoke-AutTest 'r5 night fix: a winget that cannot be started gives a failed result (0x80070780), never a throw' {
    $missing = Join-Path $global:AutTestTemp 'no-such-dir\winget.exe'
    $threw = $false; $r = $null
    try { $r = Invoke-AutWingetCall -WingetPath $missing -ArgumentList @('list') -Name 'winget-missing-test' -TimeoutSec 30 -ArtifactDir $global:AutTestTemp -RetryPauseSec 0 } catch { $threw = $true }
    Assert-True (-not $threw) 'must not throw (it ended the whole S10 baseline section in r5)'
    Assert-Equal '0x80070780' $r.ExitCodeHex
    Assert-True $r.Retried 'retried once'
    Assert-True ($r.RetryNote -match 'could not start') $r.RetryNote
    Assert-Equal 'failed' (Get-AutWingetOutcome -ExitCode $r.ExitCode -Table @{}).Outcome
}

# --- [Fix 2026-12-07 night, r5] no second full integrity scan in the same run ----------------
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Integrity.psm1') -Force -DisableNameChecking
Invoke-AutTest 'r5 night fix: a clean full scan earlier in the same run is not repeated on resume (even dated in the future)' {
    $fp = [ordered]@{ build = '26300'; edition = 'Core'; install_date = 'x'; model = 'VirtualBox'; cpu = 'c' }
    $dism = [pscustomobject]@{ Ok = $true; Check = 'Healthy'; Scan = 'Healthy'; Error = $null }
    $sfc = [pscustomobject]@{ Parsed = [pscustomobject]@{ Violations = @(); VerifyComplete = $true } }
    # leg 1 scanned with the clock 2 days ahead (r5), so the record is "in the future" after S04 fixed the clock
    $rec = ConvertTo-AutIntegrityRecord -Dism $dism -Sfc $sfc -Fingerprint $fp -NowUtc ([datetime]'2026-12-09T12:00:00Z') -RunId 'run-A' | ConvertTo-Json -Depth 5 | ConvertFrom-Json
    $now = [datetime]'2026-12-07T08:00:00Z'
    Assert-True (-not (Get-AutFullScanDecision -Record $rec -Fingerprint $fp -NowUtc $now -RunId 'run-A').Full) 'same run, clean: no repeat'
    Assert-True (Get-AutFullScanDecision -Record $rec -Fingerprint $fp -NowUtc $now -RunId 'run-B').Full 'another run: the old rules apply (future date -> full)'
    Assert-True (Get-AutFullScanDecision -Record $rec -Fingerprint $fp -NowUtc $now).Full 'no run id given: old rules'
    $bad = ConvertTo-AutIntegrityRecord -Dism ([pscustomobject]@{ Ok = $true; Check = 'Healthy'; Scan = 'Repairable'; Error = $null }) -Sfc $sfc -Fingerprint $fp -NowUtc $now -RunId 'run-A' | ConvertTo-Json -Depth 5 | ConvertFrom-Json
    Assert-True (Get-AutFullScanDecision -Record $bad -Fingerprint $fp -NowUtc $now -RunId 'run-A').Full 'same run but NOT clean: scanned again (confirms the repair)'
}

# --- [Fix 2026-12-07 night, r5] App Installer replaced by the Store during winget -------------
Invoke-AutTest 'r5 night fix: App Installer active in the Store queue is detected; E_ABORT is retryable' {
    Assert-True (Test-AutAppInstallerQueued -Items @([pscustomobject]@{ Family = 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe'; State = 'Installing'; Percent = 40 })) 'installing'
    Assert-True (Test-AutAppInstallerQueued -Items @([pscustomobject]@{ Family = 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe'; State = 'Pending'; Percent = 0 })) 'pending'
    Assert-True (-not (Test-AutAppInstallerQueued -Items @([pscustomobject]@{ Family = 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe'; State = 'Completed'; Percent = 100 }))) 'completed'
    Assert-True (-not (Test-AutAppInstallerQueued -Items @([pscustomobject]@{ Family = 'Microsoft.WindowsCalculator_8wekyb3d8bbwe'; State = 'Installing'; Percent = 10 }))) 'another app'
    Assert-True (-not (Test-AutAppInstallerQueued -Items @())) 'empty'
    Assert-True (Test-AutWingetRetryable -Result ([pscustomobject]@{ ExitCodeUInt32 = [uint32]2147500036 })) '0x80004004'
    $sw = [Diagnostics.Stopwatch]::StartNew(); $w = Wait-AutAppInstallerNotQueued -MaxSec 20
    Assert-True ($w -is [int] -and $sw.Elapsed.TotalSeconds -lt 25) ('live queue read: waited ' + $w + ' s')
}
Invoke-AutTest 'r5 night fix: a winget call that ends 0x80004004 is retried once' {
    $d = Join-Path $global:AutTestTemp 'fakewinget3'
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    $cmd = Join-Path $d 'winget.cmd'
    [IO.File]::WriteAllText($cmd, "@echo off`r`nif exist `"%~dp0flag`" (echo second & exit /b 0)`r`necho x> `"%~dp0flag`"`r`necho Cancelling operation`r`nexit /b -2147467260`r`n", [Text.Encoding]::ASCII)
    $r = Invoke-AutWingetCall -WingetPath $cmd -ArgumentList @('install') -Name 'fake-winget-abort' -TimeoutSec 60 -ArtifactDir $global:AutTestTemp -RetryPauseSec 0
    Assert-True $r.Retried 'retried'
    Assert-Equal 0 $r.ExitCode
    Assert-True ($r.RetryNote -match 'E_ABORT') $r.RetryNote
}

# --- [Fix 2026-12-07 night, r5] Store scan call in a background job ----------------------------
Invoke-AutTest 'r5 night fix: the Store scan call runs in a job; its return value / error is collected' {
    $j = Start-Job -ScriptBlock { 0 }
    $r = Receive-AutStoreScanJob -Job $j -WaitSec 60
    Assert-True $r.Done 'done'; Assert-Equal 0 $r.ReturnValue; Assert-True ($null -eq $r.Error) 'no error'
    $j2 = Start-Job -ScriptBlock { Start-Sleep -Seconds 30; 0 }
    Assert-True (-not (Receive-AutStoreScanJob -Job $j2).Done) 'still running, no wait'
    $r2 = Receive-AutStoreScanJob -Job $j2 -WaitSec 1
    Assert-True ($r2.Done -and $r2.Error -match 'still running') 'stopped after the wait'
    $j3 = Start-Job -ScriptBlock { throw 'MDM provider failed' }
    $r3 = Receive-AutStoreScanJob -Job $j3 -WaitSec 60
    Assert-True ($r3.Done -and $r3.Error -match 'MDM provider failed') $r3.Error
    $src = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\StoreApps.psm1'))
    Assert-True ($src.Contains('$job = Start-Job -ScriptBlock { $r = Get-CimInstance -Namespace') -and $src.Contains('UpdateScanMethod')) 'scan call in a job'
}

# --- [Fix 2026-12-07, r21b] no doomed restore-point retry ------------------------------------
Invoke-AutTest 'r21b fix: a VSS writer still not stable after the first timeout means no retry' {
    Assert-True (Test-AutVssWriterStuck -Summary (Get-AutVssWriterSummary -Text $vssText)) 'System Writer [5] Waiting for completion'
    $stable = $vssText -replace '\[5\] Waiting for completion', '[1] Stable'
    Assert-True (-not (Test-AutVssWriterStuck -Summary (Get-AutVssWriterSummary -Text $stable))) 'all stable (one retryable error) -> retry allowed'
    Assert-True (-not (Test-AutVssWriterStuck -Summary 'writer list not readable')) 'unreadable -> retry allowed'
    $src = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\Snapshot.psm1'))
    Assert-True ($src.IndexOf('Test-AutVssWriterStuck -Summary $ws') -lt $src.IndexOf('$q2 = Wait-AutServicingQuiet -MaxMinutes 15')) 'checked before the retry wait'
}
Invoke-AutTest 'r21b fix: S12 makes the snapshot folder before the winget export (S04 may have aborted)' {
    $s = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S12.psm1'))
    $i = $s.IndexOf("Name 'winget export after the run'")
    Assert-True ($i -gt 0 -and $s.IndexOf('New-Item -ItemType Directory -Path $snapDir', $i) -gt $i -and $s.IndexOf('New-Item -ItemType Directory -Path $snapDir', $i) -lt $s.IndexOf('WriteAllText($p', $i)) 'folder made before the write'
}

# --- [Fix 2026-12-08, real-PC dry run] DNS behind a VPN is not "dead" ----------------------
Invoke-AutTest 'real-PC fix: an adapter DNS is changed only when Windows cannot resolve names' {
    Assert-True (Test-AutDnsChangeBlocked -SystemResolves ([pscustomobject]@{ Resolves = $true; Name = 'www.microsoft.com'; Error = $null })) 'Windows resolves -> no change'
    Assert-True (-not (Test-AutDnsChangeBlocked -SystemResolves ([pscustomobject]@{ Resolves = $false; Name = $null; Error = 'timeout' }))) 'offline for DNS -> repair allowed (r5, variant 2)'
    Assert-True (-not (Test-AutDnsChangeBlocked -SystemResolves $null)) 'check failed -> old behaviour'
    $r = Test-AutSystemResolves
    Assert-True ($r.PSObject.Properties['Resolves'] -and ($r.Resolves -is [bool])) 'live check returns a verdict'
    $d = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\Dns.psm1'))
    $f = $d.Substring($d.IndexOf('function Invoke-AutDnsRepair'))
    Assert-True ($f.IndexOf('Test-AutDnsChangeBlocked -SystemResolves $sysDns') -gt 0 -and $f.IndexOf('Test-AutDnsChangeBlocked -SystemResolves $sysDns') -lt $f.IndexOf('Reset-AutDnsToDhcp -Context')) 'checked before any change'
    $s = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\SecurityAudits.psm1'))
    Assert-True ($s.Contains('-DefaultServers @($def.V4)') -and $s.Contains('+ @($def.V4) |')) 'S03 probes the default DNS'
}
