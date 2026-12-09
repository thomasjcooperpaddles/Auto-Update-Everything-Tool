# Monitor brief: night of 2026-12-06 (ONE VM)

For the Sonnet monitor started at the operator's go. Read this first, then
docs\TEST_ROUNDS_2026-12-06.md and the top of docs\PROGRESS.md.

## Setup (started by the main session; do not start or restart it)

- ONE test VM: AUT-Win11-Test, 16 GB, a linked clone of AUT-Win11-Home/clean.
  The operator: "only one single vm at a time". There is no AUT-Win11-Test2.
- ONE plan loop: src\dev\vm\Invoke-AutPlanLoop.ps1 -Vm AUT-Win11-Test.
  - Plan: D:\VMs\results\AUT-Win11-Test\test-plan.json. Log: night-queue.log in the same folder.
  - Next rounds: r21-running-apps (a21,ca) = the first real winget upgrade test of the 149 older apps, then r7, r23, r5, r22, r9, r10, r11, r12.
- ONE watcher: src\dev\vm\live\Watch-AutVmLive.ps1 -Vm AUT-Win11-Test.
  - Waits: Wait-AutLiveAlert.ps1. Small guest probes: Send-AutLiveCmd.ps1.
  - Findings go to D:\VMs\results\AUT-Win11-Test\live\findings.md.

## Host disk guard (new; the 04:46 fault)

The plan loop (before each step) and the watcher (every poll) call
Stop-AutOnHostDiskError. On any stornvme 11/129, disk 51/153 or Ntfs 50/140
event in the host's System log, they power the VM off and set STOP-QUEUE.

- If you see "HOST DISK ERROR" in night-queue.log or live.log, STOP:
  - do not restart anything;
  - do not write to D:;
  - hand back at once with the events.
- Never add parallel heavy I/O on D: (no second VM, no big copies, no full-disk scans).

## Job

1. Watch the run. A hang, freeze or stuck state is a failure point: diagnose it (FACT/GUESS) and fix the code.
   - Change rules: minimal; comment `# [Fix 2026-12-06 night, <cycle>]`; add a test; ASCII; PS 5.1 StrictMode.
   - Write the change in findings.md before editing.
   - The full bug check must PASS before the next cycle copies src\ (from src\: build\Test-Parse, Test-Json, Test-Static, Test-Smoke, tests\Run-Tests.ps1; now 354/354).
2. After every cycle, add a CYCLE SUMMARY to findings.md:
   - one row per fault in broken.json: expected, what the tool did, PASS/GAP/BUG;
   - the S04 restore-point waits and attempts;
   - for apps rounds, a winget table: app, before, after, expected latest (apps-plan.json), result.
3. Expected GAPs (no rule yet) are PROPOSALS for the operator, not fixes: WU policies (r7), disabled services / page file (r9), UAC / SmartScreen (r10).
4. Hand back after about 5 h, when your context gets long, or when the loop ends. Report:
   - the cycles and their results;
   - every code change and its bug-check result;
   - open problems;
   - your live.log line.

## Hard limits

- Never start, change or snapshot AUT-Win11-Home. Never touch the VM "TechStream 12.20.024".
- Never start a second VM.
- Power off AUT-Win11-Test only if it has been frozen for more than 45 minutes, and only after recording the evidence.
- Never print values from accounts.json. No downloads or installs on the host.
- Never create or delete STOP-QUEUE. The disk guard and the operator own it.
- Keep the operator's decisions (docs\DECISIONS.md):
  - a verified restore point before any change;
  - time first, then DNS;
  - DNS default 8.8.8.8;
  - time servers by IP;
  - no .NET DNS lookups;
  - storage is report only.
  - Never remove a safety check to make a test pass.
