# Tamper.psm1 - report-only look at settings malware (or a tweak tool) likes to change.
# Everything is labelled "may be a legitimate custom/work configuration".
#   - Defender exclusions need admin, and HideExclusionsFromLocalAdmins can hide them
#     even then - so the registry value names are the fallback ("N/A..." = hidden).
#   - netsh winhttp "show proxy" is deprecated, so "show advproxy" first. The output is
#     translated, so a proxy is spotted by a host:port pattern.
#   - the WinINET proxy is per user: every loaded HKU\<SID> gets read.
#   - Get-LocalGroupMember throws on orphaned / Entra members -> ADSI WinNT fallback.

Set-StrictMode -Version 2.0

function Get-AutDefenderExclusions {
    $ErrorActionPreference = 'Stop'
    $res = [ordered]@{ Source = $null; Paths = @(); Processes = @(); Extensions = @(); IpAddresses = @(); Hidden = $false; Error = $null }
    try {
        $p = Get-MpPreference
        $vals = @{}
        foreach ($n in 'ExclusionPath', 'ExclusionProcess', 'ExclusionExtension', 'ExclusionIpAddress') {
            $v = @(); if (@(Get-AutPropertyNames $p) -contains $n -and $null -ne $p.$n) { $v = @($p.$n | ForEach-Object { [string]$_ }) }
            $vals[$n] = $v
        }
        $na = @($vals.Values | ForEach-Object { $_ } | Where-Object { $_ -like 'N/A*' }).Count -gt 0
        $res.Source = 'Get-MpPreference'; $res.Paths = $vals['ExclusionPath']; $res.Processes = $vals['ExclusionProcess']; $res.Extensions = $vals['ExclusionExtension']; $res.IpAddresses = $vals['ExclusionIpAddress']
        if ($na) { $res.Hidden = $true }
    } catch { $res.Error = $_.Exception.Message }
    if ($res.Hidden -or $null -ne $res.Error) {
        # Registry fallback: the value NAMES are the excluded items.
        $all = @{ Paths = @(); Processes = @(); Extensions = @(); IpAddresses = @() }
        foreach ($base in 'HKLM:\SOFTWARE\Microsoft\Windows Defender\Exclusions', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows Defender\Exclusions') {
            foreach ($k in 'Paths', 'Processes', 'Extensions', 'IpAddresses') {
                $key = Join-Path $base $k
                try {
                    if (Test-Path -LiteralPath $key) { $all[$k] = @($all[$k]) + @((Get-Item -LiteralPath $key).GetValueNames()) }
                } catch { if ($null -eq $res.Error) { $res.Error = ('registry ' + $key + ': ' + $_.Exception.Message) } }
            }
        }
        $res.Source = 'registry (fallback)'; $res.Paths = $all.Paths; $res.Processes = $all.Processes; $res.Extensions = $all.Extensions; $res.IpAddresses = $all.IpAddresses
    }
    return [pscustomobject]$res
}

# The hosts report used to just say "4 lines - may be legitimate" while the file blocked
# the Windows Update download hosts (so the CU failed) and sent a bank site to a foreign
# IP. Now each line gets classified. Still report only here - ad blockers and dev setups
# write hosts lines on purpose.
$script:UpdateHostPattern = '(?i)(^|\.)(windowsupdate\.(com|microsoft\.com)|update\.microsoft\.com|delivery\.mp\.microsoft\.com|wustat\.windows\.com|download\.microsoft\.com|wdcp\.microsoft\.com|definitionupdates\.microsoft\.com|smartscreen\.microsoft\.com|msftconnecttest\.com|displaycatalog\.mp\.microsoft\.com|storeedgefd\.dsx\.mp\.microsoft\.com)$'
function ConvertTo-AutHostsFinding {
    # Pure. One hosts line -> blocks_updates (an update / Defender / Store host sent to a
    # dead or local address), redirect (sent to another public address - the classic
    # hijack), block (ad-block style), local (a LAN name), or other.
    param([Parameter(Mandatory = $true)][string]$Line)
    $t = ($Line -split '#')[0].Trim()
    $parts = @($t -split '\s+' | Where-Object { $_ })
    if ($parts.Count -lt 2) { return [pscustomobject]@{ Line = $Line; Address = $null; Names = @(); Kind = 'other'; Why = 'not an address + name line' } }
    $addr = $parts[0]; $names = @($parts[1..($parts.Count - 1)])
    $dead = ($addr -eq '0.0.0.0' -or $addr -eq '::' -or $addr -match '^127\.' -or $addr -eq '::1')
    $upd = @($names | Where-Object { $_ -match $script:UpdateHostPattern })
    if ($upd.Count -gt 0 -and $dead) { return [pscustomobject]@{ Line = $Line; Address = $addr; Names = $names; Kind = 'blocks_updates'; Why = ('BLOCKS ' + ($upd -join ', ') + ': Windows Update / Defender / Store downloads fail') } }
    if ($upd.Count -gt 0) { return [pscustomobject]@{ Line = $Line; Address = $addr; Names = $names; Kind = 'redirect'; Why = ('REDIRECTS a Microsoft update host (' + ($upd -join ', ') + ') to ' + $addr) } }
    if ($dead) { return [pscustomobject]@{ Line = $Line; Address = $addr; Names = $names; Kind = 'block'; Why = 'blocked (ad-block style)' } }
    $ip = $null
    if ([Net.IPAddress]::TryParse($addr, [ref]$ip)) {
        $b = $ip.GetAddressBytes()
        $private = ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) -and ($b[0] -eq 10 -or ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or ($b[0] -eq 192 -and $b[1] -eq 168) -or ($b[0] -eq 169 -and $b[1] -eq 254))
        if ($private) { return [pscustomobject]@{ Line = $Line; Address = $addr; Names = $names; Kind = 'local'; Why = 'a local-network name' } }
        return [pscustomobject]@{ Line = $Line; Address = $addr; Names = $names; Kind = 'redirect'; Why = ('REDIRECTS ' + ($names -join ', ') + ' to the public address ' + $addr + ': check it (classic hijack entry)') }
    }
    return [pscustomobject]@{ Line = $Line; Address = $addr; Names = $names; Kind = 'other'; Why = 'address not parsed' }
}

function Get-AutHostsEntries {
    # Non-comment, non-blank lines (the default hosts file is all comments).
    $p = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if (-not (Test-Path -LiteralPath $p)) { return [pscustomobject]@{ Exists = $false; Entries = @(); Findings = @(); Sha256 = $null } }
    $lines = [IO.File]::ReadAllLines($p)
    $e = @($lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
    $f = @($e | ForEach-Object { ConvertTo-AutHostsFinding -Line $_ })
    return [pscustomobject]@{ Exists = $true; Entries = $e; Findings = $f; Sha256 = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
}

function ConvertFrom-AutWinHttpProxyText {
    # Pure. Spot a proxy by host:port, never by (translated) words.
    param([AllowEmptyString()][string]$Text)
    $m = [regex]::Matches([string]$Text, '(?i)\b((?:[a-z0-9-]+\.)*[a-z0-9-]+|\d{1,3}(?:\.\d{1,3}){3}):(\d{2,5})\b')
    $hosts = @($m | ForEach-Object { $_.Value } | Where-Object { $_ -notmatch '^(?i)https?:' } | Select-Object -Unique)
    $json = $null
    $t = ([string]$Text).Trim()
    if ($t.StartsWith('{')) { try { $json = $t | ConvertFrom-Json } catch { $json = $null } }
    return [pscustomobject]@{ ProxyFound = ($hosts.Count -gt 0); Endpoints = $hosts; Json = $json }
}

function Get-AutWinHttpProxy {
    param([string]$ArtifactDir)
    $ErrorActionPreference = 'Stop'
    $netsh = Join-Path $env:SystemRoot 'System32\netsh.exe'
    $r = Invoke-AutTool -FilePath $netsh -ArgumentList @('winhttp', 'show', 'advproxy') -Name 'netsh-winhttp-advproxy' -TimeoutSec 60 -ArtifactDir $ArtifactDir
    $how = 'show advproxy'
    if ($r.ExitCode -ne 0) {
        $r = Invoke-AutTool -FilePath $netsh -ArgumentList @('winhttp', 'show', 'proxy') -Name 'netsh-winhttp-proxy' -TimeoutSec 60 -ArtifactDir $ArtifactDir
        $how = 'show proxy (advproxy unavailable)'
    }
    $p = ConvertFrom-AutWinHttpProxyText -Text $r.StdOut
    return [pscustomobject]@{ Method = $how; ExitCode = $r.ExitCode; ProxyFound = $p.ProxyFound; Endpoints = $p.Endpoints; Evidence = $r.StdOutFile }
}

function Get-AutWinInetProxies {
    $ErrorActionPreference = 'Stop'
    $out = New-Object System.Collections.ArrayList
    $keys = @()
    foreach ($u in @(Get-AutUserHives)) { $keys += [pscustomobject]@{ Scope = ('HKU\' + $u.Sid); Key = ($u.Root + '\Software\Microsoft\Windows\CurrentVersion\Internet Settings') } }
    $keys += [pscustomobject]@{ Scope = 'HKLM policy'; Key = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings' }
    foreach ($k in $keys) {
        if (-not (Test-Path -LiteralPath $k.Key)) { continue }
        $v = Get-ItemProperty -LiteralPath $k.Key
        $n = @(Get-AutPropertyNames $v)
        $en = $null; if ($n -contains 'ProxyEnable') { $en = [int]$v.ProxyEnable }
        $srv = $null; if ($n -contains 'ProxyServer') { $srv = [string]$v.ProxyServer }
        $pac = $null; if ($n -contains 'AutoConfigURL') { $pac = [string]$v.AutoConfigURL }
        $ovr = $null; if ($n -contains 'ProxyOverride') { $ovr = [string]$v.ProxyOverride }
        if ($en -eq 1 -or $pac -or $srv) { [void]$out.Add([pscustomobject]@{ Scope = $k.Scope; ProxyEnable = $en; ProxyServer = $srv; AutoConfigURL = $pac; ProxyOverride = $ovr }) }
    }
    return $out.ToArray()
}

function Get-AutLocalAdmins {
    # Members of BUILTIN\Administrators by SID.
    $ErrorActionPreference = 'Stop'
    try {
        $m = @(Get-LocalGroupMember -SID 'S-1-5-32-544' | ForEach-Object { [pscustomobject]@{ Name = [string]$_.Name; Sid = [string]$_.SID; Class = [string]$_.ObjectClass; Source = [string]$_.PrincipalSource } })
        return [pscustomobject]@{ Method = 'Get-LocalGroupMember -SID S-1-5-32-544'; Members = $m; Error = $null }
    } catch {
        $first = $_.Exception.Message
        try {
            $grpName = ([Security.Principal.SecurityIdentifier]'S-1-5-32-544').Translate([Security.Principal.NTAccount]).Value.Split('\')[-1]
            $g = [ADSI]('WinNT://' + $env:COMPUTERNAME + '/' + $grpName + ',group')
            $m = @($g.psbase.Invoke('Members') | ForEach-Object {
                $path = [string]$_.GetType().InvokeMember('ADsPath', 'GetProperty', $null, $_, $null)
                $sid = $null
                try { $raw = $_.GetType().InvokeMember('objectSid', 'GetProperty', $null, $_, $null); if ($raw) { $sid = (New-Object Security.Principal.SecurityIdentifier($raw, 0)).Value } } catch { $sid = $null }
                $orph = ($path -match '^WinNT://S-1-')
                [pscustomobject]@{ Name = $path; Sid = $sid; Class = $null; Source = $(if ($orph) { 'orphaned (no account)' } else { 'ADSI' }) }
            })
            return [pscustomobject]@{ Method = ('ADSI WinNT fallback (cmdlet failed: ' + $first + ')'); Members = $m; Error = $null }
        } catch {
            return [pscustomobject]@{ Method = 'none'; Members = @(); Error = ($first + ' / ADSI: ' + $_.Exception.Message) }
        }
    }
}

function Get-AutDnsPerAdapter {
    $ErrorActionPreference = 'Stop'
    return @(Get-DnsClientServerAddress | Where-Object { @($_.ServerAddresses).Count -gt 0 } | ForEach-Object { [pscustomobject]@{ InterfaceAlias = [string]$_.InterfaceAlias; InterfaceIndex = [int]$_.InterfaceIndex; Family = $(if ([int]$_.AddressFamily -eq 2) { 'IPv4' } else { 'IPv6' }); Servers = @($_.ServerAddresses) } })
}

# Dead proxies. With the dead DNS fixed the VM was STILL offline: the user proxy
# (ProxyEnable=1, 127.0.0.1:8899, nothing listening) sent every browser / Store request
# nowhere, and the WinHTTP proxy did the same for system downloads. A proxy only gets
# switched OFF when its endpoint refuses a TCP connection AND a DIRECT request reaches
# msftconnecttest.com AND no Group Policy sets it. A working proxy, a PAC script or a
# policy proxy is never touched (work / school networks).
function ConvertTo-AutProxyEndpoint {
    # Pure. 'http=host:port;https=host:port' / 'host:port' / 'host' -> host + port list.
    param([AllowEmptyString()][string]$Text)
    $out = New-Object System.Collections.ArrayList
    foreach ($part in @(([string]$Text) -split ';' | Where-Object { $_ })) {
        $v = ($part -replace '^[A-Za-z]+=', '').Trim() -replace '^[A-Za-z]+://', ''
        if (-not $v) { continue }
        $m = [regex]::Match($v, '^(.+):(\d+)/?$')
        if ($m.Success) { [void]$out.Add([pscustomobject]@{ Host = $m.Groups[1].Value; Port = [int]$m.Groups[2].Value }) } else { [void]$out.Add([pscustomobject]@{ Host = $v.TrimEnd('/'); Port = 80 }) }
    }
    return @($out.ToArray() | Sort-Object Host, Port -Unique)
}

function Test-AutTcpAnswers {
    # Read only. TCP connect within TimeoutMs.
    param([Parameter(Mandatory = $true)][string]$HostName, [Parameter(Mandatory = $true)][int]$Port, [int]$TimeoutMs = 2000)
    $c = New-Object Net.Sockets.TcpClient
    try { $t = $c.BeginConnect($HostName, $Port, $null, $null); return ($t.AsyncWaitHandle.WaitOne($TimeoutMs) -and $c.Connected) } catch { return $false } finally { $c.Close() }
}

function Test-AutDirectHttp {
    # Read only. One HTTP request with NO proxy at all.
    try {
        $q = [Net.HttpWebRequest]::Create('http://www.msftconnecttest.com/connecttest.txt')
        $q.Proxy = $null; $q.Timeout = 10000
        $r = $q.GetResponse(); $sr = New-Object IO.StreamReader($r.GetResponseStream()); $t = $sr.ReadToEnd(); $sr.Close(); $r.Close()
        return ($t.Trim() -eq 'Microsoft Connect Test')
    } catch { return $false }
}

function Get-AutProxyRepairPlan {
    # Pure. Disable / Report / None for the WinHTTP and user proxies.
    param([object[]]$WinHttpEndpoints = @(), [bool]$UserEnabled = $false, [object[]]$UserEndpoints = @(), [string]$UserPac, [bool]$UserPolicy = $false, [bool]$DirectOk = $false)
    $out = New-Object System.Collections.ArrayList
    $eval = {
        param($Target, $Eps)
        $dead = @($Eps | Where-Object { -not $_.Answers })
        if (@($Eps).Count -eq 0) { return $null }
        $list = (@($Eps | ForEach-Object { $_.Host + ':' + $_.Port }) -join ', ')
        if ($dead.Count -lt @($Eps).Count) { return [pscustomobject]@{ Target = $Target; Action = 'None'; Why = ('proxy answers (' + $list + ')') } }
        if (-not $DirectOk) { return [pscustomobject]@{ Target = $Target; Action = 'Report'; Why = ('proxy does not answer (' + $list + ') and the internet is not reachable without it either: left as is') } }
        return [pscustomobject]@{ Target = $Target; Action = 'Disable'; Why = ('proxy does not answer (' + $list + ') while the internet answers without it') }
    }
    $w = & $eval 'WinHTTP' $WinHttpEndpoints; if ($null -ne $w) { [void]$out.Add($w) }
    if ($UserEnabled) {
        if ($UserPolicy) { [void]$out.Add([pscustomobject]@{ Target = 'User'; Action = 'Report'; Why = 'user proxy is set by Group Policy: not changed' }) }
        else { $u = & $eval 'User' $UserEndpoints; if ($null -ne $u) { [void]$out.Add($u) } }
    }
    if ($UserPac) { [void]$out.Add([pscustomobject]@{ Target = 'UserPac'; Action = 'Report'; Why = ('automatic proxy script ' + $UserPac + ': not changed') }) }
    return $out.ToArray()
}

function Get-AutWinHttpMachineProxy {
    # Read only. The MACHINE WinHTTP proxy (what "netsh winhttp reset proxy" clears),
    # from "show proxy" - "show advproxy" also lists the USER's proxy, so after a good
    # reset it still showed 127.0.0.1:8899 and the read-back said "still set".
    param([string]$ArtifactDir)
    $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\netsh.exe') -ArgumentList @('winhttp', 'show', 'proxy') -Name 'netsh-winhttp-proxy' -TimeoutSec 60 -ArtifactDir $ArtifactDir
    $p = ConvertFrom-AutWinHttpProxyText -Text $r.StdOut
    return [pscustomobject]@{ ExitCode = $r.ExitCode; ProxyFound = $p.ProxyFound; Endpoints = $p.Endpoints; Evidence = $r.StdOutFile }
}

function Test-AutProxyPolicy {
    # Read only. Does Group Policy set a proxy? A ProxyEnable / ProxyServer /
    # AutoConfigURL value under the policy keys, ProxySettingsPerUser=0, or the IE
    # "Proxy" lockdown. (The policy key exists on a clean Windows, so the key alone
    # used to say "policy" and the dead proxy stayed put.)
    foreach ($k in 'HKCU:\Software\Policies\Microsoft\Windows\CurrentVersion\Internet Settings', 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings') {
        if (-not (Test-Path -LiteralPath $k)) { continue }
        $i = Get-Item -LiteralPath $k
        foreach ($n in 'ProxyEnable', 'ProxyServer', 'AutoConfigURL') { if ($null -ne $i.GetValue($n)) { return $true } }
        $pu = $i.GetValue('ProxySettingsPerUser'); if ($null -ne $pu -and [int]$pu -eq 0) { return $true }
    }
    foreach ($k in 'HKCU:\Software\Policies\Microsoft\Internet Explorer\Control Panel', 'HKLM:\SOFTWARE\Policies\Microsoft\Internet Explorer\Control Panel') {
        if ((Test-Path -LiteralPath $k) -and $null -ne (Get-Item -LiteralPath $k).GetValue('Proxy')) { return $true }
    }
    return $false
}

function Get-AutProxyState {
    # Read only. WinHTTP and current-user proxies, each endpoint tested, plus a direct probe.
    param([string]$ArtifactDir)
    $wh = Get-AutWinHttpMachineProxy -ArtifactDir $ArtifactDir
    $wEps = @(); if ($wh.ProxyFound) { $wEps = @(foreach ($e in @($wh.Endpoints)) { foreach ($x in @(ConvertTo-AutProxyEndpoint -Text $e)) { [pscustomobject]@{ Host = $x.Host; Port = $x.Port; Answers = (Test-AutTcpAnswers -HostName $x.Host -Port $x.Port) } } }) }
    $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $en = $false; $srv = $null; $pac = $null
    if (Test-Path -LiteralPath $k) { $i = Get-Item -LiteralPath $k; $en = ([int]$i.GetValue('ProxyEnable', 0) -eq 1); $srv = [string]$i.GetValue('ProxyServer', ''); $pac = [string]$i.GetValue('AutoConfigURL', '') }
    $pol = Test-AutProxyPolicy
    $uEps = @(); if ($en -and $srv) { $uEps = @(foreach ($x in @(ConvertTo-AutProxyEndpoint -Text $srv)) { [pscustomobject]@{ Host = $x.Host; Port = $x.Port; Answers = (Test-AutTcpAnswers -HostName $x.Host -Port $x.Port) } }) }
    $direct = $false
    if (@($wEps | Where-Object { -not $_.Answers }).Count -gt 0 -or @($uEps | Where-Object { -not $_.Answers }).Count -gt 0) { $direct = Test-AutDirectHttp }
    return [pscustomobject]@{ WinHttp = $wh; WinHttpEndpoints = $wEps; UserEnabled = $en; UserServer = $srv; UserPac = $pac; UserPolicy = $pol; UserEndpoints = $uEps; DirectOk = $direct
        Plan = @(Get-AutProxyRepairPlan -WinHttpEndpoints $wEps -UserEnabled $en -UserEndpoints $uEps -UserPac $pac -UserPolicy $pol -DirectOk $direct) }
}

function Disable-AutDeadProxy {
    # WinHTTP -> netsh winhttp reset proxy; User -> ProxyEnable=0 (ProxyServer kept).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Target, $State)
    Assert-AutWriteAllowed -Context $Context -What ('turn off dead ' + $Target + ' proxy')
    try {
        if ($Target -eq 'WinHTTP') {
            $old = (@($State.WinHttpEndpoints | ForEach-Object { $_.Host + ':' + $_.Port }) -join ';')
            $r = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\netsh.exe') -ArgumentList @('winhttp', 'reset', 'proxy') -Name 'netsh-winhttp-reset' -TimeoutSec 60 -ArtifactDir (Join-Path $Context.RunFolder 'artifacts')
            $now = Get-AutWinHttpMachineProxy -ArtifactDir (Join-Path $Context.RunFolder 'artifacts')
            return [pscustomobject]@{ Ok = ($r.ExitCode -eq 0 -and -not $now.ProxyFound); Revert = ('netsh winhttp set proxy proxy-server="' + $old + '"'); Error = $(if ($now.ProxyFound) { 'read back: proxy still set' } else { $null }) }
        }
        $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
        Set-ItemProperty -LiteralPath $k -Name 'ProxyEnable' -Value 0 -Type DWord -ErrorAction Stop
        $back = [int](Get-Item -LiteralPath $k).GetValue('ProxyEnable', 0)
        return [pscustomobject]@{ Ok = ($back -eq 0); Revert = ('Set-ItemProperty "' + $k + '" ProxyEnable 1 (ProxyServer ' + $State.UserServer + ' was kept)'); Error = $(if ($back -ne 0) { 'read back ProxyEnable=' + $back } else { $null }) }
    } catch { return [pscustomobject]@{ Ok = $false; Revert = $null; Error = $_.Exception.Message } }
}

# DISM /RestoreHealth sat at 63.4 % for its full 60 min on the VM: it pulls repair files
# from Windows Update, and the hosts file sent those hosts to 0.0.0.0. We KNEW (S03 said
# so) and still burned the hour. So blocks_updates lines get commented out before S08's
# repairs: the file is copied to the run folder first, each line gets a marker, the DNS
# cache is flushed; undo = copy the file back. Ad-block lines, other redirects and LAN
# names are left alone.
function Disable-AutHostsUpdateBlocks {
    # Comments out the lines that block Microsoft's update hosts.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'hosts file: switch off lines that block Windows Update'
    $p = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if (-not (Test-Path -LiteralPath $p)) { return [pscustomobject]@{ Ok = $true; Changed = 0; Lines = @(); Backup = $null; Revert = $null; Error = $null } }
    try {
        $lines = [IO.File]::ReadAllLines($p)
        $hit = New-Object System.Collections.ArrayList
        $out = New-Object System.Collections.ArrayList
        foreach ($l in $lines) {
            $t = $l.Trim()
            if ($t -and -not $t.StartsWith('#') -and (ConvertTo-AutHostsFinding -Line $t).Kind -eq 'blocks_updates') { [void]$hit.Add($t); [void]$out.Add('# [AutoUpdateTool ' + [DateTime]::UtcNow.ToString('yyyy-MM-dd') + ': blocked Windows Update, switched off] ' + $l) }
            else { [void]$out.Add($l) }
        }
        if ($hit.Count -eq 0) { return [pscustomobject]@{ Ok = $true; Changed = 0; Lines = @(); Backup = $null; Revert = $null; Error = $null } }
        $bak = Join-Path (Join-Path $Context.RunFolder 'snapshot') 'hosts_before'
        New-Item -ItemType Directory -Path (Split-Path -Parent $bak) -Force | Out-Null
        Copy-Item -LiteralPath $p -Destination $bak -Force
        [IO.File]::WriteAllLines($p, [string[]]$out.ToArray(), (New-Object Text.ASCIIEncoding))
        try { Clear-DnsClientCache } catch { }
        $still = @([IO.File]::ReadAllLines($p) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') -and (ConvertTo-AutHostsFinding -Line $_).Kind -eq 'blocks_updates' })
        return [pscustomobject]@{ Ok = ($still.Count -eq 0); Changed = $hit.Count; Lines = $hit.ToArray(); Backup = $bak; Revert = ('Copy-Item "' + $bak + '" "' + $p + '" -Force'); Error = $(if ($still.Count -gt 0) { 'read back: still active: ' + ($still -join '; ') } else { $null }) }
    } catch { return [pscustomobject]@{ Ok = $false; Changed = 0; Lines = @(); Backup = $null; Revert = $null; Error = $_.Exception.Message } }
}

Export-ModuleMember -Function Disable-AutHostsUpdateBlocks, Get-AutWinHttpMachineProxy, Test-AutProxyPolicy, ConvertTo-AutProxyEndpoint, Test-AutTcpAnswers, Test-AutDirectHttp, Get-AutProxyRepairPlan, Get-AutProxyState, Disable-AutDeadProxy, ConvertTo-AutHostsFinding, Get-AutDefenderExclusions, Get-AutHostsEntries, ConvertFrom-AutWinHttpProxyText, Get-AutWinHttpProxy, Get-AutWinInetProxies, Get-AutLocalAdmins, Get-AutDnsPerAdapter
