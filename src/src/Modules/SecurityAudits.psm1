# SecurityAudits.psm1 - the security audits inside S03: integrity, persistence,
# signatures, Winbindex, tamper settings, Norton, Defender. All report only - findings
# get logged, integrity results set rule flags, Winbindex results go to the decision
# queue. Every audit (and every file in the signature / Winbindex loops) runs in its
# own check, so one failure doesn't stop the rest.

Set-StrictMode -Version 2.0

function Invoke-AutSecurityAudits {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $art = Join-Path $Context.RunFolder 'artifacts'
    # Keep what Start-AutIntegrityPhase already put in (a reused full-scan result).
    $sec = $(if ($Context.ContainsKey('IntegrityPhase') -and $null -ne $Context['IntegrityPhase'] -and $null -ne $Context.Security) { $Context.Security } else { [ordered]@{} })
    $Context.Security = $sec   # filled as audits finish, so a later failure keeps earlier results
    $elevated = Test-AutElevated

    # Integrity. The full scan (DISM ScanHealth then sfc /verifyonly, ~21 of S03's 36
    # min on the VM) runs in a BACKGROUND job started at the top of S03, and gets
    # collected at the end of this function before the rules need the flags. DISM and
    # sfc stay one after the other inside the job (both use the servicing stack), and
    # the WU search waits until after the join for the same reason.
    if (-not $Context.ContainsKey('IntegrityPhase') -or $null -eq $Context['IntegrityPhase']) { Start-AutIntegrityPhase -Context $Context }

    # Persistence first: its targets feed the signature check.
    $per = Invoke-AutCheck -Stage 'S03' -Module 'Persistence' -Name 'persistence audit' -Context $Context -Default ([pscustomobject]@{ Items = @(); Errors = @() }) -Block {
        $p = Get-AutPersistence -ToolRoot $Context.ToolRoot
        $flagged = @($p.Items | Where-Object { @($_.Flags).Count -gt 0 })
        Write-AutEvent -Stage 'S03' -Module 'Persistence' -Kind 'found' -Target 'autostart locations' -After ([ordered]@{ flagged = $flagged; total = @($p.Items).Count; not_read = @($p.Errors) }) -Message ('' + @($p.Items).Count + ' autostart item(s), ' + $flagged.Count + ' flagged (report only)' + $(if (@($p.Errors).Count -gt 0) { '; ' + @($p.Errors).Count + ' item(s) could not be read (listed separately)' } else { '' })) | Out-Null
        foreach ($e in $p.Errors) { Write-AutEvent -Stage 'S03' -Module 'Persistence' -Kind 'info' -Target 'persistence' -Message ('not readable, skipped: ' + $e) | Out-Null }
        $p
    }
    $sec.Persistence = $per

    # Signatures. Folder targets (browser extensions) aren't files and get left out.
    $bad = New-Object System.Collections.ArrayList
    # Report only and 1-2 min, already reported before a restart: skipped on a resume.
    if ($null -ne $Context['ResumeFrom']) { Write-AutEvent -Stage 'S03' -Module 'Signatures' -Kind 'info' -Target 'signature audit' -Message 'resumed run: the signature audit was reported before the restart' | Out-Null }
    else { Invoke-AutCheck -Stage 'S03' -Module 'Signatures' -Name 'signature audit' -Context $Context -Block {
        $targets = @($per.Items | Where-Object { $_.Target -and $_.Target -match '^[A-Za-z]:\\' } | ForEach-Object { $_.Target })
        $scope = Get-AutSignatureScope -ExtraPaths $targets -MaxUserWritable ([int]$Context.Config.audits.signature_max_user_writable_files)
        $failed = 0
        $notExe = New-Object System.Collections.ArrayList
        $sw = [Diagnostics.Stopwatch]::StartNew()
        foreach ($f in $scope.Files) {
            $row = Invoke-AutCheck -Stage 'S03' -Module 'Signatures' -Name ('signature ' + $f.Path) -Quiet -Block {
                $s = Test-AutFileSignature -Path $f.Path
                if ($s.Status -eq 'NotExecutable') { [void]$notExe.Add([pscustomobject]@{ Path = $f.Path; Origin = $f.Origin; Reason = $s.StatusMessage }); return $null }
                if (-not $s.Suspicious) { return $null }
                $x = Invoke-AutSigcheck -ToolRoot $Context.ToolRoot -Path $f.Path -ArtifactDir $art
                # Size + SHA-256 for following it up (never uploaded anywhere).
                $len = $null; $sha = $null
                if ($s.Exists) { try { $len = (Get-Item -LiteralPath $f.Path -Force).Length } catch { $len = $null }; try { $sha = (Get-FileHash -LiteralPath $f.Path -Algorithm SHA256 -ErrorAction Stop).Hash } catch { $sha = $null } }
                [pscustomobject]@{ Path = $f.Path; Origin = $f.Origin; Status = $s.Status; StatusMessage = $s.StatusMessage; SignatureType = $s.SignatureType; Signer = $s.Signer; Issuer = $s.Issuer; NotAfter = $s.NotAfter; Size = $len; Sha256 = $sha; Sigcheck = $x.Verified; SigcheckNote = $x.Reason }
            } -Default 'FAILED'
            if ($row -is [string] -and $row -eq 'FAILED') { $failed++; continue }
            if ($null -ne $row) { [void]$bad.Add($row) }
        }
        $sw.Stop()
        $sec.Signatures = $bad.ToArray()
        $byStatus = [ordered]@{}
        foreach ($g in @($bad | Group-Object Status)) { $byStatus[[string]$g.Name] = $g.Count }
        $byReason = [ordered]@{}
        foreach ($g in @($bad | ForEach-Object { ConvertTo-AutSignatureReason -Message $_.StatusMessage -Path $_.Path } | Group-Object | Sort-Object Count -Descending)) { $byReason[[string]$g.Name] = $g.Count }
        $notChecked = @(@($scope.NotChecked) + @($notExe.ToArray()))
        Write-AutEvent -Stage 'S03' -Module 'Signatures' -Kind 'found' -Target 'signatures' -Method 'Get-AuthenticodeSignature (catalog-aware) + sigcheck if carried' -DurationMs ([int64]$sw.ElapsedMilliseconds) -After ([ordered]@{ checked = @($scope.Files).Count; by_status = $byStatus; by_reason = $byReason; suspicious = $bad.ToArray(); not_executable = $notExe.Count; not_checked = $notChecked; user_writable_not_checked = $scope.UserWritableSkipped; unreadable_folders = $scope.UnreadableFolders; check_failed = $failed }) -Message ('' + @($scope.Files).Count + ' file(s) checked, ' + $bad.Count + ' not validly signed (report only)' + $(if ($notExe.Count -gt 0) { '; ' + $notExe.Count + ' .exe file(s) are not programs' } else { '' }) + $(if ($failed -gt 0) { '; ' + $failed + ' could not be checked' } else { '' })) | Out-Null
    } | Out-Null }

    # Winbindex for suspicious files inside the Windows folder.
    $winDir = $env:SystemRoot.TrimEnd('\') + '\'
    foreach ($b in @($bad | Where-Object { $_.Path.StartsWith($winDir, [StringComparison]::OrdinalIgnoreCase) -and $_.Status -ne 'Missing' })) {
        Invoke-AutCheck -Stage 'S03' -Module 'Winbindex' -Name ('Winbindex ' + $b.Path) -Context $Context -Block {
            $w = Test-AutWinbindexFile -Path $b.Path -CacheDir (Join-Path $Context.ToolRoot 'state\winbindex') -Offline:$Context.Offline
            Write-AutEvent -Stage 'S03' -Module 'Winbindex' -Kind 'found' -Target $b.Path -After $w -Message ('Winbindex: ' + $w.Result + ' - ' + $w.Detail) | Out-Null
            Add-AutDecision -Context $Context -Id ('winbindex:' + $w.Sha256) -Stage 'S03' -Question ('System file ' + $b.Path + ' is not validly signed; Winbindex says: ' + $w.Result + '. Take these results with a grain of salt: the index is incomplete and some files are legitimately modified. What should the tool do next time?') -Options @('Ignore', 'Trust', 'Investigate') -Default 'Investigate' -Evidence $w | Out-Null
        } | Out-Null
    }

    # Tamper settings. Each read is separate.
    $label = 'report only; may be a legitimate custom/work configuration'
    $tamper = [ordered]@{}
    $sec.Tamper = $tamper
    $tc = @{ Stage = 'S03'; Module = 'Tamper'; Context = $Context }
    Invoke-AutCheck @tc -Name 'Defender exclusions' -Block {
        $ex = Get-AutDefenderExclusions; $tamper.DefenderExclusions = $ex
        Write-AutEvent -Stage 'S03' -Module 'Tamper' -Kind 'found' -Target 'Defender exclusions' -Method $ex.Source -After $ex -Message ('' + (@($ex.Paths).Count + @($ex.Processes).Count + @($ex.Extensions).Count + @($ex.IpAddresses).Count) + ' exclusion(s)' + $(if ($ex.Error) { ' (read error: ' + $ex.Error + ')' } else { '' }) + ' - ' + $label) | Out-Null
    } | Out-Null
    Invoke-AutCheck @tc -Name 'hosts file' -Block {
        $hosts = Get-AutHostsEntries; $tamper.Hosts = $hosts
        $bad = @($hosts.Findings | Where-Object { $_.Kind -eq 'blocks_updates' -or $_.Kind -eq 'redirect' })
        Write-AutEvent -Stage 'S03' -Module 'Tamper' -Kind 'found' -Target 'hosts file' -After $hosts -Message ('' + @($hosts.Entries).Count + ' non-comment line(s)' + $(if ($bad.Count -gt 0) { '; ' + $bad.Count + ' NEED A LOOK: ' + (($bad | ForEach-Object { $_.Why }) -join '; ') + ' - report only (edit C:\Windows\System32\drivers\etc\hosts by hand)' } else { ' - ' + $label })) | Out-Null
    } | Out-Null
    Invoke-AutCheck @tc -Name 'WinHTTP proxy' -Block {
        $wh = Get-AutWinHttpProxy -ArtifactDir $art; $tamper.WinHttp = $wh
        Write-AutEvent -Stage 'S03' -Module 'Tamper' -Kind 'found' -Target 'WinHTTP proxy' -Method $wh.Method -Evidence $wh.Evidence -After $wh -Message ('proxy found=' + $wh.ProxyFound + ' - ' + $label) | Out-Null
    } | Out-Null
    Invoke-AutCheck @tc -Name 'WinINET proxy' -Block {
        $wi = @(Get-AutWinInetProxies); $tamper.WinInet = $wi
        Write-AutEvent -Stage 'S03' -Module 'Tamper' -Kind 'found' -Target 'WinINET proxy' -After $wi -Message ('' + $wi.Count + ' user/policy proxy setting(s) - ' + $label) | Out-Null
    } | Out-Null
    Invoke-AutCheck @tc -Name 'local Administrators' -Block {
        $adm = Get-AutLocalAdmins; $tamper.Administrators = $adm
        Write-AutEvent -Stage 'S03' -Module 'Tamper' -Kind 'found' -Target 'local Administrators' -Method $adm.Method -After $adm -Message ('' + @($adm.Members).Count + ' member(s)' + $(if ($adm.Error) { ' (error: ' + $adm.Error + ')' } else { '' }) + ' - ' + $label) | Out-Null
    } | Out-Null
    Invoke-AutCheck @tc -Name 'DNS per adapter' -Block {
        $dns = @(Get-AutDnsPerAdapter); $tamper.Dns = $dns
        Write-AutEvent -Stage 'S03' -Module 'Tamper' -Kind 'found' -Target 'DNS per adapter' -After $dns -Message ('' + $dns.Count + ' adapter/family entries - ' + $label) | Out-Null
    } | Out-Null
    # Three things a messed-up PC needs that we only used to list: does the DNS answer,
    # does the proxy answer, is the firewall on. Reported here; S09 / S11 act on them.
    Invoke-AutCheck @tc -Name 'DNS servers answer' -Block {
        # Each part is timed (this took 29 s on the VM even with the UDP probe capped at 3 s).
        $tm = [ordered]@{ adapters_ms = 0; source_ms = 0; probe_ms = 0 }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $adapters = @(Get-AutDnsAdapters)
        $tm.adapters_ms = [int64]$sw.ElapsedMilliseconds
        # The default DNS gets probed too (the report always said it didn't answer
        # either), and a DNS that only a VPN makes unreachable isn't "dead" for the PC.
        $def = Get-AutDefaultDns -Config $Context.Config
        $sysDns = $null; try { $sysDns = Test-AutSystemResolves } catch { $sysDns = $null }
        $rows = @(foreach ($a in $adapters) {
            $sw.Restart()
            $src = Get-AutAdapterDnsSource -InterfaceIndex $a.Index
            $tm.source_ms += [int64]$sw.ElapsedMilliseconds; $sw.Restart()
            $ans = Test-AutDnsServersAnswer -Servers @(@($a.Servers) + @($src.DhcpServers) + @($def.V4) | Where-Object { $_ -and -not (Test-AutPlaceholderDns -Address $_) } | Select-Object -Unique)   # all at once (nslookup, 10 s cap)
            $tm.probe_ms += [int64]$sw.ElapsedMilliseconds
            $plan = Get-AutDeadDnsPlan -Servers @($a.Servers) -Answers $ans -Static $src.Static -DhcpServers @($src.DhcpServers) -DefaultServers @($def.V4)
            if ($plan.Dead -and (Test-AutDnsChangeBlocked -SystemResolves $sysDns)) { $plan = [pscustomobject]@{ Dead = $false; Action = 'None'; Why = ('this adapter''s DNS does not answer (' + $plan.Why + '), but Windows resolves names (a VPN or another adapter carries DNS): report only') } }
            [pscustomobject]@{ Adapter = $a.Name; Static = $src.Static; Servers = @($a.Servers); Dhcp = @($src.DhcpServers); Answers = $ans; Dead = $plan.Dead; Action = $plan.Action; Why = $plan.Why }
        })
        $deadRows = @($rows | Where-Object { $_.Dead })
        $tamper.DnsDead = @($deadRows | Where-Object { $_.Action -eq 'ResetToDhcp' })   # known reason for being offline: S08 skips the winsock reset
        Write-AutEvent -Stage 'S03' -Module 'Tamper' -Kind 'found' -Target 'DNS servers answer' -Method ('nslookup A query to every server at once (10 s cap) + Windows resolver check; ms: adapters ' + $tm.adapters_ms + ' (' + ((@($adapters | ForEach-Object { [string]$_.TimingsMs })) -join ' | ') + '), registry source ' + $tm.source_ms + ', probe ' + $tm.probe_ms) -After $rows -Message $(if ($deadRows.Count -gt 0) { 'DNS DOES NOT ANSWER on ' + (($deadRows | ForEach-Object { $_.Adapter + ': ' + $_.Why }) -join '; ') + $(if (@($deadRows | Where-Object { $_.Action -eq 'ResetToDhcp' }).Count -gt 0) { ' -> -Auto (S09) sets it back to the network''s DHCP DNS' } else { '' }) } else { '' + $rows.Count + ' adapter(s): ' + (($rows | ForEach-Object { $_.Adapter + ': ' + $_.Why }) -join '; ') }) | Out-Null
    } | Out-Null
    Invoke-AutCheck @tc -Name 'proxy answers' -Block {
        $ps = Get-AutProxyState -ArtifactDir $art
        $tamper.ProxyState = $ps
        $act = @($ps.Plan | Where-Object { $_.Action -ne 'None' })
        $tamper.ProxyDead = @($ps.Plan | Where-Object { $_.Action -eq 'Disable' })
        if (@($ps.Plan).Count -gt 0) { Write-AutEvent -Stage 'S03' -Module 'Tamper' -Kind 'found' -Target 'proxy answers' -Method 'TCP connect 2 s + direct HTTP probe' -After $ps -Message $(if ($act.Count -gt 0) { (($act | ForEach-Object { $_.Target + ': ' + $_.Why + $(if ($_.Action -eq 'Disable') { ' -> -Auto (S09) turns it off' } else { '' }) }) -join '; ') } else { 'every proxy answers' }) | Out-Null }
    } | Out-Null
    Invoke-AutCheck @tc -Name 'firewall profiles' -Block {
        $plan = @(Get-AutFirewallProfilePlan -Profiles @(Get-AutFirewallProfileState) -ThirdParty @(Get-AutThirdPartyFirewalls) -Managers @(Get-AutFirewallManagers -ToolRoot $Context.ToolRoot))
        $off = @($plan | Where-Object { $_.Action -ne 'None' })
        $tamper.FirewallProfiles = $plan
        Write-AutEvent -Stage 'S03' -Module 'Tamper' -Kind 'found' -Target 'firewall profiles' -Method 'SharedAccess FirewallPolicy registry (Get-NetFirewallProfile if a value is missing) + Group Policy + SecurityCenter2' -After $plan -Message $(if ($off.Count -gt 0) { 'WINDOWS FIREWALL OFF: ' + (($off | ForEach-Object { $_.Name + ' (' + $_.Why + $(if ($_.Action -eq 'Enable') { '; -Auto (S11) turns it on' } else { '' }) + ')' }) -join '; ') } else { 'Windows Firewall on for every profile' }) | Out-Null
    } | Out-Null

    # Norton and Defender state.
    if ($null -ne (Get-Command -Name Get-AutNortonProducts -ErrorAction SilentlyContinue)) {   # presence test
        Invoke-AutCheck -Stage 'S03' -Module 'Norton' -Name 'Norton detection' -Context $Context -Block {
            $nor = Get-AutNortonProducts -ToolRoot $Context.ToolRoot
            $sec.Norton = $nor
            Write-AutEvent -Stage 'S03' -Module 'Norton' -Kind 'found' -Target 'Norton' -After $nor -Message ($(if ($nor.Present) { 'Norton present: ' + ((@($nor.Products) | ForEach-Object { $_.DisplayName }) -join ', ') + ' - removed in S05 (-Auto)' } else { 'no Norton product found' })) | Out-Null
        } | Out-Null
    }
    if ($null -ne (Get-Command -Name Get-AutDefenderState -ErrorAction SilentlyContinue)) {   # presence test
        Invoke-AutCheck -Stage 'S03' -Module 'Defender' -Name 'Defender state' -Context $Context -Block {
            $def = Get-AutDefenderState
            $sec.Defender = $def
            Write-AutEvent -Stage 'S03' -Module 'Defender' -Kind 'found' -Target 'Defender' -Method 'Get-MpComputerStatus' -After $def -Message ('mode ' + $def.Mode + ', signatures ' + $def.SigAgeHours + ' h old' + $(if ($def.Error) { ' (' + $def.Error + ')' } else { '' })) | Out-Null
            if ((Test-AutDefenderActive -State $def) -and -not (Test-AutSignatureFresh -AgeHours $def.SigAgeHours)) { $Context.Flags['defender.signature_old'] = $true }
        } | Out-Null
    }
    Complete-AutIntegrityPhase -Context $Context
}

function Start-AutIntegrityPhase {
    # Top of S03: decide on a full scan (seconds), and if one's due, start DISM
    # ScanHealth + sfc /verifyonly in a background job.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $art = Join-Path $Context.RunFolder 'artifacts'
    $sec = $Context.Security
    if ($null -eq $sec) { $sec = [ordered]@{}; $Context.Security = $sec }
    $elevated = Test-AutElevated
    # $ih carries values out of the check blocks (a closure can change what's inside it).
    $ih = @{ Full = $true; RecPath = $null; Fpr = $null; Fp = $false }
    $phase = @{ Ih = $ih; Job = $null; Started = $null; Elevated = $elevated }
    $Context['IntegrityPhase'] = $phase
    if ($elevated) {
        Invoke-AutCheck -Stage 'S03' -Module 'Integrity' -Name 'full scan decision' -Context $Context -Block {
            $id = $null; if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Identity')) { $id = $Context.Preflight.Identity }
            $ih.Fpr = Get-AutIntegrityFingerprint -Identity $id
            $dev = ($null -ne $Context.DevModeInfo -and [bool]$Context.DevModeInfo.Enabled)
            $max = $(if ($dev) { [double]$Context.Config.audits.full_scan_max_age_hours_dev } else { [double]$Context.Config.audits.full_scan_max_age_hours })
            if ($Context.StateDir) { $ih.RecPath = Join-Path $Context.StateDir 'integrity.json' }
            $rec = $null
            if ($ih.RecPath) { $rr = Read-AutStateFile -Path $ih.RecPath; if ($rr.Exists -and -not $rr.Corrupt) { $rec = $rr.Data } }
            $d = Get-AutFullScanDecision -Record $rec -Fingerprint $ih.Fpr -MaxAgeHours $max -RunId ([string]$Context.RunId)
            if (-not $d.Full) {
                # CheckHealth takes seconds; anything but Healthy forces the full scan.
                $ch = Invoke-AutDismCheckHealth -TimeoutSec 600
                if (-not $ch.Ok -or $ch.Check -ne 'Healthy') { $d = [pscustomobject]@{ Full = $true; Reason = ('DISM /CheckHealth says ' + $(if ($ch.Ok) { $ch.Check } else { 'error: ' + $ch.Error }) + ': full scan'); AgeHours = $d.AgeHours } }
                else {
                    $sec.Dism = [pscustomobject]@{ Ok = $true; Check = $ch.Check; Scan = [string]$rec.dism_scan; Error = $null; DurationMs = $ch.DurationMs; Reused = [string]$rec.scanned_utc }
                    Write-AutEvent -Stage 'S03' -Module 'Integrity' -Kind 'found' -Target 'component store' -Method 'Repair-WindowsImage -Online -CheckHealth (+ last full ScanHealth result)' -DurationMs $ch.DurationMs -After ([ordered]@{ check = $ch.Check; reused = $rec }) -Message ('CheckHealth ' + $ch.Check + '; ScanHealth ' + $rec.dism_scan + ' and a clean sfc reused from the full scan of ' + $rec.scanned_utc) | Out-Null
                }
            }
            $ih.Full = [bool]$d.Full
            Write-AutEvent -Stage 'S03' -Module 'Integrity' -Kind 'info' -Target 'full integrity scan' -After ([ordered]@{ full = $d.Full; reason = $d.Reason; age_hours = $d.AgeHours; limit_hours = $max; dev_mode = $dev; record = $ih.RecPath }) -Message ($(if ($d.Full) { 'full scan (DISM /ScanHealth + sfc /verifyonly): ' } else { 'full scan skipped: ' }) + $d.Reason) | Out-Null
        } | Out-Null
    }
    if ($elevated -and $ih.Full) {
        $dismT = [int](Get-AutToolTimeout -Config $Context.Config -Tool 'dism'); $sfcT = [int](Get-AutToolTimeout -Config $Context.Config -Tool 'sfc')
        $phase.Started = Get-Date
        $phase.Limit = $dismT + $sfcT + 120
        $phase.Job = Start-Job -ArgumentList @($Context.ToolRoot, $art, $dismT, $sfcT) -ScriptBlock {
            param($toolRoot, $artDir, $dt, $st)
            Import-Module (Join-Path $toolRoot 'src\Core\Exec.psm1') -Force -DisableNameChecking
            Import-Module (Join-Path $toolRoot 'src\Modules\Integrity.psm1') -Force -DisableNameChecking
            $d = Invoke-AutDismHealthCheck -TimeoutSec $dt
            $s = $null; $se = $null
            try { $s = Invoke-AutSfcVerify -ArtifactDir $artDir -TimeoutSec $st } catch { $se = $_.Exception.Message }
            [pscustomobject]@{ Dism = $d; Sfc = $s; SfcError = $se }
        }
        Write-AutEvent -Stage 'S03' -Module 'Integrity' -Kind 'info' -Target 'full integrity scan' -Message 'DISM /ScanHealth then sfc /verifyonly started in the background; the other S03 checks run meanwhile' | Out-Null
    } elseif (-not $elevated) {
        Write-AutEvent -Stage 'S03' -Module 'Integrity' -Kind 'skipped' -Target 'DISM/SFC' -Message 'integrity scan needs administrator rights' | Out-Null
    }
}

function Complete-AutIntegrityPhase {
    # End of S03 (before the rules): wait for the background scan (its limit = the dism
    # + sfc limits + 2 min), log the results, keep the record for next time.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    if (-not $Context.ContainsKey('IntegrityPhase') -or $null -eq $Context['IntegrityPhase']) { return }
    $phase = $Context['IntegrityPhase']; $Context['IntegrityPhase'] = $null
    if ($null -eq $phase.Job) { return }
    $art = Join-Path $Context.RunFolder 'artifacts'
    $sec = $Context.Security
    $ih = $phase.Ih
    $waitSw = [Diagnostics.Stopwatch]::StartNew()
    $left = [int][Math]::Max(60, $phase.Limit - ((Get-Date) - $phase.Started).TotalSeconds)
    $res = $null; $jobErr = $null
    if ($null -eq (Wait-Job -Job $phase.Job -Timeout $left)) {
        Stop-Job -Job $phase.Job -ErrorAction SilentlyContinue   # presence test: a hung scan gets stopped
        $jobErr = 'the integrity scan did not finish within ' + $phase.Limit + ' s: stopped'
    } else {
        try { $res = @(Receive-Job -Job $phase.Job -ErrorAction Stop) | Where-Object { $null -ne $_ -and $_.PSObject.Properties['Dism'] } | Select-Object -Last 1 } catch { $jobErr = $_.Exception.Message }
    }
    Remove-Job -Job $phase.Job -Force -ErrorAction SilentlyContinue   # presence test
    $total = [int]((Get-Date) - $phase.Started).TotalSeconds; $waited = [int]$waitSw.Elapsed.TotalSeconds
    Write-AutEvent -Stage 'S03' -Module 'Integrity' -Kind $(if ($null -ne $res) { 'info' } else { 'error' }) -Target 'full integrity scan' -After ([ordered]@{ scan_seconds = $total; waited_seconds = $waited; saved_seconds = ($total - $waited); error = $jobErr }) -Message ($(if ($null -ne $res) { 'background scan done in ' + $total + ' s; S03 waited only ' + $waited + ' s for it (the other checks ran meanwhile)' } else { 'background scan failed: ' + $jobErr })) | Out-Null
    if ($null -eq $res) { $res = [pscustomobject]@{ Dism = [pscustomobject]@{ Ok = $false; Check = $null; Scan = $null; Error = $jobErr; DurationMs = $null }; Sfc = $null; SfcError = $jobErr } }
        Invoke-AutCheck -Stage 'S03' -Module 'Integrity' -Name 'DISM health check' -Context $Context -Block {
            $dism = $res.Dism
            $sec.Dism = $dism
            Write-AutEvent -Stage 'S03' -Module 'Integrity' -Kind 'found' -Target 'component store' -Method 'Repair-WindowsImage -Online -CheckHealth / -ScanHealth' -DurationMs $dism.DurationMs -After $dism -Message ($(if ($dism.Ok) { 'CheckHealth ' + $dism.Check + ', ScanHealth ' + $dism.Scan } else { 'DISM health check failed: ' + $dism.Error })) | Out-Null
            if ($dism.Ok -and $dism.Scan -eq 'Repairable') { $Context.Flags['integrity.component_store_repairable'] = $true }
            if ($dism.Ok -and $dism.Scan -eq 'NonRepairable') {
                Write-AutEvent -Stage 'S03' -Module 'Integrity' -Kind 'found' -Target 'component store' -Message 'component store is NOT repairable online: an in-place repair install is needed (report only)' | Out-Null
            }
        } | Out-Null
        Invoke-AutCheck -Stage 'S03' -Module 'Integrity' -Name 'sfc verify' -Context $Context -Block {
            $sfc = $res.Sfc
            if ($null -eq $sfc) { throw ('sfc did not run: ' + [string]$res.SfcError) }
            $sec.Sfc = $sfc
            $viol = @($sfc.Parsed.Violations)
            $fp = $false
            if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Identity')) { $fp = Test-AutKnownSfcFalsePositive -Build $Context.Preflight.Identity.Build -Ubr ([int]$Context.Preflight.Identity.Ubr) -Violations $viol }
            $ih.Fp = $fp
            Write-AutEvent -Stage 'S03' -Module 'Integrity' -Kind 'found' -Target 'system files' -Method 'sfc /verifyonly + CBS.log [SR] lines' -ExitCode $sfc.ExitCode -Evidence $sfc.Evidence -After ([ordered]@{ sr_lines = $sfc.Parsed.SrLines; verified = $sfc.Parsed.Verified; violations = $viol; verify_complete = $sfc.Parsed.VerifyComplete; known_false_positive = $fp; log_rolled = $sfc.Rolled }) -Message ('sfc: ' + $viol.Count + ' violation line(s)' + $(if ($fp) { ' (known 24H2 WebView2 false positive)' } else { '' }) + $(if (-not $sfc.Parsed.VerifyComplete) { '; WARNING: no "Verify complete" line' } else { '' })) | Out-Null
            if ($viol.Count -gt 0 -and -not $fp) { $Context.Flags['integrity.sfc_violations'] = $true }
        } | Out-Null
        # Keep the result on the stick for the next runs' decision.
        if ($ih.RecPath) {
            Invoke-AutCheck -Stage 'S03' -Module 'Integrity' -Name 'full scan record' -Context $Context -Block {
                $dm = $null; if ($sec.Contains('Dism')) { $dm = $sec.Dism }
                $sf = $null; if ($sec.Contains('Sfc')) { $sf = $sec.Sfc }
                $recNew = ConvertTo-AutIntegrityRecord -Dism $dm -Sfc $sf -Fingerprint $ih.Fpr -KnownFalsePositive ([bool]$ih.Fp) -RunId ([string]$Context.RunId)
                Write-AutStateFile -Path $ih.RecPath -Data $recNew | Out-Null
                Write-AutEvent -Stage 'S03' -Module 'Integrity' -Kind 'info' -Target 'full scan record' -After $recNew -Message ('full scan result kept for the next runs: healthy=' + $recNew.healthy) | Out-Null
            } | Out-Null
        }
}

Export-ModuleMember -Function Invoke-AutSecurityAudits, Start-AutIntegrityPhase, Complete-AutIntegrityPhase
