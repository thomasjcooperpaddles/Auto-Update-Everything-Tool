# R03 - "DNS servers answer" check is slow (recurring item 5)

Researched 2026-12-06, by hand. Weights: [D-official] > [D-blog] >
[D-community]. [P] = project data. [I] = my inference.

## The problem in one line

37-62 s per check (130 s once) on every cycle, plus again in S09. F30 made the
probe itself 3 s; F36 timings [P] (PROGRESS.md) then showed where the rest
goes: **Get-NetAdapter 10.6 s + Get-NetRoute 22.0 s on the first (cold) call,
0.1-0.3 s on later calls**. So the open item is mostly NOT DNS. Second open
point: the 3-s probe uses .NET UDP sockets, and the operator said "do not use
.net for DNS".

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [DNS client resolution timeouts (KB 2834226)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/dns-client-resolution-timeouts) | D-official | Windows resolver against one silent server: sends at 0, 1, 2, 4, 8 s and gives up at 10 s (5 tries). Two or more servers: next server after 1 s, then all at once; a NAME ERROR stops at once. So ~10 s per name per dead server is by design. |
| 2 | [DNS Clients and Timeouts part 2 (StdQry blog)](https://learn.microsoft.com/en-us/archive/blogs/stdqry/dns-clients-and-timeouts-part-2) | D-blog | Timeout array [1,1,2,4,4]; overridable by HKLM\...\Dnscache\Parameters\DNSQueryTimeouts (REG_MULTI_SZ, ends with 0, max 30 per line, total < 120 s) - machine-wide, not per call. |
| 3 | [Appendix C: Windows Sockets and DNS registry parameters](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2003/cc781532(v=ws.10)) | D-official (old) | Same value, older default list; confirms it is a global resolver setting. |
| 4 | [Resolve-DnsName](https://learn.microsoft.com/en-us/powershell/module/dnsclient/resolve-dnsname) | D-official | -QuickTimeout = "uses shorter timeouts" (no numbers given); -DnsOnly; -Server picks the server; no per-call timeout value. |
| 5 | [Resolve-DnsName slow for remote IP (blog)](https://sqlingrat.blogspot.com/2024/04/resolve-dnsname-slow-in-returning.html) | D-community | -QuickTimeout still took 6 s; -DnsOnly made it fast (that case was NetBIOS/LLMNR fallback, not a dead server). Matches our ~20 s per name with -QuickTimeout [P 2026-12-01]. |
| 6 | [nslookup set timeout](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/nslookup-set-timeout) | D-official | Default 2 s, doubled on every resend. |
| 7 | [nslookup set retry](https://learn.microsoft.com/windows-server/administration/windows-commands/nslookup-set-retry) | D-official | Default 4 retries. Defaults alone = 2+4+8+16+32 s against a silent server. |
| 8 | [nslookup](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/nslookup) and [old nslookup reference with -timeout=10 example](https://technet.microsoft.com/ru-ru/library/bb490950.aspx) | D-official | Options can be given on the command line as -option=value (e.g. -timeout=1 -retry=1); "No response from server" = nothing answering. nslookup talks to the server itself (not via the Dnscache service). Output text is localized [I]. |
| 9 | [MSFT_NetAdapter class](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/netadaptercimprov/msft-netadapter) and [Get-NetAdapter](https://learn.microsoft.com/powershell/module/netadapter/get-netadapter) | D-official | Get-NetAdapter is a CIM cmdlet over the NetAdapterCim WMI provider: the first call loads the provider (WmiPrvSE) - the cold cost we measured. |
| 10 | [Troubleshoot WMI performance issues](https://learn.microsoft.com/en-us/troubleshoot/windows-server/system-management-components/scenario-guide-troubleshoot-wmi-performance-issues) | D-official | Every WMI query goes client -> Winmgmt -> provider host -> back; a busy or bloated WMI (big repository, many queries) makes ALL WMI-based cmdlets slow. |
| 11 | [Troubleshoot WMI high CPU](https://learn.microsoft.com/en-us/troubleshoot/windows-server/system-management-components/troubleshoot-wmi-high-cpu-issues) | D-official | WmiPrvSE CPU = another program asking WMI; check WMI-Activity/Operational. Under our own S03 load (ScanHealth, audits) WMI is shared. |
| 12 | [WMI blog: enumerating with performance in mind](https://learn.microsoft.com/en-us/archive/blogs/wmi/enumerating-and-getting-wmi-provider-class-instances-with-performance-in-mind) | D-blog | Narrow the query (WQL filter / key) instead of enumerating everything; full enumerations cost time. Get-NetRoute with no filter lists every route of every interface. |
| 13 | [PowerShell slow on first run, fine after (Q&A)](https://learn.microsoft.com/en-us/answers/questions/900598/powershell-command-runs-really-slow-on-first-run-t) | D-community | Get-NetFirewallRule: 63 s first call, 0.6 s after, per PowerShell session (module + provider load). Same pattern as ours. |
| 14 | [CIM vs WMI cmdlets speed (PowerShell.org)](https://powershell.org/articles/2013-04-28-cim-cmdlets-vs-wmi-cmdlets-speed-of-execution/) | D-community | CIM cmdlets carry session setup cost per call. |
| 15 | [risual: PowerShell performance for adapter enumeration](https://www.risual.com/2014/12/powershell-performance-for-network-adapter-enumeration/) | D-community | Get-NetAdapter is much slower than non-WMI ways to list adapters. |
| 16 | [Get-NetRoute returns more than route print](https://david-homer.blogspot.com/2017/08/the-powershell-cmdlet-get-netroute.html) | D-community | Get-NetRoute enumerates more (all stores/families) than needed for "which adapter has the default route". |

## What this means for us

1. **The resolver timings explain the old 20-s-per-name waits exactly** (1, 2):
   Windows itself spends ~10 s per name on a silent server and cannot be told
   otherwise per call; -QuickTimeout is undocumented in size (4, 5). F30's own
   probe was the right direction for time.
2. **The remaining 30+ s is the WMI cold start of two network cmdlets** under
   load (9-13, [P] F36). Making the DNS part faster will not help; the adapter
   list has to come from somewhere cheaper, or the cold cost paid once.
3. **Non-.NET ways to test a DNS server with a short limit exist:**
   `nslookup -timeout=1 -retry=1 name server` (6-8): worst case ~3 s per
   server, servers in parallel as separate processes; its exit code / text
   needs care (localized text [I]). Resolve-DnsName has no hard limit.
4. **The adapter list without WMI:** the Tcpip(6)\Parameters\Interfaces
   registry keys (Dns.psm1 already reads them for the DNS source) hold DNS,
   DHCP DNS and gateway per interface GUID. [I] (registry layout is the
   documented resolver parameter store, 2/3.)

## Options (operator decides; none built)

| Option | Effect | Note |
|---|---|---|
| A. Adapter + gateway list from the Tcpip registry keys instead of Get-NetAdapter / Get-NetRoute | removes ~30 s cold CIM per check | needs a test on Wi-Fi and VPN adapters |
| B. Warm the NetAdapter / NetTCPIP providers once at S03 start in the background | the cost moves out of the critical path, still paid | small change |
| C. Replace the .NET UDP probe with parallel `nslookup -timeout=1 -retry=1` processes | meets "no .net for DNS"; ~3 s worst case | parsing must not depend on English text |
| D. Keep the UDP probe | fastest, already proven | conflicts with the operator's rule; needs an explicit exception |

## Sources (count: 17 distinct pages)
Listed in the table above.
