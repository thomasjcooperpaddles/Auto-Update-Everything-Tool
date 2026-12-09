# Scope check: what is built vs the original scope and research (2026-12-06)

Operator: "check what you've built against the original scope of this project
and the research done when we started before you go any further."
Compared with: 01_SCOPE_CHART.md (B1-B14, features #1-#38, section 4
exclusions, stage specs), docs\DECISIONS.md, docs\RESEARCH_2026-11-25.md and
the code in src\src.

## Holds (checked in the code)

| Boundary / feature | Check |
|---|---|
| B6 never reboots by itself | no Restart-Computer / shutdown /r in src\src; exit 1 = "restart needed" |
| B7 restore point before the first change | S04 restore point first; the time/DNS step runs after it; abort (exit 3) when it cannot be made (c3, c6 aborted correctly) |
| B8 BIOS / firmware / partitions never | WU driver offers with DriverClass Firmware or a BIOS/firmware/UEFI title are excluded (WindowsUpdate.psm1 86-87); no bcdedit / diskpart / partition calls |
| B11 never force-closes a user app (#3) | S10 defers a running app to the end, skips + reports if still open; the only process kills are the tool's own children, a hung cleanmgr and the watchdog |
| B14 update only + baseline list (#38) | new programs during S10 reported (Copilot), not removed |
| Section 4 no disabling of security features | no code turns off WU, Defender real-time, SmartScreen or the firewall (break.ps1 does, in the test VM only) |
| #21 / 8.1 DNS | 8.8.8.8 default by operator decision 2026-12-04; D-02 (laptops: working DNS not replaced) unchanged |
| Time first, DNS second | operator decisions 2026-12-04; scope S08 step 5 records it |

## Does NOT match: decided by me, never confirmed by the operator

These change the machine where the scope says "report only" (B10: tamper
findings are never acted on automatically). They are in DECISIONS.md as
"(mine, for review)" or not there at all:

| # | Behaviour | Where | Scope conflict |
|---|---|---|---|
| 1 | Dead WinHTTP / user proxy turned off (F14, 2026-11-29) | Tamper.psm1 Disable-AutDeadProxy, S04 time/DNS step | B10 + my own 2026-11-28 row "Dead WinHTTP proxy: report only (removal stays the operator's)". No decision row at all. |
| 2 | Hosts lines that block Windows Update commented out | Tamper.psm1 Disable-AutHostsUpdateBlocks | B10 (hosts = tamper audit) |
| 3 | Windows Firewall profile OFF -> turned ON in S11 | Firewall.psm1 | B10 (tamper audit finding); scope #7 is about rules, not profiles |
| 4 | Disabled update services (wuauserv, BITS, UsoSvc, WaaSMedicSvc, CryptSvc, TrustedInstaller, msiserver) set back to their default start type | rule svc-update-disabled | scope S08 step 3 only starts STOPPED Auto services |
| 5 | Dead static DNS -> the network's DHCP DNS (else 8.8.8.8) | Dns.psm1 | the 8.8.8.8 fallback is covered by the operator (2026-12-04); the DHCP-first part is mine |

Each has a backup + revert and was proven in the VM, but none was the
operator's call. Options: approve as built, or switch back to report only.

## Open proposals that would conflict with the scope if built as proposed

- Stop WU services before the S04 restore point when WU is busy (r6 failed on
  it): a change before the restore point (B7). Operator decision needed.
- WMI salvage before S04 (docs\RESEARCH_2026-12-04_WMI.md): same B7 conflict.
- New rules for WU policies / disabled services / page file / UAC / SmartScreen
  (expected gaps of test rounds r7, r9, r10): new detections are within #14
  (report only); any automatic fix would be a new scope item.
- "do not use .net for DNS": the 3-s UDP probe (F30) is still .NET sockets, and
  the direct-internet test (Tamper.psm1 Test-AutDirect, [Net.HttpWebRequest])
  resolves its host name through .NET. Operator decision needed.

## Known gaps against the scope (not built)

- #4 Patch My PC: not on the stick (D-06), S10 skips it with that reason.
- The S04 section of the scope chart does not list the time/DNS step (it is in
  S08 step 5 and DECISIONS); documentation only.

## Fixed in this check (wording only)

- Scope row #21 said OpenDNS: now the default DNS (8.8.8.8 since 2026-12-04).
- Test scenario 21 expected the tool to "close" running apps: now "defer, skip +
  report if still open (B11: never closes an app)" (break.ps1, TEST_ROUNDS).

## Test harness (dev only, not shipped)

Everything under src\dev\vm (VMs, plan loop, break variants, VISO, disk guard)
is excluded from the release build (R3) and does not change the tool's scope.

## Operator decision (2026-12-06)

"Keep all five": the five repairs above are approved as built (DECISIONS.md row 2026-12-06, scope B10 lists them as exceptions). The open proposals stay open.

## Check against the research (docs\RESEARCH_2026-11-25.md, 2026-12-06)

Operator: "what about what you've done against the research done at the
beginning of this project?" Checked every one of the research's 12 top
corrections, its 5 second-tier items and its 8 open-decision leanings in the
code (one search per item; lines checked where a hit was unclear).

### The 12 corrections: all built as the research says

| # | Research correction | In the code |
|---|---|---|
| 1 | no ProcessStartInfo.ArgumentList on .NET Framework: ArgvQuote | Exec.psm1 ConvertTo-AutArgvQuoted |
| 2 | no Kill(tree): taskkill /T /F | Exec.psm1 Stop-AutProcessTree |
| 3 | winget: MSI 3010 -> 0 + reboot flag, 1641 -> 0x8A15010B | config\winget-codes.json (0x8A15010B = success_reboot) |
| 4 | DCU codes 1 reboot, 2 error, 5 pending, 3000, 3004 | OemDrivers.psm1 header + mapping |
| 5 | AllowTelemetry: write 1, not 0 (0 acts as 1 off Enterprise) | privacy.json diag.level value 1 |
| 6 | CloudContent / web-search policies are "Pro NO" | privacy.json per-edition actions |
| 7 | PMPC portable v5 exists | code supports it; NOT on the stick (D-06 open) |
| 8 | logon task: battery defaults, 3-day limit | Resume.psm1 battery + ExecutionTimeLimit overrides |
| 9 | Fast Startup "Shut down" / ARSO also fire logon | Resume.psm1 Test-AutRealRestart (boot time vs armed time) |
| 10 | ProgramData is user-writable: ACL + owner + hash | Resume.psm1 ACL by SID, owner Administrators, SHA-256 check |
| 11 | firewall .wfw import replaces the whole policy | Snapshot.psm1 per-rule JSON journal |
| 12 | cleanmgr /sagerun runs on every drive, can hang | Cleanup.psm1 StateFlags profile, waits for dismhost, StopHungCleanmgr |
| T | Norton Family needs the parent account; pnputil will not force an older driver; w32tm no /force + 15 h limit; msstore cannot upgrade UWP; 26H2 eKB is an "Upgrade" | Norton.psm1 queue item; OemDrivers.psm1 delete-then-add revert; Repair.psm1 widen-and-restore phase limits; StoreApps.psm1 does not use msstore upgrade; WindowsUpdate.psm1 "Upgrades" name match |

### Open decisions vs the research's leaning

| Decision | Research leaning | Built |
|---|---|---|
| D-02 DNS on laptops | report only for WORKING DNS | yes (dead DNS repair on laptops too: operator 2026-12-04) |
| D-03 encrypted external drive | - | report only (operator) |
| D-04 location | desktops DisableLocation=1; laptops apps=2 + search=0 | yes (privacy.json) |
| D-05 feature upgrades | excluded by default | yes |
| D-06 Patch My PC | portable from the stick | OPEN: not on the stick |
| D-07 test VM | VirtualBox **7.2.x** (pinned validated version) | **DIFFERENT: VirtualBox 7.0.2** (upgrade not approved). Consequence seen: 7.0.2 Guest Additions cannot open shared folders on Windows build 26300 (worked around with a VISO DVD) |
| D-01, D-08 | no research input | D-08 "No git" (operator) |

### Recent work (2026-12-04 to 12-06) vs the research

- Time first: follows P12 (w32tm, no /force, 15 h limit handled). Servers by
  IP and 8.8.8.8 are operator decisions; Google DNS is on Windows' DoH list
  (the research's OpenDNS concern no longer applies).
- WU component reset still Microsoft's 3-service procedure (P12/P14).
- F45 Defender re-scan, F44 Java check, F43 restore-point wait: no research
  rule touched; no conflict.
- The five approved B10 exceptions have no research basis either way (the
  research treated tamper findings as report only; the operator approved them).
- Test harness: research P17 notes VM results for defrag / SSD rules are not
  representative of real hardware; still true.
