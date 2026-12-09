# Morning test plan - 2026-11-26

Built overnight with you away. All stages S00-S15 now exist in code. Nothing
was written to this machine, nothing was downloaded or installed, and nothing
ran elevated. Every write function was tested only for its Audit-mode refusal
(`WRITE-BLOCKED`), never for real.

State at hand-over:
- Test-Parse PASS (72 files). Test-Json PASS (14 files).
- Unit suite: **224 run, 224 passed**, unelevated, on the G16.

Run the tests in the order below. Each block says where to run it, and
whether it needs your OK first because it downloads something or changes
anything.

---

## 0. Decisions only you can make (they change what the tool does)

| ID | Question | Built default (what happens if you say nothing) |
|---|---|---|
| D-02 | OpenDNS on **laptops**? | Report only. Desktops get OpenDNS when every DNS server is public. To allow laptops, set `"D-02": "opendns_on_laptops"` in `src\config\decisions.json`. |
| D-04 | Location services | Location OFF, the roadmap default. Desktops: `DisableLocation=1`. Laptops: `LetAppsAccessLocation=2` only, keeping the service so auto time zone and Find My Device keep working (VM test). To leave location alone, set `"D-04": "location_unchanged"`. |
| pins | `unknown_location_policy` in `src\config\pins.json` | `skip`: an app whose install folder is unknown is not upgraded, because the tool can't confirm it is closed. `upgrade` would upgrade it anyway. |
| D-07 | Test VM for every write stage | None yet. The write tests in section 4 cannot run safely without one. |
| downloads | Tools the stick carries (each needs your approval) | DCU 5.7.2 plus .NET Desktop Runtime 10.0.8+ (Dell), HPIA 5.3.7 (HP), Thin Installer (Lenovo), Patch My PC portable (D-06), cdb (Debugging Tools), sigcheck. Until carried, each one is skipped and logged. |

---

## 1. Unit suite again (read only, unelevated, about 2 minutes)

Proves the code still passes in your session.

Machine: DESKTOP-62SE062 (G16) | Role: dev laptop | CPU: i9-13900HX | User: TJC | Shell: Windows PowerShell 5.1 (normal, NOT elevated)
```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\src\tests\Run-Tests.ps1
```
Expected: `Tests: 224 run, 224 passed, 0 failed` and exit 0.

## 2. A0.3: decline the UAC prompt (read only)

**Result 2026-11-26 09:46: not testable on the G16.** UAC here is set to
`ConsentPromptBehaviorAdmin = 0` (elevate administrators without prompting),
so no prompt appeared and the launcher went straight into an elevated audit
run (stopped by the operator in S03 at sfc; read only, nothing changed).

Fix (same day):
- The decline path is now unit-tested without UAC: `Invoke-AutSelfElevate`
  takes a test-only `-Starter`, and the exit mapping is `Get-AutElevationExit`
  (Declined 2, Failed 4, child code otherwise). 7 new Guard tests; suite 231/231.
- The launcher now logs the UAC policy before elevating. On a silent-elevation
  machine it is a `found` event: "WARNING: UAC elevates administrators without
  prompting ... no prompt will appear (report only)".
- The live decline test still needs a machine with default UAC (5): the VM (D-07).

Original instructions (for a default-UAC machine): click **No** on the prompt.

Machine: DESKTOP-62SE062 (G16) | Role: dev laptop | CPU: i9-13900HX | User: TJC | Shell: Windows PowerShell 5.1 (normal, NOT elevated)
```powershell
D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\src\Start-AutoUpdate.cmd -Audit -DevMode; "exit=$LASTEXITCODE"
```
Expected: `exit=2`. The newest `src\logs\DESKTOP-62SE062_*` folder holds only the parent's events, ending with "refused: elevation declined", and has no summary.json.

## 3. Full elevated AUDIT run (read only; needs your OK for two network reads)

**Result 2026-11-26: PASS after fixes.** Three runs (09:52, 10:24, 10:41), exit 5
each. Run 1 lost the scheduled-task scan to one task's stray quote; runs 2-3
fixed that and five signature misreadings, and run 3 has no `error` events,
no failed checks and no failed stages. Details and the fix table:
`docs\PROGRESS.md`, "Elevated audit passes". Note: the elevated window waits
for Enter at the end (by design); the logs are complete before that.

This is the first run to reach S01-S03 elevated. It covers:
- DISM CheckHealth/ScanHealth (read only; can take 10-20 minutes).
- `sfc /verifyonly`.
- Reliability counters (need admin).
- Firewall port filters (need admin).
- Defender exclusions.
- Persistence/tamper audits.
- The new P13 privacy plan: 44 settings read back and reported.
- The OEM router and the cleanup gate inputs: these are NOT run in audit; they are listed in section 4.

Network reads that need your OK:
- (a) `winget upgrade` in S03. winget can refresh its source index, which is a download.
- (b) A Winbindex lookup. It only happens if a file under `C:\Windows` turns out to be unsigned (none expected).

Approve the UAC prompt this time.

Machine: DESKTOP-62SE062 (G16) | Role: dev laptop | CPU: i9-13900HX | User: TJC | Shell: Windows PowerShell 5.1 (normal; approve UAC)
```powershell
D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\src\Start-AutoUpdate.cmd -Audit -DevMode; "exit=$LASTEXITCODE"
```
Expected: `exit=5` (audit complete). Then tell me it finished. I will read:
- `events.jsonl`: no `error` kind events from our own code.
- The S03 Privacy events: 44 rows, with Home-edition statuses.
- The Fix Plan.
- `summary.json`.

These close A1.x elevated items and A8/A9 acceptance on a real machine.

## 3b. Real `winget upgrade` capture (needs your OK: may download the source index)

The table parser was tested on the documented layout only. This gives it a real fixture.

Machine: DESKTOP-62SE062 (G16) | Role: dev laptop | CPU: i9-13900HX | User: TJC | Shell: Windows PowerShell 5.1 (normal)
```powershell
winget upgrade --include-unknown --accept-source-agreements --disable-interactivity | Out-File -Encoding utf8 D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\src\tests\fixtures\winget_upgrade_G16.txt
```

## 3c. Winbindex live fetch (needs your OK: one small download from winbindex.m417z.com)

Proves the fetch, the gzip decode and the hash match against the live index. It writes only `src\state\winbindex\winver.exe.json.gz`.

Machine: DESKTOP-62SE062 (G16) | Role: dev laptop | CPU: i9-13900HX | User: TJC | Shell: Windows PowerShell 5.1 (normal)
```powershell
Import-Module D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\src\src\Modules\Winbindex.psm1 -Force; Test-AutWinbindexFile -Path C:\Windows\System32\winver.exe -CacheDir D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\src\state\winbindex
```
Expected: `Result = match` with a build list. `no match` on 26300 is possible, because the index lags Insider builds; I'll record it either way.

## 3d. Read-only probes for P16 (elevated; nothing changes)

These confirm the three parsers built last night against your machine's real output.

Machine: DESKTOP-62SE062 (G16) | Role: dev laptop | CPU: i9-13900HX | User: TJC | Shell: Windows PowerShell 5.1 (ELEVATED)
```powershell
$o='D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\src\tests\fixtures'; Dism.exe /Online /Get-OSUninstallWindow | Out-File -Encoding utf8 "$o\dism_uninstallwindow_G16.txt"; "dism exit=$LASTEXITCODE"; Dism.exe /Online /Cleanup-Image /AnalyzeComponentStore | Out-File -Encoding utf8 "$o\dism_analyze_G16.txt"; "analyze exit=$LASTEXITCODE"; Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches' | Select-Object -ExpandProperty PSChildName | Out-File -Encoding utf8 "$o\volumecaches_G16.txt"
```
Notes:
- `/AnalyzeComponentStore` is read only, but takes a few minutes.
- If you can, plug in the Seagate and the other USB disks first, then also run the next block. It proves the defrag filter skips them; the research says their MediaType reads Unspecified.

Machine: DESKTOP-62SE062 (G16) | Role: dev laptop | CPU: i9-13900HX | User: TJC | Shell: Windows PowerShell 5.1 (normal)
```powershell
Import-Module D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\src\src\Modules\Cleanup.psm1 -Force -DisableNameChecking; Get-AutDefragInputs | ForEach-Object { $e = Test-AutDefragEligible -Row $_; '{0}: media={1} bus={2} spindle={3} fs={4} -> {5} ({6})' -f $_.DriveLetter,$_.MediaType,$_.BusType,$_.SpindleSpeed,$_.FileSystem,$e.Eligible,$e.Reason }
```
Expected: every drive is `False`. C: and D: are NVMe SSDs; the USB disks are on bus 7.

---

## 4. Write tests: need the VM (D-07). Not runnable on a real machine yet

[2026-11-27] D-07 is done: VM AUT-Win11-Home (VirtualBox 7.0.2, snapshot `clean`). The write runs below are driven by `src\dev\vm\Invoke-AutVmCycle.ps1`; results, findings and fixes are in docs\PROGRESS.md, section "VM test cycles + self-review 2026-11-27". Status there wins over this list.

Each test below is an acceptance test from the roadmap. The code is built for all of them.

| Test | Stage | What to check |
|---|---|---|
| A2.x | S04 | A restore point is created and verified. The snapshot manifest hashes match. The privacy registry keys planned in S03 are exported as `reg_N.reg`. |
| A3.x | S10 | A winget upgrade is verified by re-reading the version. A running app is deferred and never force-closed. |
| A5.x | S11 | Firewall reconcile cases A-D are applied, with a per-rule revert. |
| A6.x | S15 / resume | Resume after a real restart. The resume task is removed on completion and kept when the operator refuses. |
| A10.x | S06 | Overlay/plan, WSearch stop/restore and temp cleanup. The S15 restore puts everything back. |
| A11.x | S05/S07 | Norton removal order, then Defender takes over. Needs a VM with Norton. |
| A12.x | S08 | Fix -> verify -> revert. The kill switch trips after 2 failures. Driver Store dry-run count, then delete. |
| A13.1 | S09 privacy | Each setting is read back. The before-values are in the event "revert" field. A re-run is a no-op. Clipboard history and Start search still work on Home and Pro (ActivityFeed, BingSearchEnabled). |
| A13.2 | S09 DNS | A desktop VM with public DNS gets OpenDNS and verifies. A Pi-hole or router DNS is left alone. A verification failure reverts from `dns_before.json`. |
| A13.3 | S09 DRIFT | Set a value back by hand. The next run logs `DRIFT: ... re-applied`. |
| A15.1 | S10 OEM | On a Dell business machine (Precision/.153): DCU scan -> apply -> re-scan clean. A15.4: no BIOS/firmware selected (grep the logs). |
| A15.7 | S10 | A driver update that leaves a device with a problem code is reverted by delete-driver /uninstall + scan-devices. Code 14 is ignored. |
| A16.1 | S12/S13 | Put a NEW error in the VM during a run. The gate blocks deep cleanup, and the reason is logged. |
| A16.2 | S13 | Feature update in the same run: Windows.old is kept. |
| A16.3 | S14 | Healthy VM: cleanmgr runs, StateFlags4217 is removed afterwards, bytes freed are logged. A CU run skips component cleanup. |
| A16.4 | S14 | An external USB HDD is never defragged. |
| P17.3 | all | Drills: power loss mid-stage, stick pulled mid-run, internet drop mid-update. |

---

## 5. Things to know before the first write run (found while building)

1. **HKCU when elevated.** S09 writes the user-scope privacy settings to the HKCU of the elevated process. That is your own account when you elevate yourself. On a machine where a standard user elevates with a different admin's credentials, those settings land on the admin's profile instead. Report-only for now; this needs a decision before customer machines.
2. **Cleanup gate may be strict.** S12 treats any provider/event-id pair that first appears during the run as NEW, and NEW blocks deep cleanup. Updates often log fresh Service Control Manager or WindowsUpdateClient errors. The VM run (A16.1/A16.3) will show whether this blocks too often. If it does, an ignore list for known update-time events is the fix. It is not built (no scope creep).
3. **Recall policy** needs a restart to take effect. S09 logs that and does NOT stop the run for it. The next restart (usually one the updates need) applies it.
4. **OpenDNS replacing Cloudflare/Google/Quad9** drops encrypted DNS (DoH). S09 says so in the event when it happens.
5. **Dell DCU on the G16** (consumer model): expected exit 7 "model not supported". The tool then falls back to Windows Update drivers. A15.2 records the real result.
