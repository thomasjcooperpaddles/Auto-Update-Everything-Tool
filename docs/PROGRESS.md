# Progress

Newest first. Every task lists its evidence. Read this at session start
(03_BUILD_PROCESS 1.3); it is newer than the handoff JSON.

## VM layout from 2026-11-28 (operator): ONE baseline + ONE test VM

- `AUT-Win11-Home` = the BASELINE. Only its snapshot `clean` is kept. It
  is never started, broken or tested: every harness script calls
  `Assert-AutNotBaseline`.
- `AUT-Win11-Test` = the ONE test VM: a linked clone of
  `AUT-Win11-Home/clean`, about 2 MB until it is broken.
  - For each new batch of problems, `Reset-AutTestVm` deletes it and
    clones it again; `break.ps1 -Variant n` breaks it.
  - Its only snapshot is `batch`, so cycles can be re-run after fixes.
- A batch that passes is retired: its problems are not planted again, and
  the next batch is new.
  - Batch status: broken-1, broken-2 and broken-3 ran, fixes F1-F13 are
    made, and the VM re-runs that prove them are pending.
  - So the next run re-tests those three until they pass, then moves on to
    new batches (apps, broken-4, then new variants).
- Deleted 2026-11-28 on the operator's instruction: snapshots `clean-8g`,
  `broken-1`, `broken-2`, `broken-3` (~10 GB).
- Results now go to `D:\VMs\results\AUT-Win11-Test\`; the earlier ones stay
  under `D:\VMs\results\AUT-Win11-Home\`.
- Run one batch: `powershell -File src\dev\vm\Invoke-AutNightQueue.ps1 -Steps "b2,c2"`
  (bN = remake + break with variant N, cN = cycle it; re-run cN after a fix).

## 2026-12-08 (evening): comment rewrite + line-by-line bug check (no VM, no downloads)

Operator: "dial back the commentry ... one comment summarising a section ...
DO comment sections where you had particular trouble ... Do a bug check".

- Every comment in src\src, build\ and dev\ rewritten: short, plain, one
  summary per section, the hard-won notes kept. Tests left as they were.
  Code proven unchanged by token comparison against the backup
  D:\AI\TechSupportCHAT\_comment_pass_backup_20261208 (80 files, 0 code
  changes outside the fixes below; BUGFIXES.txt lists them, originals kept
  as .orig).
- Bugs found and fixed, each with a test in tests\BugCheck.Tests.ps1:
  1. Watchdog.psm1: the watchdog command line was quoted by hand; with the
     tool at a stick root (ToolRoot "F:\") the watchdog never started.
  2. resume\watchdog.ps1: 5.1 ConvertFrom-Json array trap - after a crash
     the run-only settings (2+ saved) were never put back.
  3. Norton.psm1: uninstall arguments split on spaces / cut at the expanded
     exe length (quoted paths, %ProgramFiles% strings broke).
  4. Signatures.psm1: sigcheck CSV header matched exactly; quoted fields
     would have given no Verified value (not confirmed: sigcheck is not on
     the stick; the fix is harmless either way).
  5. Winget.psm1: the retry calls (E_ABORT / Fast Cache / stalled) threw when
     winget could not start - exactly while App Installer is being replaced.
  6. Snapshot.psm1 + Repair.psm1: module functions do not inherit the stage's
     ErrorActionPreference, so failed undo writes (DNS restore, restore-point
     frequency, WU reset undo, W32Time correction limit put-back) were silent
     and logged as done. Now they throw and the caller logs REVERT FAILED; the
     WU reset undo always restarts its services.
- Tests 401/401; Parse, Json, Static, Smoke (150 functions, 0 threw) PASS.
- Release 1.0.0-rc6 built (rc5 superseded: it lacks the fixes above).

## 2026-12-08: real-PC readiness + maker drivers without vendor apps (no VM, no downloads)

Operator: "Don't download, don't run any VM's ... get this tool running on a
working computer" + "the top 5 consumer pc brands for updating drivers" +
"ideally dont install a tool".

- Dry run of S01-S03 on the operator's PC (Dell G16 7630, Win 11 Home 26300,
  unelevated, Audit, temp folder; dev\Invoke-AutDryRun.ps1): no stage threw;
  expected "access denied" on BitLocker only; health gate passed (5 warnings,
  the old 12-06 disk events); battery wear 44.8 % reported.
- BUG found + fixed (real hardware only): the VPN (ProTUN) makes the Wi-Fi
  DNS 192.168.128.1 unreachable while Windows resolves names: S04 would have
  set Wi-Fi DNS to 8.8.8.8 on a WORKING PC. Now an adapter's DNS is changed
  only when Windows' own resolver cannot resolve a name; otherwise reported.
  S03 also never probed the default DNS ("default DNS does not answer
  either" on every run): fixed.
- USB launch check on real hardware: the SanDisk stick (F:, exFAT) is
  accepted, the NVMe drives refused.
- Drivers: OemPacks.psm1 (docs\research_2026-12-08_oem_drivers.md, 18
  sources): Dell / HP / Lenovo official driver-pack catalogs -> HTTPS
  (curl.exe) from the maker's hosts -> hash + maker signature -> INFs for
  present hardware only, never firmware -> pnputil one INF at a time. ASUS /
  Acer: no catalog, no silent tool: Windows Update (reason logged). No vendor
  app is installed; an already-installed Dell Command Update is only the
  fallback. settings.json oem.driver_packs. NOT run end to end (no downloads).
- Tests 394/394; Parse, Json, Static, Smoke PASS. Release 1.0.0-rc5 built.

## PAUSED 2026-12-07 11:26 (operator)

"stop all VM's and pause all tests until I tell you to resume". Loop, cycle and
watcher stopped, AUT-Win11-Test powered off, STOP-QUEUE + live\STOP-WATCH set.
Done this morning: r5 (PASS: time then DNS, R08, R02-B; fixes for the DNS cap,
clock report, winget start failure, App Installer replaced during winget = the
root cause of recurring items 7 + 8, repeated full scan, Store scan job),
fx-3-dism (S04 abort, item 2; harness now plays "restart, wait, run again"),
r21 (149-app build stopped: ~11 h; 36-app subset), r21b (S04 abort again; fix:
no doomed restore-point retry; S12 export folder fix). Tests 386/386, Parse /
Static / Smoke PASS. Open for the operator: R02-A (accept Windows' own restore
point), Norton installer download (#35). Details: D:\VMs\results\AUT-Win11-Test\live\findings.md,
docs\SCOPE_PROOF_2026-12-07.md. Next rounds on resume: r21b, fx-3b-dism,
g1-start-gates, r5b, r23, r22, r12, r11, r7, r9, r10, r13-r18.

## Night 2026-12-07: research fixes built and under VM test

Operator 2026-12-06 "Code-only fixes first", 2026-12-07 "finish the fixes and
run the VM tests of all those fixes tonight". Built from
docs\research_2026-12-06_recurring (R01-R12), each with tests:

| Research | Change | Where | Test |
|---|---|---|---|
| R06-A | new programs Windows / the Store queue delivers (Copilot, M365 Copilot, any package the Store queue listed) = info, not failed | StoreApps Get-AutWindowsDeliveredReason, Wait-AutStoreUpdate QueueFamilies, S10 | Research.Tests |
| R05-A | winget download no-progress limit 600 s: killed only while the last output line is a progress bar (c2 PowerToys sat at 308/308 MB 18 min); install / upgrade keep the bar (-KeepProgress); a stall gets a retry | Exec Invoke-AutTool -StallSec, Winget, BaselineApps | live child-process tests |
| R09-A/B | 0x80071130: wait (max 180 s) for App Installer status Ok, 30 s pause, one retry; every winget call site | Winget Invoke-AutWingetCall | fake winget.cmd |
| R01-B | Delivery Optimization (svc:DoSvc) counts as DISM activity | Repair | Exec.Tests |
| R08-B/C | S12 reads Defender 1000/1001/1002 by Scan ID (scheduled maintenance scans, trigger 55, ignored); a running scan is waited for; a re-run only for stopped / cut by restart / none | Defender, S12 | fixtures from real host events |
| R02-B | restore-point frequency value put back right after our point (from the run-only record), not at S15 | Snapshot | source test |
| R02-C | on a System Restore timeout: vssadmin writer states (no English matched) + VSS / SystemRestore / volsnap events to the artifacts and the reason | Snapshot Save-AutVssEvidence | English + German fixtures |
| R03-C | DNS probe = parallel nslookup (-timeout=1 -retry=1, trailing dot), answer = an address other than the server's; the .NET UDP probe and its packet helpers deleted (OP "no .net for DNS") | Dns | parse fixtures + live |
| R03-A (part) | IPv4 gateway from the Tcpip registry key (DhcpDefaultGateway / DefaultGateway), Get-NetRoute only as fallback; "Up" still from Get-NetAdapter (the registry keeps stale values) | Dns Get-AutRegistryGateways | live: matches the active routes |
| R07-B | S12 reports clock changes of 60 s or more during the run and the process that made them (Kernel-General 1) | Preflight, S12 | live + pure |
| R12-A | regression test: no comma list for an array parameter through -File in dev\vm | tests | - |

Found while building: Windows nslookup ignores -port (8.8.8.8 with -port=5354
still answered); this host drops loopback UDP between two processes (no rule
added), so the fake-server DNS test was replaced by a live check. Full bug
check: Parse, Json, Static, Smoke PASS; tests 379/379.

Not built (reasons): R03-A adapter "Up" state from the registry (not
possible: stale values); R04-B / R10-C harness changes (they would change
what tonight's rounds measure; after the night); R04-D signature cache
(a verdict kept by path + size + write time can be spoofed by malware that
resets the time stamp: a security trade-off for the operator), R04-C, R01-A,
R02-A, R08-A, R09-C (need an operator decision, README list).

VM plan tonight (one VM, 16 GB): r5-clock-15h, fx-3-dism (b3,c3), then
r21-running-apps; started 01:24 (loop + watcher, STOP-QUEUE removed at the
operator's go).

## Prepared for tonight (2026-12-06 evening): ONE VM, 16 GB, host disk guard

- D: fault 04:46 explained: SN770 firmware 731030WD has the known Windows 11
  Host Memory Buffer bug; our load (2 VMs + 13.6 GB VISO reads + stage copy)
  triggered it. Fixed by the operator: SN770 731150WD (SanDisk Dashboard),
  Dell BIOS 1.37.0 (Windows Update); 0 disk errors after the reboot. 151
  project files checked: no NUL damage, same as the C: copy
  (C:\Users\TJC\AutBackup_20261206; per-file reviews C:\Users\TJC\AutReview_20261206).
- Operator: "only one single vm at a time ... ram to 16gb again ... do not run
  a vm until I say go" (DECISIONS.md).
- Harness: Reset-AutTestVm 16384 MB + F-M3 (a failed disk delete of an
  already unregistered VM no longer throws; leftover folder removed);
  Assert-AutSingleTestVm in cycle / builds / plan loop; plan loop MinFreeGb 18;
  Get-AutHostDiskErrors + Stop-AutOnHostDiskError (plan loop before each step,
  watcher every poll): VM off + STOP-QUEUE on any host storage error.
- Plan: AUT-Win11-Test\test-plan.json, next rounds r21-running-apps (first
  real older-apps winget test), r7, r23, r5, r22, r9, r10, r11, r12, then
  regressions. AUT-Win11-Test2 retired. STOP-QUEUE set until the operator's go.
- Monitor brief ready: docs\MONITOR_BRIEF_2026-12-06_night.md.
- Bug check: Parse/Json/Static PASS, Smoke 128/0 threw, tests 354/354 (+2:
  single-VM/16 GB/disk-guard wiring; no array assigned to a scalar parameter
  in any dev\vm script = the WaitForPids bug class).
- Still open (operator): stop WU services before the S04 restore point when WU
  is busy (r6 failed on it); WMI repair option; .NET UDP DNS probe.
- Research of the recurring problems (docs\research_2026-12-06_recurring\R01-R10
  so far) found a live harness bug: break.ps1 scenario 23 (round r23) piped
  ConvertFrom-Json into Where-Object, so the app to pin was ALL apps (PS 5.1).
  Fixed + regression test over every script; tests 355/355, Parse/Static PASS.

## Night 2026-12-06: two test VMs in parallel, looping until stopped

Operator: "lower the VM ram usages to 8gb and spin up as many as you can fit
in the ram at a time. Have a sub-agent at sonnet level monitoring them ...
fix any stuck or frozen states in the code ... Make one of the VM's the
testing bed thats working normally ... wget installs and updates ... keep
going until I stop you" (docs\DECISIONS.md 2026-12-06).

- Host 32 GB, about 24 GB free: two 8 GB VMs (a third would page).
- AUT-Win11-Test: loop b3,c3,b5,c5,b2,c2,b4,c4,b1,c1 (broken variants;
  c3 proves F43, c5 the clock +2 days path with Secure Time Seeding off).
- AUT-Win11-Test2 (new, linked clone of clean): loop bapps,capps = normal
  machine with the cached apps at older versions -> S10 baseline installs
  and winget upgrades checked per round.
- Harness: `Reset-AutTestVm -MemoryMb 8192` (clone retried if the baseline is
  busy), cycle sets a powered-off snapshot down to 8 GB,
  `Get-AutVmAccountFor` (clones of clean use the AUT-Win11-Test entry; no
  credential copy), `dev\vm\Invoke-AutTestLoop.ps1 -Vm -Steps` (rounds until
  STOP-QUEUE; waits for 9 GB free host memory before a round). Stop all:
  create `D:\VMs\results\<vm>\STOP-QUEUE` for both VMs.
- Sonnet monitor watches both (findings in each VM's live\findings.md) and
  may fix stuck/frozen code paths with the full bug check before the next
  cycle copies the tree. Tests 350/350, Parse/Static PASS at start.
- Operator, later: "each test vm tests NEW things each new round ... in
  priority order of most common to least common faults". Order and reasons:
  docs\TEST_ROUNDS_2026-12-06.md (the research has no frequency counts: the
  order is my ranking within the researched fault classes). New break.ps1
  variants 6-12 (WU stuck, disk full, WU policy, clock 15 h, optimizer
  damage, security off, crashes, device) and normal-machine scenarios 21-23
  (apps running, pin + Store auto-update off, winget source removed).
  `dev\vm\Invoke-AutPlanLoop.ps1 -Vm` runs D:\VMs\results\<vm>\test-plan.json
  round by round (re-read each round; passes repeat; "once"/"later" rounds;
  a round under 2 min pauses 10 min). Dry-run tested with a dummy plan.
- Incident 00:49: my handover passed `-WaitForPids 16488,4760` through -File,
  which bound as ONE number, so the plan loops did not wait: b6 re-cloned the
  VM under the running c3 (F43 retest lost) and a cycle hit the apps build.
  Fixed (string split, own variable), everything stopped, clean start 00:55.
  F43 is exercised in every round's S04.
- Monitor fix: the first apps build installed 0 of 149 apps (PS 5.1
  ConvertFrom-Json gave the plan array as one element); Install-AutTestApps /
  New-AutAppsSnapshot fixed, the build now fails if fewer apps than planned.
- Results so far (monitor handback 02:57):
  - r6-wu-stuck (c6, 20261206-005940): FAIL exit 3. The S04 restore point
    aborted after 70 min (20 min wait for quiet servicing, 900 s timeout,
    15 min wait, 900 s timeout) while the WU agent rebuilt the overwritten
    DataStore.edb (about 90% of a core). Windows healed the datastore
    itself, so the tool saw no WU error: the datastore and stuck-reboot-flag
    faults were not exercised.
  - PROPOSAL (needs operator): stop wuauserv/UsoSvc/BITS before the restore
    point when the WU agent stays busy. 2nd time S04 lost a whole run to
    Windows Update (c3 2026-12-04 too).
- Older-apps build never worked, on any night: shared folders fail in this
  guest (`\\VBoxSvr\...` "cannot find the path" although VBoxSF runs and is
  first in the provider order; Guest Additions 7.0.2 on build 26300).
  - Fix: the 149 planned installers (13.6 GB) go in as a VirtualBox VISO
    DVD, short paths aNNN\name for the 64-char Joliet limit, guest plan
    rewritten, DVD ejected before the snapshot (New-AutAppsSnapshot,
    Install-AutTestApps -Share auto).
  - Round r21-running-apps-redo added; r0 and the first r21 built without
    apps. Tests 352/352.
- Fresh Sonnet monitor started 03:0x (the first one handed back with its
  context full).

## Night 2026-12-04: time first, then DNS (operator decisions, docs\DECISIONS.md)

Operator: "fix the time sync first ... fix the dns after the time sync ...
do not use .net for DNS. DNS server is 8.8.8.8 as a default until user
changes it." / "use the actual IP not just time.windows.com" / "Please run
tonights session and impliment and fix as many new features as possible for
fixing broken computers."

### Built (no VM proof yet; queue b5,c5,b3,c3,b2,c2 started 00:58 with the live monitor)

- F40 order: layers `time`, `dns`, then bottom-up (Rules.psm1, schema.json).
  `Repair.psm1 Invoke-AutFoundationRepairs` runs at the end of S04 (after
  the verified restore point + snapshot): time entries -> hosts update
  blocks -> dead DNS / dead proxy (moved from S09, `Dns.psm1
  Invoke-AutDnsRepair`) -> `dns` entries -> internet re-probe -> a time fix
  that could not verify while offline is retried ('retry', soft fail,
  first attempt's revert data kept). Repairs skipped for "online" in S03 are
  switched on when DNS works (`Update-AutPlanOnline`). S08/S09 skip what was
  done (run carry `FoundationDone`). The per-entry fix/verify/revert/history
  logic moved from S08 to Repair.psm1 (`Invoke-AutFixPlanEntry`), shared;
  kill-switch count shared via `Context.RepairFailures`.
- F41 time: rule `time-sync-broken` (W32Time Disabled / Type NoSync / no
  server; W32Time moved out of svc-update-disabled), `net-clock-offset` now
  layer time, no "online" precondition (the clock is measured through IPs).
  `Invoke-AutTimeResync`: Windows default start type, start, time servers
  `129.6.15.28,0x9 129.6.15.29,0x9 time.windows.com,0x9` (settings.json
  `time.ntp_servers`, NIST IPs from tf.nist.gov; never on a domain member),
  MaxPos/MaxNegPhaseCorrection widened only for the resync when the offset
  is unknown or >= the limit (stand-alone default 54000 s, confirmed on the
  G16), resync x3 (/rediscover), revert type `time_config`. Clock check
  (`Get-AutClockOffset -Servers`) tries the NIST IP first (`/period:5`: NIST
  asks <= 1 query / 4 s) and runs in S01/S12 even when offline. Host check:
  NIST IP answered, offset -0.03 s.
- F42 DNS: `settings.json dns` (8.8.8.8, 8.8.4.4; IPv6 Google) replaces the
  hard-coded OpenDNS in the S09 rule; dead DNS -> DHCP DNS, else the default
  DNS when it answers (new action SetDefault, laptops too); the internet
  check's name lookups use Resolve-DnsName instead of the .NET resolver.
  Still .NET: the 3-s UDP probe of each DNS server (F30): question for the operator.
- Broken variant 5 (dev\vm\broken): W32Time NoSync + BIOS clock +2 days
  (over the 15 h limit) + the network's DNS blocked by an outbound firewall
  rule (8.8.8.8 works). GA time sync off for its cycle.
- Tests 347/347 (+8), Test-Parse/Json/Static PASS, Smoke 126/0 threw.
- c5 run 1 (live monitor, 01:35): the +2 day clock offset was gone at boot (27 s) although Guest Additions time sync was off; suspected Windows Secure Time Seeding (W32Time Manual, unlike variant 3's Disabled). Variant 5 now also sets UtilizeSslTimeData=0; a follow-up b5,c5 runs after the queue (operator: "run the next vm and complete more testing"). c5 run 1 still tests NoSync + dead network DNS.
- WMI repair researched: docs\RESEARCH_2026-12-04_WMI.md (needs the operator's choice: report only, or one salvage with a repository backup before S04).

### Queue results (finished 08:32; details in D:\VMs\results\AUT-Win11-Test\live\findings.md)

| Cycle | Folder | Result | Notes |
|---|---|---|---|
| c5 run 1 | 20261204-010032 | PASS, exit 0, 3 legs, 15 fixed | S04: time fixed (NIST IPs, resync exit 0) THEN DNS (network DNS dead -> 8.8.8.8/8.8.4.4) THEN internet, whole step 23 s. Clock offset lost before the run: Kernel-General 1 shows W32Time itself stepped the clock back 3 min after boot (UtilizeSslTimeData was 1) = Secure Time Seeding confirmed as the cause. 15 h path not exercised. Failed events: Copilot appeared during S10; S12 quick scan lost (below). S10 WU 3205 s with DISM/WU idle detection OK (F38 proven). |
| c3 (run #9) | 20261204-041258 | FAIL, exit 3 | S04 restore point: waited 506 s for TiWorker, Checkpoint-Computer hung 900 s, retry 14 s later (TiWorker gone, IsBusy false) while wuaucltcore/DismHost/WU agent were still busy, hung 900 s again -> all write stages aborted. Time-first not reached (clock +3 h, W32Time Disabled). |
| c2 | 20261204-054350 | PASS, exit 0, 19 fixed | S04: dead static DNS -> the network's DHCP DNS (preferred over 8.8.8.8 because it answers), both dead proxies off, internet fixed; firewall profiles on in S11. Failed events: Java (false, below), Copilot, S12 quick scan lost. PowerToys download stalled at 285/308 MB (1124 s, 0x80004004), the any-scope retry installed it (about 40 min in all). |

### Fixed after the queue (tests 350/350, Parse/Json/Static PASS, Smoke 128/0 threw)

- F43 restore point (c3): `Test-AutServicingBusy` also samples CPU of
  TrustedInstaller, DismHost, wuaucltcore, MoUsoCoreWorker and the WU agent
  (busy at >= 20% of a core over 10 s); `Wait-AutServicingQuiet` needs quiet
  twice in a row and writes a progress event every 5 min. DISM's wait keeps
  the old check (`-CpuWindowSec 0`; proven next to a busy WU agent in c5).
- F44 Java false failure (c2): winget list returned 0x80071130 once right
  after a good install. `Find-AutArpByWingetId`: the uninstall entry whose
  InstallSource is `...\WinGet\<exact id>.<version>` counts as installed (an
  older Java major has another id). `Get-AutArpEntries` returns InstallSource.
- F45 Defender (c5, c2): the S07 background scan job died with the update
  restarts (JobState Lost, no event 1001). S12 now runs the quick scan again
  and waits for it (limit `defender_scan`).
- Follow-up b5,c5 (Secure Time Seeding off) started 08:33 with these fixes;
  c5 cycle 20261204-084048, monitor resumed.
- Open (operator): Copilot "new program" logged as failed (cosmetic); a
  per-install no-progress timeout for winget (the 20-min stall); whether the
  cheap time/DNS step may run when the restore point cannot be made.

## Live-monitored run 2026-12-03 (operator: "keep a sub agent at a lower tier inside these VM's monitoring ... GO")

### The live loop (new, dev only: `src\dev\vm\live\`)

- Flag file `D:\VMs\results\AUT-Win11-Test\LIVE-ON`: Invoke-AutVmCycle.ps1
  copies `live-sidecar.ps1` + `live-setup.ps1` to `C:\aut` and registers the
  elevated logon task AUT-Live (through AUT-Runner).
- Guest `live-sidecar.ps1` (every 30 s): tool stage/events, servicing CPU,
  CBS/dism log growth -> `C:\aut\live\live.log` (STAGE, ALERT EVENT/EXEC/STALL,
  SLOW, EXEC, TICK, CMD) and `status.json`; probe channel `cmd\*.ps1`.
- Host `Watch-AutVmLive.ps1` mirrors it to `...\live\live.log` (+ VM state,
  QUEUE, CLOCK lines); stops on `live\STOP-WATCH`.
- Host `Send-AutLiveCmd.ps1 -Script x.ps1` runs a probe elevated in the guest;
  `Wait-AutLiveAlert.ps1 -FromLine n` blocks until something needs a look.
- A Sonnet agent runs the loop and writes `live\findings.md`.
- Caveat: the resume poll's "ps=0" check cannot fire while the sidecar runs
  (it is one more powershell.exe); the hbdone/complete paths still work.

### c3 = broken-3 run #8 (cycle 20261203-075134): FAILED on DISM only, cause found

- b3 07:44-07:51, c3 07:51-10:14, exit 3. Only failure: S08
  integrity.sfc_violations (DISM RestoreHealth killed after 3905 s, idle 900 s).
- `artifacts\dism-stall-diag.txt` (F35, proven in the guest): CPU during the
  DISM run **svchost:wuauserv 3,371 s**, MsMpEng 2,563 s, TiWorker 559 s,
  DoSvc 104 s, MoUsoCoreWorker 68 s. The live TICK at 12:45 (guest time):
  wuauserv 1406 CPU-s in 5 min, TiWorker 2 s, CBS last line 12:32:56
  "DownloadProgress [100 / 100]". WU Operational: 25 "An update was
  downloaded" (id 41) during DISM.
- So after the repair payload reached 100% the WU agent was working, and
  DISM was waiting for it. The idle test watched only TiWorker /
  TrustedInstaller / DismHost, so it killed a DISM that was not stuck. This
  replaces the run #7 guess ("nothing busy"): run #7 had no wuauserv reading.
- Clock: the guest clock was 3 h AHEAD (UTC) for all of DISM (both machines
  Eastern; the CLOCK +10808 s line is real). The tool fixed W32Time + resync
  after DISM (guardrail 3 order). Whether the wrong clock slows the WU
  hand-over is still unproven (the agent's resync probe ran after the kill).
- DNS (F36 proven): "DNS servers answer" 37.7 s = Get-NetAdapter 10.6 s +
  Get-NetRoute 22.0 s (cold CIM under S08-level load); the later calls take
  0.1-0.3 s. Other slow S03 checks: signature audit 317 s, reliability 31 s,
  integrity scan start 28 s, persistence audit 24 s.
- Live loop lesson: probes ran synchronously, so each one (up to 300 s on the
  loaded guest) stopped all TICK/ALERT lines; the stall was seen 13 min late.

### Fixes after run #8 (no VM run yet)

- F38 `Core\Exec.psm1`: Get-AutProcessCpuMs takes `svc:<service>` names (the
  hosting svchost, PID via `sc.exe queryex`, not CIM); new
  ConvertFrom-AutScQueryExPid (pure) + Get-AutServicePid. `Repair.psm1`
  RestoreHealth activity list adds `svc:wuauserv`. Still bounded by
  dism_restore_max (9000 s).
- F39 `dev\vm\live\live-sidecar.ps1`: probes run in the background and are
  collected on later ticks; service PIDs via sc.exe instead of CIM.
- Tests 341/341 (+2), Test-Parse PASS, Test-Static PASS, Test-Smoke 119/0
  threw; sidecar host test PASS (probe in background, ticks continue).
- Not changed (operator decision): guardrail 3 order; replacing the CIM
  network calls in Get-AutDnsAdapters with .NET NetworkInterface (agent's
  proposal, would cut ~33 s under load).

## Night queue 2026-12-02 (operator: "Start the queue", then "analyze what went wrong, fix it, and try again")

Queue c4, b3, c3, bapps, capps started 00:35. At 07:40 c4, b3, c3 and bapps
had finished and capps was running.

### c4 = broken-4 (cycle 20261202-003512): PASSED

- Exit 0 over 3 legs (leg 2 "stopped-again", leg 3 complete). S12 fixed
  Spooler and Themes.
- F31 firewall profiles 2.5 s: proven. F30 DNS probe: the probe itself is
  capped, but the "DNS servers answer" check took 62 s (25-27 s on later
  legs), see F33.
- Run time: S10 99.6 min (the stale `clean` CU re-install again), S03
  40.6 min (the first-time background DISM ScanHealth + sfc took 1999 s
  beside Windows' own servicing).

### c3 = broken-3 run #6 (cycle 20261202-035958): FAILED on DISM only

- Passed again: hosts lines, W32Time, clock (resync after DISM), guardrail 7
  stop of the later write stages as designed.
- F29 proven in the VM: RestoreHealth ran 3033 s past its 3600-s limit while
  CBS.log/dism.log changed (130 changes in 217 samples).
- Failed: the logs then stayed unchanged for 965 s (last change at 5667 s),
  and DISM was killed as idle at 6633 s (110 min). The post-check 12 min
  later still showed TiWorker, TrustedInstaller and MoUsoCoreWorker busy.
  Run #5's CBS tail shows the cause of the log-quiet phase: RestoreHealth
  downloads the 267-MB repair payload through WU (logged), and the servicing
  worker then unpacks it without writing log lines.
- **The evidence was lost by the harness**: `copyfrom --recursive` returned
  exit 0 but brought back only 40 of the artifacts (the DISM output and the
  `tail_dism.log` / `tail_CBS.log` files were among the missing). Earlier
  cycles copied 58-131 files.

### Fixes 2026-12-02

- **F32 (Core\Exec.psm1, Modules\Repair.psm1)**: the progress-aware limit
  also counts CPU used by named processes. New `Get-AutProcessCpuMs`;
  `Step-AutActivityLimit` State keys `Procs`, `CpuMs`, `CpuMinMs` (2000 ms
  since the last counted change), `CpuChanges`; `Invoke-AutTool
  -ActivityProcesses`. RestoreHealth passes TiWorker, TrustedInstaller and
  DismHost. A restarted process is a new baseline; a trickle under 2 s within
  `dism_idle` stays "quiet"; `dism_restore_max` (9000 s) still caps it. The
  EXEC event records `activity_cpu_changes`.
- **F33 (Modules\Dns.psm1 Get-AutDnsAdapters)**: the gateway came from
  `Get-NetIPConfiguration` (1.3-6 s per adapter on the host; it also looks up
  the connection profile and DNS). It now reads the active default routes
  with `Get-NetRoute -PolicyStore ActiveStore` (26 ms).
- **F34 (dev\vm\AutVm.psm1 `Copy-AutVmFromChecked`, Invoke-AutVmCycle.ps1)**:
  the log copy counts the guest's files and compares; on a shortfall the
  folder is zipped in the guest (single quotes only), copied as one file and
  expanded. The cycle log says "logs copied: guest N, host M".
  Host test with a fake guest that drops files after 40: PASS (61/61 via
  zip; no zip when nothing is missing).
- Tests 336/336 (3 new in Exec.Tests.ps1), Test-Parse PASS (97), Test-Static
  PASS, Test-Smoke 118 called, 0 threw.
- Not proven yet: elevated reading of TiWorker's CPU time in the guest (the
  EXEC field `activity_cpu_changes` will show it); the zip path against a
  real guest.
- Host side effect: the copy test left an empty `C:\aut` folder on the host
  (removal was blocked by the session's path guard).

### capps = apps (cycle 20261202-065649): PASSED

- Exit 0, 548 events, 0 errors/failed. Leg 1 exit 1 = restart requested
  after S10; leg 2 resumed at S10 and finished.
- **hbdone proven**: at 09:18 the poll read `task=False complete=True
  hbdone=True` with 2 non-tool PowerShell processes still present (the case
  that broke capps on 2026-12-01).
- S10 installed 7-Zip, K-Lite (machine scope failed 0x80004004, retried
  without --scope: OK), .NET Desktop Runtime 11, Temurin 25 JRE, PowerToys,
  IrfanView, WinDirStat. 2 skipped by B11 (install folder unknown), 1 not on
  the stick (D-06).
- S13 gate failed on 2 NEW Service Control Manager errors (7009 timeout +
  7000 start failure, x1 each, after the restart), so S13/S14 deep cleanup was
  skipped as designed. Which service it was is not in the event text; to look
  at next.
- Run time: S03 35.5 min, S04 13.4, S10 59.4, S15 23.1 min (S15 = the restart
  leg wait).
- This cycle was staged before F34, so its copy used plain copyfrom (183 files).

### Retry b3,c3 = broken-3 run #7 (cycle 20261202-092724): FAILED on DISM only

- Started 09:23 by the waiter, c3 done 12:27, exit 3, 1 failed event
  (S08 RestoreHealth). Everything else in broken-3 passed again (hosts lines,
  W32Time, clock, guardrail 7).
- **F34 proven**: "logs copied: guest 115 file(s), host 115" (no shortfall
  this time, so the zip path is still not exercised against a real guest).
- **F32 proven to read in the guest**: `activity_cpu_changes` 45 of 163
  changes, 224 samples; extended 3190 s past the limit.
- **Why it still failed**: CBS.log shows the WU repair payload download
  (251,556,087 bytes) reach 100% at guest 14:57:54; last activity at 5864 s
  is that moment. After it: no CBS/DISM log line AND under 2 s CPU in
  TiWorker + TrustedInstaller + DismHost for 925 s -> killed at 6790 s.
  DISM stdout stood at 69.7%. Post-check 4 min later: MoUsoCoreWorker,
  TiWorker, TrustedInstaller and wuaucltcore still present. So the earlier
  explanation ("TiWorker unpacks silently") is wrong: the servicing stack was
  WAITING, not working. Likely suspects (unproven): the WU agent
  (wuaucltcore / svchost wuauserv) hands the finished download over behind
  Windows' own background CU job (MoUsoCoreWorker), or the 3-h clock offset
  (guardrail 3: DISM runs before the clock fix).
- Run times: S03 34.6 min (background ScanHealth 1972 s), S04 13.6 min,
  S08 113.7 min (DISM).
- DNS servers answer 29.3 s and DNS per adapter 12.7 s: F33 did not make a
  measurable difference in the VM (host 26 ms vs CIM calls in a VM under
  ScanHealth load). Not fixed blind; timed instead (below).

### Fixes after run #7 (no VM run yet)

- **F35 (Repair.psm1)** `Get-AutServicingCpuSnapshot`, `Format-AutCpuDelta`,
  `Save-AutServicingStallDiag`: a failed RestoreHealth now writes
  `artifacts\dism-stall-diag.txt` = CPU per servicing/WU process over the
  DISM run and in 30 s after the stop (TiWorker, TrustedInstaller, DismHost,
  Dism, wuaucltcore, MoUsoCoreWorker, MsMpEng, svchost by hosted service
  wuauserv/UsoSvc/BITS/DoSvc), service states, restart-pending flags, the
  last 30 WindowsUpdateClient events. The detail line gets "busy after the
  stop (30 s): ...".
- Repair.psm1: the "waited N s for Windows servicing to finish ()" note only
  when it really waited for something (the busy check itself takes ~12 s).
- **F36 (Dns.psm1, SecurityAudits.psm1)**: per-call timings in the "DNS
  servers answer" event Method (netadapter / route / dnsclient / ipv6 /
  registry source / probe). Host: 66/17/28/8 ms.
- **F37 (Health.psm1)**: `Get-StorageReliabilityCounter -ErrorAction Stop`.
  Access denied is a non-terminating CIM error, so the counters came back
  empty with no CountersError (found by the unelevated live test failing
  once).
- Tests 339/339 (3 new in Fix.Tests.ps1), Test-Parse PASS (97), Test-Static
  PASS, Test-Smoke 119 called, 0 threw.

### Retry (done)

- `b3,c3` started by themselves when capps ended (waiter, honours STOP-QUEUE).
- Still open for the operator: refresh `clean` with the current CU (the
  biggest run-time cost and the background servicing that competes with
  DISM); guardrail 3 order (DISM still runs with the clock 3 h off).

## Bug check 2026-12-01 (operator: "dont run the VM's yet. Fully bugcheck everything you've made so far ... make sure everything is calling and working properly")

No VM was started. Result: no wiring or parameter fault in the tree; two
real defects found and fixed; four standing checks added so the next change
is checked the same way.

- **Static call graph** (`build\Test-Static.ps1`, module `build\Static.psm1`):
  434 functions, 3609 calls of tool functions. Every call resolves, every
  function is exported by its module, every named parameter exists, no
  mandatory parameter is missing. Seeded faults are found (test).
- **Variables read but never set** (StrictMode 2.0 throw in waiting): 0 in 70
  files. **Built-in cmdlet parameters**: 2941 calls checked against this
  host's Windows PowerShell 5.1 (the VM runs 5.1): 0 unknown parameters.
- **Smoke run** (`build\Test-Smoke.ps1`): 117 read-only functions that need
  no argument were called unelevated under StrictMode on this PC: 0 threw
  (1 needs admin, as expected).
- **Dry run of the read-only stages** S01, S02, S03, S12, S13 in-process on
  this PC (unelevated, temp run folder, no UAC): no stage threw; the only
  error event is the expected "Access denied" on BitLocker WMI.
- **Harness**: the guest poll command in `Invoke-AutVmCycle.ps1` was
  extracted as built and run here: it parses, has no double quote
  (guestcontrol strips them) and prints `task= complete= next= count= ps=
  hbdone= psn=` in the expected format. `Invoke-AutNightQueue.ps1` switch
  routing (c4, b3, c3, bapps, capps) re-read. VM state: `AUT-Win11-Home`
  poweroff with `clean`; `AUT-Win11-Test` poweroff with `batch`; 1 TB free
  on D:; test cache present; no STOP-QUEUE file.
- **Defect 1 (`Firewall.psm1`, F31 follow-up):** the registry read gave the
  LOCAL setting. `Get-NetFirewallProfile` (the old source) gives the
  EFFECTIVE one, where Group Policy wins. With a policy, a profile the
  policy forces OFF could read "on", and one it forces ON could read "off"
  (and S11 would try to switch it on). New pure
  `Get-AutFirewallEffectiveEnabled` (policy wins); test added. The S03 event
  method text now names the registry read.
- **Defect 2 (coverage, not behaviour):** the F30 DNS probe loop had only
  been run by hand. `Test-AutDnsServersAnswer` got `-Port` (default 53) and
  a test runs the real send, receive and verdict loop against a fake DNS
  server on 127.0.0.1: NOERROR answer = true and ends early; REFUSED =
  false; a closed port = false and no longer than the cap. (ICMP
  "unreachable" does end the probe early; checked, the old worry was wrong.)
- **Docs:** README, roadmap and scope headers said "224/224, build not
  started"; now 333/333 and the real state.
- **Tests:** 333/333 (new: firewall effective state, DNS live loop, two
  static-check tests). Test-Parse PASS (97 files), Test-Json PASS,
  Test-Static PASS.
- **How to bugcheck from now on** (about 2 min, no VM):
  `build\Test-Parse.ps1`, `build\Test-Static.ps1`, `build\Test-Smoke.ps1`,
  `tests\Run-Tests.ps1`.
- **Left as they are (noted, not faults):** the DNS probe runs once per
  adapter (up to 3 s each when servers are silent); `Set-AutOpenDns` still
  verifies with `Resolve-DnsName` (write path, only when OpenDNS is applied,
  can wait ~20 s per silent server); S12's single `Resolve-DnsName` uses the
  system resolver; the signature audit is 46-100 s on this PC (7 min in the
  VM beside the background DISM scan; hidden behind it on a first scan, on
  the critical path after it).
- **Not provable without a VM** (unchanged): F29 on a real DISM run, the
  `hbdone=True` branch, F30/F31 timings in the guest.

## Stopped 2026-12-01 12:31 and prepared for tonight (operator: "stop the tests for today. fix whatever broke, and prepare for tonights run")

- **Stopped:** the queue and both waiters were stopped (the re-queue
  b3,c3,bapps,capps never started). c4 was in leg 2, with S10 installing
  the CU. Before poweroff, the guest logs were copied to
  `20261201-095051\partial-stop` (tool logs, state, out, ProgramData resume,
  DISM log, guest process list). Nothing is running now: `clean` plus the
  test VM's `batch` (= broken-4, running-state snapshot).
- **c4 = broken-4 run 1 (cycle 20261201-095051): INCOMPLETE (stopped).**
  - Leg 1 (S00-S10, 88 min): exit 1, restart requested. No error or failed
    event.
  - Spooler and Themes: reported by `svc-other-auto-stopped` (report
    only), as expected.
  - CryptSvc was already running again at S03 (trigger-started by Windows),
    so `svc-core-stopped` correctly did not match. The test expectation was
    wrong, not the tool: break.ps1's variant 4 text now says so. CryptSvc is
    the only core-list service that can be stopped at all, and the
    service_start path is covered by the rule-engine unit tests.
  - Leg 2 (resumed 16:30 UTC, `next=S10`): S10 repeat, WU offered 2
    updates, and the CU install ran until the stop. S11-S14 and post-check
    did not run.
  - Harness: `hbdone=False` throughout, which is correct (the run was still
    going). `psn` was empty, because the auttest guest account is not
    elevated and cannot read an elevated process's command line. It now
    logs `pid<parent@HH:mm`.
- **F30 (Dns.psm1, run time):** "DNS servers answer" took 37-52 s on every
  cycle (130 s in c4 leg 1), plus the same again in S09.
  - Cause: the DHCP list holds 192.168.128.1, which never answers.
    `Resolve-DnsName -QuickTimeout` still waited ~20 s per name, server
    after server.
  - Fix: `Test-AutDnsServersAnswer` sends both A queries to every server at
    once over UDP 53, re-sends every 1 s, and stops after 3 s. The verdict
    rule is the same: NOERROR with at least one answer = answers.
    `New-AutDnsQuery` and `Test-AutDnsReply` are pure and unit-tested.
  - Both callers (S03 SecurityAudits, S09) use it;
    `Test-AutDnsServerAnswers` stays as a one-server wrapper.
  - Host check: 5 servers in 3085 ms. 10.2.0.1 answers; 192.168.128.1,
    192.168.2.3, 192.0.2.1 and 10.255.255.1 do not. Note: the old
    Resolve-DnsName "answered" for 192.0.2.1 on the host.
- **F31 (Firewall.psm1, run time):** "firewall profiles" took 10-14 s per
  run (55 s in c4 leg 1), mostly the cold `Get-NetFirewallProfile`.
  - The local state is now read from the SharedAccess FirewallPolicy key,
    with the cmdlet as fallback. The live test asserts that it equals
    `Get-NetFirewallProfile`.
  - The write path (S11 Enable + read-back) is unchanged.
- **Tests:** 329/329 pass, Test-Parse PASS (93 files).
- **Not yet proven in the VM:** F29 (DISM extension; c3), the hbdone
  restart detection (capps), F30/F31 (every cycle).
- **Tonight's queue (default steps):** `c4,b3,c3,bapps,capps`.
  - c4 runs first, from the broken-4 `batch` that already exists. Then
    broken-3 is rebuilt and re-run, then apps (the longest) last.
  - Estimate ~12 h with the out-of-date `clean` (each cycle reinstalls the
    CU: about 2-3 h of it). capps may run into the morning; STOP-QUEUE
    stops after the current step.
  - Start: `powershell -NoProfile -ExecutionPolicy Bypass -File src\dev\vm\Invoke-AutNightQueue.ps1`
    (after the operator's go).
- **Open for the operator:** refresh `clean` with the current CU (about
  3 h less per cycle); `clean` is not changed without a yes.

## Night queue 2026-12-01 (operator: "run tonights tests please")

Queue started 01:09: c3, bapps, capps, b4, c4. Then a second queue
`-Steps b3,c3` starts by itself when the first one ends (background waiter;
it honours STOP-QUEUE).

### c3 = broken-3 run #5 (cycle 20261201-010944): FAILED on DISM only

- Passed: W32Time Disabled -> Manual and started; the clock (+3 h) was
  resynced; the 3 WU-blocking hosts lines were switched off (paypal line
  reported, left for review); firewall/DNS/WinHTTP are clean in post-check.
  S12 WU searches took 0.5 s (single timed search, F28; was 449 s).
  Watchdog: no false kill across the -180 min clock jump (F27).
- Failed: DISM /RestoreHealth was killed at exactly 3600 s (exit 1,
  `timed_out`, duration 3603587 ms), so calc.exe stays corrupt (53248 bytes)
  and sfc did not run. Evidence (`artifacts\tail_CBS.log`, F26 tails): CBS.log
  was written every minute up to 3 min before the kill. CBS was fetching the
  repair payload through WU (`FCAcquirerWUClient DownloadProgress`, 267 MB,
  77% -> 100% at 06:07:28 local = 3 min before the kill). DISM stdout stopped
  at 64.1%. So DISM was working, and the F26 extension should have kept it.
- **F29 (Exec.psm1)**: two holes, both fixed.
  1. Race: the "still working?" check ran at the top of the read loop, the
     kill check later in the same pass. When the limit passed between the
     two, the tool was killed without the extension being considered. This
     was reproduced on the host: TimeoutSec 3, a writing child was killed at
     3177 ms with 1 change seen. The kill now asks first.
  2. When a tool closes its output pipe and keeps working, the wait after
     the read loop was a plain WaitForExit(rest), which never looked at the
     activity files. It now polls each second with the same rule.
  - Both paths call one helper, `Step-AutActivityLimit`, which is exported
    and unit-tested with a fake clock.
  - The EXEC event now records `extended_sec`, `streams_closed_ms`,
    `activity_samples`, `activity_changes` and `last_activity_ms`, so the
    next run shows which path ran.
  - Tests 328/328, Test-Parse PASS.
  - A real "closes its pipe" child could not be built on 26300: a C# console
    tool that closed its std handles, even with FreeConsole, still left the
    pipe open.
- capps started at 03:34, before F29, so it runs the old Exec.psm1. The apps
  batch has no DISM repair, so that is harmless. b4/c4 and b3/c3 get F29.
- Run time: S03 35.6 min (first-time full DISM+sfc scan, 2029 s in the
  background), S08 60.9 min (DISM), S04 15.8 min.

### capps = Ninite/baseline apps (cycle 20261201-033408): INCOMPLETE (harness bug)

- Leg 1 (03:36-05:26 host): S00-S10. All 7 baseline apps were installed and
  verified: 7-Zip, K-Lite, .NET Desktop 11, Temurin 25 JRE, PowerToys,
  IrfanView, WinDirStat. The PowerToys startup entry was already off, and the
  IrfanView desktop shortcut was moved to the run folder.
  - WU offered 2 updates (2026-10 .NET, 2026-11 CU KB5132061). Both were
    deferred because a restart was ALREADY pending (CBS RebootPending): exit
    1, restart.
- Leg 2 (05:31-07:28): S10 repeated WU only. The CU and .NET installed in
  1 h 51 min ("overall Succeeded"); then another restart was required. The
  run re-armed the resume task for S11 and exited 1, which is correct.
- **Harness bug, fixed (dev\vm\Invoke-AutVmCycle.ps1)**:
  - "Stopped again, restart" needed `ps=0`, but 2 non-tool PowerShell
    processes stayed in the guest. The harness polled `next=S11` for 2 h,
    until its 4 h limit. So S11-S14 never ran, and post-check shows the
    mid-run state.
  - The poll now also reports `hbdone`: the newest run heartbeat has
    done=true and was written after the last boot. `hbdone=True` with
    complete=False counts as stopped-again. The poll also logs `psn` (the
    other PowerShell command lines), so we can see what they are.
  - The poll was run on the host: no double quotes, and it parses.
    Test-Parse PASS. c4 is the first cycle that uses it.
- post-check (mid-run): PowerToys not running OK; no app shortcuts on the
  desktop (Edge only) OK; no app Run entries OK.
- **Run time (stale baseline again)**: the baseline apps took 53 min (K-Lite
  23.7 min, PowerToys 12.7). K-Lite's own Inno log shows single regsvr32
  registrations taking 22-203 s, and a 340 s gap at SetUserFTA. Windows' own
  updater was installing the CU in parallel: a restart was already pending
  before the tool's WU step. Adding the CU-reinstall leg (1 h 51 min), the
  stale `clean` snapshot costs about 3 h per apps cycle. Refreshing `clean`
  with the current CU is still the operator's decision.
- Requeue: `b3,c3,bapps,capps` starts by itself after b4/c4 (STOP-QUEUE is
  honoured).

## Stopped 2026-11-30 07:27 and prepared for tonight (operator: "stop all VM's, execute the fixes and prepare for tonights test")

**State:**
- All VMs are off.
- `AUT-Win11-Test` has one snapshot, `batch` = broken-3, rebuilt at 06:31 with
  break.ps1 -Variant 3.
- The baseline has only `clean`.
- Results so far: 348 MB; D: has 1.1 TB free.

**What was stopped:** the c3 re-run (broken-3 with F26-F28) was 55 min in,
and its logs were still inside the VM. The partial folder
`20261130-063158` was deleted, so F26-F28 are still NOT proven in the VM.

**Done:**
- Harness `cycle_report.py`:
  - Stage minutes are now the sum of gaps between events.
  - After a stage's "stage finished" event, time goes to the next stage.
  - Clock jumps and gaps over 3 h are listed, not counted, so there are
    no more negative S08 minutes and no S00-S10 stretched over a restart.
  - It shows that broken-3 #4 spent 16.2 min in S04, of which 692 s was
    waiting for TiWorker.
- Harness `post-check.ps1`: restore_points reports "n/a (unelevated)"
  instead of a false 0.
- Queue default `-Steps` = tonight's plan.
- Tests 326/326; Test-Parse PASS.
- Old test result files, scratch scripts and `__pycache__` removed.

**Tonight (on the operator's go):**
`powershell -File src\dev\vm\Invoke-AutNightQueue.ps1` (default steps
c3, bapps, capps, b4, c4).
- c3 uses the existing `batch` snapshot (no rebuild needed) and proves
  F26-F28.
- If broken-3 still fails: read `artifacts\tail_dism.log` /
  `tail_CBS.log` for the real DISM error.

**Open for the operator:**
- Guardrail 3 order (DISM before the clock / W32Time fixes).
- The stale `clean` snapshot. Windows' own servicing re-installs the CU in
  every cycle (86 min), and its TiWorker collides with S04 (692 s wait) and
  probably with DISM. One CU-updated refresh of `clean` would remove that,
  but `clean` is the operator's "never altered" baseline, so it needs your
  OK.

## Night queue 2026-11-30 (operator: "Go, start the queue")

Queue started 00:28: c3, b1, c1, bapps, capps, b4, c4.

**broken-3 run #4** (`D:\VMs\results\AUT-Win11-Test\20261130-002853`, exit 3): NOT passed.
- Proven in the VM:
  - F24: S12 no longer lists the 34 privacy settings ("S09 did not apply
    privacy settings in this run").
  - S08 hosts pre-step: 3 WU-blocking lines commented out.
  - W32Time Disabled -> Manual; clock fixed (-10798 s, then OK).
  - Parallel S03: the background scan took 2072 s and S03 waited 1483 s.
- Still failing: DISM /RestoreHealth stopped again at 63.8-64.1 % and was
  killed at its 3600-s limit. The hosts block was gone this time, so F25's
  assumption (the hosts block was the cause) was wrong.
  - Post-check 1 h later showed TiWorker, TrustedInstaller, MoUsoCoreWorker
    and DismHost all running: Windows' own servicing was busy on the same
    store.
  - Guardrail 7 then aborted S09-S11 and S14, as designed.
- Web [community: Microsoft Q&A, allthings.how, elevenforum]: the 62-64 %
  stall is usually DISM still working (often the Windows Update source
  download). "Check whether CBS.log is still growing" before calling it
  stuck. Some runs finish after about 1 h.
- NEW F26 (`Modules\Repair.psm1` Invoke-AutDismRestore):
  1. Waits up to 20 min for Windows' own servicing to be quiet first
     (Wait-AutServicingQuiet, the same check S04 uses).
  2. Progress-aware time limit (`Core\Exec.psm1` Invoke-AutTool
     `-ActivityPaths -MaxTimeoutSec -IdleSec`):
     - past `timeouts_sec.dism` (3600) it keeps running while CBS.log or
       dism.log still changes;
     - it is stopped after `dism_idle` (900 s) with no change, or at
       `dism_restore_max` (9000 s) in total.
  3. On failure, the last 256 KB of dism.log and CBS.log go to
     `artifacts\tail_*.log`, and the last error lines go into the event
     detail.
  - The watchdog limit for S08 is now 300 min (settings + default).
- NEW F27 (`resume\watchdog.ps1`, `Core\Watchdog.psm1`): S08's time_resync
  moved the guest clock by 3 h in the middle of a run. A forward jump would
  have made the watchdog kill a healthy stage as "stuck".
  - Elapsed time is now measured with the watchdog's own stopwatch per stage
    (`Get-AutWatchdogVerdict -ElapsedMin`).
  - The 24-h life limit is a stopwatch too.
- Open (mine, for review): S08 runs fixes bottom-up by layer (guardrail 3),
  so DISM (os_integrity) runs BEFORE the clock and W32Time fixes (network /
  services). This run's DISM therefore ran with the clock 3 h off.
  - I did not change the order, because guardrail 3 is the operator's rule.
  - Option: treat "clock / update services" as prerequisites that run before
    DISM.
- NEW F28 (`Stages\S12.psm1`):
  - winget export after the run failed with 0x80071130 "Fast Cache data
    not found" (winget's source index; the Store was updating App
    Installer). It now falls back to `snapshot\apps_after_registry.json`,
    the same fallback as S04.
  - The two S12 WUA searches (400 + 49 s in the VM) had NO time limit,
    which is a hang point. S12 now runs one timed search (`-Type All`,
    `timeouts_sec.wu_search`) split by Type, as S03 does.
  - New regression test: S03 and S12 only call the WUA search that way.
  - S10's searches stay in-process: install needs the live COM update
    objects. The watchdog (S10 limit 420 min) covers them.
- Harness note: cycle_report minutes are wall-clock, so the 3-h clock fix
  shows as S08 -118.7 min.
- Tests 326/326, Test-Parse PASS (93 files).
- Queue stopped after b1 (STOP-QUEUE) for the fix, then requeued: c1, b3,
  c3, bapps, capps, b4, c4.

**broken-1 re-test** (`20261130-030225`): PASSED, final exit 0 after one
restart. RETIRED.
- System Protection was turned on, and restore point 1 was created and
  verified.
- Privacy settings set and read back.
- Temp junk cleaned (post-check: 0 left).
- Defender signatures fresh.
- Baseline apps installed: 7-Zip, K-Lite, .NET 11, Temurin 25 JRE,
  PowerToys, IrfanView, WinDirStat.
- Microsoft Update opt-in done; the CU installed (09:25-10:51, 86 min,
  the stale-snapshot CU again).
- Not exercised: wuauserv/BITS were Disabled by the break, but Windows
  (WaaSMedicSvc) had re-enabled them before the audit, so "0 of 8
  Disabled". The disabled-service fix was proven on W32Time in broken-3.
- Report only, by design: 8 flagged autostarts (SysHelper in AppData
  still present).
- Store: stopped at its 15-min limit; 2 apps in Error
  (WindowsAppRuntime.2, StartExperiencesApp).
- Harness notes:
  - post-check restore_points 0 is wrong: post-check runs unelevated, and
    the restore-point query needs admin.
  - cycle_report stage minutes span both legs after a resume.

## Batches on the test VM, 2026-11-29 (operator: "continue where you left off under the new plan")

**broken-2 re-test #1** (`D:\VMs\results\AUT-Win11-Test\20261129-004403`; Auto
1 -> restart -> resume complete; 71 min):
- F5 PROVEN: offline, but S04 did not abort; every repair stage ran.
- F6 PROVEN: dead static DNS reset to the network's DHCP DNS (10.2.0.1),
  read back, a name resolves.
- F8 PROVEN: firewall turned on for Domain, Private and Public, read back
  (post-check confirms).
- F7: the WinHTTP proxy was reported as dead.
- S14 ran this time (cleanmgr + StartComponentCleanup).
- NEW F14: the PC was still offline after the DNS repair. The user proxy
  (Internet Settings, 127.0.0.1:8899) sends every web request into
  nothing, and the tool only reported it. `Tamper.psm1 Get-AutProxyState /
  Disable-AutDeadProxy` + S09: a proxy is turned off only when ALL of
  these hold (otherwise it is reported):
  - its endpoint refuses TCP;
  - a DIRECT request (no proxy) gets the right msftconnecttest content;
  - no Group Policy sets it.
  - WinHTTP: `netsh winhttp reset proxy`. User proxy: `ProxyEnable=0`,
    with ProxyServer kept. A PAC script is never touched. The revert is
    logged.
  - The internet is re-probed afterwards.
- NEW F15: S08 ran `netsh winsock reset` (and asked for a restart) while
  S03 already knew the cause (dead DNS / dead proxy). It is now skipped
  with that reason.
- NEW F16: the winget section ran offline and failed (0x8A15004B); it now
  skips like every other source.
- Tests 311/311, Test-Parse PASS. Re-run #2 started.

**broken-2 re-test #2** (`20261129-015945`; one leg, exit 0, 63 min):
- F15 PROVEN: winsock reset skipped ("cause is known: dead DNS"), so no
  restart.
- F16 PROVEN: winget skipped offline.
- F6 and F8 proven again.
- F14 half: the machine WinHTTP proxy WAS reset (post-check: "Direct
  access"), but two bugs in the new code:
  - F17: the read-back used `netsh winhttp show advproxy`. On this build
    that also lists the USER proxy when PerUserProxySettings is true, so it
    reported "proxy still set". Now `Get-AutWinHttpMachineProxy` uses the
    legacy `show proxy` for the machine proxy.
  - F18: "user proxy is set by Group Policy". The test was whether the
    policy key exists, and that key exists on a clean Windows. Now
    `Test-AutProxyPolicy` looks for actual policy values (ProxyEnable /
    ProxyServer / AutoConfigURL, ProxySettingsPerUser=0, the IE Proxy
    lockdown).
- So the PC stayed offline. Tests 312/312. Re-run #3 started.

**broken-2 re-test #3** (`20261129-030646`; Auto 1 -> restart -> resume
complete): **BATCH PASSED, retired.**
- DNS reset (F6); WinHTTP AND user proxy turned off, read back (F14, F17,
  F18).
- "Online again after the DNS repair" -> S10 ran: all 7 baseline apps
  installed, IrfanView's desktop shortcut moved, Store + WU ran.
- Firewall on for all 3 profiles (F8). S12: `internet` FIXED.
- Post-check: DNS = DHCP, WinHTTP "Direct access", firewall on, PowerToys
  NOT running after the restart, no leftover shortcut.
- Open, not a planted fault: the CU KB5132061 failed `0x80246007`
  (WU_E_DM_NOTDOWNLOADED, the download did not complete). Windows' own
  event-20 text is now in the log (F13 proven). One failure does not meet
  wu-datastore-errors (min 2 in a family), by design; a second run would
  reset the WU components.

**broken-3 re-test #1** (`20261129-054648`): **HUNG**. The tool's restore point
was created (System Restore 8194 at 09:28 guest time); one second later
TiWorker (Windows Update's installer) started its own. After that the
tool's process sat for over an hour with no child process, no CPU and no
new event: a System Restore WMI call (the restore-point query) never
returned. The cycle was stopped by hand; logs are in `auto-hung\`.
Operator: "hanging is a failure point. that needs to be bug-fixed" and
"a hang, freeze, crash, or stuck is a failure point."
- **F19 `Exec.psm1 Invoke-AutTimedBlock`**: an in-process block runs in a
  background job (its own process), so it can be killed at a time limit.
  It returns TimedOut instead of waiting forever.
  - Every System Restore call uses it: Get-ComputerRestorePoint 180 s,
    Enable-ComputerRestore 180 s, Checkpoint-Computer 900 s.
  - A timed-out call stops the S04 sequence at once (no retries on a hung
    VSS) and aborts the write stages (B7, exit 3) with "System Restore did
    not answer ... Restart, wait a few minutes, then run again".
  - Microsoft Q&A has reports of VSS / System Restore hanging with no
    fix; no source covers this exact concurrency.
- **F20 run-level watchdog** (`Core\Watchdog.psm1`, `resume\watchdog.ps1`,
  settings `watchdog`):
  - The orchestrator writes `heartbeat.json` at every stage start (stage,
    start, the stage's limit) and done at the end.
  - S00 starts watchdog.ps1 through WMI, so it is NOT in the tool's
    process tree.
  - A stage past its limit is "stuck": the watchdog kills the tool tree.
    A tool process gone without done is "crashed".
  - Either way the watchdog appends a `failed` event (seq continues),
    writes `watchdog.json` and `summary.json` (exit 4 = internal error,
    with the reason), and puts back the run-only settings from
    `runonly.json`. Those are now saved as soon as they are recorded, so a
    hang in the same stage still restores them.
  - Limits: default 60 min; S03 150, S05 180, S07 90, S08 180, S10 420,
    S12 90, S14 150. They sit above the tools' own time limits, so only a
    real hang trips them.
  - Live test on the G16: a throwaway "stuck" process was stopped and all
    3 files were written.
- **F21 parallel diagnosis** (operator: "when diagnosing a system,
  determine which scans and probes can run at the same time"):
  - The full integrity scan (DISM ScanHealth then sfc /verifyonly, ~21 of
    S03's 36 min) now starts FIRST in S03, in a background job.
  - Every other read-only probe runs meanwhile: event logs, reliability,
    devices, WU history, services, bugchecks, measurements, persistence,
    signatures, Winbindex, tamper / DNS / proxy / firewall, Norton,
    Defender.
  - Results are joined at the end of the audits, before the rule engine.
    The event logs how long S03 actually waited.
  - Kept sequential, with the reason:
    - DISM vs sfc: both use the servicing stack, and nothing documents
      that they may overlap;
    - the WU search runs only after the join (it can query servicing);
    - no two installers at once (Windows Installer allows one MSI install
      at a time).
- Tests 316/316, Test-Parse PASS. broken-3 re-test #2 started.

**broken-3 re-test #2** (`20261129-075405`; exit 3 after 67 min, NO hang):
- F19 PROVEN: Checkpoint-Computer did not return in 900 s, so the tool
  stopped it and aborted the write stages with the restart-and-retry text.
- F20: the watchdog started (PID logged).
- F21 PROVEN: the background scan took 1840 s and S03 waited only 1233 s
  for it (10 min saved).
- F9 PROVEN: "covered: the same repair runs once".
- F10 PROVEN: the hosts report names the 3 blocked WU hosts and the
  redirect.
- Nothing was repaired (abort). Two new bugs:
  - **F22** S12 said `FIXED: W32Time` although nothing ran (post-check:
    still Disabled). S12 did not re-collect DisabledServices, and it used
    the S01 clock offset instead of measuring again. Both are now
    re-collected.
  - **F23** both broken-3 restore-point failures came while Windows'
    OWN servicing (TiWorker) was making a restore point for an update
    Windows installed in the background. S04 now waits (at most 20 min)
    until servicing is quiet (`Test-AutServicingBusy`: no TiWorker, WU
    installer not busy) before Checkpoint-Computer. After a timeout it
    waits again (15 min) and retries ONCE; a second timeout aborts. The
    waits are logged. Watchdog S04 limit 100 min.
- Tests 317/317. Re-test #3 started.

**broken-3 re-test #3** (`20261129-090747`; exit 3, 4.4 h):
- F23 PROVEN: "waited 513 s (TiWorker is running)", then the restore
  point was created and S08 ran.
- F1 and F22 PROVEN: W32Time Disabled -> Manual. The clock was resynced
  (-10798 s) and S12 shows FIXED for both; post-check confirms.
- F21: S03 waited 1284 of 1905 s.
- NEW F25: DISM /RestoreHealth sat at 63.4 % for its full 3600-s limit
  (`TIMED OUT, tree killed`), because the hosts file blocks the WU download
  hosts DISM repairs from. Guardrail 7 then stopped updates and cleanup,
  and exit 3. The tool KNEW the cause (S03 "BLOCKS ...") and still spent
  the hour.
  - Fix: S08 first switches off ONLY the hosts lines of kind
    blocks_updates (`Tamper.psm1 Disable-AutHostsUpdateBlocks`). The file
    is copied to `snapshot\hosts_before` first, each line gets a marker,
    and the DNS cache is flushed. Revert = copy the file back. Ad-block,
    LAN and other lines are untouched. My call, in DECISIONS.
- NEW F24: S09 never ran (guardrail 7), yet S12 listed all 34 privacy
  settings as "not set after the run (S09 failed or something reverted
  it)". S09 now records carry `PrivacyApplied`; S12 reads back only when
  S09 applied this run.
- broken-3 has NOT passed yet: it re-runs tonight with F24 + F25.

**Speed changes 2026-11-29** (operator: "impliment all those changes"):
1. After a restart that was caused by deferred Windows Update, S10 repeats
   ONLY Windows Update (carry `S10RepeatWuOnly`). Baseline, winget, Patch
   My PC, Store and OEM already ran. [est. 15-25 min per restart]
2. The Defender quick scan starts in S07 (`Start-AutDefenderScanBackground`)
   and is collected in S12 (`Complete-AutDefenderScan`). S08-S11 run while
   it scans. A restart in between is covered by the carried start time and
   Defender's own QuickScanEndTime / event 1001. [est. up to 20 min]
3. The Store scan is triggered FIRST in S10 (`Start-AutStoreUpdate`). The
   Windows Installer-based sources (baseline, winget, Patch My PC) run
   while it works, then `Wait-AutStoreUpdate` collects it.
   - [INF] If the Store updates App Installer while winget runs, a winget
     call could fail; baseline installs re-check presence, so a failure
     is visible. Watch for it tonight.
   - [est. 10-15 min]
4. On a resumed run S03 skips the read-only update listing and the
   signature audit / Winbindex; both were reported before the restart.
   [est. 3-6 min]
5. The S03 listing makes ONE WUA search (`Search-AutUpdates -Type All`,
   split by Type 1/2). It runs in `Invoke-AutTimedBlock` (settings
   timeouts_sec.wu_search 1800), so the COM search can no longer hang the
   run. [est. 1-3 min]
6. Component cleanup was ALREADY skipped when AnalyzeComponentStore says
   it is not recommended with 0 reclaimable packages. The 7 min seen in
   the VM was real cleanup, so no change.
- Tests 320/320, Test-Parse PASS (93 files). None of the 6 has run in the
  VM yet.

**Ready for tonight (operator: "Do not run any VM tests yet, wait for my
go-ahead"):**
- All 3 VMs are powered off (AUT-Win11-Home baseline, AUT-Win11-Test,
  TechStream untouched).
- AUT-Win11-Test is restored to its `batch` snapshot (broken-3, already
  built). That drops 27 GB of post-cycle changes; it is now 1.8 GB.
- No GA time-sync override is set.
- Removed:
  - `D:\VMs\AUT-Win11-Home-build` (answer files incl. the account copy;
    New-AutTestVm makes it again if needed);
  - the staged tool copies in the results folders;
  - test temp folders;
  - all but the newest 3 unit-test result files;
  - scratch scripts;
  - an old STOP-QUEUE file.
- Kept: `temp\testcache` (28 GB; tonight's Ninite batch needs it) and
  all cycle results.
- Tonight's order:
  - `c3` (re-test broken-3 from its batch snapshot, no rebuild);
  - then `b1,c1` (broken-1 on the current code);
  - then `bapps,capps` (Ninite apps);
  - then `b4,c4` (stopped services);
  - each batch re-run after fixes until it passes, then retired.
- Command:
  `powershell -File src\dev\vm\Invoke-AutNightQueue.ps1 -Steps "c3,b1,c1,bapps,capps,b4,c4"`

## Broken-PC + Ninite cycles, night of 2026-11-28 (operator AFK)

**STATUS AT STOP (2026-11-28 ~09:00, operator: "end whatever tests you are
currently running, wrap everything up").**
- Queue stopped. The VM is powered off; GA time sync is back on (the
  extradata is cleared).
- Snapshots at stop: clean, clean-8g, broken-1, broken-2, broken-3. All
  except clean were deleted afterwards on the operator's instruction (see
  "VM layout" above).
- Ran: broken-1, broken-2, broken-3.
- The broken-2 re-test (`20261128-083054`) was stopped while S03 was
  still doing the first full scan, so the F5-F8 fixes are NOT verified in
  the VM yet. Partial log: `auto-partial\`.
- NOT RUN:
  - the Ninite-apps snapshot and its cycle (`bapps`, `capps`; scripts
    ready, plan 149 apps);
  - broken-4 (stopped services);
  - a broken-3 re-run for F9-F13.
- To resume: see "VM layout from 2026-11-28" above. The snapshots this
  queue used are gone, so each batch is rebuilt on AUT-Win11-Test
  (bN, then cN).
- Every fix below has unit tests: 310/310 pass, Test-Parse PASS. The
  VM-tested ones are F1 (W32Time in broken-3) and the resume path.

Operator: "spool up the vm and handle every test you can possibly handle on
your own; same rules apply of consult the web if you encounter an error" and
"run more than one broken pc check. run a bunch, break them in different ways.
you're trying to catch ways the tool does not work so that you may fix it."
Java track: no answer, so the default stays LTS (25).

**Harness added (dev\vm only, never on a stick):**
- `broken\break.ps1 -Variant n` (runs in the guest, elevated): plants the
  faults and writes `C:\aut\broken.json` with each fault, whether it was
  applied, and what the tool SHOULD do.
  1. neglected + debloated: wuauserv and BITS Disabled, Defender signatures
     removed, System Protection off with all shadow copies deleted, privacy
     at its worst, 1 GB of 90-day-old temp junk, 3 autostarts in
     user-writable folders.
  2. network hijack: dead static DNS, dead WinHTTP and user proxy, firewall
     off on every profile.
  3. tampered but online: hosts blocks the WU download hosts and redirects
     a bank site; W32Time Disabled with the clock 2 h back (BIOS offset, GA
     time sync off for that cycle); calc.exe corrupted (SFC-protected); a
     user-disabled device.
  4. live faults (snapshot of the running VM): CryptSvc / Spooler / Themes
     stopped.
- `broken\New-AutBrokenSnapshot.ps1` builds `broken-n` from `clean`.
- `broken\Invoke-AutBrokenCycles.ps1` runs the cycles.
- `apps\New-AutAppsSnapshot.ps1` + `apps\Install-AutTestApps.ps1` install
  the Ninite list from the test cache (read-only transient shared folder):
  149 apps, 130 of them at an older version; AV and Store-only left out.
- `Invoke-AutNightQueue.ps1` runs the queue; the `STOP-QUEUE` file stops it
  after the current step.
- `post-check.ps1` runs after every cycle and records what the log cannot
  prove: PowerToys running at logon, leftover shortcuts and startup
  entries, service start types, firewall, DNS, proxy, hosts, restore
  points, calc.exe length, leftover temp junk.
- `cycle_report.py`: per-run stage minutes, every error/failed event, and
  the events that mention each planted fault.

**Cycle broken-1** (`20261128-004801`; Audit 5, Auto 1 -> restart -> resume complete; 3.4 h):

| Fault | Result |
|---|---|
| wuauserv + BITS Disabled | NOT SEEN: no event mentions them. WU still worked at 07:27 (the Medic service most likely re-enabled them; community sources, not confirmed by Microsoft). Gap, fixed below (F1) |
| Defender signatures removed | Self-healed before the tool ran (Defender updated itself at boot: 5 h old). S07 reported fresh signatures |
| System Protection off | FIXED: S04 turned it on and verified restore point 1 |
| privacy at worst | FIXED: S09 set diag.level, svc.diagtrack, start.trackprogs, search.bing, do.mode, ads.user, each read back |
| 1 GB temp junk | FIXED: S06 deleted 1008 files, 1129 MB, in 1.6 s |
| autostarts in user-writable folders | 2 of 3 flagged (SysHelper, the logon task). The HKCU Run entry in `C:\Users\Public\Libraries` was MISSED: bug F2 |

Also proven for the first time: the restart and resume path. S10 installed
the CU (76 min of Windows servicing), exit 1, harness restart, the resume
task ran S11-S15 and skipped S04-S10. S13 condition 5 matched the
simplified CU title (fix 4.6 works) and skipped component cleanup. All 7
baseline apps installed; the IrfanView desktop shortcut was moved; the
new-program guard was quiet (12 baseline entries, 0 other). The full-scan
reuse works: S03 inside Auto took 5 min instead of 24.

Bugs found and fixed (tests 302/302, Test-Parse PASS):
- **F1 Disabled update services are invisible, and the tool's own fixes
  fail on them.** `Start-Service` throws on a Disabled service, so
  `service_start` (rule wu-service-not-running) and `time_resync`
  (W32Time) would fail on exactly the debloated machines that need them.
  - Fix: `Repair.psm1 ServiceDefaultStart` holds the Windows default start
    type, read from Win32_Service on build 26300 (wuauserv, BITS,
    WaaSMedicSvc, TrustedInstaller, msiserver, DoSvc: Manual; UsoSvc:
    delayed auto; CryptSvc: Automatic; W32Time: Manual [INF]).
  - `Enable-AutDisabledService` sets a Disabled service back to that
    default before starting it; the revert sets Disabled again.
  - New detector `service_disabled`, new rule `svc-update-disabled` (auto
    tier, verifier `service_not_disabled`, touches `service:{instance}`).
  - S03 now always logs the start types of those services.
  - Basis: Microsoft "BITS Startup Type" (never Disabled) [D];
    0x80070422 = service disabled [D]; G16 Win32_Service [V].
- **F2 User-writable test missed `C:\Users\Public`.** That tree grants
  Modify to INTERACTIVE / SERVICE / BATCH, not to Users [V icacls]. Those
  SIDs are now in `Persistence.psm1 WritableSids`. Test added.
- **F3 S12 counted Firewall event 2042 as NEW** after the CU restart, so
  S13 refused deep cleanup. Microsoft documents 2042 at restart as
  harmless (KB5060829 known issue) [D].
  - New `config\event-benign.json` (Microsoft-documented harmless events
    only, each with its source). Matching groups are logged as BENIGN and
    not counted. Missing file = nothing is benign.
- **F4 Wrong S00 text:** "resume.json present; resume is built in P6, so
  this run starts fresh", printed on a run that resumed. Text corrected.
- Test fix: the Stage0203 live test assumed tvnserver was stopped on the
  G16. It is running now, so the check only applies while it is stopped.

Not bugs:
- `laptop=True` in the VM: VirtualBox reports chassis "Other" plus a
  battery, which the R5 rule counts as a laptop. That is correct for an
  unknown chassis.
- `S07 fixed: signatures under 24 h old`: slightly overstated wording,
  since the signatures were already fresh.

**Cycle broken-2** (`20261128-042530`, offline PC; Auto only; exit 3 after 33 min):

| Fault | Result |
|---|---|
| dead static DNS 10.255.255.x | Seen as "offline", but never DIAGNOSED. S03 listed it as "may be a legitimate custom configuration". The S09 OpenDNS rule would have called 10.x "local-network DNS: left alone" even on a desktop. Gap F6 |
| dead WinHTTP + user proxy | Reported, as "may be legitimate"; nothing said it does not answer. F7 |
| firewall off on all profiles | NOT SEEN: no event at all. Gap F8 |
| (all) | **S04 aborted every write stage (exit 3)**: `winget export` failed offline (0x8A15004B), so the "before-state is incomplete". An offline PC got no offline repair at all. Bug F5 |

Fixes (tests 305/305, Test-Parse PASS):
- **F5** `Snapshot.psm1`: when `winget export` fails, the installed-program
  list from the uninstall registry is saved instead
  (`apps_before_registry.json`, logged) and the item counts as exported.
  - It is the same before-state: names and versions. A winget upgrade has
    no file-level undo anyway.
  - B7 is unchanged: the restore point and every other export are still
    required.
- **F6** `Dns.psm1` + S09:
  - Every configured DNS server, and the network's own DHCP DNS, is asked
    for a name (`Resolve-DnsName -Server -DnsOnly -QuickTimeout`).
  - If NONE of the configured servers answers, the DNS is static, and a
    DHCP DNS server answers: the adapter goes back to DHCP DNS
    (`-ResetServerAddresses`), with read-back, a name test, and a revert
    from the S04 DNS snapshot on failure.
  - This also applies on laptops: it restores the network's own setting,
    while D-02 is about replacing WORKING DNS with OpenDNS. My reading,
    flagged for the operator.
  - Otherwise it reports the cause (router or ISP).
  - After a repair the internet is probed again, so S10 runs instead of
    being skipped as offline.
  - S03 reports "DNS servers answer" in Audit.
- **F7** S03 "proxy answers": a TCP connect test to each WinHTTP proxy
  endpoint. A dead one is reported with its undo (`netsh winhttp reset
  proxy`). Report only: removing a proxy is the operator's call.
- **F8** `Firewall.psm1` + S03 + S11: profile state, the Group Policy
  `EnableFirewall` value, and other firewalls registered in Security
  Center (`root\SecurityCenter2 FirewallProduct`) plus the existing
  firewall-manager list.
  - A profile that is OFF with no policy and no other firewall is turned
    ON in S11 (read back, revert logged).
  - Otherwise it is reported.
  - Turning it on is the safe direction: Windows Firewall is on the "never
    weaken" floor. New write action, recorded in DECISIONS.
- Re-test: broken-2 runs again after broken-3.

**Cycle broken-3** (`20261128-050225`, tampered but online; Auto only;
exit 1 -> restart -> resume complete; 3.5 h). The cycle staged the tool
before F5-F8, but with F1.

| Fault | Result |
|---|---|
| W32Time Disabled + clock 3 h off (-10798 s) | FIXED. The new rule svc-update-disabled set W32Time to Manual, then `net-clock-offset` -> w32tm /resync. The guest clock was correct at the end (post-check). F1 works |
| calc.exe corrupted (SFC-protected, hard link into WinSxS) | NOT REPAIRED. Both os-component-store-corrupt and os-system-files-corrupt matched, both touch `component_store`, and guardrail 2 blocked BOTH. Still 53248 bytes at the end. Bug F9 |
| hosts: WU download hosts blocked, bank site redirected | Reported as "4 non-comment line(s) - may be legitimate". Gap F10 |
| (S10) baseline apps | ALL FAILED: the machine had the INBOX winget v1.11.510 (broken-1 had v1.29 only because Windows' own Store auto-update ran during its 44-min Audit leg; here the hosts block stopped the Store). v1.11 rejects `--no-progress` (0x8A150002 INVALID_CL_ARGUMENTS), and its spinner broke the `winget search` table parser (0 ids). Bugs F11 + F12 |
| (S10) CU KB5132061 | Downloaded (the hosts lines did not cover the host it used), then `NotStarted 0x00000000` after 55 min, with nothing in the log saying why. Gap F13 |
| user-disabled device | not applied: the VM has no PS/2 mouse |

Fixes (tests 310/310, Test-Parse PASS):
- **F9** `Rules.psm1 Get-AutFixPlan`: auto entries with the same
  INSTANCE-FREE fixer (dism_restorehealth, wu_component_reset,
  time_resync, dns_flush, winsock_reset, defender_update, temp_cleanup)
  and the same touches are one repair.
  - The entry whose fix also runs sfc goes first; the others are
    "covered", and S12 still verifies them.
  - Different fixers on one component still block each other
    (guardrail 2). The existing guardrail test caught a first version
    that also merged two service_start entries (two services = two
    repairs).
- **F10** `Tamper.psm1 ConvertTo-AutHostsFinding` classifies each line:
  - blocks_updates: a Windows Update / Defender / Store host sent to
    0.0.0.0 or loopback;
  - redirect: a name sent to a public address;
  - block (ad-block style), local, other.
  - S03 names the ones that NEED A LOOK. Report only: ad blockers write
    hosts on purpose.
- **F11** `Winget.psm1 Test-AutWingetOption / Get-AutWingetOptionalArgs`:
  `--no-progress`, `--log` and `--verbose-logs` are passed only when this
  winget's own `<command> --help` lists them (cached per run; unreadable
  help = passed, the old behaviour). Used by both baseline install and
  upgrade.
- **F12** `ConvertFrom-AutWingetTable` keeps only what follows the last CR
  on each line, which is what a console shows. Before, the spinner was
  glued onto the header. Real v1.11 capture added as
  `tests\fixtures\winget-1.11-search-dotnet-spinner.txt`.
- **F13** S10: for every update that did not install, the WindowsUpdateClient
  events in the System log since the install started are attached (matched
  by KB). Event 20 = installation failure with its error code. The message
  carries the last event-20 text, or says that Windows logged nothing for
  that update.
- Not changed: the tool does not update App Installer (winget) itself.
  The Store does that; when the Store is blocked, winget stays old, and
  F11/F12 make the old one work.

Speed (operator: run time is a bug): Auto leg 1 took 3.2 h.
- WU CU install: 76 min. This is Windows servicing in a 4-vCPU VM, so the
  tool cannot shorten it.
- Baseline: 16 min (PowerToys alone 8).
- Store: 10 min (28 apps really updated, then the queue went idle: the
  completion signal works).
- Every cycle from `clean` installs the same CU again.

## VM test cycles + self-review 2026-11-27 (D-07 done; first real write runs)

Read this section first. It covers the first runs of the tool's WRITE paths
(`-Auto`), all inside a disposable VM. No real machine was written to.
Evidence tags: [D] = official doc, [R] = docs\RESEARCH_2026-11-25.md,
[V-VM] = observed in the VM, [INF] = my inference, not proven.

### 1. Why a VM, and what it is

All write stages were built but had only ever been run in Audit, where they
refuse (scope comparison section 4). Master 6.4 and the handoff `do_not` list
forbid writes on a real machine before P17, so D-07 (a test VM) was the
blocker for every acceptance test.

| Item | Value | Why |
|---|---|---|
| Hypervisor | VirtualBox **7.0.2**, already installed on the G16 | Research ranked VirtualBox 7.2.x first. Upgrading was NOT authorised (no installs without approval), so 7.0.2 is used and its gaps are worked around (below) |
| VM | `AUT-Win11-Home`: EFI, TPM 2.0, HPET on, 8 GB, 4 CPU, 80 GB VDI, NAT | Win11 needs EFI + TPM; HPET see 2.1 |
| OS | `D:\VMs\iso\Win11_26300_en-us_x64.iso`, index 1 = Home (6 = Pro) | Same build family as the G16 (26300) |
| Snapshot | `clean`: fresh Home, Device Encryption OFF, Guest Additions 7.0.2, user `auttest` with auto-logon, task AUT-Runner | Every cycle restores it, so every run starts from the same state |
| Account | `auttest`, password only in `src\dev\vm\accounts.json` (dev folder, never on a release stick, never staged into results) | No credentials in docs or chat |
| Not touched | VM "TechStream 12.20.024" | Operator's own VM |

How a cycle runs (`src\dev\vm\Invoke-AutVmCycle.ps1 -Vm AUT-Win11-Home`, ~2.5 h):
1. Restore `clean`, start headless, wait for Guest Additions + a signed-in user.
2. Stage `src\` (without logs, state, tests\results and `dev\vm`) and copy it to
   `C:\AutoUpdateTool`. `dev\DEV_MODE` is required (the tool otherwise refuses
   to run off a USB stick, B-USB guard).
3. Run `-Audit -DevMode` elevated, expect exit 5.
4. Run `-Auto -DevMode`. Exit 1 (restart required) -> the harness restarts the
   guest (it plays the operator; B6: the tool itself never restarts) and polls
   until the logon resume task finishes, up to 4 restarts.
5. Copy logs/state back to `D:\VMs\results\<vm>\<cycle>\`, write `cycle-summary.json`.

Elevation without UAC: guestcontrol runs at medium integrity, so the harness
writes `C:\aut\cmd.json` and starts the scheduled task AUT-Runner (RunLevel
Highest, the user's session), which runs `C:\aut\runner.ps1` and writes
`C:\aut\out\<id>.done`. This mirrors the operator clicking Yes on UAC. The
tool's own self-elevation is never triggered (standing rule: no UAC from tests).

### 2. VM build problems (dev\vm only, not tool code)

| # | Symptom | Root cause | Fix | Basis |
|---|---|---|---|---|
| 2.1 | Bugcheck 0x5C HAL_INITIALIZATION_FAILED (P1 0x110, P4 0xC0000001) right after kernel load | Build 26300 on VBox 7.0.2 without HPET | `--hpet on`. Paravirt `minimal` was tried first and failed the same way, which triggered new research (rule: same failure twice -> research) | forums.virtualbox.org t=110409 (community) [V-VM: boots] |
| 2.2 | `--audio-driver` unknown | 7.0.2 syntax | `--audio none` | VBoxManage 7.0 help |
| 2.3 | `modifynvram secureboot` unknown | not in 7.0.2 | removed; enrolling the PK turns Secure Boot on; LabConfig bypass is the fallback | VBoxManage 7.0 help [INF: Secure Boot state in the guest not verified] |
| 2.4 | Guest Additions never installed | VBoxManage unattended puts them in `\vboxadditions\` on the aux CD, script searched only drive roots | search both, log to `C:\aut\ga-install.log` | [V-VM] |
| 2.5 | GA install result always "ok" | `%errorlevel%` expands at parse time inside `cmd /c (...)` | `if errorlevel 1` | cmd documentation |
| 2.6 | Exit 2 on every run (cycle 1) | 24H2+ turns on Device Encryption at OOBE when a TPM exists; the S01 BitLocker gate refuses all modes | Correct tool behaviour (scope B5 / #17). VM decrypted with `dev\vm\decrypt.ps1` (operator's part: `manage-bde -off C:`, wait for Fully Decrypted), re-snapshotted. The answer file now sets `PreventDeviceEncryption=1` in specialize | Microsoft's documented switch [D]; [INF: the answer-file change is unverified until the next fresh build] |
| 2.7 | Host-side watcher saw no guest properties | Git Bash MSYS path conversion mangles `/VirtualBox/...` | use PowerShell | [V-VM] |
| 2.8 | Guest commands with double quotes fail | guestcontrol strips them | copy a .ps1 into `C:\aut` and run it with `-File` | [V-VM] |
| 2.9 | Guest ignores the ACPI power button | - | shut down with guestcontrol `shutdown /s /t 0 /f` | [V-VM] |

### 3. Cycle results

| Cycle | Folder (`D:\VMs\results\AUT-Win11-Home\`) | Audit | Auto | Verdict |
|---|---|---|---|---|
| 1 | `20261127-063039` | exit 2 | exit 2 | BitLocker gate, correct (2.6) |
| 2 | `20261127-064427` | exit 5, 162 events, 0 errors | exit 0, 305 events, 4 bad | first full write run: 4 findings, section 4 |
| 3 | `20261127-092451` | exit 5, 161 events, 0 errors | exit 2 after 29 min, 0 errors | S01 refused all write stages: restart pending (CBS RebootPending, WU RebootRequired), left by Windows' own updater during the 38-min Audit leg. Correct per scope S01. S04-S11 never ran, so fixes 4.1-4.8 are still UNTESTED. Harness fix: 5 (last row) |
| 4 | not run yet | | | must test the self-review fixes 4.5-4.8 |

Cycle 2 in detail: S00-S15 all ran. Signatures updated (10474 h old -> 8 h);
the Store updated apps; winget skipped 2 apps (install folder unknown, B11 /
pins policy, correct); Patch My PC skipped (not on the stick, D-06 pending);
no OEM tool (VirtualBox maker = innotek, correct: "WU drivers only"); WU drivers
offered 0. The 4 bad events are 4.1-4.3.

### 4. Tool bugs found and fixed (src\)

Each entry: what happened, the evidence, why it happened, what changed, and
what the change rests on.

**4.1 S13 cleanup gate threw `property 'Title' cannot be found` (cycle 2).**
- Evidence: carry.json `WuInstalled` = `[ { "value": [ {...} ], "Count": 1 }, {...} ]`.
- Cause: S10 appended with `@(@(Get-AutRunCarry ...) + @($x))`. Get-AutRunCarry
  returns `, @(list)` (one array object). In PS 5.1, `@(command)` around a
  command that emits one array object NESTS it, and ConvertTo-Json writes a
  nested array as `{ value; Count }`. Under StrictMode the gate then read
  `.Title` on the wrapper and threw. The gate failed safe (Windows.old kept,
  no deep cleanup), so nothing was damaged, but S13/S14 never really ran.
- Same latent bug, found in the review: S08 `FixedThisRun` (S12 REGRESSED
  check would compare joined strings) and S03 `ErrorGroupsBefore` after a resume.
- Fix (Verify.psm1): `Get-AutRunCarryItems` emits plain items (use it inside
  `@()`); `Add-AutRunCarry` appends flat; `ConvertTo-AutFlatCarry` unrolls nested
  lists and old `{ value; Count }` wrappers on every read and write, so the
  carry file cycle 2 wrote still reads correctly. `Get-AutRunCarry` keeps its
  contract (null = absent) because S03 needs "absent" vs "empty".
- Basis: [V-VM] + reproduced in a unit test (the first test version failed
  exactly this way). No research needed: language behaviour.

**4.2 S07 quick scan logged `completed=False` (cycle 2).**
- Evidence: Defender Operational event 1001 "scan has finished" at 13:09:47Z;
  the tool read Get-MpComputerStatus at 13:09:53Z, before QuickScanEndTime was
  updated. The scan was fine.
- Fix (Defender.psm1): after the job ends, re-read the status for up to 2 min;
  if still not updated AND the scan job ended `Completed`, accept event 1001
  logged since the start (the job condition matters: 1001 is logged for every
  scan type, so it alone could be a scheduled scan). JobState, ConfirmedBy and
  the job's failure reason are now logged.
- Basis: S07 design is [R] (`Start-MpScan -AsJob` + `Wait-Job -Timeout`,
  threats from Get-MpThreatDetection since the start; unchanged). The status
  delay is [V-VM]. Event 1000/1001 meaning is Microsoft's Defender event list
  [D]. The 2-minute window is my choice [INF].
- Scope: #15 unchanged; the tool still adds no action of its own to threats.

**4.3 S10 Windows Update: .NET `Failed 0x80240035`, CU `NotStarted`, and exit 0 with a restart pending (cycle 2).**
- Evidence: the guest Setup log shows client **UpdateAgentLCU** (Windows' own
  updater) staging KB5132688 and KB5127694 at 13:19-13:27Z, while the tool was
  still in winget/Store, before its own Install call at 13:42Z. After the run:
  CBS RebootPending=True, WU RebootRequired=True, build still 26300.9457.
- Cause: two installers on the same updates. The tool called Install while
  Windows was already servicing; WUA returned "not processed" / "not started".
  Then the tool saw no RebootRequired in its own result and exited 0, leaving
  the machine with a pending restart and the updates not installed.
- 0x80240035 = WU_E_UPDATE_NOT_PROCESSED (Microsoft marks it internal, no
  public guidance) [D]. 0x80240016 = WU_E_INSTALL_NOT_ALLOWED: another install
  in progress or a restart pending [D]. IUpdateInstaller::Install should be
  called only while IsBusy is false [D]. The research already said: "Before
  every cycle, check for a pending reboot, because installs fail with
  0x80240016 while one is pending" [R P14 wrapper design]. That check was not
  in the code: this is a research item the build had missed.
- Fix:
  - WindowsUpdate.psm1 `Install-AutUpdates`: wait while `IsBusy` (max 45 min,
    logged per batch); if `RebootRequiredBeforeInstallation` or still busy, do
    not call Install: the batch's results are `NotStarted` with `Deferred` set.
    [INF: that WUA reports another client's pending restart through
    RebootRequiredBeforeInstallation is likely but not proven; 4.5 is the
    primary guard.]
  - `Get-AutWuResultClass` (pure): installed | deferred | failed. Deferred =
    marked Deferred, or NotStarted / InProgress / 0x80240035 / 0x80240016
    while CBS/WU report a pending restart. Any other HResult stays a failure.
  - S10: deferred results are logged as `info`, not `failed`; the run asks for
    a restart and sets `RepeatStageAfterRestart = 'S10'` so the resume leg
    runs S10 again; its fresh search verifies them (installed = no longer
    offered; a real failure is then recorded). A pending servicing restart
    with no deferral still adds a restart reason (the exit-0 bug).
  - Loop guard: resume is capped at 3 (`Get-AutResumeDecision -MaxResumes 3`),
    then GiveUp. S10's other sources (winget, Store) run again on the repeat:
    redundant but harmless (~15 min).
- Scope: B6 kept (the tool never restarts; exit 1 + resume, item 30 and exit
  code table). S01 still refuses a run that STARTS with a pending restart.

**4.4 `Install-AutUpdates` early returns missed fields** (code reading): the
"nothing selected" and exception returns lacked `OverallResult` / `NeedsRerun`,
which S10 reads under StrictMode. Added.

**4.5 Pre-install pending-restart check (self-review, research gap).** S10 now
checks `Get-AutPendingReboot` BEFORE each Windows Update install (Software and
Driver). Pending -> nothing is downloaded or installed, the selected updates
are logged as deferred, restart requested, S10 repeated. Typical case: the
Software pass installs a CU that needs a restart, then the Driver pass would
fail with 0x80240016. Basis: [R P14] quoted in 4.3.

**4.6 S13 condition 5 never matched current cumulative updates (self-review, from cycle 2 data).**
The LCU was titled "2026-11 Security Update (KB5132061) (26300.9974)". The
test was `cumulative update|checkpoint`, so `SkipComponentCleanup` would be
false in the same run as a CU, against scope S13 condition 5 [R]. The title
test now also matches an OS build in brackets `(\d{5}.\d+)`. .NET updates
`(KB...)` do not match (unit test). [V-VM title; INF: that all simplified LCU
titles carry the build - true for the two seen (G16 history, VM).]

**4.7 Deferred updates were invisible to S13 (self-review, stage-to-stage gap from 4.3).**
When Windows' own updater installs the CU across the restart, the tool never
gets an install result for it, so S13 could not know a CU or a feature update
went in this run. Scope S13 condition 2 (keep Windows.old after a feature
update) and 5 (skip StartComponentCleanup after a CU) exist for exactly that.
S10 now writes deferred items to carry `WuDeferred`; S13 reads it (unreadable
-> fail safe, Windows.old kept) and `Get-AutCleanupGate -Deferred` counts them
for conditions 2 and 5, not 3.

**4.8 Defender fallback tightened** (self-review): see 4.2 (job must be Completed).

### 5. Harness bugs (dev\vm only)

| Bug | Fix |
|---|---|
| `Get-GuestRunSummary` failed when `C:\ProgramData\AutoUpdateTool` was absent (normal: it exists only while a resume is armed) | presence check first |
| Cycle script exited 1 from the last native exit code | `exit 0` (results are in cycle-summary.json) |
| `-Source` default used `$MyInvocation` in the param block: null under `powershell -File` | default empty, set from `$PSScriptRoot` |
| VBoxManage progress on stderr + `ErrorActionPreference Stop` = terminating NativeCommandError in PS 5.1 | `Invoke-AutVbm` reads native output with Continue; exit code decides |
| Same trap in `runner.ps1` (tool stderr would have lost the real exit code) | Continue around the tool call |
| `dev\vm` (with accounts.json) was staged into results and copied into the guest; robocopy exit unchecked | `dev\vm` excluded; robocopy >= 8 throws; old staged copies of accounts.json deleted |
| Cycle 3: the harness (playing the operator) did not do what S01 told it ("Restart, wait a few minutes, then run again") | `Test-AutVmRestartPending` (same keys as S01; verified live: returned CBS RebootPending, WU RebootRequired) + `Restart-AutVmGuest` (restart, wait for the guest, +2 min). Before Auto: restart if pending. Auto exit 2 with a restart pending: restart and run Auto once more |

### 6. Self-review against scope + research (2026-11-27, operator request)

Scope source: "Computer auto-updater project scope" conversation, as recorded
in `01_SCOPE_CHART.md` and `docs\SCOPE_COMPARISON_2026-11-26.md`.
- No N feature added; no Home Network item touched; no new download/install.
- B6 (never restarts), #30 (resume), #15 (Defender adds no action), S01
  pending-restart refusal, S13 conditions 1-5: all kept; 4.6/4.7 bring S13
  closer to its written conditions, they do not change them.
- Each change in section 4 is marked [D]/[R]/[V-VM]/[INF] above. Not backed
  by research, by choice: the 2-min Defender re-read, the 45-min IsBusy wait,
  the build-number title match. All three fail safe (scan reported not
  confirmed; batch deferred; component cleanup skipped).
- Stage-to-stage contracts checked: carry names WuInstalled, WuDeferred,
  FixedThisRun, RuleMatchesBefore, ErrorGroupsBefore, CrashDriverLinks (all
  items are objects or strings, so flattening is safe); RebootReasons +
  RepeatStageAfterRestart (orchestrator stops after the stage and resumes at
  S10); Install-AutUpdates return shape (all paths now carry the same fields).
- Tests: 288/288, Test-Parse PASS, all changed files ASCII.

### 7. Not proven yet / next

1. Cycle 3 result (tests 4.1-4.4), then cycle 4 for 4.5-4.8. The restart +
   resume path (exit 1 -> restart -> AutoUpdateTool-Resume task -> S10 repeat)
   has never run end to end: cycle 3 or 4 is its first test.
2. A fresh VM build to confirm `PreventDeviceEncryption` in the answer file (2.6).
3. The Pro VM (index 6) and the drills (power loss `controlvm poweroff`, link
   down `setlinkstate1 off`) from MORNING_TESTS section 4.
4. Only after the VM write tests pass: -Auto on a real machine (operator's call).

### 7b. Run time is a bug (operator, 2026-11-27) - findings, fixes AWAIT the operator's OK

VM hardware: 4 vCPU (cap 100 %, VT-x + nested paging, Hyper-V/VBS off on the host), 8 GB RAM, EFI, TPM 2.0, HPET, PIIX3, 80 GB dynamic VDI (25.7 GB used) on the D: NVMe via SATA AHCI, VBoxSVGA 128 MB, NAT. Host: i9-13900HX, 32 threads, 32 GB. The VM uses ~1.5 host cores, so the host monitor looks idle while the guest runs at 45-65 % CPU (TiWorker = Windows' own servicing, MsMpEng = Defender, plus the tool's checks).

Where time goes (cycle 2): Audit 28.4 min = DISM /ScanHealth 11.9 + sfc /verifyonly 10.8 (80 %). Auto 107 min = S10 42.5 (WU software 27.4: search 12.1 = first Microsoft Update catalog sync after the opt-in + install 15; Store 13.1), S07 25.0 (quick scan 20.5), S03 23.8 (DISM 10.5 + SFC 10.5), S12 5.0, S08 4.2, rest ~7.

Tool-caused waste (fix candidates, NOT implemented yet):
1. Store step always polls the full 10 min (`Invoke-AutStoreUpdate -PollMinutes 10`), even when nothing updates. Fix: stop when versions stop changing; try AppInstallManager.AppInstallItems (Microsoft-restricted capability per the docs; a PSGallery script calls it from PowerShell) with version polling as the fallback. Up to -10 min/run.
2. Auto repeats the Audit's DISM + SFC (22 min) when an Audit just ran. Fix: reuse the Audit's integrity result when same boot and < a few hours old, else scan fresh. Changes when the before-state is taken: needs the operator's OK.
3. Harness runs a full Audit leg every cycle (28 min); use -SkipAudit when the Audit is not under test.
4. (cycle 3) After S01 refuses ALL write stages for a pending restart, Auto still runs S03 (25 min) and S12 although the operator must restart and run again anyway. Fix: stop after S01 in that case (report the refusal at once).
5. VM: 8 vCPU + 12-16 GB (harness only; ~10-20 % on Defender/background work).
Not shortenable: DISM and SFC stay sequential (no evidence they can share the servicing stack safely); WU search/install is server + servicing time. Expected after 1-5: Auto after an Audit ~107 -> ~70-75 min; a cycle ~2.5 h -> ~1.5 h; a neglected PC cannot go much below ~1 h (DISM + SFC + WU + Defender).

### 7c. Speed fixes made 2026-11-27 (operator approved 1-4; NOT yet run in the VM)

Operator's answers: "1. make the tool realize when the store has finished
updating or has found nothing to update. 2. fix that [Auto repeating the
Audit's DISM + SFC]. 3. only run the full audit on an entirely new machine the
first time that machine is touched or the machine has been drastically changed,
or it has been a long time since the last operation of the tool. For testing a
long time is a day; for real-world deployment a month or more. 4. 4 CPU, 16 GB."
Item 4 of 7b (stop right after an S01 pending-restart refusal) was NOT answered:
not implemented.

1. **Store completion** (StoreApps.psm1, S10, settings `store`):
   - The fixed 10-min poll is gone.
   - After the Store scan is triggered, the tool waits `settle_sec` (90) for
     the Store to queue work. It then watches the Store install queue
     (WinRT AppInstallManager.AppInstallItems) and stops as soon as no item is
     Pending / Starting / AcquiringLicense / Downloading / RestoringData /
     Installing.
   - Outcome "nothing to update" = no install was ever active and no version
     changed.
   - Items stay listed after they end, so an empty queue is not required.
     [V 2026-11-27 G16: the queue read unelevated in PS 5.1 and held one old
     "Error" item.] Error / Paused / ReadyToDownload items are reported as
     "not progressing".
   - Fallback when the queue cannot be read: app versions unchanged for
     `idle_minutes` (3).
   - Hard limit `max_minutes` (15).
   - The event logs the signal used, outcome, seconds and a per-poll timeline.
   - Basis: AppInstallManager docs [D: Microsoft calls its capability
     restricted; it read fine here, INF that it reads in every build]. The
     90 s settle time is my choice [INF]: a Store that queues work later than
     that is missed this run and updates itself later; S12 still compares
     versions.
2. + 3. **Full integrity scan policy** (Integrity.psm1, SecurityAudits.psm1,
   settings `audits.full_scan_max_age_hours` 720 / `_dev` 24):
   - "Full audit" = DISM /ScanHealth + sfc /verifyonly: 80 % of an Audit
     (22.7 of 28.4 min, cycle 2). Every other S03 check takes seconds and
     always runs.
   - The full scan runs when any of these holds:
     - (a) no record yet (first touch);
     - (b) drastic change since the last full scan: OS build, EditionID,
       install date, model or CPU differ;
     - (c) the last full scan was unhealthy or incomplete, so an S08 repair
       is always confirmed by a fresh full scan;
     - (d) the last full scan is older than the limit (dev mode 24 h, real
       use 720 h = 30 days).
   - Otherwise S03 runs DISM /CheckHealth (seconds: corruption Windows has
     already recorded). If that is not Healthy, the full scan runs anyway.
     If it is Healthy, the last clean result is reused and logged with its
     date.
   - Any error in the decision -> full scan (fail safe).
   - The record is `state\machines\<serial>\integrity.json`, on the stick,
     not on the machine.
   - The age counts from the last FULL scan, not the last run. Taken
     literally, "since the last operation of the tool" would mean a machine
     run every 29 days is never fully re-scanned; counting from the last
     full scan gives at least one full scan per period. My interpretation,
     flagged for the operator.
   - Item 2 is covered by the same rule: an Auto run within a day of a dev
     Audit (or 30 days in real use) reuses its clean result.
   - S08's own re-verify after a repair (Repair.psm1) is unchanged: a fix is
     always verified with fresh DISM + SFC.
   - Scope note: #8 ("read-only DISM + SFC") is still done. Between full
     scans it is CheckHealth + the last full result. [OP 2026-11-27]
     decision, recorded here.
3. **Harness:**
   - Each cycle starts from the snapshot with a fresh stick state, so every
     cycle is a "first touch": the Audit leg runs the full scan and the Auto
     leg reuses it. That saves ~22 min per cycle.
   - The pre-Auto restart (7b, cycle 3) stays.
4. **VM:**
   - 4 vCPU (unchanged), 16 GB RAM.
   - Snapshot `clean` re-taken with 16 GB. A restore applies the snapshot's
     own settings, so the old snapshot was kept as `clean-8g`.
5. **Test download cache** (operator: "a disk-cache on this machine in a
   temp folder inside the working directory ... only for testing"):
   - Location: `temp\testcache\` (README.txt there).
   - Builder: `src\dev\vm\Build-AutTestCache.ps1`, resumable, logged.
   - `ninite-map.csv` maps Ninite's 175 entries (ninite.com 2026-11-27,
     ARM64-only entries dropped, 167 left) to winget ids. Each app is cached
     at its latest and one older version (3 releases back), so cycle 5 has
     real updates to find. Ninite's own installer downloads at run time and
     cannot be cached.
   - Antivirus entries are cached (`-IncludeAntivirus`) but are planned as a
     separate VM variant: several real-time AVs together can make Windows
     unusable, and any of them turns Defender passive (S07 skips).
   - NOT cached: Windows Update / Store / winget-upgrade content the TOOL
     downloads in the VM. Caching it needs a guest proxy (the tool audits
     WinHTTP/DNS and would flag it) or a caching proxy installed on the G16
     (operator decision).
   - Trial: PuTTY + 7-Zip OK, about 5 s each.
   - RESULT (finished 2026-11-27 16:01, 27.97 GB): 147 cached, 5 partly,
     15 not cacheable. Per app details: `cache-manifest.json`.
     - 11 winget ids in the first map were wrong. 5 were fixed (MediaMonkey
       .2024, IPVanish.SugarSync, uvncbvba.UltraVNC [exact id match is
       case-sensitive], CodeJelly.Launchy, EclipseFoundation.Eclipse.Java).
       6 have no winget package: WhatsApp and MusicBee are Store-only;
       Ghostscript, RustDesk, CDBurnerXP and FileZilla aren't in winget.
     - Partly cached = the older version could not be fetched: Chrome and
       CCleaner (the vendor URL always serves the newest build, so the hash
       doesn't match), AIMP, paint.net and XnView (old file deleted, 404).
       The latest version is cached for all 5.
     - 18 apps publish only one version in winget (e.g. Steam, Spotify,
       AnyDesk, the VC++ redists, Python 3), so they give cycle 5 no update
       to find; they still test detection.
   - The full build was started 2026-11-27 ~10:57 in the background.
   - Tests: 291/291, Test-Parse PASS (83 files).
### 7d. Update-only rule + baseline apps (operator 2026-11-27; NOT yet run in the VM)

Operator: "make sure the tool does not install any app that is not already on
the host computer ... when deployed it will have to find, detect, and update
only the known apps already on there." And: "Apps to install no matter what
onto a host computer - 7z, [whatsapp desktop: removed by the operator
minutes later], k-lite codecs, the latest .net for that particular computers
configuration, the latest java for that computers configuration, power toys,
infran view, windrstat. install them all silently; no desktop shortcut, not
running on startup." Recorded: scope B14 + item 38, docs\DECISIONS.md.

**Install paths audited (every one in src):**
- winget: `upgrade --id <installed id> --exact`. Update only.
- Store: UpdateScanMethod. Update only.
- Windows Update / Microsoft Update: updates and drivers. Update only.
- S08 device repair: a WU driver for one device. Not an app.
- Two paths could ADD apps:
  - **Dell Command Update.** S10 installed it when missing. It is now
    skipped unless settings `oem.install_missing_tool` = true (default
    false); without it, Windows Update drivers only.
  - **Patch My PC.** Silent mode updates installed apps per the vendor
    (forum, 2011; not documented for v5 [INF]). It already reported new
    uninstall entries.
- New S10-wide guard: the installed-program list (uninstall registry, all
  hives) is taken before and after the whole stage. Every new program the
  baseline step did not install is logged as `failed` with its likely
  sources. It is not removed automatically (removal needs the operator).
  This also catches winget dependencies and anything Windows Update adds.

**Baseline step** (new `src\Modules\BaselineApps.psm1`,
`config\baseline-apps.json`; first section of S10, so the update pass that
follows sees the apps as current):
- Present = an uninstall-registry name match (any edition counts, e.g. any
  K-Lite pack) or `winget list --id`. Present apps are left alone; the
  update pass keeps them current.
- ".NET / Java for that computer's configuration" = newest major found by
  `winget search --id` at run time, for the OS architecture (x64 / arm64 /
  x86, also correct from a 32-bit process).
  - [V 2026-11-27 G16 search] .NET 11.0 is out (11.0.0), so "latest" =
    Microsoft.DotNet.DesktopRuntime.11. It installs side by side; apps keep
    the runtime they target.
  - Java: newest is 27, which is not LTS. Default track `lts` -> Temurin 25
    JRE. Changing `track` to `latest` follows every release (6-month
    support each). The operator said "latest": flagged for them.
- Install: `winget install --id --exact --silent --scope machine -s
  winget`, retried once without `--scope` for packages that publish one
  scope only. Outcome comes from the winget exit-code table, then presence
  is re-checked (exit 0 is not proof). A reboot code adds a restart reason.
- "No desktop shortcut, not running on startup": desktop .lnk/.url (Public,
  every profile, OneDrive desktops), Run/RunOnce (HKLM, WOW6432Node, every
  loaded user hive), Startup folders and scheduled tasks are listed before
  and 45 s after the installs (PowerToys starts once after install and
  registers its startup task then).
  - New shortcuts and Startup-folder items are moved to
    `artifacts\baseline_removed\`.
  - New Run values are saved there as JSON, then deleted.
  - New tasks with a logon/boot trigger are DISABLED, not deleted.
  - Every action is logged with its undo.
- PowerToys: its settings.json `startup` is also set to false [INF: key
  name; Microsoft documents only the "Run at startup" toggle, which creates
  a scheduled task. Third-party docs mirror + elevenforum: PowerToys runs at
  startup by default.] Absent file or key = logged; the task check still
  applies.
- Not handled (not asked): file associations the installers take (K-Lite,
  IrfanView). Audit mode does not show a "would install" list (S10 is a
  write stage).
- Tests: 298/298 (7 new: config, family pick from real search ids, LTS
  rule, architecture, plan, autostart diff, write guards, live snapshot).
  The live snapshot test found a real bug: some task triggers have no
  CimClass property (StrictMode threw); the type now comes from the CIM
  type name. Test-Parse PASS (84 files).
- Tonight's VM cycles must check:
  - each baseline app installs silently;
  - no new desktop shortcut or startup entry is left;
  - PowerToys does not start at logon after a restart;
  - the "new program" guard stays quiet for winget and Store updates.
### 8. Operator plan 2026-11-27 (morning) - PAUSE after cycle 3

- TODAY: when cycle 3 completes, analyse it and make the fixes (unit tests + Test-Parse), then STOP. No new cycle until the operator prompts again tonight. [DONE 2026-11-27 ~11:00: cycle 3 analysed, harness fix made, 288/288 + Test-Parse PASS. PAUSED. Speed fixes 1-4 made (7c), VM 16 GB, cache building. Waiting on: the operator's go for cycle 4.]
- Cycle 4 = "fouled-up PC" test: break the VM enough to cause problems but not so much that it will not boot and run. This tests the tool's purpose: fixing a broken computer. Each fault must map to something the tool's rules detect, so S12 verify can show FIXED / UNCHANGED. Candidates (pick by rule coverage when resuming): stopped Auto services, broken WU components (SoftwareDistribution / catroot2), bad DNS, a disabled device (problem code), temp junk, startup clutter, privacy settings at worst values, Defender signatures out of date, restore points off, a deliberately corrupted NON-boot system file for DISM/SFC, pending file rename. Snapshot the broken state as `broken-1` so it can be re-run.
- Cycle 5 = third-party apps: the operator approved installing apps from Ninite into the VM ("use all of the options from Ninite"), preferably older versions where available so updates exist. Snapshot, then check that S10 recognises and updates them (winget, Patch My PC). Report which apps were missed and why.

## Line-by-line review vs research 2026-11-26 (late)

- `docs\CODE_REVIEW_2026-11-26.md`: 12 finding groups (F1-F12), all fixed.
- Most serious:
  - A failed Windows Update reset left WU stopped.
  - A throwing fixer crashed S08.
  - S12 would throw on its first run (splat bound twice).
  - The #21 winsock reset would crash S08 (`pending_restart` rejected).
  - Microsoft Update (P14.4) was never used.
  - A planted file survived the resume-folder hardening.
- Logging:
  - Every external program now logs an `EXEC` event, and its output is always saved.
  - Per-package verbose winget logs.
  - Per-update WU download/install HRESULTs.
  - S08 error detail.
  - resume.ps1 logs every outcome.
- Elevated audit run 5 (`..._114042`): exit 5, 0 errors. It caught a mistake in the review's own F6 fix (driver updates wrongly excluded), corrected and re-verified with a live search.
- Tests: **284 / 284 PASS** (`tests\Review.Tests.ps1` added).
- Release candidate `1.0.0-rc3`.

## Afternoon 2026-11-26 - 3d captures, P17 work, scope comparison

- **3d captures** (read-only, elevated), saved in `tests\fixtures\*_G16.txt`.
  - Real bug: DISM "Error: 1168" (no rollback) parsed as a 1168-day uninstall window.
  - Fixed: the window must be 2-60 days and DISM must exit 0.
  - Checked against the real output: AnalyzeComponentStore (Yes, 2 reclaimable) and all 31 real VolumeCaches handlers.
  - Tests: `Captures.Tests.ps1`.
- **4th elevated audit** (`..._105844`): exit 5, 0 errors. The signature `by_reason` grouping is confirmed live.
- **P17.4:** release candidates `release_candidates\1.0.0-rc1` and `rc2` (rc2 = after the gap fixes).
  - 63 files, hashes verified.
  - No dev-only content.
  - Parse and JSON pass on the copy.
  - No stick was formatted.
- **P17.5:** `docs\OPERATOR_GUIDE.md`. **P17.6:** `handoffs\HANDOFF_AutoUpdateTool_v1.1_2026-11-26.json` (supersedes v1.0).
- **Scope comparison** against the session "Computer auto-updater project scope": `docs\SCOPE_COMPARISON_2026-11-26.md`.
  - 24 of the 27 items with a Y part were fully built.
  - 3 had a missing piece, now built: #4 Patch My PC run, #18 crash -> driver -> prioritised WU driver, #21 rule-gated winsock reset.
  - Tests: `ScopeGaps.Tests.ps1`.
- Tests: **268 / 268 PASS**; Test-Parse (75 files) and Test-Json PASS.

## Elevated audit passes 2026-11-26 (T3) - fixes from real G16 output

Three elevated AUDIT runs (read only; exit 5 each):
`logs\DESKTOP-62SE062_20261126-095258`, `..._102459`, `..._104159`.

| # | Found in | What failed / was misread | Why | Fix | Verified |
|---|---|---|---|---|---|
| 1 | run 1 | scheduled-task scan lost entirely ("Illegal characters in path") | Dell AWCC task Execute has a quote INSIDE the path; Test-Path throws on `"`; one try wrapped the whole loop | per-item try everywhere (tasks, services, Run values, startup files, WMI, extensions); throw-free path tests (`Test-AutPathSyntax`, `Test-AutLeafPath`); task Execute de-quoted + re-quoted; parser also tries the de-quoted path | run 2: scan completes (84 items); run 3: AWCC target resolves and is validly signed |
| 2 | operator rule | any throw in S01/S02/S03/S12/S13 ended the run (exit 4) | sections ran unguarded; orchestrator had one try for all stages | `Invoke-AutCheck` per check with safe defaults; fail-safe gates (S01 unknown -> writes refused, S02 -> report only, S12 -> verify not clean, S13 -> cleanup off, write stage -> Aborted); orchestrator isolates each stage (`Set-AutStageFailSafe`); summary `check_failures` / `stage_failures` | runs 2-3: 0 failures; unit tests |
| 3 | run 1 | 12 Chrome/Edge extension FOLDERS signature-checked as "Missing" | folder targets passed as files | `Get-AutExtraPathKind`: folders listed as not checked | run 2 |
| 4 | run 1 | 56 Store app aliases "cannot be accessed by the system" | 0-byte reparse points under WindowsApps | skipped with reason (signed with their package) | run 2 |
| 5 | run 1 | Tailscale startup `.lnk` checked as the shortcut itself | .lnk not resolved | resolved via WScript.Shell (read only) | run 2 |
| 6 | run 2 | `idle.exe` UnknownError | not a program (first bytes 00 00: an installer icon) | MZ header check -> NotExecutable, not suspicious | run 3 |
| 7 | run 2 | UnknownError with no reason | StatusMessage not kept | Status + StatusMessage + signer/issuer/expiry + size + SHA-256 per suspicious file | run 3: cleanospp = untrusted root, "Microsoft Corporation (Internal Use Only)", expired 2021 |
| 8 | run 2 | inbox tasks flagged for missing System32 binaries | real: removed by Windows on 26300, tasks left behind | still listed, labelled harmless | run 3 |
| 9 | run 3 | `by_reason` one group per file | Windows puts the path in the message | `ConvertTo-AutSignatureReason` (path -> `<file>`, first sentence) | regrouped run 3: 116 unsigned, 6 missing, 4 untrusted root |

Logging detail added [OP "log every detail"]: every failed check logs the
exception chain (type, message, HRESULT, Win32 code), error id, target
object, script + line + text and script stack (`ConvertTo-AutErrorDetail`);
every named check logs its duration. Unit tests: per-test duration, failing
line + stack on the console, and `tests\results\tests_<time>.json`.

Run 3 timings: security audits 180 s (DISM 74 s, signatures 54 s, sfc 47 s),
WU searches 19 s each, everything else under 8 s.

Real findings (report only, unchanged by the tool): component store
Repairable; battery 44.8 % worn; UAC silent elevation; stale services
(npggsvc -> GameMon.des, ProtonVPN WireGuard v5.1.8) and Run entries
(Prevent Disk Sleep, Teams) pointing at deleted files; 4 cleanospp
executables with an expired internal-use Microsoft certificate; 116
unsigned .exe files in user folders (pip launchers, Java runtime, mod tools).

Tests: **252 / 252 PASS**; Test-Parse and Test-Json PASS.

## Morning tests 2026-11-26

- T1 unit suite: 224/224 PASS in the operator's session (09:45).
- T2 A0.3: not testable on the G16 (silent UAC, see Acceptance tests). Fixed
  by making the decline path testable: `Invoke-AutSelfElevate -Starter`
  (test seam; tests never reach Start-Process, and a missing parameter fails
  at binding, before any call), `Get-AutElevationExit`, `Get-AutUacPolicy`
  (read only; the launcher logs it, `found` + WARNING when silent).
  Suite now **231 / 231 PASS**; Test-Parse and Test-Json PASS.
- Unplanned partial elevated audit (same run, S00-S03 up to sfc, stopped by
  the operator): no `error` events from our code. Findings: component store
  **Repairable** (CheckHealth + ScanHealth, 87 s), battery wear 44.8 %
  (replace band), WHEA-Logger 17 x37 (corrected hardware errors, warn only),
  5 Auto services stopped (Google Updater x2, Brave, Intel PLM, TightVNC),
  no device problems, no bugchecks. The abandoned `run.lock` is per run folder
  and the mutex dies with its process, so it does not block the next run.

## Current state (2026-11-26, end of the overnight build)

- **All stages S00-S15 are built (P0-P16 in code).** Write paths are
  unit-tested only for their Audit refusal; real write tests wait for the
  test VM (D-07). Test-Parse PASS (72 files), Test-Json PASS (14 files),
  unit suite **224 / 224 PASS** (unelevated, G16); 231 after the morning fix.
- **Morning plan: `docs\MORNING_TESTS_2026-11-26.md`** (decisions,
  read-only elevated runs, network reads that need an OK, VM write tests).
- Earlier: P0 Foundation built; elevated acceptance A0.1/A0.2(dev)/A0.5/A0.6
  and self-elevation PASS; A0.3 still not tested.
- Alpha scope [OP 2026-11-26]: P0 + P1. P2-P3 wait for a test VM (D-07).
- No git (D-08 answered "No git"). No USB stick yet: dev mode for all runs.
- Code lives in `src\` (= the stick root, scope section 11). Dev-only folders
  `dev\ tests\ build\` are inside it and excluded by Build-Release.

## Overnight build 2026-11-26 (operator AFK) - running log

Rules held all night: no writes to the machine (write stages are built and
unit-tested on fixtures/temp folders only), no downloads or installs, no
elevation (Claude cannot elevate), every probe read-only.

| Phase | Status | Tests | Key evidence / facts found |
|---|---|---|---|
| P7 Health gate | built | Health.Tests + Stage0203 | reliability counters need admin [V]; FailurePredict "Not supported" on NVMe [V]; a query naming an absent provider (iaStorAC) fails whole -> per-provider queries; events attributed by language-neutral EventData; battery XML ns `http://schemas.microsoft.com/battery/2012` [V] |
| P8 Diagnose + rules + guardrails | built | Diagnose.Tests (A8.2 guardrail tests PASS) | reliability 138 rows in ~4 s [V]; event 100 absent on 26300 [V]; 19 rules in `rules\core-v1.json`, all validate; Zabbix 28-pattern ignore list |
| P9 Integrity + security audits | built | Security.Tests | DISM via Repair-WindowsImage ImageHealthState (locale-neutral); SFC verdict from CBS.log [SR] lines; Winbindex parser on the documented layout (live fetch NOT run: needs operator OK); persistence + tamper audits run clean unelevated |

| P3 winget | built (write path untested: needs VM) | Updates.Tests | CLI table parser (dashes anchor; footer row bug fixed); official exit-code table in config; pins.json; running-app deferral; verify by re-read; module used only if carried |
| P4 Store (+ PMPC hook) | built (Store scan untested: write) | Updates.Tests | PMPC skipped until the portable build is carried (D-06) |
| P14 Windows Update | built (install untested: write) | Updates.Tests | REAL WUA search on the G16: 0 software, 7 drivers; **"Dell, Inc. Firmware Driver Update" has DriverClass Firmware** -> excluded (settles the P15 [K]) |
| P5 Firewall reconcile | built (apply untested: write) | Write.Tests (A5.1-A5.4 logic PASS) | join on InstanceID verified (1,546/1,546); PortFilter needs admin [V] |
| P2 Snapshot | built (write: untested) | Write.Tests | B7 gate: no write stage runs unless S04 set SnapshotOk |
| P6 Resume / queue / finalize | built (task registration untested: write) | Write.Tests + Security.Tests | real-restart check, 3-resume limit, orphan guard, hardened ProgramData ACL |
| P10 Basic performance (S06) | built (write untested) | Fix.Tests | AoAc struct (76 bytes) verified; G16 already on the Best performance overlay [V]; never creates a power plan; temp files older than 48 h AND older than the run start, reparse points never followed |
| P11 Norton + Defender (S05, S07) | built (write untested) | Fix.Tests | removal one product per restart: Family -> Main -> Private Browser; Family is interactive (parent password typed by the operator); Defender acts only in Normal mode |
| P12 Advanced repair (S08) | built (write untested) | Fix.Tests + Diagnose.Tests | fix -> verify -> revert -> history; kill switch after 2; OS-integrity/storage failure aborts later writes (guardrail 7); Driver Store keeps newest, in-use, bound, boot-critical, Printer/Net/AntiVirus |
| P13 Privacy + DNS (S09) | built (write untested) | Finish.Tests | `config\privacy.json` 44 entries from the research table; AllowTelemetry=1 (0 is Ent/Edu only); Ent/Edu-only policies reported "not effective"; Appraiser/WerSvc/MAPS never touched; D-04 default location OFF (desktop DisableLocation, laptop app-deny only); every write read back, DRIFT logged and re-applied; S03 shows the plan in audit and S04 exports the keys; OpenDNS rule: ANY private/gateway DNS = left alone, 100.64/10 not private, laptops report only (D-02), verify each server else revert from `dns_before.json`, DoH loss stated |
| P15 OEM drivers (S10 part) | built (no tool carried yet) | Finish.Tests | router Dell/Lenovo/HP/Other; corrected DCU exit table (1 reboot, 2 error, 500 none, 7 unsupported -> WU fallback); Dell re-scan up to 3 cycles; Thin Installer `-packagetypes 2`, never reboot type 5; HPIA `/Category:Drivers`; WU driver pass skips devices the OEM tool changed; P15.7 re-check reverts a device that gains a problem code (code 14 ignored) |
| P16 Verify, gate, cleanup (S12-S14) | built (write untested) | Finish.Tests | FIXED/UNCHANGED/NEW/REGRESSED classifier + NEW event groups; gate conditions 1-5 each logged; uninstall window parsed as a LENGTH; cleanmgr profile 4217 default-deny (Recycle Bin/Downloads never), StateFlags removed and verified afterwards, waits for cleanmgr AND dismhost; component cleanup never with the base reset (static test) and skipped after a CU; defrag internal HDD only; run carry file keeps S03/S08/S10 facts across a restart; summary.json gets measurement deltas |

Bugs found and fixed during the night (all have regression tests):
1. 5.1 `ConvertFrom-Json` emits a top-level JSON array as ONE object (research p00 note had it backwards; corrected here).
2. Hex literal `0x80000000` is Int32 -2147483648 in 5.1: HResult "success" test was always false.
3. StrictMode 2.0 throws on reading a missing hashtable key: safe accessors in Rules/Queue.
4. `Get-ChildItem` on HKEY_USERS fails unelevated: names read via `[Microsoft.Win32.Registry]::Users.GetSubKeyNames()`.
5. Write-access mask built from Modify/FullControl contained READ bits: ReadAndExecute counted as writable (Defender folders falsely flagged).
6. Path parser split '...\Start Menu\...\x.lnk' at the space; unknown extensions (GameMon.des) now resolved by growing prefixes.
7. Ntfs 98 at Warning level was silently dropped (research says count levels 2 and 3).
8. Signature scope included .dll/.ps1 (scope says executables): 486 unsigned DLLs of noise; now .exe only.
9. Rules param named `$Matches` collided with the automatic regex variable: renamed.
10. **An existing registry key with NO values makes `Get-ItemProperty` return $null, and `$x.PSObject.Properties.Name` throws under StrictMode for $null or an empty object.** Found live: `HKCU\Software\Policies\Microsoft\Windows\CloudContent` on the G16 broke S03. The same pattern was in 45 places (registry policy keys, JSON `{}`): all now use `Get-AutPropertyNames` (Config.psm1); a regression test fails if the raw pattern comes back.
11. `Get-PhysicalDisk` MediaType/BusType come back as names ("SSD", "NVMe"), not numbers [V G16]: defrag filter now reads the raw CIM values.
12. Review fixes (no test could have caught them): service revert hint said `-StartupType Auto` (Set-Service needs `Automatic`); an adapter already on OpenDNS would be re-set every run; a throw from Set-DnsClientServerAddress skipped the revert; the Dell installer lookup took ANY .exe (could pick the .NET runtime); the driver revert could delete a package that was the same before and after; driver problem code 14 (restart needed) right after an update would have been reverted as a regression; one unreadable volume would have stopped all of S14; a resumed run would have lost what S10 installed before the restart, so the cleanup gate could not see a same-run feature update or CU (now kept in the run carry file).

Machine findings on the G16, REPORTED ONLY, nothing changed (master 5):
- 1,417 disk-153 retries (19 Nov, one 48-min burst) and an Ntfs 55 corruption error on volume H:, plus 141 Ntfs-140 flush failures on a Seagate Expansion (USB) E: - all external USB disks, none attached now. Worth a chkdsk of those drives when connected.
- Battery at 55% of design capacity (46,489 / 84,292 mWh, 74 cycles): "replace" band (> 40% wear).
- hosts file has 58 active lines (default has none): an ad-block list, or something to check.
- VirtualBox network filter (VBoxNetLwf) errors in the System log: VirtualBox may already be installed (relevant to D-07).
- tvnserver (TightVNC) is Automatic but stopped; stale autostart entries whose targets are gone: VOVSOFT Prevent Disk Sleep, Teams, ProtonVPN WireGuard service (v5.1.8 path), GameGuard npggsvc, inbox Location Notifications task.

## P1 Preflight (2026-11-26) - built; unelevated checks pass; elevated acceptance runs pending

Code: `src\src\Modules\Preflight.psm1` (read-only collectors + pure
classifiers), `src\src\Stages\S01.psm1` (gates + events), orchestrator gate
for write stages. Tests: 76 run, 76 passed (G16, unelevated); Test-Parse /
Test-Json PASS.

| Task | Status | Evidence / notes |
|---|---|---|
| P1.1 identity | done | live test: Dell G16 7630, SKU 101, build 26300.9974 26H2; disks keep SerialNumber, AdapterSerialNumber, UniqueId trimmed (G16 NVMe SN has a trailing '.', AdapterSN is padded) |
| P1.2 edition (R4) | done | numeric SKU table; ProductName ignored (G16 reads "Windows 10 Home") |
| P1.3 laptop (R5) | done | corrected set {8,9,10,11,14,30,31,32}; UPS rule |
| P1.4 BitLocker (#17) | done (real WMI read needs elevation) | ConversionStatus != 0 or locked/unknown -> refuse; unreadable -> refuse; external report-only (D-03); Home/Pro message; history in stick state; manage-bde letters cross-check |
| P1.5 pending reboot | done | blocking set + informational PFRO/UpdateExeVolatile (G16 has PFRO with nothing pending) |
| P1.6 power | done | GetSystemPowerStatus primary; laptop not Online -> write stages refused |
| P1.7 free space | done | C: vs 20 GB design margin -> LowSystemSpace flag |
| P1.8 internet | done | HTTP NCSI + content match + dns.msftncsi.com -> Offline flag |
| P1.9 tooling | done | winget resolution order (read-only), WUA COM, SOURCE.json hash check |
| P1.10 clock | done | w32tm parsed from a REAL capture fixture; HTTP Date fallback |
| P1.11 result object | done | Context.Preflight; WriteBlocked / Offline / LowSystemSpace / ClockOffsetSec; Auto + WriteBlocked -> exit 2 |

| Test | Result | Notes |
|---|---|---|
| A1.1 identity matches manual read | **PASS** | 2026-11-26 05:53 G16 elevated (`logs\..._20261126-005356`): "Dell Inc. Dell G16 7630, Windows 11 Home (SKU 101), build 26300.9974 26H2, laptop=True" |
| A1.2 encrypted internal -> exit 2 | logic PASS (stand-in volume); live needs a VM | never encrypt a real machine for this test |
| A1.3 unencrypted passes the gate | **PASS** | same run: C: and D: ConversionStatus 0 "Fully decrypted", ReturnValue 0; manage-bde exit 0, volume lists agree. Settles [U]: Win32_EncryptableVolume works on Windows 11 Home [V 2026-11-26] |
| A1.4 pending reboot -> writes refused | logic PASS; live needs a VM | |
| A1.5 laptop on battery -> writes refused | **PASS** | 2026-11-26 05:55 G16 `-Auto` on battery (`..._20261126-005513`): "AC line Offline", every write stage S04-S11/S14 refused with the reason, read stages ran, exit 2. Control run on AC (`..._20261126-005439`) exit 0 |
| A1.6 no network -> online stages skip | PENDING (operator: network off) | |
| A1.7 .153 read-only over SSH | PENDING | needs the .153 key test from the G16 |

Real elevated `manage-bde -status` output captured (no secrets: status and sizes only) and now used as the test fixture `tests\fixtures\manage-bde_status_G16_2026-11-26.txt`; tests 76/76.

Facts verified 2026-11-26 (G16, read-only probe): unelevated Win32_EncryptableVolume = "Access denied"; `Get-BitLockerVolume` and `manage-bde.exe` exist on Home; w32tm /stripchart works unelevated; NCSI HTTP returns "Microsoft Connect Test".

## P0 task status

| Task | Status | Evidence |
|---|---|---|
| P0.1 tree | done | `src\` per scope 11; `dev\DEV_MODE` created |
| P0.2 git | closed: operator chose no git | docs\DECISIONS.md 2026-11-26 |
| P0.3 launcher | done | `src\Start-AutoUpdate.cmd`; exit code relayed through cmd verified (A0.5 via launcher = 4) |
| P0.4 Config | done | `src\src\Core\Config.psm1`; 7 unit tests |
| P0.5 Guard | done (elevated paths need A0.1-A0.4) | `src\src\Core\Guard.psm1`; 8 unit tests incl. cross-process mutex and abandoned mutex |
| P0.6 Log | done | `src\src\Core\Log.psm1`; FileStream + Flush($true) per line; 4 unit tests incl. partial last line |
| P0.7 Exec | done | `src\src\Core\Exec.psm1`; 13 unit tests incl. argv round-trip through a real process, 20,000-line stdout+stderr, tree kill on timeout (no stray ping.exe afterwards), HRESULT map lookup |
| P0.8 State | done | `src\src\Core\State.psm1`; 6 unit tests incl. corrupt-file rename and key collision |
| P0.9 Report | done (exercised by the first elevated run) | `src\src\Core\Report.psm1` |
| P0.10 orchestrator | done (elevated path needs the operator) | `src\AutoUpdate.ps1`; stage registry S00-S15, audit gating per scope 5 |
| P0.11 Test-Parse | done | PASS on 20 files; proven against a planted file (caught syntax, -AsHashtable, Invoke-Expression, 2>$null, unmarked SilentlyContinue) |
| P0.12 Test-Json | done | PASS |
| P0.13 tests | done | `tests\Run-Tests.ps1`: 47 run, 47 passed after the review fixes (2026-11-26, G16, unelevated) |
| P0.14 Build-Release | done | release to a temp folder: 11 files, dev/tests/build excluded, RELEASE.json hashes all match |

## Acceptance tests

| Test | Result | Date / machine / mode | Notes |
|---|---|---|---|
| A0.1 internal disk, no dev mode -> exit 2 | **PASS** | 2026-11-26 00:26:40 G16, elevated terminal | `logs\DESKTOP-62SE062_20261126-002640`: "refused: not on USB (drive D: is on bus NVMe, not USB)", exit 2, no lock taken |
| A0.2 from a USB stick -> UAC -> exit 5 | dev-mode variant **PASS**; stick variant PENDING | 2026-11-26 00:26:21 G16, elevated terminal, dev mode | `..._20261126-002621`: dev-mode warning, machine key SN-FRD31Z3 (BIOS serial), lock taken/released, exit 5. Started from an already-elevated window, so the UAC/self-elevation path was NOT exercised |
| A0.3 decline UAC -> exit 2, logged | unit-level **PASS** (7 Guard tests, simulated starter); live **NOT TESTABLE on the G16** | 2026-11-26 09:46 G16 (`..._20261126-094617`) | Third attempt: G16 UAC is `ConsentPromptBehaviorAdmin=0` (silent elevation for admins), so no prompt exists to decline; the run went elevated into S03 and the operator stopped it at sfc (read only). Live check moves to the VM (D-07) with default UAC. Earlier: 00:26:33 came from an elevated window; 05:54:13 (`..._20261126-005413`) shows the elevated child ran (seq 2 "elevated process started"), so UAC was approved. A declined run writes only the parent's events and a "refused: elevation declined" line, with no summary.json |
| Self-elevation (parent -> child, shared run ID) | **PASS** | 2026-11-26 05:53:56 G16, non-admin window (`..._20261126-005356`) | seq 1 parent "requesting elevation", seq 2 child "elevated process started" 0.55 s later; one run ID; seq 1-37 continuous. Elevated working directory = C:\WINDOWS\system32 [V], confirming the research (RunAs ignores the working directory); all paths are absolute, so no effect |
| A0.4 two instances -> second exits 2 | unit-level PASS; live PENDING | 2026-11-26 G16 | live test needs a run long enough to overlap (S01+); mutex logic proven cross-process |
| A0.5 corrupt settings.json -> exit 4 | **PASS** | 2026-11-26 G16, unelevated, release copy in %TEMP% | exit 4 direct and via the cmd launcher; clear message; no run folder created |
| A0.6 Test-Parse + Test-Json clean | **PASS** | 2026-11-26 G16 | - |
| A0.7 kill mid-run -> log valid | unit-level PASS; live PENDING | 2026-11-26 G16 | partial-last-line handling proven; live kill needs an elevated run |

## Facts verified this phase

- [V 2026-11-26 G16] Pester 3.4.0 inbox at `C:\Program Files\WindowsPowerShell\Modules\Pester\3.4.0` (was [K]).
- [V 2026-11-26 G16] winget v1.29.380 at the per-user alias `%LOCALAPPDATA%\Microsoft\WindowsApps\winget.exe`.
- [V 2026-11-26 G16] Windows PowerShell 5.1.26100.9818, Desktop edition.
- [V 2026-11-26 G16] Internal disks: SK hynix BC901 1 TB NVMe (IsBoot/IsSystem) and WD_BLACK SN770 2 TB NVMe report BusType NVMe. No USB disk was attached, so the stick BusType [K] is still open.

## Failures carried forward (master 13.6)

1. `Get-ChildItem -LiteralPath <dir> -Recurse -Include *.ps1` ignores -Include in 5.1: Test-Parse first parsed .cmd/.json files as PowerShell. Fixed by filtering on Extension.
2. `$PSScriptRoot` was empty inside a `param()` default value in Build-Release.ps1 under 5.1 (it worked in two other scripts). All four scripts now compute defaults in the body from `$MyInvocation.MyCommand.Path`.
3. Test design: a named mutex is destroyed when its last handle closes, so an "abandoned" mutex can only be observed while another handle is open. A real crash with no other holder simply leaves no mutex (next run owns it normally).

## Line-by-line review (2026-11-26)

Probed on the G16 (read-only, unelevated) before fixing. Tests after the
fixes: 47 run, 47 passed; Test-Parse and Test-Json PASS.

| # | File | Bug | Evidence | Fix | Regression test |
|---|---|---|---|---|---|
| 1 | Exec.psm1 | `ReadToEndAsync` waits for every process holding the pipe: a tool that leaves a background child blocked the tool past its timeout, possibly forever | probe: child exited at 48 ms, stdout finished at 8154 ms | chunked async reads polled in-thread; `DrainTimeoutSec` (30 s) after the tool exits; partial output kept; `StreamsIncomplete` flag; hard stop if a tree kill fails | R1 (x2) |
| 2 | Guard.psm1 | declined UAC would exit 4, not 2: Start-Process drops the Win32Exception (no InnerException) | probe: `InvalidOperationException`, inner `<none>` | also match the system's own 1223 message text | R2 (logic); live check is A0.3 |
| 3 | Log.psm1 | absent text fields logged as `""` not `null` (`[string]` params turn $null into "") | probe: `{"target":""}` | untyped params + ConvertTo-AutText | R3 |
| 4 | Exec.psm1 | exit-code map with a negative key (`-1978335189`) threw on `[uint32]` cast | code reading | ConvertTo-AutUInt32Code accepts signed, unsigned and 5.1 hex literals | R4 |
| 5 | Guard.psm1 / AutoUpdate.ps1 | an empty elevated ExitCode would be relayed as 0 (success) via `[int]$null` | code reading (probe: non-elevated ExitCode reads fine) | empty code -> Outcome Failed -> exit 4 | - (live in A0.2) |
| 6 | S00.psm1 | dev mode from a path without a drive letter crashed in Get-Volume | code reading | skip the free-space check; refuse in Auto | - |
| 7 | State.psm1 | trailing dots in a key (Windows drops them from folder names) | code reading | TrimEnd('.') | R5 |
| 8 | State.psm1 | crash between delete-old and move-new lost the state file (Move-Item cannot overwrite) | probe: "Cannot create a file when that file already exists" | Read recovers a lone `.tmp` | R6 |
| 9 | State.psm1 | identity.json without manufacturer/model threw under StrictMode | code reading | defensive property reads | R7 |
| 10 | State.psm1 | two corrupt renames in one second collided | code reading | ms + short GUID suffix | R8 |

Checked and NOT a bug: `[string]` of Get-Disk BusType is the name
(`NVMe`/`USB`), so the USB comparison is correct (probe).

Incident during the review: a regression test that called
`Invoke-AutSelfElevate` ran once before it was removed (an Edit did not
apply), which raised a real UAC prompt on the operator's screen. Its target
script did not exist, so nothing could run elevated; no elevated process
remained afterwards. No test calls that function now (grep: 0 hits).
[Update 2026-11-26 morning] Guard tests call it again, but ONLY with
`-Starter` (a simulated start; no process is created).

Design point for the operator (not changed, no scope creep): `-Auto` in the
alpha has no write stages built, so an Auto run ends with exit 0
"completed" while doing nothing beyond S00/S15.

## Flag for the operator (master 5)

- The G16 reports build **26300.9974, DisplayVersion 26H2**, EditionID Core
  (Home). The plan and research assume Win11 24H2/25H2 (26100/26200). This
  does not change P0, but P1 identity, P13 privacy and P14 update tests on
  the G16 run on a newer build than the fleet.
- The G16 has UAC `ConsentPromptBehaviorAdmin=0`: any program running as
  TJC gets admin rights with no prompt. The tool now reports this; changing
  it (default is 5) is the operator's call, not the tool's.

## Next

1. Operator: `docs\MORNING_TESTS_2026-11-26.md` sections 0-3 (decisions,
   A0.3, the first full elevated audit run, real winget/Winbindex/DISM
   captures). Claude reads the logs and fixes what they show.
2. D-07 test VM, then the write acceptance tests in section 4 of that file.
3. P17 integration and release.
