# R01 - DISM /RestoreHealth stalls or is killed (recurring item 1)

Researched 2026-12-06, by hand (no sub-agents). Weights: [D-official] Microsoft
docs > [D-blog] Microsoft engineers' blogs > [D-community] Q&A / forums (an
"AI answer" on Microsoft Q&A counts as community, lowest). [P] = this
project's own run data. [I] = my inference, not stated by a source.

## The problem in one line

broken-3 (hosts block WU + calc.exe changed): DISM RestoreHealth ran 60-113 min
and was killed 4 times (runs #5-#8) by the tool's own time / idle limits.

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [Repair a Windows Image](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/repair-a-windows-image) | D-official | No /Source = the Features-on-Demand default source (Windows Update). /LimitAccess stops WU being used. More than one /Source: first hit wins. |
| 2 | [Fix Windows Update corruptions and installation failures (KB 947821)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/installing-updates-features-roles/fix-windows-update-errors) | D-official | "DISM repair works best when you connect to Microsoft Update servers"; without WU use a Windows folder / USB / DVD of the SAME OS version with /LimitAccess. Code table: 0x800F0906 = download failure for "Inbox Corruption Repair", 0x800F081F = source missing. DISM checks Servicing\Packages, WinSxS\Manifests and the COMPONENTS / CBS registry; log = CBS.log + CBS.persist.log. |
| 3 | [Configure a Windows Repair Source](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/configure-a-windows-repair-source) (old [MSDN copy](https://msdn.microsoft.com/en-us/library/windows/hardware/dn898503(v=vs.85).aspx)) | D-official | Policy "Specify settings for optional component installation and component repair" sets the source; WU is used by default if policy allows; firewall must allow WU; Wim:path:index syntax. |
| 4 | [Policy CSP ADMX_Servicing](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-admx-servicing) | D-official | Registry home of that policy: HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\Servicing (Servicing.admx). A machine with this policy pointing to a dead share would also stall DISM. |
| 5 | [Unsticking Windows Updates That Are Stuck In Their Tracks](https://techcommunity.microsoft.com/blog/coreinfrastructureandsecurityblog/unsticking-windows-updates-that-are-stuck-in-their-tracks/570743) | D-blog | Order: reset SoftwareDistribution first, restart, THEN DISM. "In cases where Windows Updates are not broken" plain RestoreHealth works; when WU is broken use /Source + /LimitAccess. |
| 6 | [Dism stuck at 62.3 % (Microsoft Q&A)](https://learn.microsoft.com/en-us/answers/questions/5784360/dism-app-stuck-at-62-3-how-to-fix-it) | D-community (MS-hosted) | Answerer: 62.3 % = DISM downloading repair content, speed depends on the connection, "be patient". Another answerer: stuck at 62 % usually = no repair source found. |
| 7 | [KB5077241 appears to damage DISM on 24H2 and 25H2](https://learn.microsoft.com/en-us/answers/questions/5806219/kb5077241-appears-to-damage-dism-on-24h2-and-25h2) | D-community | Mar 2026: after an optional preview update every machine failed RestoreHealth with 0x800F0915 "repair content could not be found anywhere". WU itself can have no payload for the installed build. |
| 8 | [DISM 0x800f0915 persists](https://learn.microsoft.com/en-us/answers/questions/5915538/dism-error-0x800f0915-persists-despite-windows-upd) | D-community | Same symptom, 2026; fix = a source that matches the build exactly. |
| 9 | Insider build 26200.x repair content not found (Microsoft Q&A, [answer](https://learn.microsoft.com/en-us/answers/a/5615344)) | D-community | Insider flights: WU had no matching repair content; advice = matching ISO + /LimitAccess, or an in-place repair. |
| 10 | [The source files not found running DISM /RestoreHealth](https://learn.microsoft.com/en-us/answers/questions/179052/the-source-files-not-found-running-dism-restorehea) | D-community | Source build mismatch = 0x800F081F. |
| 11 | [DISM RestoreHealth is stuck (Microsoft Q&A)](https://learn.microsoft.com/en-gb/answers/questions/2284126/dism-restorehealth-is-stuck) and [techcommunity thread](https://techcommunity.microsoft.com/discussions/windowsinsiderprogram/dism-online-cleanup-image-restorehealth/4403414) | D-community | The percentage is not a live indicator; check dism.exe / TrustedInstaller activity and the CBS.log tail; do not stop it while it is servicing. |
| 12 | [Eleven Forum: Restorehealth stuck](https://www.elevenforum.com/t/dism-restorehealth-stuck-error-87.37076/post-608162) | D-community | Users: hung at 62.3 % for an hour to "several hours", then finished on its own. |
| 13 | [allthings.how DISM guide](https://allthings.how/?p=437), [TheWindowsClub](https://thewindowsclub.com/dism-online-cleanup-image-restorehealth-is-stuck), [EaseUS](https://www.easeus.com/partition-master/dism-online-cleanup-image-restorehealth-stuck.html) | D-community (vendor blogs) | Act only if the percentage has not moved for hours AND the disk is idle; if WU is damaged / blocked / offline RestoreHealth "may remain in progress and eventually fail". |

## What this means for us

1. **Killing DISM is the real fault, not DISM.** Every source that measures
   (6, 11, 12, 13) says long silent phases are normal and that the percentage
   says nothing; Microsoft-hosted answers say do not stop it while it services.
   Our four kills were all decisions of our own limits (3600 s cap, idle test,
   payload wait, WU agent wait). [P] runs #5-#8.
2. **The source is the cause of the length.** With no /Source, DISM fetches
   "Inbox Corruption Repair" content through Windows Update (1, 2, 3). In
   broken-3 the calc.exe change also corrupts its WinSxS hard link (Rules.psm1
   2026-11-28 note), so sfc alone cannot fix it and only WU has the file. [P]
   run #7: a 267 MB payload, then the WU agent worked for minutes.
3. **The test VM is on Insider build 26300.** Sources 7-9: WU can lack repair
   content for flight / preview builds. Our long waits may be partly a
   test-bed effect that a released 24H2/25H2 PC would not show. [I] Not
   proven; the VM's CBS.log of the next run would show "Missing replacement
   payload" or a successful repair.
4. **The activity test is still incomplete.** F38 added the WU agent. WU
   downloads in Windows 10/11 go through Delivery Optimization (DoSvc), which
   is not in the list. [I] (DoSvc's role in WU downloads is documented, see
   R05; not yet seen in our logs.)

## Options (operator decides; none built)

| Option | Effect | Scope |
|---|---|---|
| A. Never kill DISM on a time limit; at the cap leave it running, report "still repairing" and let S12 verify later | No more killed repairs; run may end with the repair unfinished | fits B6/B11; changes the run-time budget |
| B. Add DoSvc + network bytes of the WU agent to the activity test | Fewer false "idle" kills | code only |
| C. Run DISM only when ScanHealth says the store is corrupt; sfc alone when only sfc complains | Skips the WU download when the store is fine | already true by rule; broken-3 really is store corruption |
| D. Test DISM repair on a released build VM | Says whether 26300 is the cause | needs a new baseline (VM decision) |

## Sources (count: 15 distinct pages)
Listed in the table above.
