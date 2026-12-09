# Research of the recurring problems (2026-12-06)

Operator: "deep-dive research each and every problem on that list ... minimum
10 sources per problem, weights as per master instructions." Done by hand (no
sub-agents). Weights: [D-official] Microsoft / vendor docs > [D-blog]
Microsoft engineers' blogs > [D-community]; [P] project data; [I] inference.
List: docs\RECURRING_PROBLEMS_2026-12-06.md. Nothing here was built except
where marked DONE.

| File | List # | Problem | Sources | Main finding |
|---|---|---|---|---|
| R01 | 1 | DISM RestoreHealth killed | 15 | Long silent phases are normal and Microsoft-hosted answers say do not stop it; every kill was our own limit. Repair content comes from WU (the 26300 Insider VM may lack it). DoSvc not in the activity test. |
| R02 | 2 | Restore point vs busy servicing | 20 | VSS allows one snapshot creation at a time and WU makes its own restore point before installing: a documented lock. Our frequency = 0 stays on all run. A Windows restore point made after the run start may satisfy B7 (operator ruling). |
| R03 | 5 | DNS server checks slow | 17 | The 30+ s is cold WMI (Get-NetAdapter / Get-NetRoute), not DNS. Resolver timings 1-1-2-4-2 s are fixed by design. Non-.NET probe possible with nslookup -timeout=1 -retry=1. |
| R04 | 11 | S03 audits 20-35 min | 14 | The same scans take ~7 min on a real SSD PC; VM cycles always pay the full scan (no record in the snapshot). Signature audit repeats catalog lookups sfc already covers. |
| R05 | 8 | winget 0x80004004 / stalled download | 15 | Known DO-download freeze (winget-cli #4648); 0x80004004 is E_ABORT, not winget; DO job bytes give a real no-progress signal. |
| R06 | 12 | Copilot "new program" failed | 16 | Microsoft.Copilot is a default Store app Windows queues itself (our own Store timeline shows it); report as Windows-delivered info, not failed. |
| R07 | 3 | Clock fault reset before run | 17 | VBoxService SETS drift over 20 min; STS resets large errors at boot (needs a restart to switch off). Kernel-General 1 proves who moved the clock. |
| R08 | 4 | Defender quick scan not completed | 14 | A restart cancels the scan and nothing resumes it; 1000/1001/1002 by Scan ID tell done / cancelled / killed. Start the scan after the last restart or keep F45. |
| R09 | 7 | winget 0x80071130 Fast Cache | 16 | Code = ERROR_APP_DATA_NOT_FOUND (4400); both hits came while the Store serviced packages (App Installer itself once); MSIX blocks packages in DeploymentInProgress. Wait / retry. |
| R10 | 9 | Older-apps build installs nothing | 19 | No vendor change log fixes Windows-guest shared folders, but 7.0.2 predates 24H2; VISO is the vendor's own route. **Found and fixed a live bug: break.ps1 scenario 23 (round r23) piped ConvertFrom-Json into Where-Object.** |
| R11 | 6 | winget offline 0x8A15004B | 15 | = FAILED_TO_OPEN_ALL_SOURCES; both fixes match the sources. FIXED. |
| R12 | 10 | -File array binding | 13 | Documented: -File passes arrays as one string; a [string] parameter re-joins assignments. FIXED; other -File array parameters checked: safe today. |

## Decisions these open for the operator (none built)

1. R02-A: accept a Windows-made restore point (after run start, before the
   tool's first change) as the B7 point; R02-B: put the frequency value back
   right after our point.
2. R01-A: never kill DISM on a time limit (leave it running, report, S12
   verifies).
3. R03-A/C: adapter list from the registry; nslookup instead of the .NET probe.
4. R05-A: winget no-progress limit (DO job bytes / file growth, 10 min).
5. R06-A: Copilot (Windows-delivered) as info, not failed.
6. R08-A/B: quick-scan timing and Scan-ID reading.
7. R09-A/B: wait while App Installer is being serviced; retry on 0x80071130.
8. R04-B, R07-A, R10-C: harness changes (dev only).

## Built 2026-12-06 (operator: "Code-only fixes first"; not yet run in a VM)

R06-A Copilot / Store-queue programs logged as info (S10); R05-A winget
download no-progress limit 600 s (Invoke-AutTool -StallSec, progress bar kept,
stall -> retry); R09-B 0x80071130 -> wait for App Installer status Ok, retry
once (Invoke-AutWingetCall, all winget call sites); R01-B DoSvc counts as DISM
activity; R08-B/C Defender scan verdict by Scan ID (scheduled maintenance scans
ignored), a running scan is waited for; R02-B frequency value put back right
after our restore point; R02-C VSS writer / event evidence on timeout; R03-C
DNS probe = parallel nslookup (no .NET socket left). Tests 375/375, Parse +
Static PASS. Added 2026-12-07: R03-A part (IPv4 gateway from the registry),
R07-B (S12 clock-change report), R12-A (test); tests 379/379, Smoke PASS.
Found: Windows nslookup ignores -port; this host drops loopback
UDP between processes (no firewall rule added). NOT built: adapter "Up" from the registry (stale values), R04-D (spoofable
cache: operator), harness R04-B/R07-A/R10-C (after tonight's runs).
