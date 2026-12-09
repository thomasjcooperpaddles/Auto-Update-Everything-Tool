# Line-by-line review 2026-11-26 (code vs research). One test (or static
# check, for write paths that only run on the VM) per finding F1-F12.
# Read-only; files only in the test temp folder.
foreach ($fm in 'Diagnose', 'WindowsUpdate', 'Winget', 'Repair', 'Cleanup', 'Snapshot', 'Dns', 'Resume', 'Tamper') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }
$audit = @{ Mode = 'Audit'; RunId = 'review00'; RunFolder = $global:AutTestTemp; StateDir = $global:AutTestTemp }
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
function Get-AutSrc([string]$Rel) { return [IO.File]::ReadAllText((Join-Path $global:AutTestRoot $Rel)) }

# --- F1 Exec ----------------------------------------------------------------------------------
Invoke-AutTest 'F1: a tool that closes its output but keeps running is held to ITS timeout (tree-killed), not a fixed 30 s' {
    $code = '[Console]::Out.Close(); [Console]::Error.Close(); Start-Sleep -Seconds 8; exit 7'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', $code) -Name 'closes-early' -TimeoutSec 2
    $sw.Stop()
    Assert-True $r.TimedOut ('TimedOut=' + $r.TimedOut + ' exit=' + $r.ExitCode)
    Assert-True ($sw.ElapsedMilliseconds -lt 7500) ('took ' + $sw.ElapsedMilliseconds + ' ms: the timeout was not honoured')
}
Invoke-AutTest 'F1: every external program logs an EXEC event (command, exit, duration) and saves its output by default' {
    $dir = Join-Path $global:AutTestTemp ('exec_' + [guid]::NewGuid().ToString('N'))
    Start-AutLog -RunFolder $dir -RunId 'exec' | Out-Null
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', 'Write-Output hello; exit 3') -Name 'exec-event' -TimeoutSec 60
    Assert-Equal 3 $r.ExitCode
    Assert-True ($null -ne $r.StdOutFile -and (Test-Path -LiteralPath $r.StdOutFile)) 'stdout saved without an ArtifactDir'
    $ev = @((Read-AutEventFile -Path (Join-Path $dir 'events.jsonl')).Events | Where-Object { $_.stage -eq 'EXEC' -and $_.target -eq 'exec-event' })
    Assert-Equal 1 $ev.Count
    Assert-True ([string]$ev[0].method -like '*powershell.exe*-Command*') ([string]$ev[0].method)
    Assert-Equal 3 ([int]$ev[0].exit_code)
    Assert-True ($null -ne $ev[0].duration_ms) 'duration'
}

# --- F2 / F12 ---------------------------------------------------------------------------------
Invoke-AutTest 'F2: fix history accepts pending_restart (the #21 winsock reset result)' {
    $sd = Join-Path $global:AutTestTemp ('hist_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $sd | Out-Null
    Add-AutFixHistory -StateDir $sd -RunId 'r' -RuleId 'net-offline-dns' -Instance 'winsock' -Result 'pending_restart'
    Assert-Equal 'pending_restart' (@(Get-AutFixHistory -StateDir $sd))[0].result
}

# --- F3 ---------------------------------------------------------------------------------------
Invoke-AutTest 'F3: bugcheck collector reports the full-dump path and never throws on CrashControl (live, read-only)' {
    $b = Get-AutBugchecks -Days 30
    Assert-True (@(Get-AutPropertyNames $b) -contains 'FullDumpPath') 'FullDumpPath'
    Assert-True ([string]$b.FullDumpPath -like '*.DMP') ([string]$b.FullDumpPath)
    foreach ($d in @($b.Dumps)) { Assert-True (@(Get-AutPropertyNames $d) -contains 'Source') 'dump source' }
}

# --- F4 / F5 ----------------------------------------------------------------------------------
Invoke-AutTest 'F4: DNS revert always resets both families before re-applying static servers' {
    $src = Get-AutSrc 'src\Modules\Snapshot.psm1'
    $i = $src.IndexOf('function Restore-AutDns'); $body = $src.Substring($i, $src.IndexOf('function ', $i + 10) - $i)
    Assert-True ($body.IndexOf('-ResetServerAddresses') -ge 0 -and $body.IndexOf('-ResetServerAddresses') -lt $body.IndexOf('-ServerAddresses $static')) 'reset must come first'
    Assert-True (([regex]::Matches($src, '& \$one ')).Count -ge 9) 'each snapshot export runs on its own'
}
Invoke-AutTest 'F5: OpenDNS is read back from the adapter after it is set' {
    Assert-True ((Get-AutSrc 'src\Modules\Dns.psm1') -match 'Get-DnsClientServerAddress -InterfaceIndex \$Adapter\.Index') 'read-back'
}

# --- F6 Windows Update ------------------------------------------------------------------------
Invoke-AutTest 'F6: an update that can ask for user input is excluded; old records without the field still pass' {
    $r = [pscustomobject]@{ Title = '2026-11 Cumulative Update'; Categories = @('Security Updates'); Type = 1; BrowseOnly = $false; DriverClass = $null; DriverHardwareID = $null; CanRequestUserInput = $true }
    Assert-True (-not (Get-AutUpdateDecision -Record $r).Include) 'interactive excluded'
    $old = [pscustomobject]@{ Title = '2026-11 Cumulative Update'; Categories = @('Security Updates'); Type = 1; BrowseOnly = $false; DriverClass = $null; DriverHardwareID = $null }
    Assert-True (Get-AutUpdateDecision -Record $old).Include 'record without the field'
    # Real G16 data: drivers carry the flag but install silently -> still included.
    $drv = [pscustomobject]@{ Title = 'Intel Corporation Bluetooth Driver Update (24.70.0.4)'; Categories = @('Drivers'); Type = 2; BrowseOnly = $false; DriverClass = 'Bluetooth'; DriverHardwareID = 'USB\VID_8087&PID_0033'; CanRequestUserInput = $true }
    Assert-True (Get-AutUpdateDecision -Record $drv).Include 'driver with the flag stays included'
    $fw = [pscustomobject]@{ Title = 'Dell, Inc. Firmware Driver Update (0.1.36.0)'; Categories = @('Drivers'); Type = 2; BrowseOnly = $false; DriverClass = 'Firmware'; DriverHardwareID = 'UEFI\RES_{x}'; CanRequestUserInput = $true }
    Assert-True (-not (Get-AutUpdateDecision -Record $fw).Include) 'firmware still never (B8)'
}
Invoke-AutTest 'F6: Microsoft Update registration is read (live, read-only) and opted in by S10' {
    Assert-True ((Test-AutMicrosoftUpdateRegistered) -is [bool]) 'bool'
    $s10 = Get-AutSrc 'src\Stages\S10.psm1'
    Assert-True ($s10 -match 'Register-AutMicrosoftUpdate' -and $s10 -match '-MicrosoftUpdate:\$useMu') 'S10 wiring'
    Assert-True ($s10 -match '0x8024200D') 'rerun on NEEDANOTHERDOWNLOAD'
    Assert-True ((Get-AutSrc 'src\Modules\WindowsUpdate.psm1') -match "Impact\) -eq 2|\`$imp -eq 2") 'exclusive updates installed alone'
    Assert-Throws { Register-AutMicrosoftUpdate -Context $audit } -Like 'WRITE-BLOCKED*'
}

# --- F7 winget --------------------------------------------------------------------------------
Invoke-AutTest 'F7: app names with wildcard characters do not break the install-folder lookup' {
    $arp = @([pscustomobject]@{ DisplayName = 'Tool [x64] 2.1'; InstallLocation = 'C:\Tools\T'; DisplayIcon = '' }, [pscustomobject]@{ DisplayName = $null; InstallLocation = ''; DisplayIcon = '' })
    Assert-Equal 'C:\Tools\T' (Get-AutPackageLocation -Name 'Tool [x64]' -Arp $arp)
    Assert-True ($null -eq (Get-AutPackageLocation -Name 'Other*' -Arp $arp)) 'no false match'
}
Invoke-AutTest 'F7: each winget upgrade writes its own verbose winget log; module fallback reason is kept' {
    $w = Get-AutSrc 'src\Modules\Winget.psm1'
    # [2026-11-28] the log switches now come from Get-AutWingetOptionalArgs
    # (passed only when this winget build lists them, VM broken-3).
    Assert-True ($w -match "Get-AutWingetOptionalArgs -WingetPath \`$WingetPath -Command 'upgrade' -LogPath \`$wlog") '--log via the optional-argument probe'
    Assert-True ($w -match "\[void\]\`$out\.Add\('--verbose-logs'\)") '--verbose-logs added when supported'
    Assert-True ($w -match 'ModuleError = \$moduleError') 'fallback reason'
}

# --- F8 repair --------------------------------------------------------------------------------
Invoke-AutTest 'F8: WU reset always restarts its services and returns revert data on failure; S08 catches throwing fixers' {
    $rp = Get-AutSrc 'src\Modules\Repair.psm1'
    $i = $rp.IndexOf('function Invoke-AutWuReset'); $body = $rp.Substring($i, $rp.IndexOf('function Restore-AutWuReset') - $i)
    Assert-True ($body -match '\} finally \{' -and $body -match 'Start-Service') 'finally restarts services'
    Assert-True ($body -match 'Ok = \$false; Detail = \(''reset stopped part-way') 'failure keeps revert data'
    # [2026-12-04] the per-entry runner moved from S08 to Repair.psm1 (Invoke-AutFixPlanEntry).
    Assert-True ($rp -match 'try \{ \$fix = Invoke-AutFixEntry') 'fixer in try'
    Assert-True ($rp -match 'try \{ \$rv = Invoke-AutRevert') 'revert in try'
    Assert-True ((Get-AutSrc 'src\Stages\S08.psm1') -match 'Invoke-AutFixPlanEntry') 'S08 uses the shared runner'
    Assert-True ($rp -match "ContainsKey\('RebootReasons'\)") 'RebootReasons created before Add'
}

# --- F9 isolation + splat safety ---------------------------------------------------------------
Invoke-AutTest 'F9: write stages run their independent sections in isolated checks' {
    $min = @{ 'src\Stages\S06.psm1' = 5; 'src\Stages\S09.psm1' = 2; 'src\Stages\S10.psm1' = 9; 'src\Stages\S14.psm1' = 4 }
    foreach ($f in $min.Keys) {
        $n = ([regex]::Matches((Get-AutSrc $f), 'Invoke-AutCheck')).Count
        Assert-True ($n -ge $min[$f]) ($f + ': ' + $n + ' isolated sections, expected ' + $min[$f] + '+')
    }
    Assert-True (-not ((Get-AutSrc 'src\Stages\S09.psm1') -match '(?s)Invoke-AutCheck[^\n]*DNS \(.{0,2000}?\bcontinue\b')) 'no continue inside an isolated block'
}
Invoke-AutTest 'F9: no splatted check also passes -Module (would throw "bound multiple times" at run time)' {
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $global:AutTestRoot 'src') -Recurse -Filter '*.psm1')) {
        $t = [IO.File]::ReadAllText($f.FullName)
        foreach ($m in [regex]::Matches($t, '\$(\w+) = @\{[^}]*\bModule\s*=')) {
            Assert-True (-not ($t -match ('@' + $m.Groups[1].Value + ' -Module'))) ($f.Name + ': @' + $m.Groups[1].Value + ' has Module and is used with -Module')
        }
    }
}

# --- F10 / F11 --------------------------------------------------------------------------------
Invoke-AutTest 'F10: DISM output the tool parses is requested in English' {
    $c = Get-AutSrc 'src\Modules\Cleanup.psm1'
    Assert-Equal 2 ([regex]::Matches($c, "'/Online', '/English', '/Cleanup-Image', '/AnalyzeComponentStore'")).Count
    Assert-True ($c -match "'/Online', '/English', '/Get-OSUninstallWindow'") 'uninstall window'
}
Invoke-AutTest 'F11: resume folder is recreated fresh, owner and SHA-256 checked; resume.ps1 logs its own errors' {
    $r = Get-AutSrc 'src\Modules\Resume.psm1'
    $i = $r.IndexOf('function Register-AutResume'); $body = $r.Substring($i)
    Assert-True ($body.IndexOf('Remove-Item -LiteralPath $script:PdDir') -ge 0 -and $body.IndexOf('Remove-Item -LiteralPath $script:PdDir') -lt $body.IndexOf('Set-AutHardenedFolder')) 'old folder removed before hardening'
    Assert-True ($body -match 'GetOwner' -and $body -match 'Get-FileHash -LiteralPath \$dst') 'owner + hash'
    $rs = Get-AutSrc 'src\resume\resume.ps1'
    Assert-True ($rs -match '\} catch \{' -and $rs -match "Write-ResumeLog \('ERROR ") 'resume.ps1 error log'
    Assert-Throws { Register-AutResume -Context $audit -NextStage 'S10' } -Like 'WRITE-BLOCKED*'
}
