# Dns.psm1 - the DNS rule and the dead-DNS repair.
#   - default DNS is 8.8.8.8 / 8.8.4.4 until the user changes settings.json dns.
#   - names are resolved with Windows' own DNS client (Resolve-DnsName / nslookup),
#     never .NET - the user's call.
#   - an adapter counts as "local DNS" (left alone) when ANY server is private (10/8,
#     172.16/12, 192.168/16, 169.254/16, 127/8, fc00::/7, fe80::/10, ::1) or is the
#     gateway. 100.64/10 isn't private. The fec0:0:0:ffff::1-3 placeholders are ignored.
#   - otherwise the tool's DNS goes on (IPv6 only with a global IPv6 address); laptops
#     are report only until the user answers D-02.
#   - every new server is checked with Resolve-DnsName; any failure -> that adapter
#     goes back to the S04 snapshot. Losing encrypted DNS (DoH) gets a note in the report.

Set-StrictMode -Version 2.0
$script:DohKnown = @('1.1.1.1', '1.0.0.1', '8.8.8.8', '8.8.4.4', '9.9.9.9', '149.112.112.112', '2606:4700:4700::1111', '2606:4700:4700::1001', '2001:4860:4860::8888', '2001:4860:4860::8844', '2620:fe::fe', '2620:fe::9')
$script:VirtualPattern = '(?i)hyper-v|virtual|vmware|virtualbox|vbox|tailscale|wireguard|wintun|tap-|openvpn|zerotier|loopback|bluetooth|wan miniport|protonvpn'

function Get-AutDohKnown {
    # Resolvers on Windows' built-in DoH list (Cloudflare, Google, Quad9).
    return $script:DohKnown
}

function Test-AutPrivateAddress {
    # Pure.
    param([Parameter(Mandatory = $true)][string]$Address)
    $ip = $null
    if (-not [Net.IPAddress]::TryParse($Address.Split('%')[0], [ref]$ip)) { return $false }
    $b = $ip.GetAddressBytes()
    if ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) {
        if ($b[0] -eq 10 -or $b[0] -eq 127) { return $true }
        if ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) { return $true }
        if ($b[0] -eq 192 -and $b[1] -eq 168) { return $true }
        if ($b[0] -eq 169 -and $b[1] -eq 254) { return $true }
        return $false
    }
    if ($ip.Equals([Net.IPAddress]::IPv6Loopback)) { return $true }
    if (($b[0] -band 0xFE) -eq 0xFC) { return $true }               # fc00::/7
    if ($b[0] -eq 0xFE -and ($b[1] -band 0xC0) -eq 0x80) { return $true }   # fe80::/10
    return $false
}

function Test-AutPlaceholderDns {
    param([string]$Address)
    return ($Address -match '^(?i)fec0:0:0:ffff::[123]$')
}

function Get-AutDnsVerdict {
    # Pure. Local DNS or public, and whether a DoH-capable resolver is in use.
    param([string[]]$Servers = @(), [string[]]$Gateways = @())
    $real = @($Servers | Where-Object { $_ -and -not (Test-AutPlaceholderDns -Address $_) })
    if ($real.Count -eq 0) { return [pscustomobject]@{ Local = $false; Reason = 'no DNS server configured'; DohLost = $false } }
    foreach ($s in $real) {
        if ((Test-AutPrivateAddress -Address $s) -or ($Gateways -contains $s)) { return [pscustomobject]@{ Local = $true; Reason = ('local-network DNS ' + $s + ': left alone'); DohLost = $false } }
    }
    $doh = @($real | Where-Object { $script:DohKnown -contains $_ }).Count -gt 0
    return [pscustomobject]@{ Local = $false; Reason = ('public DNS only (' + ($real -join ', ') + ')'); DohLost = $doh }
}

function Get-AutRegistryGateways {
    # Read only. IPv4 default gateways of one adapter from its Tcpip Interfaces key
    # (DhcpDefaultGateway with DHCP, else DefaultGateway).
    param([Parameter(Mandatory = $true)][string]$InterfaceGuid)
    $k = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\' + $InterfaceGuid
    if (-not (Test-Path -LiteralPath $k)) { return @() }
    $i = Get-Item -LiteralPath $k
    $dhcp = ([int]$(if ($null -ne $i.GetValue('EnableDHCP')) { $i.GetValue('EnableDHCP') } else { 0 })) -eq 1
    $v = $(if ($dhcp) { $i.GetValue('DhcpDefaultGateway') } else { $i.GetValue('DefaultGateway') })
    return @(@($v) | ForEach-Object { [string]$_ } | Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' -and $_ -ne '0.0.0.0' } | Select-Object -Unique)
}

function Get-AutDnsAdapters {
    # Read only. Up, physical, has a default gateway, not virtual / VPN.
    $ErrorActionPreference = 'Stop'
    $out = New-Object System.Collections.ArrayList
    # Each row carries per-call timings (TimingsMs) - this check was slow on the VM.
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $up = @(Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' })
    $tAdapter = [int64]$sw.ElapsedMilliseconds
    foreach ($a in $up) {
        if (([string]$a.InterfaceDescription + ' ' + [string]$a.Name) -match $script:VirtualPattern) { continue }
        $sw.Restart()
        # Gateway from the adapter's Tcpip registry key first (what ipconfig shows) -
        # Get-NetIPConfiguration took 1.3-6 s per adapter and Get-NetRoute 22 s cold on a
        # busy VM. Get-NetRoute only when the registry has nothing (IPv6-only networks).
        # "Up" still comes from Get-NetAdapter; the registry keeps stale values.
        $gw = @(Get-AutRegistryGateways -InterfaceGuid ([string]$a.InterfaceGuid))
        $gwFrom = 'registry'
        if ($gw.Count -eq 0) { $gwFrom = 'route'; $gw = @(Get-NetRoute -InterfaceIndex $a.ifIndex -DestinationPrefix '0.0.0.0/0', '::/0' -PolicyStore ActiveStore -ErrorAction SilentlyContinue | Where-Object { $_ } | ForEach-Object { [string]$_.NextHop } | Select-Object -Unique) }   # presence test (no default route = no gateway)
        $tRoute = [int64]$sw.ElapsedMilliseconds
        if ($gw.Count -eq 0) { continue }
        $sw.Restart()
        $dns = @(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex | ForEach-Object { $_.ServerAddresses } | ForEach-Object { [string]$_ })
        $tDns = [int64]$sw.ElapsedMilliseconds; $sw.Restart()
        $v6g = @(Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { $_.PrefixOrigin -ne 'WellKnown' -and -not ([string]$_.IPAddress).StartsWith('fe80') -and -not (Test-AutPrivateAddress -Address ([string]$_.IPAddress)) }).Count -gt 0   # presence test (no IPv6 = none)
        $tV6 = [int64]$sw.ElapsedMilliseconds
        [void]$out.Add([pscustomobject]@{ Name = [string]$a.Name; Index = [int]$a.ifIndex; Description = [string]$a.InterfaceDescription; Gateways = $gw; Servers = $dns; GlobalIPv6 = $v6g; TimingsMs = ('netadapter ' + $tAdapter + ', gateway (' + $gwFrom + ') ' + $tRoute + ', dnsclient ' + $tDns + ', ipv6 ' + $tV6) })
    }
    return $out.ToArray()
}

function Test-AutAlreadyToolDns {
    # Pure. Already on exactly the tool's DNS -> nothing to change.
    param([string[]]$Servers = @(), [string[]]$V4 = @(), [string[]]$V6 = @())
    $real = @($Servers | Where-Object { $_ -and -not (Test-AutPlaceholderDns -Address $_) })
    if ($real.Count -eq 0 -or @($V4).Count -eq 0) { return $false }
    $all = @(@($V4) + @($V6))
    if (@($real | Where-Object { $all -notcontains $_ }).Count -gt 0) { return $false }
    return (@($V4 | Where-Object { $real -notcontains $_ }).Count -eq 0)
}

function Get-AutToolDnsTargets {
    # The tool's DNS for one adapter (settings.json dns), IPv6 only with a global IPv6 address.
    param($Config, [bool]$GlobalIPv6)
    $d = Get-AutDefaultDns -Config $Config
    if ($GlobalIPv6) { return @(@($d.V4) + @($d.V6)) }
    return @($d.V4)
}

function Set-AutToolDns {
    # Sets the servers on one adapter and checks them; undoes it if anything fails.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$Adapter, [Parameter(Mandatory = $true)][string[]]$Targets, [object[]]$SnapshotEntries = @())
    Assert-AutWriteAllowed -Context $Context -What ('DNS on ' + $Adapter.Name)
    $targets = @($Targets)
    $fails = New-Object System.Collections.ArrayList
    try { Set-DnsClientServerAddress -InterfaceIndex $Adapter.Index -ServerAddresses $targets -ErrorAction Stop } catch { [void]$fails.Add('set failed: ' + $_.Exception.Message) }
    # Read back what the adapter really uses - Resolve-DnsName -Server only proves the
    # server answers, not that the adapter changed.
    $now = @()
    if ($fails.Count -eq 0) {
        try { $now = @(Get-DnsClientServerAddress -InterfaceIndex $Adapter.Index -ErrorAction Stop | ForEach-Object { $_.ServerAddresses } | ForEach-Object { [string]$_ }) } catch { [void]$fails.Add('read-back failed: ' + $_.Exception.Message) }
        foreach ($t in $targets) { if ($now -notcontains $t) { [void]$fails.Add('read-back: ' + $t + ' is not on the adapter (now: ' + ($now -join ', ') + ')') } }
    }
    foreach ($s in $(if ($fails.Count -gt 0) { @() } else { $targets })) {
        foreach ($name in 'www.microsoft.com', 'www.wikipedia.org', 'one.one.one.one') {
            try { $null = Resolve-DnsName -Name $name -Server $s -DnsOnly -QuickTimeout -ErrorAction Stop } catch { [void]$fails.Add($s + ' ' + $name) }
        }
    }
    if ($fails.Count -gt 0) {
        $rev = 'no snapshot entries: left as set'
        if (@($SnapshotEntries).Count -gt 0) { try { $rev = 'reverted: ' + (Restore-AutDns -Context $Context -Entries $SnapshotEntries) } catch { $rev = 'REVERT FAILED (' + $_.Exception.Message + '): restore by hand from snapshot\dns_before.json' } }
        return [pscustomobject]@{ Ok = $false; Set = $targets; ReadBack = $now; Failures = $fails.ToArray(); Reverted = $rev }
    }
    return [pscustomobject]@{ Ok = $true; Set = $targets; ReadBack = $now; Failures = @(); Reverted = $null }
}

# Dead resolvers. A static DNS that didn't answer at all left the VM offline, and we
# never said why: 10.255.255.1 is private, so the DNS rule called it "local, left
# alone". Now every configured server gets asked directly. If NONE answers and the
# DNS is STATIC, the adapter goes back to its network's own (DHCP) DNS, as long as
# one of those answers - that's the network's setting, not ours, so laptops get it too.
# Otherwise the default DNS, otherwise it's reported.
#
# Getting this fast took a few goes: Resolve-DnsName -QuickTimeout still waited ~20 s
# per name on a dead server (37-130 s a run). Now nslookup asks every server and name
# at once, capped at TimeoutMs.
function Test-AutNslookupAnswered {
    # Pure. nslookup output for an A query -> did an address other than the server's
    # own come back? The words are translated, the addresses aren't.
    param([AllowEmptyString()][string]$Text, [Parameter(Mandatory = $true)][string]$Server)
    foreach ($m in [regex]::Matches([string]$Text, '(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])')) {
        if ($m.Value -ne $Server) { return $true }
    }
    return $false
}

function Test-AutDnsServersAnswer {
    # Read only. Asks every server at once (one nslookup per server and name,
    # -timeout=1 -retry=1, name with a trailing dot so no suffix search) and kills
    # whatever's still running at TimeoutMs. Windows nslookup ignores -port, so it's 53.
    # The cap is 10 s, not 3: under S03's load (DISM + Defender) one nslookup to
    # 8.8.8.8 took 2.6 s including process start, and the 3-s cap called it dead. A dead
    # server's nslookup ends by itself in ~5 s anyway, so the cap only catches a stuck one.
    param([string[]]$Servers = @(), [int]$TimeoutMs = 10000, [string[]]$Names = @('www.msftconnecttest.com', 'www.microsoft.com'))
    $res = @{}; $jobs = New-Object System.Collections.ArrayList
    $exe = Join-Path $env:SystemRoot 'System32\nslookup.exe'
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        foreach ($s in @($Servers | Where-Object { $_ } | ForEach-Object { [string]$_ } | Select-Object -Unique)) {
            $res[$s] = $false
            $ip = $null
            if (-not [Net.IPAddress]::TryParse($s, [ref]$ip)) { continue }   # just checks it's an address (no lookup)
            foreach ($n in $Names) {
                $psi = New-Object Diagnostics.ProcessStartInfo
                $psi.FileName = $exe
                $psi.Arguments = ('-timeout=1 -retry=1 -type=A ' + $n.TrimEnd('.') + '. ' + $s)
                $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
                $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
                try { [void]$jobs.Add(@{ Server = $s; P = [Diagnostics.Process]::Start($psi); Done = $false }) } catch { }
            }
        }
        while ($sw.ElapsedMilliseconds -lt $TimeoutMs) {
            $open = @($jobs | Where-Object { -not $_.Done -and -not $res[$_.Server] })
            if ($open.Count -eq 0) { break }
            foreach ($j in $open) {
                if (-not $j.P.HasExited) { continue }
                $j.Done = $true
                $out = $j.P.StandardOutput.ReadToEnd(); $null = $j.P.StandardError.ReadToEnd()   # tiny output: fine to read after exit
                if (Test-AutNslookupAnswered -Text $out -Server $j.Server) { $res[$j.Server] = $true }
            }
            Start-Sleep -Milliseconds 20
        }
    } finally {
        foreach ($j in $jobs) { try { if (-not $j.P.HasExited) { $j.P.Kill() } } catch { }; try { $j.P.Dispose() } catch { } }
    }
    return $res
}

function Test-AutDnsServerAnswers {
    # Read only. One server.
    param([Parameter(Mandatory = $true)][string]$Server, [int]$TimeoutMs = 10000)
    return [bool]((Test-AutDnsServersAnswer -Servers @($Server) -TimeoutMs $TimeoutMs)[$Server])
}

function Get-AutAdapterDnsSource {
    # Read only. A non-empty NameServer in the Tcpip(6) key = static DNS (it beats
    # DhcpNameServer).
    param([Parameter(Mandatory = $true)][int]$InterfaceIndex)
    $g = [string](Get-NetAdapter -InterfaceIndex $InterfaceIndex -ErrorAction Stop).InterfaceGuid
    $st = New-Object System.Collections.ArrayList; $dh = New-Object System.Collections.ArrayList
    foreach ($svc in 'Tcpip', 'Tcpip6') {
        $k = 'HKLM:\SYSTEM\CurrentControlSet\Services\' + $svc + '\Parameters\Interfaces\' + $g
        if (-not (Test-Path -LiteralPath $k)) { continue }
        $i = Get-Item -LiteralPath $k
        foreach ($x in @(([string]$i.GetValue('NameServer')) -split '[,\s]+' | Where-Object { $_ })) { [void]$st.Add($x) }
        foreach ($x in @(([string]$i.GetValue('DhcpNameServer')) -split '[,\s]+' | Where-Object { $_ })) { [void]$dh.Add($x) }
    }
    return [pscustomobject]@{ Static = ($st.Count -gt 0); StaticServers = $st.ToArray(); DhcpServers = $dh.ToArray() }
}

function Get-AutDeadDnsPlan {
    # Pure. None / ResetToDhcp / SetDefault / Report. When neither the adapter's DNS nor
    # the network's DHCP DNS answers but the default DNS does, the default goes on.
    param([string[]]$Servers = @(), [hashtable]$Answers = @{}, [bool]$Static = $false, [string[]]$DhcpServers = @(), [string[]]$DefaultServers = @())
    $real = @($Servers | Where-Object { $_ -and -not (Test-AutPlaceholderDns -Address $_) })
    $defAlive = @($DefaultServers | Where-Object { $Answers.ContainsKey($_) -and $Answers[$_] })
    if ($real.Count -eq 0) {
        if ($defAlive.Count -gt 0) { return [pscustomobject]@{ Dead = $true; Action = 'SetDefault'; Why = ('no DNS server configured; the default DNS answers (' + ($defAlive -join ', ') + ')') } }
        return [pscustomobject]@{ Dead = $false; Action = 'None'; Why = 'no DNS server configured' }
    }
    $alive = @($real | Where-Object { $Answers.ContainsKey($_) -and $Answers[$_] })
    if ($alive.Count -gt 0) { return [pscustomobject]@{ Dead = $false; Action = 'None'; Why = ('answering: ' + ($alive -join ', ')) } }
    $dhAlive = @($DhcpServers | Where-Object { $Answers.ContainsKey($_) -and $Answers[$_] })
    if ($Static -and $dhAlive.Count -gt 0) { return [pscustomobject]@{ Dead = $true; Action = 'ResetToDhcp'; Why = ('no configured DNS server answers (' + ($real -join ', ') + '); the network''s own DNS answers (' + ($dhAlive -join ', ') + ')') } }
    $what = $(if ($Static) { 'no configured DNS server answers (' + ($real -join ', ') + ') and the network offers no DNS that answers' } else { 'the DNS the network hands out does not answer (' + ($real -join ', ') + ')' })
    if ($defAlive.Count -gt 0) { return [pscustomobject]@{ Dead = $true; Action = 'SetDefault'; Why = ($what + '; the default DNS answers (' + ($defAlive -join ', ') + ')') } }
    return [pscustomobject]@{ Dead = $true; Action = 'Report'; Why = ($what + ', and the default DNS does not answer either: no internet path for DNS (cable / Wi-Fi / router / firewall)') }
}

function Reset-AutDnsToDhcp {
    # Back to the DHCP DNS, read back, check a name resolves; snapshot undo on failure.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$Adapter, [object[]]$SnapshotEntries = @())
    Assert-AutWriteAllowed -Context $Context -What ('DNS reset to DHCP on ' + $Adapter.Name)
    $fails = New-Object System.Collections.ArrayList
    try { Set-DnsClientServerAddress -InterfaceIndex $Adapter.Index -ResetServerAddresses -ErrorAction Stop; Clear-DnsClientCache } catch { [void]$fails.Add('reset failed: ' + $_.Exception.Message) }
    $now = @()
    if ($fails.Count -eq 0) {
        Start-Sleep -Seconds 3
        $src = Get-AutAdapterDnsSource -InterfaceIndex $Adapter.Index
        if ($src.Static) { [void]$fails.Add('read-back: still static (' + ($src.StaticServers -join ', ') + ')') }
        $now = @(Get-DnsClientServerAddress -InterfaceIndex $Adapter.Index -ErrorAction Stop | ForEach-Object { $_.ServerAddresses } | ForEach-Object { [string]$_ })
        try { $null = Resolve-DnsName -Name 'www.microsoft.com' -Type A -DnsOnly -ErrorAction Stop } catch { [void]$fails.Add('www.microsoft.com does not resolve after the reset') }
    }
    if ($fails.Count -gt 0) {
        $rev = 'no snapshot entries: left as set'
        if (@($SnapshotEntries).Count -gt 0) { try { $rev = 'reverted: ' + (Restore-AutDns -Context $Context -Entries $SnapshotEntries) } catch { $rev = 'REVERT FAILED (' + $_.Exception.Message + '): restore by hand from snapshot\dns_before.json' } }
        return [pscustomobject]@{ Ok = $false; ReadBack = $now; Failures = $fails.ToArray(); Reverted = $rev }
    }
    return [pscustomobject]@{ Ok = $true; ReadBack = $now; Failures = @(); Reverted = $null }
}

function Test-AutSystemResolves {
    # Read only. Does Windows' own resolver (adapters, NRPT, VPN routes) resolve either
    # name? Two names, so one blocked site doesn't look like "offline".
    $err = $null
    foreach ($n in 'www.msftconnecttest.com', 'www.microsoft.com') {
        try { $null = Resolve-DnsName -Name $n -Type A -DnsOnly -QuickTimeout -ErrorAction Stop; return [pscustomobject]@{ Resolves = $true; Name = $n; Error = $null } } catch { $err = $_.Exception.Message }
    }
    return [pscustomobject]@{ Resolves = $false; Name = $null; Error = $err }
}

function Test-AutDnsChangeBlocked {
    # Pure. True = DON'T touch an adapter's DNS, Windows resolves names anyway. Unknown
    # ($null) = not blocked.
    param($SystemResolves)
    return ($null -ne $SystemResolves -and $SystemResolves.PSObject.Properties['Resolves'] -and [bool]$SystemResolves.Resolves)
}

function Invoke-AutDnsRepair {
    # Per adapter: does ANY configured server answer? Dead -> the network's DHCP DNS,
    # else the default DNS, else report. Then dead proxies, then the internet check again.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [string]$Stage = 'S04')
    $snap = @()
    $snapFile = Join-Path $Context.RunFolder 'snapshot\dns_before.json'
    if (Test-Path -LiteralPath $snapFile) { $snap = @([IO.File]::ReadAllText($snapFile, [Text.Encoding]::UTF8) | ConvertFrom-Json | ForEach-Object { $_ }) }
    $def = Get-AutDefaultDns -Config $Context.Config
    # Found on the user's own laptop in a dry run: the Wi-Fi DNS didn't answer because
    # a VPN carries all DNS, while the PC resolved names fine - the repair would have put
    # 8.8.8.8 on a WORKING PC. So an adapter's dead DNS only gets changed when Windows'
    # own resolver can't resolve anything; otherwise it's just reported.
    $sysDns = Invoke-AutCheck -Stage $Stage -Module 'Dns' -Name 'name resolution (Windows resolver)' -Context $Context -Default $null -Block { Test-AutSystemResolves }
    $adapters = @(Invoke-AutCheck -Stage $Stage -Module 'Dns' -Name 'DNS adapter list' -Context $Context -Default @() -Block { , @(Get-AutDnsAdapters) } | Where-Object { $null -ne $_ })
    foreach ($a in $adapters) {
        Invoke-AutCheck -Stage $Stage -Module 'Dns' -Name ('dead DNS ' + $a.Name) -Context $Context -Block {
            # 'return' (not 'continue') in here - it ends this adapter only.
            $src = Get-AutAdapterDnsSource -InterfaceIndex $a.Index
            $ans = Test-AutDnsServersAnswer -Servers @(@($a.Servers) + @($src.DhcpServers) + @($def.V4) | Where-Object { $_ -and -not (Test-AutPlaceholderDns -Address $_) } | Select-Object -Unique)   # all at once, 10 s cap
            $dead = Get-AutDeadDnsPlan -Servers @($a.Servers) -Answers $ans -Static $src.Static -DhcpServers @($src.DhcpServers) -DefaultServers @($def.V4)
            if ($dead.Dead -and (Test-AutDnsChangeBlocked -SystemResolves $sysDns)) {
                Write-AutEvent -Stage $Stage -Module 'Dns' -Kind 'found' -Target $a.Name -After ([ordered]@{ answers = $ans; system_resolver = $sysDns }) -Message ('the DNS of this adapter does not answer (' + $dead.Why + '), but this PC resolves names through Windows (a VPN or another adapter carries DNS): not changed, report only') | Out-Null
                return
            }
            if (-not $dead.Dead) { Write-AutEvent -Stage $Stage -Module 'Dns' -Kind 'info' -Target $a.Name -After ([ordered]@{ answers = $ans }) -Message ('DNS answers: ' + $dead.Why) | Out-Null; return }
            if ($dead.Action -eq 'Report') { Write-AutEvent -Stage $Stage -Module 'Dns' -Kind 'found' -Target $a.Name -Before $a -After ([ordered]@{ answers = $ans; static = $src.Static; dhcp = @($src.DhcpServers) }) -Message ('DNS DOES NOT ANSWER: ' + $dead.Why) | Out-Null; return }
            $entries = @($snap | Where-Object { [int]$_.InterfaceIndex -eq [int]$a.Index })
            if ($entries.Count -eq 0) { Write-AutEvent -Stage $Stage -Module 'Dns' -Kind 'skipped' -Target $a.Name -Message ('DNS DOES NOT ANSWER (' + $dead.Why + '), but the adapter is not in the S04 DNS snapshot: not changed (no way back)') | Out-Null; return }
            if ($dead.Action -eq 'ResetToDhcp') {
                $res = Reset-AutDnsToDhcp -Context $Context -Adapter $a -SnapshotEntries $entries
                $m = 'Set-DnsClientServerAddress -ResetServerAddresses'; $okText = 'set back to the network''s DHCP DNS, read back, a name resolves'
            } else {
                $res = Set-AutToolDns -Context $Context -Adapter $a -Targets @(Get-AutToolDnsTargets -Config $Context.Config -GlobalIPv6 $a.GlobalIPv6) -SnapshotEntries $entries
                $m = 'Set-DnsClientServerAddress (default DNS, settings.json dns)'; $okText = 'default DNS set (' + (@($res.Set) -join ', ') + '), read back, names resolve'
            }
            Write-AutEvent -Stage $Stage -Module 'Dns' -Kind $(if ($res.Ok) { 'fixed' } else { 'failed' }) -Target $a.Name -Before $a.Servers -After ([ordered]@{ read_back = $res.ReadBack; failures = @($res.Failures); reverted = $res.Reverted; answers = $ans }) -Method $m -Revert 'Restore-AutDns from snapshot\dns_before.json' -Message ($dead.Why + ': ' + $(if ($res.Ok) { $okText } else { 'did not verify (' + (@($res.Failures) -join '; ') + '): ' + $res.Reverted })) | Out-Null
            if ($res.Ok) { $Context['DnsRepaired'] = $true }
        } | Out-Null
    }
    # A dead proxy kept the VM offline even after the DNS fix: turned off when it doesn't
    # answer and the internet does without it.
    Invoke-AutCheck -Stage $Stage -Module 'Proxy' -Name 'dead proxies' -Context $Context -Block {
        $ps = Get-AutProxyState -ArtifactDir (Join-Path $Context.RunFolder 'artifacts')
        foreach ($pp in @($ps.Plan | Where-Object { $_.Action -ne 'None' })) {
            if ($pp.Action -ne 'Disable') { Write-AutEvent -Stage $Stage -Module 'Proxy' -Kind 'found' -Target ($pp.Target + ' proxy') -After $ps -Message $pp.Why | Out-Null; continue }
            $r = Disable-AutDeadProxy -Context $Context -Target $pp.Target -State $ps
            Write-AutEvent -Stage $Stage -Module 'Proxy' -Kind $(if ($r.Ok) { 'fixed' } else { 'failed' }) -Target ($pp.Target + ' proxy') -Before $ps -Method $(if ($pp.Target -eq 'WinHTTP') { 'netsh winhttp reset proxy' } else { 'HKCU Internet Settings ProxyEnable=0' }) -Revert $r.Revert -Message ($pp.Why + ': ' + $(if ($r.Ok) { 'turned off and read back' } else { 'could not turn off: ' + $r.Error })) | Out-Null
            if ($r.Ok) { $Context['DnsRepaired'] = $true }
        }
    } | Out-Null
    # A fixed DNS or proxy can bring the PC back online: check again, so the online-only
    # stages run instead of being skipped.
    if ($Context.ContainsKey('DnsRepaired') -and $Context['DnsRepaired'] -and $Context.Offline) {
        Invoke-AutCheck -Stage $Stage -Module 'Dns' -Name 'internet after the DNS repair' -Context $Context -Block {
            $net = Test-AutInternet
            if ($net.Online) { $Context.Offline = $false }
            Write-AutEvent -Stage $Stage -Module 'Dns' -Kind 'info' -Target 'internet' -After $net -Message $(if ($net.Online) { 'online again after the DNS repair: online-only stages will run' } else { 'still offline after the DNS repair' }) | Out-Null
        } | Out-Null
    }
}

Export-ModuleMember -Function Test-AutSystemResolves, Test-AutDnsChangeBlocked, Get-AutRegistryGateways, Get-AutDohKnown, Invoke-AutDnsRepair,Test-AutAlreadyToolDns, Test-AutPrivateAddress, Test-AutPlaceholderDns, Get-AutDnsVerdict, Get-AutDnsAdapters, Get-AutToolDnsTargets, Set-AutToolDns, Test-AutNslookupAnswered, Test-AutDnsServersAnswer, Test-AutDnsServerAnswers, Get-AutAdapterDnsSource, Get-AutDeadDnsPlan, Reset-AutDnsToDhcp
