# R08 - Defender quick scan reported "completed=False" (recurring item 4)

Researched 2026-12-06, by hand. Weights: [D-official] > [D-blog] >
[D-community]. [P] = project data. [I] = my inference.

## The problem in one line

Three rounds: status read too early (cycle 2); scan moved to the background
(S07 start, S12 read); 2026-12-04 c5 + c2: the background job is "Lost" over the
S10 update restarts -> F45 runs the quick scan again in S12. F45 unproven in a
VM. S12 already confirms by QuickScanEndTime / event 1001 since the start [P].

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [Troubleshoot Microsoft Defender Antivirus (event IDs)](https://learn.microsoft.com/en-us/defender-endpoint/troubleshoot-microsoft-defender-antivirus) | D-official | 1000 = scan started, 1001 = scan completed (with duration), **1002 = scan stopped before it finished**, all carrying a Scan ID, scan type, parameters and user: start and end events can be paired by Scan ID. |
| 2 | [Defender event error codes](https://learn.microsoft.com/defender-endpoint/event-error-codes) | D-official | Same table (MALWAREPROTECTION_SCAN_CANCELLED etc.). |
| 3 | [Start-MpScan](https://learn.microsoft.com/en-us/powershell/module/defender/start-mpscan) | D-official | -ScanType QuickScan; -AsJob returns a PowerShell job object (it belongs to the calling PowerShell process). |
| 4 | [Run on-demand scans](https://learn.microsoft.com/en-us/defender-endpoint/run-scan-microsoft-defender-antivirus) | D-official | The scan runs inside Defender as LocalSystem and starts at once; a quick scan is the recommended check; very large included folders lengthen it. |
| 5 | [MpCmdRun command line](https://learn.microsoft.com/en-us/defender-endpoint/command-line-arguments-microsoft-defender-antivirus) | D-official | `-Scan -ScanType 1` = quick scan; quick scans stop by themselves after **one day**; exit 0 = clean or remediated, 2 = malware not remediated / user action needed / **scanning errors**; `-Cancel`; `-CpuThrottling` default 50 %. |
| 6 | [Windows Defender events (TechNet, older)](https://technet.microsoft.com/library/dn913615.aspx) | D-official (old) | Same 1000 / 1001 / 1002 meaning. |
| 7 | [Forefront event 1002 guidance](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2008-R2-and-2008/cc774045(v=ws.10)) | D-official (old) | 1002 is usually a cancelled scan; the fix is to run the scan again. |
| 8 | [Tech Community: large numbers of scheduled full scans cancelled](https://techcommunity.microsoft.com/discussions/microsoftdefenderatp/large-numbers-of-scheduled-full-scans-being-cancelled---whats-the-cause/4014555/replies/4074866) | D-community | Scans stop with 1002 when conditions change (battery), and are not resumed - the next run starts over. |
| 9 | [Tech Community: "Run antivirus scan" results in failed](https://techcommunity.microsoft.com/discussions/microsoftthreatprotection/run-antivirus-scan-results-in-antivirus-scan-failed/3934534/replies/3934758) | D-community | Start-MpScan fails at once with "A scan is already in progress" when another scan runs. |
| 10 | [Q&A: Does event 1118 imply the end of the scan?](https://learn.microsoft.com/en-us/answers/questions/460041/does-a-windows-defender-message-1118-imply-the-end) | D-community | Only 1001 / 1002 mark the end of a scan; other events do not. |
| 11 | [Q&A: Windows Defender logs](https://learn.microsoft.com/en-us/answers/questions/1183735/windows-defender-logs) | D-community | Operational log Microsoft-Windows-Windows Defender/Operational is where scan results live. |
| 12 | [Q&A: quick scan stalls near the end](https://learn.microsoft.com/en-us/answers/a/12474271) | D-community | Outdated engine / definitions can stall a quick scan; update first, then scan. |
| 13 | [Defender platform / engine updates](https://learn.microsoft.com/en-us/defender-endpoint/msda-updates-previous-versions-technical-upgrade-support) | D-official | Platform and engine ship separately and often; a platform update replaces the running binaries [I: a scan running during it is at risk]. |
| 14 | [Graylog Defender content pack](https://go2docs.graylog.org/illuminate-current/content_packs/microsoft_defender_antivirus_content_pack.htm) | D-official (vendor) | Pairs 1000 with 1001 / 1002 by Scan ID in practice. |

## What this means for us

1. **A restart cancels the scan; nothing resumes it** (1, 7, 8). Starting the
   quick scan in S07 and restarting in S10 means the S07 scan is wasted on
   every run that restarts. F45's re-run in S12 is the documented recovery (7).
2. **The tool can tell all three outcomes apart from the log**, not from the
   PowerShell job: 1001 = done, 1002 = cancelled, 1000 with neither = still
   running or killed by the restart (1, 10). The PowerShell job only lives as
   long as the tool's process (3) [I], so "Lost" says nothing about Defender.
3. **Update Defender first, scan after** (12, 13): the S10 Defender update
   should come before the scan whose result is reported.
4. **A second scan can be refused** while one runs (9): S12's re-run must
   handle "already in progress" (wait for 1001 / 1002 of that scan).

## Options (operator decides; none built)

| Option | Effect | Scope |
|---|---|---|
| A. Start the quick scan after the last restart (S11/S12), not in S07, when S10 will restart | no lost scan, no double scan; costs the scan time on the critical path | stage order change |
| B. Keep S07 start; in S12 read 1000/1001/1002 by Scan ID and re-run only on 1002 / no end event | exact reason in the report | code only (extends F45) |
| C. On "already in progress", wait for that scan's end event instead of failing | no false failure | code only |

## Sources (count: 14)
Listed in the table above.
