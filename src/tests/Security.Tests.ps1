# P9 tests: Integrity / Signatures / Winbindex / Persistence / Tamper / Queue.
# Parsers use documented formats (KB928228, Winbindex data layout, netsh);
# live checks are read-only and unelevated.
foreach ($fm in 'Integrity', 'Signatures', 'Winbindex', 'Persistence', 'Tamper') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }

# --- integrity -----------------------------------------------------------------------
Invoke-AutTest 'P9.1 CBS [SR] parse: clean run (KB928228 format)' {
    $t = "2026-11-26 01:00:00, Info                  CSI    00000008 [SR] Verifying 100 components`r`n2026-11-26 01:00:00, Info                  CSI    00000009 [SR] Beginning Verify and Repair transaction`r`n2026-11-26 01:00:05, Info                  CSI    0000000a [SR] Verify complete`r`n2026-11-26 01:00:05, Info                  CBS    unrelated line"
    $p = ConvertFrom-AutSfcCbsLines -Text $t
    Assert-Equal 3 $p.SrLines; Assert-Equal 100 $p.Verified; Assert-Equal 0 @($p.Violations).Count; Assert-True $p.VerifyComplete
}
Invoke-AutTest 'P9.1 CBS [SR] parse: violations detected' {
    $t = "x, Info CSI 1 [SR] Repairing corrupted file \??\C:\Windows\System32\foo.dll from store`r`nx, Info CSI 2 [SR] Cannot repair member file [l:20]'bar.dll'`r`nx, Info CSI 3 [SR] Verify complete"
    Assert-Equal 2 @((ConvertFrom-AutSfcCbsLines -Text $t).Violations).Count
}
Invoke-AutTest 'P9.1 known 24H2 WebView2 SFC false positive (before 26100.2152 only)' {
    $v = @('[SR] Repairing corrupted file \??\C:\Program Files (x86)\Microsoft\EdgeWebView\Application\x\msedgewebview2.exe')
    Assert-True (Test-AutKnownSfcFalsePositive -Build 26100 -Ubr 2000 -Violations $v) 'not flagged as known FP'
    Assert-True (-not (Test-AutKnownSfcFalsePositive -Build 26100 -Ubr 2152 -Violations $v)) 'flagged after the fix'
    Assert-True (-not (Test-AutKnownSfcFalsePositive -Build 26100 -Ubr 2000 -Violations @('[SR] Cannot repair member file ntdll.dll'))) 'non-WebView flagged as FP'
}
Invoke-AutTest 'P9.1 CBS tail read: offset and rollover' {
    $f = Join-Path $global:AutTestTemp 'cbs.log'
    [IO.File]::WriteAllText($f, "old line`r`n")
    $off = Get-AutCbsLogLength -Path $f
    [IO.File]::AppendAllText($f, "new [SR] line`r`n")
    $t = Read-AutCbsLogTail -Offset $off -Path $f
    Assert-True (-not $t.Rolled); Assert-True ($t.Text -notmatch 'old line'); Assert-True ($t.Text -match 'new \[SR\]')
    $r = Read-AutCbsLogTail -Offset 999999 -Path $f
    Assert-True $r.Rolled 'shrunk file not treated as rollover'
}

# --- signatures --------------------------------------------------------------------------
Invoke-AutTest 'P9.2 command-line path parsing (service / driver / Run forms)' {
    $ex = { param($p) @('C:\Program Files\Foo App\bar.exe', 'C:\Windows\System32\svchost.exe') -contains $p }
    Assert-Equal 'C:\Windows\System32\svchost.exe' (ConvertFrom-AutCommandLinePath -CommandLine 'C:\Windows\System32\svchost.exe -k netsvcs -p' -Exists $ex)
    Assert-Equal 'C:\Program Files\Foo App\bar.exe' (ConvertFrom-AutCommandLinePath -CommandLine '"C:\Program Files\Foo App\bar.exe" /tray' -Exists $ex)
    Assert-Equal 'C:\Program Files\Foo App\bar.exe' (ConvertFrom-AutCommandLinePath -CommandLine 'C:\Program Files\Foo App\bar.exe /tray' -Exists $ex)
    Assert-Equal ($env:SystemRoot + '\System32\drivers\x.sys') (ConvertFrom-AutCommandLinePath -CommandLine '\SystemRoot\System32\drivers\x.sys' -Exists $ex)
    Assert-Equal ($env:SystemRoot + '\system32\drivers\y.sys') (ConvertFrom-AutCommandLinePath -CommandLine 'system32\drivers\y.sys' -Exists $ex)
    Assert-Equal 'C:\Windows\x.sys' (ConvertFrom-AutCommandLinePath -CommandLine '\??\C:\Windows\x.sys' -Exists $ex)
    Assert-True ($null -eq (ConvertFrom-AutCommandLinePath -CommandLine '' -Exists $ex)) 'empty'
}
Invoke-AutTest 'P9.2 live: notepad.exe is validly signed (catalog-aware cmdlet)' {
    $s = Test-AutFileSignature -Path (Join-Path $env:SystemRoot 'System32\notepad.exe')
    if (-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\notepad.exe'))) { return }
    Assert-Equal 'Valid' $s.Status
    Assert-True (-not $s.Suspicious) 'notepad flagged'
}
Invoke-AutTest 'P9.2 live: a missing file is reported Missing' {
    Assert-Equal 'Missing' (Test-AutFileSignature -Path 'C:\no\such\file.exe').Status
}
Invoke-AutTest 'P9.2 sigcheck absent -> skipped with a reason' {
    $r = Invoke-AutSigcheck -ToolRoot $global:AutTestRoot -Path 'C:\x.exe'
    Assert-True (-not $r.Ran); Assert-True ($r.Reason -match 'not on the stick')
}

# --- winbindex (layout per research: keyed by lowercase sha256, fileInfo + windowsVersions) ---
Invoke-AutTest 'P9.3 Winbindex: hash match / no match on the documented layout' {
    $json = '{"' + ('a' * 64) + '":{"fileInfo":{"sha256":"' + ('a' * 64) + '","signingStatus":"Unsigned","size":1},"windowsVersions":{"11-24H2":{"KB5044384":{}},"10-22H2":{"BASE":{}}}}}'
    $m = Find-AutWinbindexHash -Json $json -Sha256 ('A' * 64)
    Assert-True $m.Match 'uppercase hash not matched'
    Assert-Equal 2 @($m.Versions).Count
    Assert-True (-not (Find-AutWinbindexHash -Json $json -Sha256 ('b' * 64)).Match) 'false match'
}
Invoke-AutTest 'P9.3 Winbindex: gzip decode round-trip and cache hit (no network)' {
    $cache = Join-Path $global:AutTestTemp 'wbx'; New-Item -ItemType Directory $cache -Force | Out-Null
    $text = '{"k":1}'
    $ms = New-Object IO.MemoryStream; $gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionMode]::Compress); $b = [Text.Encoding]::UTF8.GetBytes($text); $gz.Write($b, 0, $b.Length); $gz.Dispose()
    [IO.File]::WriteAllBytes((Join-Path $cache 'cached.dll.json.gz'), $ms.ToArray())
    $d = Get-AutWinbindexData -FileName 'Cached.DLL' -CacheDir $cache -Offline
    Assert-True ($d.Ok -and $d.FromCache) 'cache not used'
    Assert-Equal $text $d.Json
    Assert-True (-not (Get-AutWinbindexData -FileName 'other.dll' -CacheDir $cache -Offline).Ok) 'offline fetch did not refuse'
}

# --- persistence -----------------------------------------------------------------------------
Invoke-AutTest 'P9.4 heuristics flag encoded PowerShell, mshta, user-writable and missing targets' {
    $h = Get-AutPersistenceHeuristics -ToolRoot $global:AutTestRoot
    Assert-True (@(Get-AutCommandFlags -Command 'powershell.exe -NoP -enc SQBFAFgA' -Target 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -Heuristics $h) -contains 'encoded PowerShell command') 'enc'
    Assert-True (@(Get-AutCommandFlags -Command 'mshta.exe http://x/y.hta' -Target 'C:\Windows\System32\mshta.exe' -Heuristics $h) -contains 'mshta (HTML application host)') 'mshta'
    Assert-True (@(Get-AutCommandFlags -Command 'x' -Target (Join-Path $env:APPDATA 'evil\a.exe') -Heuristics $h) -contains 'target in a user-writable folder') 'appdata'
    Assert-True (@(Get-AutCommandFlags -Command 'x' -Target 'C:\gone.exe' -Heuristics $h -TargetExists $false) -contains 'target file is missing') 'missing'
    Assert-Equal 0 @(Get-AutCommandFlags -Command '"C:\Program Files\App\app.exe" /min' -Target 'C:\Program Files\App\app.exe' -Heuristics $h).Count 'clean entry flagged'
}
Invoke-AutTest 'P9.4 live: persistence enumeration completes (read-only)' {
    $p = Get-AutPersistence -ToolRoot $global:AutTestRoot
    Assert-True (@($p.Items).Count -ge 1) 'no autostart items at all'
}

Invoke-AutTest 'P9.4 regression: ReadAndExecute is NOT write access; a Users write ACE is' {
    $d = Join-Path $global:AutTestTemp ('acl_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $d | Out-Null
    # Access section only (Set-Acl also writes the SACL, which needs SeSecurityPrivilege).
    $di = New-Object IO.DirectoryInfo($d)
    $acl = $di.GetAccessControl([Security.AccessControl.AccessControlSections]::Access)
    $acl.SetAccessRuleProtection($true, $false)   # this test folder only: drop inherited ACEs
    $me = [Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule($me, 'FullControl', 'Allow')))
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')), 'ReadAndExecute', 'Allow')))
    $di.SetAccessControl($acl)
    Assert-True (-not (Test-AutFolderWritableByUsers -Folder $d)) 'ReadAndExecute counted as writable'
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')), 'CreateFiles', 'Allow')))
    $di.SetAccessControl($acl)
    Assert-True (Test-AutFolderWritableByUsers -Folder $d) 'CreateFiles not counted as writable'
}
Invoke-AutTest 'P9.4 regression (VM broken-1): an INTERACTIVE write ACE (C:\Users\Public layout) is user-writable' {
    $d = Join-Path $global:AutTestTemp ('acl_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $d | Out-Null
    $di = New-Object IO.DirectoryInfo($d)
    $acl = $di.GetAccessControl([Security.AccessControl.AccessControlSections]::Access)
    $acl.SetAccessRuleProtection($true, $false)
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().User, 'FullControl', 'Allow')))
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier('S-1-5-4')), 'Modify', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
    $di.SetAccessControl($acl)
    Assert-True (Test-AutFolderWritableByUsers -Folder $d) 'INTERACTIVE Modify not counted as writable'
    if (Test-Path -LiteralPath 'C:\Users\Public\Libraries') { Assert-True (Test-AutFolderWritableByUsers -Folder 'C:\Users\Public\Libraries') 'live C:\Users\Public\Libraries not flagged' }
}
Invoke-AutTest 'P9.4 regression (live G16): Defender platform folder is not user-writable' {
    $p = Get-ChildItem -LiteralPath 'C:\ProgramData\Microsoft\Windows Defender\Platform' -Directory -ErrorAction SilentlyContinue | Select-Object -First 1   # presence test
    if ($null -eq $p) { return }
    Assert-True (-not (Test-AutFolderWritableByUsers -Folder $p.FullName)) ('flagged: ' + $p.FullName)
}
Invoke-AutTest 'P9.2 regression: .lnk / unknown extension paths with spaces resolve' {
    $ex = { param($p) @('C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup\Tailscale.lnk', 'C:\WINDOWS\system32\GameMon.des') -contains $p }
    Assert-Equal 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup\Tailscale.lnk' (ConvertFrom-AutCommandLinePath -CommandLine 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Startup\Tailscale.lnk' -Exists $ex)
    Assert-Equal 'C:\WINDOWS\system32\GameMon.des' (ConvertFrom-AutCommandLinePath -CommandLine 'C:\WINDOWS\system32\GameMon.des -service' -Exists $ex)
}

# --- tamper -------------------------------------------------------------------------------------
Invoke-AutTest 'P9.5 WinHTTP proxy text: detected by host:port, not by words' {
    Assert-True (-not (ConvertFrom-AutWinHttpProxyText -Text "Current WinHTTP proxy settings:`r`n`r`n    Direct access (no proxy server).").ProxyFound) 'false positive'
    $p = ConvertFrom-AutWinHttpProxyText -Text "Current WinHTTP proxy settings:`r`n    Proxy Server(s) :  proxy.corp.local:8080`r`n    Bypass List     :  (none)"
    Assert-True $p.ProxyFound 'proxy not found'
    Assert-Equal 'proxy.corp.local:8080' $p.Endpoints[0]
}
Invoke-AutTest 'P9.5 live: hosts, DNS, admins, WinHTTP read without errors' {
    $h = Get-AutHostsEntries; Assert-True $h.Exists 'no hosts file'
    Assert-True (@(Get-AutDnsPerAdapter).Count -ge 0) 'dns'
    $a = Get-AutLocalAdmins; Assert-True (@($a.Members).Count -ge 1) ('no admins: ' + $a.Error)
    $w = Get-AutWinHttpProxy -ArtifactDir $global:AutTestTemp; Assert-True ($null -ne $w.Method) 'no method'
}

# --- decision queue -----------------------------------------------------------------------------
Invoke-AutTest 'P6.4 queue: answers map; default on Enter; skip leaves pending' {
    $o = @('Ignore', 'Trust', 'Investigate')
    Assert-Equal 'Investigate' (Get-AutAnswer -Reply '' -Options $o -Default 'Investigate')
    Assert-Equal 'Trust' (Get-AutAnswer -Reply '2' -Options $o -Default 'Investigate')
    Assert-Equal 'Ignore' (Get-AutAnswer -Reply 'ignore' -Options $o -Default 'Investigate')
    Assert-True ($null -eq (Get-AutAnswer -Reply 'skip' -Options $o -Default 'Investigate')) 'skip'
    Assert-Equal 'invalid' (Get-AutAnswer -Reply '9' -Options $o -Default 'Investigate')
}
Invoke-AutTest 'P6.4 queue: add de-duplicates; pending items persist and reload' {
    $dir = Join-Path $global:AutTestTemp ('q_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory $dir | Out-Null
    Start-AutLog -RunFolder $dir -RunId 'q' | Out-Null
    $c = @{ RunId = 'q' }
    Add-AutDecision -Context $c -Id 'a' -Stage 'S03' -Question 'q?' -Options @('x', 'y') -Default 'x' | Out-Null
    Add-AutDecision -Context $c -Id 'a' -Stage 'S03' -Question 'q?' -Options @('x', 'y') -Default 'x' | Out-Null
    Assert-Equal 1 $c.DecisionQueue.Count
    Assert-Throws { Add-AutDecision -Context $c -Id 'b' -Stage 'S03' -Question 'q' -Options @('x') -Default 'z' } -Like '*not one of the options*'
    Save-AutPendingDecisions -StateDir $dir -Items @($c.DecisionQueue)
    $back = @(Read-AutPendingDecisions -StateDir $dir)
    Assert-Equal 1 $back.Count; Assert-Equal 'a' $back[0].id
    $r = Show-AutDecisionQueue -Context $c -Items $back -NonInteractive
    Assert-Equal 1 @($r.Pending).Count
}

# --- 2026-11-28 VM broken-2: dead DNS, firewall off ------------------------------------
foreach ($fm in 'Dns', 'Firewall') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }
Invoke-AutTest 'P13 dead DNS (VM broken-2): static DNS that does not answer -> back to the network DHCP DNS; else report' {
    $p = Get-AutDeadDnsPlan -Servers @('10.255.255.1', '10.255.255.2') -Answers @{ '10.255.255.1' = $false; '10.255.255.2' = $false; '10.0.2.3' = $true } -Static $true -DhcpServers @('10.0.2.3')
    Assert-True $p.Dead 'dead not seen'; Assert-Equal 'ResetToDhcp' $p.Action $p.Why
    $p = Get-AutDeadDnsPlan -Servers @('10.255.255.1') -Answers @{ '10.255.255.1' = $false; '10.0.2.3' = $false } -Static $true -DhcpServers @('10.0.2.3')
    Assert-Equal 'Report' $p.Action 'no answering DHCP DNS and no default given: report only'
    $p = Get-AutDeadDnsPlan -Servers @('10.0.2.3') -Answers @{ '10.0.2.3' = $false } -Static $false -DhcpServers @('10.0.2.3')
    Assert-Equal 'Report' $p.Action 'DHCP DNS dead, no default given: report'
    $p = Get-AutDeadDnsPlan -Servers @('192.168.1.1', '10.255.255.1') -Answers @{ '192.168.1.1' = $true; '10.255.255.1' = $false } -Static $true -DhcpServers @()
    Assert-True (-not $p.Dead) 'one answering server = not dead'
    Assert-True (-not (Get-AutDeadDnsPlan -Servers @() -Answers @{}).Dead) 'no servers = not this rule'
}
Invoke-AutTest 'P13 dead DNS [OP 2026-12-04]: network DNS dead too -> the default DNS (8.8.8.8) when it answers; DHCP still preferred' {
    $d = @('8.8.8.8', '8.8.4.4')
    $p = Get-AutDeadDnsPlan -Servers @('10.0.2.3') -Answers @{ '10.0.2.3' = $false; '8.8.8.8' = $true; '8.8.4.4' = $true } -Static $false -DhcpServers @('10.0.2.3') -DefaultServers $d
    Assert-Equal 'SetDefault' $p.Action ('dead DHCP DNS: ' + $p.Why)
    $p = Get-AutDeadDnsPlan -Servers @('10.255.255.1') -Answers @{ '10.255.255.1' = $false; '10.0.2.3' = $false; '8.8.8.8' = $true } -Static $true -DhcpServers @('10.0.2.3') -DefaultServers $d
    Assert-Equal 'SetDefault' $p.Action 'dead static + dead DHCP'
    $p = Get-AutDeadDnsPlan -Servers @('10.255.255.1') -Answers @{ '10.255.255.1' = $false; '10.0.2.3' = $true; '8.8.8.8' = $true } -Static $true -DhcpServers @('10.0.2.3') -DefaultServers $d
    Assert-Equal 'ResetToDhcp' $p.Action 'the network''s own DNS comes first'
    $p = Get-AutDeadDnsPlan -Servers @('10.0.2.3') -Answers @{ '10.0.2.3' = $false; '8.8.8.8' = $false; '8.8.4.4' = $false } -Static $false -DhcpServers @('10.0.2.3') -DefaultServers $d
    Assert-Equal 'Report' $p.Action 'nothing answers: no DNS path at all'
    $p = Get-AutDeadDnsPlan -Servers @() -Answers @{ '8.8.8.8' = $true } -DefaultServers $d
    Assert-Equal 'SetDefault' $p.Action 'no DNS configured at all'
    $src = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\Dns.psm1'))
    Assert-True ($src -notmatch '208\.67\.') 'OpenDNS addresses are gone (replaced by settings.json dns)'
    Assert-True ($src -match 'Test-AutDnsServersAnswer -Servers @\(@\(\$a\.Servers\) \+ @\(\$src\.DhcpServers\) \+ @\(\$def\.V4\)') 'the default DNS is probed with the rest'
    Assert-True ([IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\Preflight.psm1')) -notmatch '\[Net\.Dns\]') 'no .NET DNS lookups (operator 2026-12-04)'
}
Invoke-AutTest 'P5 firewall profiles (VM broken-2): OFF -> Enable, unless Group Policy or another firewall owns it' {
    $off = @([pscustomobject]@{ Name = 'Public'; Enabled = $false; PolicyEnabled = $null }, [pscustomobject]@{ Name = 'Private'; Enabled = $true; PolicyEnabled = $null })
    $p = @(Get-AutFirewallProfilePlan -Profiles $off)
    Assert-Equal 'Enable' @($p | Where-Object { $_.Name -eq 'Public' })[0].Action
    Assert-Equal 'None' @($p | Where-Object { $_.Name -eq 'Private' })[0].Action
    Assert-Equal 'Report' @(Get-AutFirewallProfilePlan -Profiles @([pscustomobject]@{ Name = 'Public'; Enabled = $false; PolicyEnabled = 0 }))[0].Action 'policy off must not be overridden'
    Assert-Equal 'Report' @(Get-AutFirewallProfilePlan -Profiles $off -ThirdParty @('ZoneAlarm Firewall'))[0].Action 'third-party firewall owns it'
    Assert-Equal 'Report' @(Get-AutFirewallProfilePlan -Profiles $off -Managers @([pscustomobject]@{ Name = 'TinyWall'; Note = '' }))[0].Action 'firewall manager present'
}
Invoke-AutTest 'P5 firewall profile state (bug check 2026-12-01): Group Policy wins over the local registry value, as in the ActiveStore' {
    Assert-True (Get-AutFirewallEffectiveEnabled -Local $true -Policy $null) 'no policy: local on'
    Assert-True (-not (Get-AutFirewallEffectiveEnabled -Local $false -Policy $null)) 'no policy: local off'
    Assert-True (-not (Get-AutFirewallEffectiveEnabled -Local $true -Policy 0)) 'policy off beats local on'
    Assert-True (Get-AutFirewallEffectiveEnabled -Local $false -Policy 1) 'policy on beats local off'
    # and the plan that follows: policy off stays a report, never an Enable
    $eff = Get-AutFirewallEffectiveEnabled -Local $true -Policy 0
    Assert-Equal 'Report' @(Get-AutFirewallProfilePlan -Profiles @([pscustomobject]@{ Name = 'Public'; Enabled = $eff; PolicyEnabled = 0 }))[0].Action 'policy off is reported, not overridden'
}
Invoke-AutTest 'P5 firewall profiles live (read only): state and Security Center read without error' {
    $s = @(Get-AutFirewallProfileState)
    Assert-True ($s.Count -ge 3) ('profiles: ' + $s.Count)
    $null = @(Get-AutThirdPartyFirewalls)
    # 2026-12-01: the registry read must give what Get-NetFirewallProfile gives.
    foreach ($p in @(Get-NetFirewallProfile)) {
        $m = @($s | Where-Object { $_.Name -eq [string]$p.Name })
        Assert-Equal 1 $m.Count ('profile ' + $p.Name + ' missing')
        Assert-Equal ([string]$p.Enabled -eq 'True') $m[0].Enabled ('profile ' + $p.Name + ' Enabled differs')
    }
}
Invoke-AutTest 'P13 DNS probe (VM broken-4 run time; R03-C nslookup 2026-12-06): answer read from nslookup output, all servers at once within the cap' {
    # nslookup output as printed by Windows (English; the check reads addresses only).
    $ok = "Server:  dns.google`r`nAddress:  8.8.8.8`r`n`r`nName:    e13678.dscb.akamaiedge.net`r`nAddresses:  2600:1406:3a00:293::356e`r`n          23.45.67.89`r`nAliases:  www.microsoft.com`r`n"
    Assert-True (Test-AutNslookupAnswered -Text $ok -Server '8.8.8.8') 'an answer address'
    Assert-True (-not (Test-AutNslookupAnswered -Text "Server:  UnKnown`r`nAddress:  10.255.255.1`r`n`r`nDNS request timed out.`r`n    timeout was 1 seconds.`r`n" -Server '10.255.255.1')) 'timed out: only the server address'
    Assert-True (-not (Test-AutNslookupAnswered -Text "Server:  UnKnown`r`nAddress:  127.0.0.1`r`n`r`n" -Server '127.0.0.1')) 'REFUSED / NXDOMAIN (stderr only)'
    Assert-True (-not (Test-AutNslookupAnswered -Text '' -Server '1.1.1.1')) 'no output'
    Assert-True (Test-AutNslookupAnswered -Text "Serveur :   UnKnown`r`nAddress:  2001:4860:4860::8888`r`n`r`nNom :    x`r`nAddress:  1.2.3.4`r`n" -Server '2001:4860:4860::8888') 'IPv6 server, translated labels'
    Assert-True ([IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\Dns.psm1')) -notmatch 'UdpClient') 'no .NET socket DNS left (OP rule)'
    # Live, read only: three silent/odd targets together must end inside the
    # cap (not 3 x 20 s); every input is a key; a non-address is $false.
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Test-AutDnsServersAnswer -Servers @('127.0.0.1', '127.0.0.1', 'not-an-ip', '::1') -TimeoutMs 1500
    $ms = $sw.ElapsedMilliseconds
    Assert-True ($ms -lt 3500) ('probe took ' + $ms + ' ms')
    Assert-Equal 3 $r.Count 'keys (duplicates folded)'
    Assert-True ($r.ContainsKey('127.0.0.1') -and $r.ContainsKey('::1')) 'keys'
    Assert-True (-not $r['not-an-ip']) 'not an address'
    Assert-True (-not (Test-AutDnsServersAnswer -Servers @()).Count) 'no servers'
}
Invoke-AutTest 'P13 DNS probe live (R03-C nslookup 2026-12-06): a silent address is a no within the cap; the PC''s own DNS agrees with the Windows resolver' {
    # The 2026-12-01 fake-server loop cannot drive nslookup: Windows nslookup
    # ignores -port (a query to 8.8.8.8 with -port=5354 still answered), and
    # this host's firewall drops loopback UDP between two processes (checked
    # 2026-12-06; no rule is added - host security stays as it is).
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = Test-AutDnsServersAnswer -Servers @('127.42.0.53') -TimeoutMs 1500
    Assert-True (-not $r['127.42.0.53']) 'nothing listens there: must not count as answering'
    Assert-True ($sw.ElapsedMilliseconds -lt 3000) ('silent probe took ' + $sw.ElapsedMilliseconds + ' ms')
    $own = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { $_.ServerAddresses } | Where-Object { $_ } | Select-Object -Unique)   # presence test: no adapter with DNS = none
    $online = $true; try { $null = Resolve-DnsName -Name 'www.microsoft.com' -Type A -DnsOnly -ErrorAction Stop } catch { $online = $false }
    if ($own.Count -gt 0) {
        $sw.Restart()
        $a = Test-AutDnsServersAnswer -Servers $own
        $yes = @($a.Keys | Where-Object { $a[$_] })
        Assert-True ($sw.ElapsedMilliseconds -lt 11500) ('own DNS probe took ' + $sw.ElapsedMilliseconds + ' ms')   # cap 10 s (r5 2026-12-07)
        if ($online) { Assert-True ($yes.Count -gt 0) ('Windows resolves names, but no own DNS server answered nslookup: ' + ($own -join ', ')) }
    }
}
Invoke-AutTest 'P9.5 hosts (VM broken-3): WU download hosts blocked + bank redirect flagged; ad-block and LAN lines not' {
    Assert-Equal 'blocks_updates' (ConvertTo-AutHostsFinding -Line '0.0.0.0 download.windowsupdate.com').Kind
    Assert-Equal 'blocks_updates' (ConvertTo-AutHostsFinding -Line '0.0.0.0 tlu.dl.delivery.mp.microsoft.com').Kind
    Assert-Equal 'redirect' (ConvertTo-AutHostsFinding -Line '203.0.113.7 www.paypal.com').Kind
    Assert-Equal 'block' (ConvertTo-AutHostsFinding -Line '0.0.0.0 ads.example.com # adblock').Kind
    Assert-Equal 'local' (ConvertTo-AutHostsFinding -Line '192.168.1.10 nas.local').Kind
    Assert-Equal 'other' (ConvertTo-AutHostsFinding -Line 'garbage').Kind
}
Invoke-AutTest 'P13 dead proxy (VM broken-2 re-test): endpoints parse; dead + direct OK -> Disable; working, offline-anyway, policy, PAC -> not' {
    $e = @(ConvertTo-AutProxyEndpoint -Text 'http=127.0.0.1:8899;https=127.0.0.1:8899')
    Assert-Equal 1 $e.Count 'duplicate endpoint not merged'; Assert-Equal 8899 $e[0].Port
    Assert-Equal 'proxy.corp' @(ConvertTo-AutProxyEndpoint -Text 'proxy.corp')[0].Host
    $dead = @([pscustomobject]@{ Host = '127.0.0.1'; Port = 8899; Answers = $false })
    $live = @([pscustomobject]@{ Host = '10.0.0.5'; Port = 3128; Answers = $true })
    $p = @(Get-AutProxyRepairPlan -WinHttpEndpoints $dead -UserEnabled $true -UserEndpoints $dead -DirectOk $true)
    Assert-Equal 'Disable' @($p | Where-Object { $_.Target -eq 'WinHTTP' })[0].Action
    Assert-Equal 'Disable' @($p | Where-Object { $_.Target -eq 'User' })[0].Action
    Assert-Equal 'None' @(Get-AutProxyRepairPlan -WinHttpEndpoints $live -DirectOk $true)[0].Action 'working proxy'
    Assert-Equal 'Report' @(Get-AutProxyRepairPlan -WinHttpEndpoints $dead -DirectOk $false)[0].Action 'no direct internet either'
    Assert-Equal 'Report' @(Get-AutProxyRepairPlan -UserEnabled $true -UserEndpoints $dead -UserPolicy $true -DirectOk $true)[0].Action 'policy proxy'
    Assert-Equal 'Report' @(Get-AutProxyRepairPlan -UserPac 'http://wpad/wpad.dat' -DirectOk $true)[0].Action 'PAC script'
    Assert-Equal 0 @(Get-AutProxyRepairPlan -DirectOk $true).Count 'no proxy = nothing'
}
Invoke-AutTest 'P13 proxy policy + machine WinHTTP (live G16, read only): no policy on a normal PC; legacy show proxy parses' {
    Assert-True (-not (Test-AutProxyPolicy)) 'a clean policy key must not count as a proxy policy'
    $m = Get-AutWinHttpMachineProxy -ArtifactDir $global:AutTestTemp
    Assert-Equal 0 $m.ExitCode 'netsh winhttp show proxy'
    Assert-True (-not (ConvertFrom-AutWinHttpProxyText -Text "Current WinHTTP proxy settings:`r`n`r`n    Direct access (no proxy server).").ProxyFound) 'Direct access parsed as a proxy'
}
