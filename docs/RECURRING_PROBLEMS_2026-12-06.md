# Problems that came back after a fix (as of 2026-12-06)

Operator: "list all the problems you've had issues with; by issues i mean that
problem has crept up again during testing after the initial attempt at fixing
it." Source: docs\PROGRESS.md, the live findings and this session's runs.
"Status" = where it stands now.

| # | Problem | Times it came back | Fix attempts | Status |
|---|---|---|---|---|
| 1 | DISM /RestoreHealth killed or stalled (broken-3) | 4 (runs #5, #6, #7, #8) | run #5 killed at the 3600 s cap -> longer limit + activity test (F26/F29); #6 killed as idle at 6633 s -> servicing CPU counts (F32); #7 killed at 6790 s, waiting after the payload -> stall diagnostics (F35); #8 killed while the WU agent worked -> the WU agent counts (F38) | F38 worked for the S10 Windows Update step (c5), but DISM itself has NOT been re-tested: c3 run #9 never got there (restore point) |
| 2 | S04 restore point hangs / aborts the run while Windows servicing is busy | 3 (2026-11-29 re-tests #1 and #2, 2026-12-04 c3 run #9, 2026-12-06 r6) | time limits on every System Restore call (F19); wait for TiWorker to finish (F23); CPU sampling of the WU processes + quiet twice in a row (F43) | NOT solved: r6 waited 20 + 15 min and timed out twice. Needs the operator's decision (stop WU services before the restore point: conflicts with B7) |
| 3 | Clock-offset test fault disappears before the tool runs (test harness) | 2 | Guest Additions time sync reset the clock -> GetHostTimeDisabled for variants 3 and 5; then Windows Secure Time Seeding reset it (c5 2026-12-04) -> break.ps1 sets UtilizeSslTimeData=0 | unproven: the c5 rerun was stopped, r5 is in tonight's plan |
| 4 | Defender quick scan reported "completed=False" | 3 | cycle 2: status read too early -> re-read QuickScanEndTime + event 1001; 2026-11-29: scan moved to the background (S07 -> S12), "never started" case handled; 2026-12-04 c5 + c2: the job is lost over update restarts -> S12 runs the scan again (F45) | F45 unproven in the VM |
| 5 | Checking the DNS servers is slow | 3 (2026-12-01, run #7, c5) | Resolve-DnsName waited ~20 s per dead server -> parallel 3-s UDP probe (F30); adapter list via Get-NetRoute (F33, did not help: 29.3 s); per-call timings (F36) | NOT solved: c5 still spent 51 s on "DNS servers answer"; the UDP probe is also still .NET (operator question open) |
| 6 | winget fails when offline (0x8A15004B) | 2 | 2026-11-28: S04 aborted every write stage because `winget export` failed offline -> export failure no longer aborts; 2026-11-29: the S10 winget section ran offline and failed (F16) -> skips offline | fixed (not seen again) |
| 7 | winget "Fast Cache" error 0x80071130 | 2 | 2026-11-30 `winget export` after the run; 2026-12-04 c2 the post-install check said Java was missing -> uninstall-entry fallback (F44) | F44 unproven in the VM |
| 8 | winget installs aborted with 0x80004004 | 2 | 2026-12-02 capps: K-Lite machine scope -> retried without --scope; 2026-12-04 c2: PowerToys download stalled at 285/308 MB for 20 min, the any-scope retry installed it | open: no "no-progress" timeout (operator question open) |
| 9 | Older-apps build installs nothing (the winget upgrade test bed) | 3 | 2026-12-01/02 builds ended "skipped=1" unnoticed; 2026-12-06: plan read as 1 element + parameter-name clash (monitor fixes), then the shared folder cannot be read in the guest -> VISO DVD | NOT proven: the first VISO build was 73 min in when the D: fault hit; r21 is first in tonight's plan |
| 10 | My harness handover / plan loop (2026-12-06) | 2 | -WaitForPids bound as one number -> did not wait, cut off c3 and an apps build; my fix assigned the array back to the [string] parameter -> loop hung | fixed + dry-run tested + a test for the bug class |
| 11 | S03 security audits take 20-25 min every run | every run | none: noted and accepted each night | open: the operator said run time is a bug |
| 12 | "Copilot" appears as a new program and is logged as failed | every run since 2026-12-04 | none | open (cosmetic): Windows/Store delivers it |

## What this says

- Items 1 and 2 are the same root cause: Windows' own servicing / Windows
  Update keeps the VM busy, and the tool's waits keep losing to it. Waiting
  longer has failed three times; the next step is a decision, not another
  timeout.
- Items 3, 4, 7, 9 have a fix that was never proven, because the run that would
  prove it was cut off (restore point abort, handover race, D: fault).
- Items 5, 8, 11 were never really fixed; 12 was never addressed.

## Research (2026-12-06)

Each item has a research note with 13-20 weighted sources in
docs\research_2026-12-06_recurring\ (index: README.md). Item -> note:
1 R01, 2 R02, 3 R07, 4 R08, 5 R03, 6 R11, 7 R09, 8 R05, 9 R10, 10 R12,
11 R04, 12 R06. The research found one live harness bug of the item 9 class
(break.ps1 scenario 23, ConvertFrom-Json piped into Where-Object): fixed, test
added (tests 355/355). Item 5 is mostly NOT DNS: the time is the cold WMI
start of Get-NetAdapter / Get-NetRoute (F36 timings).

## Fixes built 2026-12-06/07 from the research (VM proof running 2026-12-07)

1 R01-B (DoSvc counts as DISM activity); 2 R02-B/C (frequency put back at
once, VSS evidence on timeout); 3 R07-B (S12 reports who moved the clock);
4 R08-B/C (Scan-ID verdict, wait for a running scan); 5 R03-C/A (nslookup
probe, gateway from the registry); 7 R09 (0x80071130 wait + retry on every
winget call); 8 R05-A (download no-progress limit 600 s + retry); 10 R12-A
(test); 12 R06-A (Copilot / Store-queue programs = info). Details:
PROGRESS.md "Night 2026-12-07". Item 11 (S03 time) not changed yet.

## Came back after the fixes (2026-12-07 night, r5)

| # | Problem | What happened | New fix |
|---|---|---|---|
| 7 + 8 | winget 0x80071130 / 0x80004004 | r5 S10: winget-list 0x80071130 (30 s); K-Lite install 0x80004004 "Cancelling operation ... Installation abandoned" although its installer completed; one second later winget could not even start ("file cannot be accessed"), which ended the whole baseline section. The Store's own result shows App Installer (winget's package) was updated in that window. ONE root cause for items 7 and 8 | Invoke-AutWingetCall: wait while App Installer is active in the Store queue; retry once on 0x80004004 as on 0x80071130; a start failure waits and retries, never throws (tests 384/384) |
| 5 | DNS check | S03 judged 8.8.8.8 dead (the new nslookup probe's 3-s cap includes process start, 2.6 s in the VM) | cap 10 s |
| 11 | S03 run time | the full scan ran twice in one run (resume after the restart) | a clean full scan from the same run is not repeated |
| 3 | clock fault | proven fixed in r5 (time then DNS) | - |
| 4 | Defender quick scan | proven: S12 re-ran the stopped scan, completed | - |
