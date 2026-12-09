# 02 - Roadmap

AutoUpdate Tool | Version 1.1 | 2026-11-25

> **v1.1 (2026-11-25, research pass):** every phase was researched before the
> build (`docs\RESEARCH_2026-11-25.md`, notes in `docs\research_2026-11-25\`).
> Corrections are applied inline and marked **[R 2026-11-25]**; the scope-chart
> stage specs carry the detail. Each phase's still-unverified items and their
> exact on-machine tests are in that phase's section of the research report;
> task step 2 (VERIFY) of the build loop works from that list. v1.0 is in
> `_superseded\`.
>
> **Build status 2026-12-01:** P0-P16 built (all stages S00-S15), unit suite
> 331/331. Write acceptance tests run in the test VM (D-07, `src\dev\vm\`).
> Evidence and bug list: `docs\PROGRESS.md` (top = current state).
> Built deviations from the text below, both from the research: D-04 default
> location OFF is applied per chassis (desktop `DisableLocation=1`, laptop
> `LetAppsAccessLocation=2` only); the P15.7 device re-check ignores problem
> code 14 (restart needed).

Build order follows the operator's priority (winget first) while keeping every
safety dependency in front of the first write: a restore point must exist
before winget changes anything, so P1 and P2 come before P3.

Every phase follows the loop in `03_BUILD_PROCESS.md`. Every phase ends with
its acceptance tests passing and an operator sign-off.
Labels [V] [D] [K] [U] [OP] are defined in `01_SCOPE_CHART.md`.

## Phase overview

| Phase | Title | Features | Stages | Depends on | Writes to machine? |
|---|---|---|---|---|---|
| P0 | Foundation | #29 #37, R1 R3 R6 | S00, S15 (skeleton) | - | no |
| P1 | Preflight | #17, R4 R5 | S01 | P0 | no |
| P2 | Snapshot + restore point | #28 #1 | S04 | P1 | **yes** (restore point, exports) |
| P3 | winget module | #1 #2 #3 | S10 (part) | P2 | **yes** |
| P4 | Patch My PC + Store apps | #4 #5 | S10 (part) | P3 | **yes** |
| P5 | Firewall reconcile | #7 | S11 | P3 | **yes** |
| P6 | Resume, decision queue, finalize | #30, R2 | S00, S15 | P0 | yes (logon task) |
| P7 | Health gate | #23 #24 #25 | S02 | P1 | no |
| P8 | Diagnose core + rule engine + BSOD | #18 #27 | S03 | P7 | no |
| P9 | Integrity and security audits | #8 #9 #11 #13 #14 | S03 | P8 | no |
| P10 | Basic performance | - (D-01) | S06 | P2 P6 | **yes** |
| P11 | Norton removal + Defender | #35 #15 | S05 S07 | P6 P8 | **yes** |
| P12 | Advanced repair | #19 #20 #21 #27 | S08 | P8 P9 | **yes** |
| P13 | Configure: privacy + DNS | #36 #21 | S09 | P2 | **yes** |
| P14 | Windows Update module | - | S10 (part) | P2 P6 | **yes** |
| P15 | OEM drivers | - | S10 (part) | P14 | **yes** |
| P16 | Verify, cleanup gate, deep cleanup | - | S12 S13 S14 | all above | **yes** |
| P17 | Integration and release | all | all | all | yes |

Milestones:
- **M1 "Safe winget"** = P0-P3: a USB stick that safely refuses, snapshots, and updates apps.
- **M2 "Apps complete"** = P4-P6: all app sources, firewall reconcile, resume.
- **M3 "Sees everything"** = P7-P9: full read-only audit of a machine.
- **M4 "Fixes things"** = P10-P13.
- **M5 "Updates everything"** = P14-P15.
- **M6 "Release 1.0"** = P16-P17.

---

## P0 - Foundation

**Goal:** a skeleton that starts only from a USB stick, elevates, logs every
event to JSON, and exits cleanly with documented codes. It makes no changes
to the machine.

Tasks:
- P0.1 Create the project tree in `D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\src\` (dev copy) exactly as in scope section 11, plus `dev\`, `tests\`, `build\`, `docs\`.
- P0.2 Propose `git init` in the project folder. It is local only, nothing is pushed, and it is created ONLY on operator approval. Commits happen at phase ends, on approval.
- P0.3 `Start-AutoUpdate.cmd`: locate `AutoUpdate.ps1` beside itself (`%~dp0`; never pass `"%~dp0"` alone, its trailing backslash escapes the quote); start powershell.exe by FULL path with `-NoProfile -ExecutionPolicy Bypass -File` (`-File` passes `exit N` through; `-Command` collapses to 0/1); pass arguments through (`-Audit` default, `-Auto`, `-DevMode`); end with `exit /b %ERRORLEVEL%` [R 2026-11-25]. Self-elevation is done in PowerShell (P0.5), not in cmd.
- P0.4 `src\Core\Config.psm1`: load and validate `config\settings.json` (schema version, thresholds: event window days, free-space minimums, timeouts per tool, kill-switch count). Invalid config -> exit 4.
- P0.5 `src\Core\Guard.psm1`:
  - `Test-Elevated`; `Invoke-SelfElevate` (Start-Process powershell -Verb RunAs -Wait -PassThru; arguments as ONE pre-quoted string, since 5.1 joins arrays without quoting; elevated process starts in System32, so all paths absolute via `$PSScriptRoot`; declined UAC = Win32 error 1223, log the exception type once in A0.3) [R 2026-11-25].
  - `Test-RunningFromUsb`: path -> drive letter -> `Get-Partition` -> `Get-Disk` -> `BusType -eq 'USB'` (7) AND not `IsBoot`/`IsSystem` [R 2026-11-25; stick value still to verify on G16].
  - Dev mode: BOTH `dev\DEV_MODE` file exists AND `-DevMode` given; logs a warning event on every run.
  - Single instance: `Global\AutoUpdateTool` mutex + lock file.
- P0.6 `src\Core\Log.psm1`: `Write-AutEvent` with the schema from scope 10.2; append-only `events.jsonl` UTF-8 no BOM; monotonic `seq`. Each line written through a `FileStream` with `Flush($true)` (AppendAllText only reaches the OS cache, not the stick) [R 2026-11-25]. `ConvertTo-Json` always with `-Depth` and `-Compress`; dates pre-formatted as ISO strings and enums as names (5.1 defaults: depth 2 truncation, `\/Date()\/`, enum ints). `Start-AutLog` / `Stop-AutLog` wrap `Start-Transcript` (pre-create the file with a BOM: 5.1 appends ASCII otherwise).
- P0.7 `src\Core\Exec.psm1`: `Invoke-AutTool` runs an external exe from an argument array that the function quotes itself into ONE string by the Windows argv rules (`ProcessStartInfo.ArgumentList` does not exist on .NET Framework / PS 5.1) [R 2026-11-25]; captures stdout+stderr separately in full with at least one stream read asynchronously (deadlock), and calls `WaitForExit()` again after a timed wait succeeds (else the output tail is lost); timeout kills the whole tree via `taskkill /T /F` or a job object (`Kill($true)` is not in 5.1); exit codes normalised from signed 32-bit (winget HRESULTs come back negative) before the per-tool map (master 9.6); raw output to `artifacts\`.
- P0.8 `src\Core\State.psm1`: machine key = BIOS serial, rejected if a known placeholder ("To be filled by O.E.M.", "Default string", "System Serial Number", blank, all zeros); fallback SMBIOS UUID (same reject list; cloned VMs share UUIDs); third fallback that writes nothing to the machine; duplicate-key detection [R 2026-11-25]. `state\machines\<key>\` files created on demand; JSON read/write with validation (`ConvertFrom-Json` returns nothing on an empty file, keeps the last duplicate key, rejects comments: check all three); corrupt file -> renamed `.corrupt-<ts>` and a new one started (never silently discarded).
- P0.9 `src\Core\Report.psm1`: `summary.json` writer + console summary (counts per kind, per stage).
- P0.10 `AutoUpdate.ps1` orchestrator: stage registry (S00-S15), each stage module exports `Invoke-Stage -Context`; `-Audit` vs `-Auto` gating per stage (scope section 5); exit codes (scope 10.4).
- P0.11 `build\Test-Parse.ps1`: parse every .ps1/.psm1 with `[System.Management.Automation.Language.Parser]::ParseFile`; list every error with file:line; non-zero exit on any error. ParseFile does NOT catch PS7-only parameters (e.g. `-AsHashtable` parses fine in 5.1), so also scan the AST for a banned-parameter/operator list [R 2026-11-25].
- P0.12 `build\Test-Json.ps1`: parse every config/rule JSON with `ConvertFrom-Json`; fail on any error.
- P0.13 `tests\` harness: Pester 3.4.0 is inbox on Win10 [D] and on the G16, Win11 26300 [V 2026-11-26]. Built as a custom assert harness (`tests\Assert.psm1`). Pester 3.4 and 5 assertion syntax are incompatible, so the recommendation is a minimal custom assert harness, or the 3.4 subset only [R 2026-11-25]. Pester 5 from the Gallery is a third-party install: only on operator approval (master 6.8).
- P0.14 `build\Build-Release.ps1`: copies to a target stick path, excluding `dev\ tests\ build\ docs\`; writes `RELEASE.json` (version, date, file list with SHA-256, for the operator's own audit trail; it is not a runtime self-check, because #33 = N).

Acceptance tests:
- A0.1 Run from the internal disk without dev mode -> exit 2, event "refused: not on USB".
- A0.2 Run from a USB stick -> UAC prompt -> elevated -> run folder created -> `events.jsonl` has S00 events -> exit 5 (audit).
- A0.3 Decline UAC -> exit 2, logged.
- A0.4 Start two instances -> the second exits 2 "already running".
- A0.5 Corrupt `settings.json` -> exit 4 with a clear message.
- A0.6 `Test-Parse.ps1` and `Test-Json.ps1` pass on the whole tree.
- A0.7 Kill the process mid-run -> `events.jsonl` is still valid JSON on every complete line.

Test machines: G16 (local) with a real USB stick.
Unverified to settle: [K] BusType of the operator's sticks; [K] inbox Pester version.

## P1 - Preflight (S01)

**Goal:** know exactly what machine this is and refuse when it is unsafe. Read-only.

Tasks:
- P1.1 Identity block (scope S01 table): maker, model, BIOS serial/version/date, OS caption/version/build/UBR, `EditionID`, install date, chassis type, battery present, CPU, RAM, GPU(s), internal disks by SERIAL (master 8.5).
- P1.2 Edition classification (R4): Home / Pro / Enterprise / Education. Drives the privacy floor and the BitLocker message wording.
- P1.3 Laptop classification (R5): ChassisTypes in the portable set {8,9,10,11,14,30,31,32} OR a battery present that is not a UPS. CORRECTED [R 2026-11-25]: v1.0 included 12 (Docking Station), 18 (Expansion Chassis), 21 (Peripheral Chassis), from a legacy MDT list.
- P1.4 **BitLocker / Device Encryption check (#17)**:
  - Primary: WMI `Win32_EncryptableVolume`: `GetConversionStatus` and `GetProtectionStatus` per volume [K: verify on Home G16 and Pro .209/.153].
  - Cross-check: `manage-bde -status` parsed for the volume list only (locale-dependent text).
  - Rule: any internal fixed volume not "fully decrypted" -> exit 2. External volumes are reported but don't block. [OP: "refuse to run if bitlocker is enabled"; whether an encrypted EXTERNAL drive also blocks is open D-03, default: does not block]
  - Message text per scope 7.3.
- P1.5 Pending reboot detection [K: keys list in scope S01; verify].
- P1.6 Power check (laptop on AC).
- P1.7 Free-space check (C: and the stick).
- P1.8 Internet check: plain HTTP GET `http://www.msftconnecttest.com/connecttest.txt` (body `Microsoft Connect Test`) + DNS resolve of `dns.msftncsi.com`; record latency [R 2026-11-25].
- P1.9 Tooling inventory: winget path + version: prefer the per-user alias `%LOCALAPPDATA%\Microsoft\WindowsApps\winget.exe` [V 2026-11-25 G16]; the `Get-AppxPackage` InstallLocation route is an unsupported community workaround [R 2026-11-25]. Elevation by a DIFFERENT admin account has its own profile and may have no alias at all: report it. WUA COM; bundled tools present and SHA-256 matches `tools\*\SOURCE.json`.
- P1.10 Clock offset check (`w32tm /stripchart /computer:time.windows.com /samples:3 /dataonly`) [K].
- P1.11 Preflight result object handed to later stages; refusal reasons logged as `kind=skipped` with reason.

Acceptance tests:
- A1.1 Identity block on G16 matches a manual read (model "Dell G16 7630").
- A1.2 Encrypted internal volume -> exit 2 with the correct volume list (test on a VM or a test volume, never by encrypting a real machine for the test).
- A1.3 Unencrypted -> passes the BitLocker gate.
- A1.4 Pending reboot simulated (VM) -> write stages refused, audit continues.
- A1.5 Laptop on battery -> write stages refused.
- A1.6 No network -> online stages flagged skip.
- A1.7 Run on .153 (Win10 Pro, dev mode copy, over SSH, read-only) -> identity correct, no errors.

## P2 - Snapshot and restore point (S04)

**Goal:** nothing changes on a machine until a verified restore point and full before-state exist.

Tasks:
- P2.1 System Protection: detect per volume [K: `Get-ComputerRestorePoint` errors when disabled; the registry/WMI `SystemRestore` class is the better test, verify]; enable on C: if off; log the change.
- P2.2 Frequency override: read `SystemRestorePointCreationFrequency` (exists? value?), set 0, record in run state for S15 [D].
- P2.3 `Checkpoint-Computer` with description `AutoUpdateTool <runId>`; type MODIFY_SETTINGS.
- P2.4 Verify the restore point (scope S04 step 4); failure -> exit 3 before any other write.
- P2.5 `winget export` (#1) with `--include-versions --accept-source-agreements` [D]. File parsed back (master 9.12).
- P2.6 Driver export: `pnputil /export-driver * <run>\snapshot\drivers` [K: verify syntax on Win10 19045 + Win11]; size recorded; stick free space re-checked first.
- P2.7 Firewall export: `netsh advfirewall export` [K].
- P2.8 DNS per adapter (`Get-DnsClientServerAddress` + whether it came from DHCP or static via `Get-NetIPInterface`/registry `NameServer` vs `DhcpNameServer`) [K].
- P2.9 Power scheme, WSearch state, service start types for every service any planned rule touches.
- P2.10 `reg export` for every registry key in the Fix Plan + privacy.json + cleanmgr VolumeCaches.
- P2.11 Snapshot manifest `snapshot\manifest.json`: every file with size + SHA-256; each verified readable.
- P2.12 Undo helpers: `Restore-AutSnapshot -Item <name>` for DNS, power, services, registry keys, firewall (used by guardrail 5 and by the operator manually).

Acceptance tests:
- A2.1 On a VM with System Protection OFF -> enabled, restore point created, verified.
- A2.2 Two runs within 24 h -> both create restore points (frequency override works); the value is restored afterwards.
- A2.3 Restore point creation blocked (VM: protection disabled by policy) -> exit 3, no other write happened (diff the snapshot before/after).
- A2.4 `apps_before.json` parses and lists the same packages as `winget list` from known sources.
- A2.5 `Restore-AutSnapshot -Item dns` restores a changed DNS setting exactly.

## P3 - winget module (FIRST UPDATE SOURCE)

**Goal:** silent, logged, per-package upgrades of installed apps only, honouring pins and never killing running apps.

Tasks:
- P3.1 **Spike: inventory interface.** Decide between:
  (a) the Microsoft.WinGet.Client PowerShell module, carried on the stick and imported by path (Gallery lists minimum PowerShell 5.1 and a net48 build [D]; real 5.1 behaviour [U]); objects give Id, InstalledVersion, IsUpdateAvailable [K].
  (b) parsing `winget upgrade` table output (fragile: column truncation with "…", localisation).
  Acceptance for (a): on G16 + .153 under Windows PowerShell 5.1, `Get-WinGetPackage` returns the same set as `winget list`. If (a) fails -> (b) with header-position parsing, and tests over captured outputs.
- P3.2 Elevation context: confirm the elevated session sees the same per-user packages as the interactive user when the operator account is itself an admin [K]. Record the limitation if elevation uses a different account (per-user apps of the standard user are invisible) [K].
- P3.3 `winget source update`; log the result.
- P3.4 Build the upgrade list: Id, name, installed version, available version, source, scope (user/machine) [K].
- P3.5 Pins (#2): `config\pins.json` = list of {id, reason, until (optional date)}. Matching IDs are skipped (`kind=skipped`, reason "pinned"). Uses the tool's own list, not `winget pin`, so the stick carries the policy across machines [design]. Expired pins are ignored with a log line.
- P3.6 Unknown-version packages: skipped by winget [D: WAU behaviour]; recorded as candidates for P4 (Patch My PC).
- P3.7 Running-app detection (#3): for each package, get its install location (uninstall registry InstallLocation, often empty / DisplayIcon / winget `show`, only if the manifest has it; the module has no location property) [R 2026-11-25]; running processes whose `Path` is under that location -> "running". Running -> deferred list. ESSENTIAL [R 2026-11-25]: winget never closes apps, but Inno installers built with close-applications close them even when silent, and a Nov 2025 case left VS Code uninstalled after an update ran while it was open. Unknown location -> treat as "possibly running" and defer.
- P3.8 Upgrade each package: `winget upgrade --id <Id> --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity --no-progress` [D: all flags in the July 2026 docs; `--no-progress` new in 1.29]. NEVER `--force` (it overrides blocking pins). Per-package timeout (default 20 min). Capture exit code + output. Note: plain `winget pin` entries on a machine do NOT stop an upgrade by `--id`; only the tool's pins.json does [R 2026-11-25].
- P3.9 Exit code mapping: winget return codes from Microsoft's Return codes file [D: 0x8A15002B = no applicable update = -1978335189 as $LASTEXITCODE]. CORRECTED [R 2026-11-25, from winget source]: installer codes are NOT passed through. MSI 3010 -> winget exit 0 with an internal reboot flag only; 1641 -> 0x8A15010B on the failure path; other unmapped installer codes -> generic winget failures (e.g. 0x8A150049 MSI, 0x8A150006 exe), real code only in the output text. Prefer the module's `RebootRequired` and `InstallerErrorCode` fields (P3.1 option a). 0x8A150056 = package refuses to install elevated. `config\winget-codes.json` built from the official file, not from memory.
- P3.10 Deferred pass: after all others, re-check each deferred app; still running -> skipped, reported "close <app> and re-run". Never force-closed (B11).
- P3.11 Verify per package: re-query its installed version; changed = `fixed`, unchanged with exit 0 = `failed` ("exit 0 is not proof": the DCU lesson [I Precision handoff]).
- P3.12 Reboot flag aggregation -> run state.
- P3.13 Audit mode: list what would be upgraded, pinned, deferred, unknown.

Acceptance tests:
- A3.1 Audit on G16 lists upgrades matching `winget upgrade` (manual comparison).
- A3.2 Auto on the test VM with 3 outdated apps -> all upgraded, versions verified, every package logged before/after.
- A3.3 A pinned app is skipped.
- A3.4 An app left open (e.g. a text editor) -> deferred, then skipped with a message; the process is still running afterwards.
- A3.5 A deliberately failing package (bad hash / blocked) -> logged failed, the run continues.
- A3.6 `apps_after.json` differs from `apps_before.json` exactly by the upgraded versions.

## P4 - Patch My PC Home Updater + Store apps

Tasks:
- P4.1 **Spike PMPC v5** [R 2026-11-25: v5 current, latest 5.4.5.0 (2026-07-09); v4 deprecated 2025-08-19; 64-bit; MSI installs .NET 8 Desktop Runtime silently; an OFFICIAL PORTABLE v5 exists since 5.2.1.0 and the vendor FAQ says it runs from USB]. Still to determine on a clean VM: does portable v5 need .NET 8 pre-installed? Silent switch (`/s` per FAQ vs `/silent` seen in v5's own task)? Exit codes (undocumented)? Its "close programs before updating" option MUST be off (B11) via a settings file carried on the stick. Known v5 bugs: "Access denied to local.dat" (5.4.4.0+). .NET 8 end of support (believed ~2026-11-10) to be checked before D-06. Record in `tools\PatchMyPC\SOURCE.json`.
- P4.2 Run order: AFTER winget, so PMPC only finds what winget could not do.
- P4.3 Before/after: uninstall-registry versions for every app, diffed to log what PMPC changed (PMPC's own output may not list it).
- P4.3 note: read four uninstall locations (HKLM, HKLM WOW6432Node, HKCU, each loaded HKU\SID) from a 64-bit process or explicit registry views [R 2026-11-25].
- P4.4 Store (#5): (a) `winget upgrade --source msstore`: CORRECTED [R 2026-11-25], it mostly fails for packaged Store apps ("Unknown" version, winget-cli #2374 open July 2026); useful only for Win32 Store apps; (b) trigger the Store update scan via `MDM_EnterpriseModernAppManagement_AppManagement01.UpdateScanMethod` [D: community method; async, no completion signal]; (c) poll `Get-AppxPackage` versions for up to N minutes (default 10), logging changes.
- P4.5 Audit mode: list PMPC/Store candidates where determinable.

Acceptance tests:
- A4.1 VM with an app winget can't version, outdated -> PMPC updates it, logged via the registry diff.
- A4.2 Store app outdated -> updated within the poll window or reported "still pending".

## P5 - Firewall reconcile (#7)

Tasks:
- P5.1 Rule inventory before S10 (from the S04 export + `Get-NetFirewallApplicationFilter` / `Get-NetFirewallRule`) [K], keyed by program path.
- P5.2 Path mapping per updated app (old -> new install path) from P3/P4 data.
- P5.3 Implement cases A-D exactly as scope 7.1.
- P5.4 Third-party firewall manager detection (`config\firewall-managers.json`: e.g. Windows Firewall Control service/process) -> warning in the report.
- P5.3 note [R 2026-11-25]: block beats allow, so cases A/C DISABLE the block as well as adding the allow (scope 7.1).
- P5.5 Every rule created/removed/disabled logged with full properties; revert = per-rule replay from `firewall_rules_before.json`. CORRECTED [R 2026-11-25]: `.wfw` import replaces the WHOLE policy, so it is a full-policy fallback only.

Acceptance tests (VM):
- A5.1 Case A: an app updated to a new versioned folder + auto-block -> allow mirrored from the old rule.
- A5.2 Case B: old path blocked -> new path blocked.
- A5.3 Case C: new app with a block -> outbound allow only; no inbound rule created.
- A5.4 No rules -> no changes.

## P6 - Resume, Decision Queue, Finalize (#30, R2)

Tasks:
- P6.1 `resume.json` per machine: run ID, next stage, stage results so far, reboot reasons, resume count.
- P6.2 Resume launcher: copy `resume.ps1` to `C:\ProgramData\AutoUpdateTool\` (logged). [R 2026-11-25] ProgramData is user-writable (Users can write subfolders; CREATOR OWNER full control; a user could pre-create the folder): when arming, check the folder owner, replace its ACL by SID (SYSTEM + Administrators Full, Users Read & Execute), and hash-check `resume.ps1` before it runs. Scheduled task `AutoUpdateTool-Resume`: `New-ScheduledTaskTrigger -AtLogOn -User <operator>` (operator from `Win32_ComputerSystem.UserName`, not `$env:USERNAME`; refuse to arm if that account is not an admin), `-LogonType Interactive -RunLevel Highest` (elevated, no UAC prompt, when UAC is on) [D]; settings `-AllowStartIfOnBatteries -DontStopIfGoingOnBatteries` and an explicit `ExecutionTimeLimit` (defaults skip/stop on battery, 3-day limit) [R]. No `-Delay` parameter, so `resume.ps1` polls for the stick. The action runs `resume.ps1`, which finds the stick by VOLUME SERIAL (exFAT serial changes on every reformat) PLUS a GUID marker file on the stick, and launches `Start-AutoUpdate.cmd -Resume`. Stick absent -> message "insert the AutoUpdateTool stick", logged; retried at the next logon. The 3-resume limit counts REAL reboots only (check boot time + pending state; Fast Startup "Shut down" and ARSO auto sign-in also fire the logon trigger), incremented before the stage starts; orphan guard: `resume.json` missing/complete/other run ID -> the task removes itself.
- P6.3 Finalize (S15): restore run-only settings; remove the task + ProgramData folder when complete; write the summary.
- P6.4 Decision Queue: items {id, created, stage, question, options, default, evidence}. Shown at S15 as a numbered console menu. Answers are logged as `kind=decision`. Unanswered -> persisted in `queue.json`, shown at the next run's S15.
- P6.5 The tool itself never calls reboot/shutdown (B6). It prints "Restart required: <reasons>. Use Start > Power > RESTART (not Shut down: with Fast Startup, Shut down does not finish updates). The run continues after you sign in." [R 2026-11-25]. ARSO may sign the operator in automatically and lock the screen; the resume then runs behind the lock screen (behaviour on BitLocker-off machines to be tested).

Acceptance tests:
- A6.1 Force a reboot-required stage on the VM -> operator reboots -> logon -> run resumes at the next stage with the same run ID and continuous `seq`.
- A6.2 Stick removed before logon -> message, no crash; insert stick + log off/on -> resumes.
- A6.3 A queue item unanswered -> appears at the next run.
- A6.4 After completion: no task, no ProgramData folder remain.

## P7 - Health gate (S02) (#23 #24 #25)

Tasks:
- P7.1 Disk enumeration by serial; internal vs external (BusType); stick excluded.
- P7.2 Health signals per scope S02; thresholds in settings.json.
- P7.3 Event ID list verified against real logs on test machines [K -> V]; each ID documented with provider name (IDs collide across providers, so provider + ID is always the key).
- P7.4 Stick history (#25): `history.json` -> per disk serial, per run: reliability counters, health, error event counts. Trend rule: any counter that increased since the previous run -> flagged; read errors increasing over 2+ runs -> Critical.
- P7.5 RAM (#23): report "configured X MT/s, module rated Y MT/s (WMI rated speed may be the JEDEC base, not XMP/EXPO)".
- P7.6 Battery (#24): battery report XML parsed: design capacity, full charge, wear %, cycle count.
- P7.7 Report-only run mode when the gate fails: every later write stage is skipped with reason "health gate".

Acceptance tests:
- A7.1 .209-style scenario (disk event 153 / 129 present in logs, from a captured log or VM injection) -> gate fails -> report-only.
- A7.2 Second run on the same machine shows the trend delta.
- A7.3 G16 battery report parsed; values match the manual report.

## P8 - Diagnose core, rule engine, BSOD (#18 #27)

Tasks:
- P8.1 Event log collector (scope S03 step 1), grouped by provider + ID.
- P8.2 Reliability records collector (with a timeout; it can be slow).
- P8.3 Device Manager collector with hardware IDs and problem codes.
- P8.4 WU history collector (HResult hex + description).
- P8.5 Service collector + `config\service-ignore.json`, built from real machines (G16, .153, .209 audit runs).
- P8.6 Rule file schema `rules\schema.json`: id, title, layer, detect{type, params}, preconditions[], touches[], tier, fix{type, params}, verify{type, params}, revert{type}, notes, sources[]. Detector and fixer TYPES are a fixed list implemented in `src\Core\Rules.psm1`.
- P8.7 Guardrail evaluator (scope section 9), unit-tested with synthetic findings (overlap, recurrence, kill switch).
- P8.8 Fix Plan builder: ordered by layer; each entry states whether it will run and why/why not.
- P8.9 Rule table v1 (~20 rules), each with a source: e.g. component store corruption, WU HResult families, stopped core services (wuauserv, bits, cryptsvc, Winmgmt, EventLog), Device Manager codes 10/28/43, time offset, DNS failure, temp/space low, Defender signatures old.
- P8.10 BSOD (#18): carry `cdb.exe` (Debugging Tools for Windows, from the Windows SDK; personal use) [K]; symbol cache on the stick; per dump: `cdb -z <dump> -c "!analyze -v; q"` with timeout; parse BUGCHECK_CODE, MODULE_NAME, IMAGE_NAME, FAILURE_BUCKET_ID; map the image to its driver package (pnputil /enum-drivers) + device; emit a finding that S10 driver updates can satisfy. No internet -> the bugcheck code from event 1001 only.
- P8.11 Measurements (scope 10.3) taken here as the "before".

Acceptance tests:
- A8.1 Audit on G16, .153 and .209 completes; the Fix Plan is reviewed by the operator for false positives.
- A8.2 Guardrail unit tests: overlap -> both report-only; recurrence -> RECURRING; 2 failures -> kill switch.
- A8.3 A known minidump (captured or VM-forced with NotMyFault, a Sysinternals crash tool, on the VM only) -> the correct module is identified.

## P9 - Integrity and security audits (#8 #9 #11 #13 #14)

Tasks:
- P9.1 Integrity (#8): ScanHealth + verifyonly; CBS.log parsing for the run window; durations logged (can take many minutes).
- P9.2 Signature audit (#9): scope set (scope S03 step 8); `Get-AuthenticodeSignature`; NotSigned/HashMismatch/Unknown -> sigcheck cross-check [D]; output per file: path, signer, status, catalog vs embedded.
- P9.3 **Spike Winbindex (#11)**: find the data URL and format from the repo's `gh-pages` branch / `data` folder [U: the GPL-3.0 licence is confirmed; per-file URL not yet found]. Respect no stated rate limit by caching per filename on the stick and limiting to flagged files only. Each result -> Decision Queue: options Ignore / Trust (hash stored in `trusted.json`, suppressed next run) / Investigate (kept, highlighted). The queue text says the results need a grain of salt and explains why: an incomplete index, and files that are legitimately modified.
- P9.4 Persistence audit (#13): all locations in scope S03 step 10; heuristics list in `config\persistence-heuristics.json`; output grouped by location.
- P9.5 Tamper audit (#14): scope S03 step 11; every item labelled "report only; may be a legitimate custom/work configuration".
- P9.6 Report section "Security findings - no action taken".

Acceptance tests:
- A9.1 Clean VM -> few or zero signature findings; every finding is explainable.
- A9.2 VM with a planted unsigned Run-key entry in %APPDATA% -> found by #13 and #9.
- A9.3 VM with a Defender exclusion + hosts entry + proxy set -> all three reported, nothing changed (diff).
- A9.4 Winbindex lookup of a known system file hash -> match; a modified copy -> no match -> queued.

## P10 - Basic performance (S06)

Tasks:
- P10.1 **Operator input D-01**: the manual routine list. Until answered, scope S06 table only.
- P10.2 Temp cleanup with age filter + lock skip; bytes freed logged per folder.
- P10.3 Power plan switch + restore (High performance GUID `8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c` [D]; Modern Standby: overlay `ded574b5-...` via undocumented powrprof calls, NOT duplicatescheme; read-only getter test on the G16 first) [R 2026-11-25]. Log per-stage durations so S06's real benefit is measured (no source shows these tweaks speed updates).
- P10.4 Retrim internal SSDs [D].
- P10.5 WSearch stop + restore.

Acceptance tests: A10.1 every change has before/after in the log, and S15 restores power plan + WSearch exactly; A10.2 the stick and external drives are untouched.

## P11 - Norton removal + Defender (#35 #15)

Tasks:
- P11.1 `config\norton-signatures.json` (DisplayName/Publisher patterns: Norton, NortonLifeLock, Gen Digital Norton products, Symantec legacy; services; SecurityCenter2 names) [U: build from a real Norton install on the VM].
- P11.1 note [R 2026-11-25]: DisplayName must start with "Norton" (Publisher "Gen Digital" alone also matches Avast/AVG); include Norton Private Browser (separate uninstall).
- P11.2 **Spike**: install Norton 360 trial on the VM (operator approval: it's an account/trial creation, which the operator does themself) -> record its uninstall strings and test silent options [U].
- P11.3 Removal flow per scope 7.2, including Norton Family first and the interactive fallback queue item.
- P11.4 Reboot + resume (P6).
- P11.5 Post-removal verification; Defender re-activation check.
- P11.6 Defender stage S07 per scope.

Acceptance tests: A11.1 VM with Norton -> removed, rebooted by the operator, resumed, Defender Normal mode; A11.2 VM without Norton -> stage skipped; A11.3 Defender signature age < 24 h after S07; the quick scan result is logged.

## P12 - Advanced repair (S08) (#19 #20 #21 #27)

Tasks:
- P12.1 Fixer implementations for rule table v1, each with verify + revert.
- P12.2 DISM RestoreHealth (online source; if WU itself is broken, report "needs a source ISO" [K]) -> sfc /scannow -> verify.
- P12.3 WU component reset per scope S08 step 2 (Microsoft's 3 services; rename DataStore, Download, catroot2; save WU history to stick state first) -> verify by WUA search [R 2026-11-25].
- P12.8 note [R 2026-11-25]: DISM, SFC, winsock reset and deleted drivers have no command-level undo; their "revert" is the restore point / VM snapshot, and the rule file must say so.
- P12.4 Service starts with verify.
- P12.5 Device Manager fixer (#19): `pnputil /scan-devices` [K] -> WUA driver search; match on `DriverHardwareID` against the device's hardware IDs [K] -> install only that update -> verify the code is gone.
- P12.6 Network (#21) fixers: flushdns, w32tm resync, winsock/IP reset (rule-gated, reboot flag).
- P12.7 Driver Store cleanup (#20): enumeration + grouping + `pnputil /delete-driver` without `/force`; bytes freed; skipped-in-use list.
- P12.8 Guardrail integration end to end.

Acceptance tests (VM): A12.1 corrupt component store (VM) -> repaired + verified; A12.2 stopped wuauserv -> started; A12.3 a fix forced to fail verify -> reverted from snapshot, rule marked failed; A12.4 2 failures -> kill switch; A12.5 Driver Store: old duplicates removed, in-use kept, Device Manager clean after reboot.

## P13 - Configure: privacy + DNS (#36 #21)

Tasks:
- P13.1 Build `config\privacy.json` (scope 8.2) from Microsoft documentation and the .209 set; every entry has a source and an edition applicability [D/K per entry].
- P13.2 Apply + immediate read-back per entry; services/tasks state verified.
- P13.3 **Operator input D-04** (location, sample submission) before P13 auto.
- P13.4 DNS rule per scope 8.1; **operator input D-02** (laptops) before P13 auto.
- P13.5 DNS verify-or-revert per adapter.
- P13.6 Re-apply check on every run (feature updates reset settings [D]).

Acceptance tests: A13.1 Home VM and Pro VM: every applicable entry reads back; non-applicable entries reported "not effective on this edition"; A13.2 an adapter with public DNS -> OpenDNS set, resolves; A13.3 an adapter on Pi-hole (private DNS) -> unchanged; A13.4 OpenDNS unreachable (blocked on the VM) -> reverted.

## P14 - Windows Update module

Tasks:
- P14.1 WUA COM wrapper: Session -> Searcher (`IsInstalled=0 and IsHidden=0 and Type='Software'`) [K] -> Downloader -> Installer; `AcceptEula()` where needed; per-update logging (KB, title, categories, size, ResultCode, HResult, RebootRequired).
- P14.2 Category policy: exclude feature upgrades by default (**open D-05**) by category NAME "Upgrades" plus a title pattern (Microsoft's classification GUID list has no Upgrades/Drivers entry). The 26H2 enablement package KB5121794 applies to both 24H2 and 25H2, classed "Upgrades" [R 2026-11-25]. Include security, cumulative, .NET, servicing stack, Defender platform; optional/preview excluded by `BrowseOnly=1` PLUS a "Preview" title check (the flag is not always set) [R].
- P14.3 ResultCode map: 0 = not started, 1 = in progress, 2 = succeeded, 3 = succeeded with errors, 4 = failed, 5 = aborted [D: OperationResultCode, R 2026-11-25].
- P14.4 Microsoft Update opt-in: `AddService2('7971f918-a847-4430-9279-4a52d1efe18d', 7, '')`, then search with ServerSelection = 3 and that ServiceID [D, R 2026-11-25].
- P14.1 note [R 2026-11-25]: CreateUpdateDownloader, CreateUpdateInstaller, AcceptEula, async search and ISystemInformation are unavailable to remote callers (E_ACCESSDENIED 0x80070005). Over SSH on .153 only read-only search runs; reboot state from the registry; whether OpenSSH counts as remote is to be tested.
- P14.5 Free-space gate (scope S01).
- P14.6 Reboot -> resume; post-resume re-search until nothing applicable or max 3 cycles.
- P14.7 Fallback: PSWindowsUpdate carried on the stick, imported by path. Third-party: only if the COM path fails AND the operator approves (master 6.8).

Acceptance tests: A14.1 out-of-date VM -> fully patched after <= 3 cycles; A14.2 every update logged with its result; A14.3 a feature update offered -> skipped with reason (D-05 default).

## P15 - OEM drivers

Tasks:
- P15.1 Router: maker from S01 -> Dell / Lenovo / HP / Other.
- P15.2 Dell: DCU 5.7.2 (Sept 2026) installer carried on the stick, plus .NET Desktop Runtime 10.0.8+ which it needs [R 2026-11-25]; silent install `/s` (`/l=<log>` optional) if absent [D]; consumer-model support: DCU is "for commercial client computers", G16 likely unsupported -> on `/scan` exit 7 or 3 or a refused install, route to WU drivers [R; test on G16]; `dcu-cli /scan -report=<path>`; `/applyUpdates -updateType=driver -reboot=disable -outputLog=<path>` (valid types: bios, firmware, driver, application, others; no `utility`) [D]. Exit codes CORRECTED from Dell's 5.x table [R 2026-11-25]: 0 ok, 1 reboot required, 2 unknown application error, 5 reboot pending, 500 no updates, 3000 Dell Client Management Service not running, 3004 DCU self-updating; full table in the research notes. ALWAYS re-scan after apply: Dell says some updates need multiple scan/apply cycles [D, I Precision handoff].
- P15.3 Lenovo: Thin Installer carried, portable [D]; CLI from Lenovo CDRT docs: `-packagetypes 2` = drivers only (1 app, 3 BIOS, 4 firmware); `-includerebootpackages` values 0/1/3/4/5 (never 5, delayed forced reboot); return codes 3010, 10000/10001 scan, 20000-20003 download; no documented INSTALL success code [R 2026-11-25]. IdeaPad/Legion coverage undocumented. LSUClient 1.8.2 (PS 5.0+) is the community alternative.
- P15.4 HP: HPIA 5.3.7 extracted exe [D]; `/Operation:Analyze /Action:Install /Category:Drivers /Selection:All /Silent /ReportFolder:<> /SoftpaqDownloadFolder:<>` CONFIRMED against the official User Guide (9th ed., July 2025) [R 2026-11-25]; return codes 0, 256 none, 257 none selected (reported instead of 3010 sometimes), 3010, 4096 platform not supported, full table in notes (spot-check vs the PDF); firmware/BIOS categories excluded.
- P15.5 Other / custom builds: WUA `Type='Driver'`; exclude if ANY of: DriverClass "Firmware", title matching BIOS/Firmware/UEFI, hardware ID starting `UEFI\` [R 2026-11-25; how firmware appears is still [K], test on the Precision]; S03 reads and reports policy `ExcludeWUDriversInQualityUpdate` (1 = drivers suppressed); skip any device the OEM tool already updated this run.
- P15.6 BSOD linkage: S03 findings naming a driver -> prioritised.
- P15.7 Post-update: Device Manager re-check; a new problem code on an updated device -> guardrail revert. CORRECTED [R 2026-11-25]: pnputil "will not force" a lower-ranked driver, so re-adding the export does nothing. Revert = `pnputil /delete-driver <new oem#.inf> /uninstall` -> `pnputil /add-driver <exported inf> /install` -> `pnputil /scan-devices` -> verify version in `Win32_PnPSignedDriver`.

Acceptance tests: A15.1 Precision 7560 or .153 (Dell business, supported) -> drivers applied + re-scan clean (operator-run, paste mode on the Precision); A15.2 G16 -> support determined and recorded; A15.3 custom build (.209) -> AUDIT ONLY: candidate driver list reviewed by the operator; A15.4 no BIOS/firmware is ever selected (asserted in logs).

## P16 - Verify, cleanup gate, deep cleanup (S12-S14)

Tasks:
- P16.1 Verify stage per scope S12; FIXED/UNCHANGED/NEW/REGRESSED classifier.
- P16.2 Cleanup gate per scope S13; every gate condition logged with its value.
- P16.3 `config\cleanmgr-profile.json` [D: StateFlags mechanism]; category list verified on Win10 + Win11 registry [K]; Previous Installations included only via the gate.
- P16.4 Component cleanup without ResetBase.
- P16.5 HDD defrag internal-only; Unspecified skipped [V; D: Optimize-Volume does nothing on unknown media by default]. VMs report virtual disks without a usable media type, so the VM tests only the skip path; real defrag is tested on a physical internal HDD [R 2026-11-25].
- P16.6 After-measurements (scope 10.3); deltas in the summary.

Acceptance tests: A16.1 a NEW error introduced on the VM -> the gate blocks deep cleanup, reason logged; A16.2 a healthy VM after a feature update in the same run -> Windows.old kept; A16.3 a healthy VM, no feature update this run -> cleanup runs, bytes freed logged; A16.4 external USB HDD present -> not defragged.

## P17 - Integration and release

Tasks:
- P17.1 End-to-end audit runs: G16, .153, .209, Precision.
- P17.2 End-to-end auto runs: VM (Home), VM (Pro), then the operator chooses real machines one at a time (.209 LAST: priority machine).
- P17.3 Failure drills: power loss mid-stage (VM), stick pulled mid-run, internet drop mid-update.
- P17.4 Release build to the stick: `format X: /FS:exFAT /Q` with NO `/A` (allocation unit size; the v1.0 "sector size" wording was the wrong term) [R 2026-11-25]; `RELEASE.json`.
- P17.5 `docs\OPERATOR_GUIDE.md`: how to run, read the summary, answer the queue, undo things (restore point, snapshot items).
- P17.6 Handoff update: the project handoff JSON in the TechSupportCHAT format (master 13), including failures carried forward.

Exit criteria for 1.0: every acceptance test passed and recorded; the operator signs off.

## Open decisions (blocking the phases shown)

| ID | Question | Default until answered | Blocks |
|---|---|---|---|
| D-01 | Your manual routine on a machine today (adds to basic performance and to the rules) | scope S06 table only | P10 auto |
| D-02 | DNS rule on LAPTOPS: static OpenDNS persists and overrides Pi-hole at home / breaks captive portals. Research: keep report-only; alternative is OpenDNS as the Pi-hole's upstream [R 2026-11-25] | desktops: apply; laptops: report only | P13 auto |
| D-03 | Does an encrypted EXTERNAL drive also block the run? **ANSWERED [OP 2026-11-26]: no, report only** | no, report only | - |
| D-04 | Privacy boundary: location services; Defender sample submission. Research: desktops DisableLocation=1; laptops LetAppsAccessLocation=2 + AllowSearchToUseLocation=0, keeping the system service so auto time zone / Find My Device work (VM test first); samples stay 1 [R 2026-11-25] | location OFF; sample submission unchanged | P13 auto |
| D-05 | Windows feature upgrades (e.g. 24H2 -> 25H2 -> 26H2). Research: keeping them excluded is safe, security servicing continues; KB5121794 (26H2) now applies to 24H2 and 25H2; find 24H2's end-of-servicing date [R 2026-11-25] | excluded | P14 |
| D-06 | Patch My PC v5 install (+ .NET 8) on each machine. Research: an official portable v5 runs from USB, so installing is probably unnecessary; one clean-VM test decides whether .NET 8 must pre-exist; check .NET 8 end of support [R 2026-11-25] | ask after the P4.1 spike | P4 auto |
| D-07 | Disposable test machine/VM for the write phases. Research ranking [R 2026-11-25]: (1) VirtualBox 7.2.x on the G16, the only option meeting every need (Home/Pro/Win10 guests, snapshots, USB passthrough, poweroff/usbdetach/link-down drills); risks: host VBS forces slow NEM mode unless Memory Integrity is off (separate security decision; back up the BitLocker key first), June 2026 host-BSOD report on 7.2.10, pin a tested version. (2) VMware Workstation Pro 25H2 (free for personal use; Broadcom account). (3) Hyper-V on .209: no USB passthrough, so it fails the BusType/stick-pull tests, and is a system change on a priority machine. Rejected: Windows Sandbox, Microsoft dev VMs (discontinued). Use Home/Pro install media, not the Enterprise eval | none: write phases can't be tested safely without one | P2 onward (auto) |
| D-08 | `git init` the project folder (local only). **ANSWERED [OP 2026-11-26]: no git**; P0.2 closed, phase-gate commit step skipped | not created | - |
