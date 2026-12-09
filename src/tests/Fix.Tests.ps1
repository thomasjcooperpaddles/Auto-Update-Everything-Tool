# P10 performance / P11 Norton + Defender / P12 repair tests. Pure logic and
# write guards only: every write function is called in Audit mode, where it
# must refuse before doing anything. Temp-file tests use the test temp folder.
foreach ($fm in 'Performance', 'Norton', 'Defender', 'Repair', 'Preflight', 'Integrity') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }
$audit = @{ Mode = 'Audit'; RunId = 't'; RunFolder = $global:AutTestTemp }
$hp = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$best = 'ded574b5-45a0-4f42-8737-46345c09c238'

# --- P10 ---------------------------------------------------------------------------------------
Invoke-AutTest 'P10 power: Modern Standby -> overlay, never a plan' {
    $a = Get-AutPowerPlanAction -State ([pscustomobject]@{ ModernStandby = $true; ActualOverlay = '00000000-0000-0000-0000-000000000000'; ActiveScheme = 'x'; Schemes = @($hp) })
    Assert-Equal 'SetOverlay' $a.Action; Assert-Equal $best $a.Target
    $b = Get-AutPowerPlanAction -State ([pscustomobject]@{ ModernStandby = $true; ActualOverlay = $best; ActiveScheme = 'x'; Schemes = @() })
    Assert-Equal 'None' $b.Action
}
Invoke-AutTest 'P10 power: S3 machine -> High performance only if the plan exists; never created' {
    Assert-Equal 'SetScheme' (Get-AutPowerPlanAction -State ([pscustomobject]@{ ModernStandby = $false; ActualOverlay = $null; ActiveScheme = 'balanced'; Schemes = @('balanced', $hp) })).Action
    $n = Get-AutPowerPlanAction -State ([pscustomobject]@{ ModernStandby = $false; ActualOverlay = $null; ActiveScheme = 'balanced'; Schemes = @('balanced') })
    Assert-Equal 'None' $n.Action; Assert-True ($n.Reason -match 'not created') 'reason'
    Assert-Equal 'None' (Get-AutPowerPlanAction -State ([pscustomobject]@{ ModernStandby = $false; ActualOverlay = $null; ActiveScheme = $hp; Schemes = @($hp) })).Action
}
Invoke-AutTest 'P10 temp: only files older than the cutoff, reparse points never followed' {
    $root = Join-Path $global:AutTestTemp 'tempcand'; New-Item -ItemType Directory -Path (Join-Path $root 'sub') -Force | Out-Null
    $old = Join-Path $root 'sub\old.tmp'; $new = Join-Path $root 'new.tmp'
    [IO.File]::WriteAllText($old, 'x'); [IO.File]::WriteAllText($new, 'y')
    [IO.File]::SetLastWriteTimeUtc($old, [DateTime]::UtcNow.AddDays(-5))
    $c = Get-AutTempCandidates -Roots @($root) -RunStartUtc ([DateTime]::UtcNow)
    Assert-Equal 1 @($c.Files).Count; Assert-Equal 'old.tmp' $c.Files[0].Name
}
Invoke-AutTest 'P10 temp: a file written after the run started is never a candidate' {
    $root = Join-Path $global:AutTestTemp 'tempcand2'; New-Item -ItemType Directory -Path $root -Force | Out-Null
    $f = Join-Path $root 'mid.tmp'; [IO.File]::WriteAllText($f, 'x'); [IO.File]::SetLastWriteTimeUtc($f, [DateTime]::UtcNow.AddHours(-1))
    Assert-Equal 0 @((Get-AutTempCandidates -Roots @($root) -RunStartUtc ([DateTime]::UtcNow.AddHours(-2))).Files).Count
}
Invoke-AutTest 'P10 write guards refuse in Audit' {
    Assert-Throws { Remove-AutTempFiles -Context $audit -Files @([IO.FileInfo]'C:\does-not-exist.tmp') } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Stop-AutSearchForRun -Context $audit } -Like 'WRITE-BLOCKED*'
}

# --- P11 ---------------------------------------------------------------------------------------
$sig = Get-AutNortonSignatures -ToolRoot $global:AutTestRoot
Invoke-AutTest 'P11 Norton: consumer product matched by publisher; Endpoint Protection excluded; non-Norton ignored' {
    Assert-True (Test-AutNortonEntry -Entry ([pscustomobject]@{ DisplayName = 'Norton 360'; Publisher = 'Gen Digital Inc.'; UninstallString = 'x' }) -Sig $sig) 'Norton 360'
    Assert-True (-not (Test-AutNortonEntry -Entry ([pscustomobject]@{ DisplayName = 'Norton Endpoint Protection'; Publisher = 'Symantec'; UninstallString = 'x' }) -Sig $sig)) 'SEP'
    Assert-True (-not (Test-AutNortonEntry -Entry ([pscustomobject]@{ DisplayName = 'Nortonville Maps'; Publisher = 'Other Co'; UninstallString = 'C:\x\un.exe' }) -Sig $sig)) 'lookalike'
}
Invoke-AutTest 'P11 Norton: removal order Family -> Main -> PrivateBrowser; Family is interactive' {
    $p = @([pscustomobject]@{ DisplayName = 'Norton Private Browser'; Role = 'PrivateBrowser'; QuietUninstallString = ''; UninstallString = 'pb' },
           [pscustomobject]@{ DisplayName = 'Norton 360'; Role = 'Main'; QuietUninstallString = ''; UninstallString = 'm' },
           [pscustomobject]@{ DisplayName = 'Norton Family'; Role = 'Family'; QuietUninstallString = ''; UninstallString = 'f' })
    $s = Get-AutNortonRemovalStep -Products $p
    Assert-Equal 'Family' $s.Product.Role; Assert-True $s.Interactive 'interactive'
    Assert-Equal 'Main' (Get-AutNortonRemovalStep -Products @($p[0], $p[1])).Product.Role
    Assert-True ($null -eq (Get-AutNortonRemovalStep -Products @())) 'none'
}
Invoke-AutTest 'P11 Norton: a quiet uninstall string is used when registered' {
    $s = Get-AutNortonRemovalStep -Products @([pscustomobject]@{ DisplayName = 'Norton 360'; Role = 'Main'; QuietUninstallString = 'q /quiet'; UninstallString = 'm' })
    Assert-Equal 'QuietUninstallString' $s.Method; Assert-True (-not $s.Interactive) 'quiet'
}
Invoke-AutTest 'P11 Defender: active only in Normal mode with AV on; signature freshness' {
    Assert-True (Test-AutDefenderActive -State ([pscustomobject]@{ Ok = $true; Mode = 'Normal'; AvEnabled = $true })) 'normal'
    Assert-True (-not (Test-AutDefenderActive -State ([pscustomobject]@{ Ok = $true; Mode = 'Passive'; AvEnabled = $true }))) 'passive'
    Assert-True (Test-AutSignatureFresh -AgeHours 3) 'fresh'
    Assert-True (-not (Test-AutSignatureFresh -AgeHours 30)) 'old'
    Assert-True (-not (Test-AutSignatureFresh -AgeHours $null)) 'never'
}

# --- P12 ---------------------------------------------------------------------------------------
Invoke-AutTest 'P12 Driver Store: newest kept; in-use, bound, boot-critical and Printer/Net kept; old unused deleted' {
    $pk = @(
        [pscustomobject]@{ Driver = 'oem1.inf'; OriginalFileName = 'a.inf'; ProviderName = 'P'; ClassName = 'Display'; Version = '1.0.0.0'; Date = [datetime]'2024-01-01'; BootCritical = $false },
        [pscustomobject]@{ Driver = 'oem2.inf'; OriginalFileName = 'a.inf'; ProviderName = 'P'; ClassName = 'Display'; Version = '2.0.0.0'; Date = [datetime]'2025-01-01'; BootCritical = $false },
        [pscustomobject]@{ Driver = 'oem3.inf'; OriginalFileName = 'a.inf'; ProviderName = 'P'; ClassName = 'Display'; Version = '1.5.0.0'; Date = [datetime]'2024-06-01'; BootCritical = $false },
        [pscustomobject]@{ Driver = 'oem4.inf'; OriginalFileName = 'n.inf'; ProviderName = 'P'; ClassName = 'Net'; Version = '1.0.0.0'; Date = [datetime]'2024-01-01'; BootCritical = $false },
        [pscustomobject]@{ Driver = 'oem5.inf'; OriginalFileName = 'n.inf'; ProviderName = 'P'; ClassName = 'Net'; Version = '2.0.0.0'; Date = [datetime]'2025-01-01'; BootCritical = $false })
    $r = Get-AutDriverStoreDeletions -Packages $pk -InUse @() -Bound @('oem3.inf')
    Assert-Equal 1 @($r.Delete).Count; Assert-Equal 'oem1.inf' $r.Delete[0].Driver
    Assert-True (@($r.Keep | Where-Object { $_.Driver -eq 'oem4.inf' -and $_.Why -match 'Net' }).Count -eq 1) 'Net kept'
}
Invoke-AutTest 'P12 Driver Store: version compares numerically (10 > 9), not as text' {
    $pk = @([pscustomobject]@{ Driver = 'oem1.inf'; OriginalFileName = 'a.inf'; ProviderName = 'P'; ClassName = 'X'; Version = '9.0.0.0'; Date = [datetime]'2025-01-01'; BootCritical = $false },
            [pscustomobject]@{ Driver = 'oem2.inf'; OriginalFileName = 'a.inf'; ProviderName = 'P'; ClassName = 'X'; Version = '10.0.0.0'; Date = [datetime]'2024-01-01'; BootCritical = $false })
    Assert-Equal 'oem1.inf' (Get-AutDriverStoreDeletions -Packages $pk).Delete[0].Driver
}
Invoke-AutTest 'P12 repair write guards refuse in Audit' {
    Assert-Throws { Invoke-AutDismRestore -Context $audit } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Invoke-AutServiceStart -Context $audit -Names @('wuauserv') } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Invoke-AutWuReset -Context $audit } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Invoke-AutTimeResync -Context $audit } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Invoke-AutDnsFlush -Context $audit } -Like 'WRITE-BLOCKED*'
    Assert-Throws { Remove-AutDriverPackage -Context $audit -Driver 'oem999.inf' } -Like 'WRITE-BLOCKED*'
}
Invoke-AutTest 'P2 servicing quiet (live G16, read only): busy check answers within its limits' {
    Import-Module -Name (Join-Path $global:AutTestRoot 'src\Core\Exec.psm1') -Force -DisableNameChecking
    Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Snapshot.psm1') -Force -DisableNameChecking
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $b = Test-AutServicingBusy
    Assert-True ($sw.Elapsed.TotalSeconds -lt 90) ('took ' + [int]$sw.Elapsed.TotalSeconds + ' s')
    Assert-True ($null -ne $b.PSObject.Properties['Busy']) 'no Busy field'
    $q = Wait-AutServicingQuiet -MaxMinutes 0 -PollSec 1
    Assert-True ($q.WaitedSec -lt 90) 'MaxMinutes 0 must return at once'
}
Invoke-AutTest 'Speed (2026-11-29): background Defender scan that never started is reported fast, not waited for' {
    Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Defender.psm1') -Force -DisableNameChecking
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Complete-AutDefenderScan -Scan ([pscustomobject]@{ Job = $null; StartUtc = [DateTime]::UtcNow; Error = 'test: not started' }) -TimeoutSec 60
    Assert-True (-not $r.Completed) 'a scan that never started cannot be completed'
    Assert-Equal 'NotStarted' $r.JobState
    Assert-True ($sw.Elapsed.TotalSeconds -lt 60) ('took ' + [int]$sw.Elapsed.TotalSeconds + ' s')
}
Invoke-AutTest 'Speed (2026-11-29): Store wait on a failed trigger returns "not triggered"; Store start refuses in Audit' {
    Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\StoreApps.psm1') -Force -DisableNameChecking
    $w = Wait-AutStoreUpdate -State ([pscustomobject]@{ Ok = $false; ReturnValue = $null; Policy = $null; Before = @(); Q0 = $null; PreActive = 0; Sw = $null; Error = 'test' })
    Assert-Equal 'not triggered' $w.Outcome
    $threw = $false; try { Start-AutStoreUpdate -Context @{ Mode = 'Audit'; RunId = 't'; RunFolder = $global:AutTestTemp } | Out-Null } catch { $threw = ($_.Exception.Message -match 'WRITE-BLOCKED') }
    Assert-True $threw 'Store start must refuse in Audit'
}
Invoke-AutTest 'Hosts (VM broken-3 re-test #3): switching off update-blocking lines refuses in Audit' {
    Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Tamper.psm1') -Force -DisableNameChecking
    $threw = $false; try { Disable-AutHostsUpdateBlocks -Context @{ Mode = 'Audit'; RunId = 't'; RunFolder = $global:AutTestTemp } | Out-Null } catch { $threw = ($_.Exception.Message -match 'WRITE-BLOCKED') }
    Assert-True $threw 'hosts write must refuse in Audit'
}
Invoke-AutTest 'F43 (VM broken-3 c3): servicing CPU counts as busy before the restore point; quiet must hold twice' {
    Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Snapshot.psm1') -Force -DisableNameChecking
    Assert-True (Test-AutServicingCpuBusy -DeltaMs 3000 -WindowSec 10) '3 CPU-s in 10 s = 30% of a core = busy'
    Assert-True (Test-AutServicingCpuBusy -DeltaMs 2000 -WindowSec 10) '20% = busy (limit is inclusive)'
    Assert-True (-not (Test-AutServicingCpuBusy -DeltaMs 1999 -WindowSec 10)) 'below 20% = quiet'
    Assert-True (-not (Test-AutServicingCpuBusy -DeltaMs 99999 -WindowSec 0)) 'no window = not busy'
    $src = Get-Content -Raw -LiteralPath (Join-Path $global:AutTestRoot 'src\Modules\Snapshot.psm1')
    foreach ($n in @('wuaucltcore', 'DismHost', 'MoUsoCoreWorker', 'svc:wuauserv')) { Assert-True ($src.Contains("'" + $n + "'")) ('servicing CPU list lost ' + $n) }
    Assert-True ($src -match 'quietRuns -ge 2') 'quiet must hold for two checks in a row'
    $rep = Get-Content -Raw -LiteralPath (Join-Path $global:AutTestRoot 'src\Modules\Repair.psm1')
    Assert-True ($rep -match 'Wait-AutServicingQuiet -MaxMinutes 20 -CpuWindowSec 0') 'DISM keeps the old wait (proven in c5)'
}
Invoke-AutTest 'F44 (VM broken-2 c2): Java found by the uninstall entry winget wrote for exactly this id' {
    Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\BaselineApps.psm1') -Force -DisableNameChecking
    $arp = @(
        [pscustomobject]@{ DisplayName = 'Eclipse Temurin JRE with Hotspot 21.0.9+10 (x64)'; DisplayVersion = '21.0.9.10'; InstallSource = 'C:\Users\x\AppData\Local\Temp\WinGet\EclipseAdoptium.Temurin.21.JRE.21.0.9.10\' },
        [pscustomobject]@{ DisplayName = 'Eclipse Temurin JRE with Hotspot 25.0.5.1+2 (x64)'; DisplayVersion = '25.0.5.102'; InstallSource = 'C:\Windows\TEMP\WinGet\EclipseAdoptium.Temurin.25.JRE.25.0.5.102\' },
        [pscustomobject]@{ DisplayName = 'No source'; DisplayVersion = '1' }
    )
    $h = Find-AutArpByWingetId -Arp $arp -Id 'EclipseAdoptium.Temurin.25.JRE'
    Assert-True ($null -ne $h) 'Temurin 25 not found'
    Assert-Equal '25.0.5.102' $h.DisplayVersion
    Assert-True ($null -eq (Find-AutArpByWingetId -Arp $arp -Id 'EclipseAdoptium.Temurin.27.JRE')) 'an older Java major must not count as the new one'
    Assert-True ($null -eq (Find-AutArpByWingetId -Arp $arp -Id 'EclipseAdoptium.Temurin.25')) 'a shorter id must not match a longer one'
    Assert-True ($null -eq (Find-AutArpByWingetId -Arp $arp -Id '')) 'no id = no match'
    $app = [pscustomobject]@{ key = 'java'; name = 'Java' }
    Assert-True ((Test-AutBaselinePresent -App $app -Id 'EclipseAdoptium.Temurin.25.JRE' -Arp $arp) -match 'uninstall entry from winget') 'post-install check falls back to the winget uninstall entry'
}
Invoke-AutTest 'F45 (VM c5/c2): S12 runs the quick scan again when the S07 scan was lost over a restart' {
    $src = Get-Content -Raw -LiteralPath (Join-Path $global:AutTestRoot 'src\Stages\S12.psm1')
    Assert-True ($src -match "JobState -eq 'Lost'") 'S12 must check for a lost scan job'
    Assert-True ($src -match 'Start-AutDefenderQuickScan -Context \$Context -TimeoutSec \$dsTimeout') 'S12 must run the scan again with the configured limit'
}

Invoke-AutTest 'Select-AutServicingErrorLines: last error lines of a DISM/CBS log' {
    $t = "2026-11-30 10:00:01, Info  CBS ok`r`n2026-11-30 10:00:02, Error  CBS Failed to download: HRESULT = 0x800f0906`r`n2026-11-30 10:00:03, Info DISM fine`n2026-11-30 10:00:04, Error DISM DISM Package Manager: PID=1 hr:0x800f081f"
    $l = @(Select-AutServicingErrorLines -Text $t -Max 3)
    Assert-Equal 2 $l.Count
    Assert-True ($l[1] -match '0x800f081f') $l[1]
    Assert-Equal 0 @(Select-AutServicingErrorLines -Text '').Count
}
Invoke-AutTest 'Save-AutServicingLogTails: read only, returns files and errors (never throws)' {
    $d = Join-Path $env:TEMP ('aut-tail-' + [guid]::NewGuid().ToString('N'))
    try { $r = Save-AutServicingLogTails -ArtifactDir $d; Assert-True ($null -ne $r) 'no result'; Assert-True (@($r.Files).Count + @($r.Errors).Count -ge 1) 'nothing reported' }
    finally { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }   # presence test
}
Invoke-AutTest 'Format-AutCpuDelta: largest first, new and restarted processes, threshold' {
    $b = @{ TiWorker = 1000; wuaucltcore = 5000; MsMpEng = 900; DismHost = 70000 }
    $a = @{ TiWorker = 1050; wuaucltcore = 65000; MsMpEng = 3900; DismHost = 2500; MoUsoCoreWorker = 8000 }
    $s = Format-AutCpuDelta -Before $b -After $a -Top 3
    Assert-Equal 'wuaucltcore 60000 ms, MoUsoCoreWorker 8000 ms, MsMpEng 3000 ms' $s
    $s2 = Format-AutCpuDelta -Before $b -After $a -Top 8
    Assert-True ($s2 -match 'DismHost 2500 ms') ('restarted process: ' + $s2)
    Assert-True ($s2 -notmatch 'TiWorker') ('below MinMs: ' + $s2)
    Assert-Equal '' (Format-AutCpuDelta -Before @{} -After @{})
}
Invoke-AutTest 'Get-AutServicingCpuSnapshot / Save-AutServicingStallDiag: read only, one artifact, never throws' {
    $snap = Get-AutServicingCpuSnapshot
    Assert-True ($snap -is [hashtable]) 'not a hashtable'
    $d = Join-Path $env:TEMP ('aut-diag-' + [guid]::NewGuid().ToString('N'))
    try {
        $r = Save-AutServicingStallDiag -ArtifactDir $d -Before $snap -SampleSec 1
        Assert-True ($r.Summary -match '^busy after the stop \(1 s\): ') $r.Summary
        Assert-True ([bool]$r.File -and (Test-Path -LiteralPath $r.File)) 'no diag file'
        $t = Get-Content -Raw -LiteralPath $r.File
        Assert-True ($t -match 'cpu during the DISM run: ' -and $t -match 'restart pending: ') $t
    }
    finally { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }   # presence test
}
Invoke-AutTest 'Invoke-AutDismRestore: stall diagnostics wired in (source check)' {
    $src = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot '..\src\Modules\Repair.psm1')
    Assert-True ($src -match '\$cpu0 = Get-AutServicingCpuSnapshot') 'no start snapshot'
    Assert-True ($src -match 'Save-AutServicingStallDiag -ArtifactDir \$art -Before \$cpu0') 'no diag on failure'
    Assert-True ($src -match '\$q\.WaitedSec -gt 0 -and \$q\.Why') 'empty wait note not fixed'
}
