# 01 - Scope Chart

AutoUpdate Tool | Version 1.1 | 2026-11-25 | Status: APPROVED SCOPE; alpha built (all stages), VM test cycles in progress (see `docs\PROGRESS.md`)

> **v1.1 (2026-11-25, research pass):** facts below marked **[R 2026-11-25]** were
> corrected or settled by the P0-P17 research in `docs\RESEARCH_2026-11-25.md`
> (per-phase notes in `docs\research_2026-11-25\`). Where this file and v1.0
> disagree, this version wins (master 13.5). v1.0 is kept in `_superseded\`.

Read with: `00_README.md` (index, decisions, open items), `02_ROADMAP.md` (build
phases), `03_BUILD_PROCESS.md` (how it is built), `04_OUT_OF_SCOPE_HomeNetworkServices.md`.

Provenance labels used in every project document:

| Label | Meaning |
|---|---|
| **[V]** | Verified by direct observation in a session (date given) |
| **[D]** | Documented by a source found in research (vendor docs, Microsoft, project page) |
| **[K]** | From Claude's prior knowledge, NOT yet verified. Must be verified in the build phase named |
| **[U]** | Unknown. A build task exists to find out |
| **[OP]** | Operator decision |

---

## 1. Mission statement

A portable PowerShell tool that runs **only from a USB stick** on the operator's
**own personal Windows 10/11 machines** (non-commercial). With no AI model, it:

1. refuses to run unless the machine is safe to work on (USB present, elevated,
   BitLocker off, healthy disks);
2. diagnoses the machine read-only: health, error logs, integrity, security
   state;
3. takes a restore point and full before-state snapshot before changing
   anything;
4. removes Norton, applies quick performance fixes, then advanced repairs
   through a guarded rule engine;
5. applies maximum privacy settings and the DNS rule;
6. updates apps (winget first), Windows, and drivers with no prompts;
7. reconciles firewall rules for updated apps;
8. verifies everything, cleans up only after verification, and writes a
   detailed log of everything it found, touched, and fixed.

## 2. Hard boundaries

| # | Boundary | Source |
|---|---|---|
| B1 | Personal, non-commercial machines owned by the operator only | [OP] 2026-11-25 |
| B2 | Windows 10 and Windows 11 only (x64) | [OP] 2026-11-24 |
| B3 | No AI model in v1. An optional local CPU model is a later phase and may only pick a fix ID from the fixed list | [OP] 2026-11-25 |
| B4 | Runs only from the USB stick. No remote / SSH execution in release builds (item 37 = N) | [OP] 2026-11-25 |
| B5 | Refuses to run while any internal volume is BitLocker / Device-Encryption encrypted (item 17) | [OP] 2026-11-25 |
| B6 | Never reboots by itself. Reports "reboot required" and resumes after the operator reboots (item 30) | [OP] + master instructions 6.1 |
| B7 | A restore point is created and verified before the FIRST change of a run. If it cannot be created, no write stage runs (item 28) | [OP] 2026-11-25 |
| B8 | BIOS, firmware, partitions, boot configuration: never touched | design decision 2026-11-24 |
| B9 | Never deletes user data. Cleanup scope is fixed and listed (section 6, S14) | design |
| B10 | Report-only findings are never acted on automatically: hardware faults, tamper findings, persistence findings, signature findings. Exceptions approved [OP 2026-12-06] "Keep all five": dead proxy off, hosts lines blocking Microsoft update hosts commented out, firewall profile OFF turned on, Disabled update services back to default, dead static DNS back to DHCP / default DNS (docs\DECISIONS.md) | [OP] items 9/13/14 |
| B11 | Never force-closes a running user application | [OP] item 3 |
| B12 | No dependency on the home NAS or any network share. Home-network features are a separate project (04) | [OP] items 6/10/31/34 |
| B13 | Third-party binaries carried on the stick are recorded with source URL, version, SHA-256 and licence | design |
| B14 | Update only: the tool finds, detects and updates the apps already on the machine and installs NO new app, except the baseline list (item 38). A missing OEM driver tool is not installed (settings oem.install_missing_tool). Any new program that appears during S10 is reported | [OP] 2026-11-27 |

## 3. Feature decision chart (all 37 candidates)

Stage IDs (S00-S15) are defined in section 5. Phase IDs (P0-P17) are in `02_ROADMAP.md`.

| # | Feature | Decision | Operator condition | Behaviour summary | Stage | Phase |
|---|---|---|---|---|---|---|
| 1 | App list export before every run | **Y** | - | `winget export` (with versions) into the run's snapshot folder, before and after updates | S04, S12 | P2 |
| 2 | Pin list (never auto-update) | **Y** | - | `config\pins.json`; pinned IDs are skipped and logged | S10 | P3 |
| 3 | Running-app deferral | **Y** | - | app open -> deferred to end of S10; still open -> skipped and reported; never killed | S10 | P3 |
| 4 | Patch My PC Home Updater as 2nd app source | **Y** | - | runs after winget for apps winget can't version (v5 specifics [U]) | S10 | P4 |
| 5 | Microsoft Store apps | **Y** | - | winget `msstore` source plus Store scan trigger; before/after version compare | S10 | P4 |
| 6 | Installer cache on NAS | **N** | moved to Home Network project | - | - | - |
| 7 | Firewall reconcile after app updates | **Y** | open if new, keep blocked if it was already blocked | section 7 | S11 | P5 |
| 8 | DISM ScanHealth + sfc verify-only | **Y** | - | read-only integrity check | S03 | P9 |
| 9 | Signature audit | **Y** | - | report-only list of unsigned / invalid binaries | S03 | P9 |
| 10 | Personal hash baseline on NAS | **N** | moved to Home Network project | - | - | - |
| 11 | Winbindex hash lookup | **Y** | grain of salt; list and ask | suspicious files only; results go to the Operator Decision Queue; never deletes | S03, S15 | P9 |
| 12 | Offline WinPE integrity scan | **N** | - | - | - | - |
| 13 | Persistence audit | **Y** | - | report only | S03 | P9 |
| 14 | Tamper-settings audit | **Y** | grain of salt; do nothing | report only; work/custom configs are legitimate | S03 | P9 |
| 15 | Defender signature update + quick scan | **Y** | - | after Norton removal, before advanced repair | S07 | P11 |
| 16 | Secure Boot certificate status | **N** | - | - | - | - |
| 17 | BitLocker | **Y (changed)** | refuse to run if enabled; demand it is turned off | hard stop in S01 with instructions; tool never decrypts | S01 | P1 |
| 18 | Blue-screen analysis | **Y** | - | bugcheck code + faulting module from dumps; mapped to driver updates | S03 | P8 |
| 19 | Device Manager error fixer | **Y** | - | rescan, then a Windows Update driver matched by hardware ID | S08 | P12 |
| 20 | Driver Store cleanup | **Y** | - | after driver export; never in-use packages | S08 | P12 |
| 21 | Network repair rules | **Y (extended)** | set DNS to the default DNS (8.8.8.8 since [OP 2026-12-04]; OpenDNS before) unless already on local-network DNS | flush, time resync, reset; DNS rule in section 8 | S08, S09 | P12, P13 |
| 22 | Cache rebuilds | **N** | - | - | - | - |
| 23 | RAM below rated speed | **Y** | - | report only | S02 | P7 |
| 24 | Battery health | **Y** | - | report only (laptops) | S02 | P7 |
| 25 | Disk health trend | **Y** | - | counters saved per machine ON THE STICK; rising errors flagged | S02 | P7 |
| 26 | Windows 10 end-of-support status | **N** | - | - | - | - |
| 27 | Repair guardrails | **Y** | - | section 9; mandatory for every write rule | S08 | P8, P12 |
| 28 | Restore point | **Y (extended)** | before ANY changes | enable System Protection if off; lift frequency limit for the run; verify point exists | S04 | P2 |
| 29 | Before/after measurement | **Y (extended)** | keep detailed logs of everything touched, found, fixed | section 10 | all | P0 |
| 30 | Resume after reboot | **Y** | - | logon task that re-finds the stick and resumes | S00, S15 | P6 |
| 31 | Machine history on NAS | **N** | moved to Home Network project | stick-local history needed by #25 / guardrails is NOT this item | - | - |
| 32 | HTML report | **N** | - | console summary + JSON only | - | - |
| 33 | Tool self-integrity / code signing | **N** | - | - | - | - |
| 34 | Self-update from NAS | **N** | moved to Home Network project | - | - | - |
| 35 | Bloatware removal | **N, with exception** | **Norton products auto-removed after diagnosis** | Norton only; section 7.2 | S05 | P11 |
| 36 | Privacy / telemetry | **Y (extended)** | maximum privacy | section 8.2 | S09 | P13 |
| 37 | Remote run over SSH | **N (inverted)** | USB must be present to run | S00 USB check; resume also needs the stick | S00 | P0 |
| 38 | Baseline apps on every machine | **Y** (added 2026-11-27) | silent; no desktop shortcut; not running at startup | 7-Zip, K-Lite Codecs (Standard), newest .NET Desktop Runtime and newest Java LTS (Temurin JRE) for the OS architecture, PowerToys, IrfanView, WinDirStat (WhatsApp Desktop removed the same day); installed only when missing; new shortcuts / startup entries removed or disabled with undo info; `config\baseline-apps.json` | S10 | P3 |

### Implicit requirements created by the decisions

| ID | Requirement | Why |
|---|---|---|
| R1 | **Stick-local machine state** at `state\machines\<BIOS-serial>\` | #25 trend, guardrail 6 "no loops", #11 trusted hashes and pending decisions all need memory across runs. Lives on the stick, so it does not conflict with #31. |
| R2 | **Operator Decision Queue** | #11 needs interaction; Norton fallbacks need it. Collected during the run, shown at the end (S15). Unanswered items persist to the next run. |
| R3 | **Dev mode** for testing | #37 forbids running off-stick. Tests need it. Two-key unlock: `dev\DEV_MODE` file AND `-DevMode` switch. The release build excludes `dev\`. |
| R4 | **Edition detection** | #36 privacy settings and BitLocker reporting differ between Home and Pro. |
| R5 | **Laptop detection** | #24 battery, #21 DNS conflict (open decision D-02), power checks. |
| R6 | **Tool exit codes** | own documented convention (section 10.4). |

## 4. What the tool does NOT do (explicit exclusions)

- No BIOS / UEFI / firmware / Secure Boot / TPM changes.
- No partition, boot configuration (BCD), or pool/volume topology changes.
- No Windows feature upgrades by default (open decision D-05).
- No bloatware removal other than Norton.
- No browser history/cookie/cache wiping, no user-profile file deletion.
- No cache rebuilds (#22 N), no HTML report (#32 N), no WinPE (#12 N), no Secure
  Boot status (#16 N), no Win10 EOL report (#26 N).
- No NAS use of any kind (04).
- No remote execution (#37).
- No action on tamper / persistence / signature findings (report only).
- No decrypting of BitLocker. It demands that the operator does it.
- No disabling of security features: Windows Update, Defender real-time
  protection, SmartScreen and the firewall stay on regardless of privacy
  settings (8.2).

## 5. Pipeline: stages, order, read/write

| Stage | Name | R/W | Runs in -Audit | Gate to proceed |
|---|---|---|---|---|
| S00 | Launch guard | R | yes | stick present, elevated, single instance, resume state read |
| S01 | Preflight | R | yes | **BitLocker off**, no pending reboot, AC power (laptop), free space, internet |
| S02 | Health gate | R | yes | no disk failure signals; else REPORT-ONLY run |
| S03 | Diagnose | R | yes | always proceeds; builds the fix plan |
| S04 | Snapshot | **W** | **no** (reports what it would snapshot) | restore point verified, exports written |
| S05 | Norton removal | **W** | no | Norton absent (or queued); may need reboot -> resume |
| S06 | Basic performance | **W** | no | - |
| S07 | Defender | **W** | no | signatures current; quick scan result recorded |
| S08 | Advanced repair | **W** | no | guardrails (section 9) |
| S09 | Configure | **W** | no | privacy read-back OK; DNS resolves |
| S10 | Updates | **W** | no | winget -> PMPC -> Store -> Windows Update -> OEM drivers -> WU drivers |
| S11 | Firewall reconcile | **W** | no | - |
| S12 | Verify | R | n/a | re-scan everything; compare with S03 |
| S13 | Cleanup gate | R | n/a | section 6 |
| S14 | Deep cleanup | **W** | no | - |
| S15 | Finalize | W (restores run-only settings) | yes (summary) | summary written, decision queue shown, exit code |

Operator ordering rules:
- Health checks and diagnosis before ANY repair. [OP]
- Basic performance before advanced repair, to speed up the later stages. [OP]
- Norton removal after diagnosis. [OP]
- Disk cleanup only after verification shows no errors that might need
  Windows.old. [OP] This is why deep cleanup is S14, after S12 verify. Temp
  cleanup in S06 removes no rollback path, so it runs early for speed.

## 6. Stage specifications (what each stage does, in detail)

### S00 Launch guard
1. `Start-AutoUpdate.cmd` starts Windows PowerShell 5.1 with `-NoProfile -ExecutionPolicy Bypass` (process scope only; the machine policy is not changed).
2. Self-elevate if not elevated (UAC prompt). Refuse if elevation is declined (exit 2).
3. USB check: the drive holding the tool must have `BusType = USB` (enum value 7) (via Get-Partition -> Get-Disk), AND `IsBoot`/`IsSystem` false. Removable-vs-fixed DriveType is NOT used: it is firmware-reported and some USB sticks report fixed [R 2026-11-25]. Thunderbolt/USB4 NVMe enclosures likely report NVMe (17) and will be refused [R, verify on hardware]. Not on USB -> refuse (exit 2) unless dev mode (R3).
4. Single-instance lock: a lock file in the run folder plus a named mutex `Global\AutoUpdateTool`, taken ONLY by the elevated copy (else every run sees itself as running); an abandoned mutex from a crashed run is handled, not fatal [R 2026-11-25].
5. Read `state\machines\<serial>\resume.json`. If an unfinished run exists, resume at its next stage. Otherwise start a new run with a new run ID (GUID).
6. Create the run folder `logs\<HOSTNAME>_<yyyyMMdd-HHmmss>\` and start the event log (section 10).
7. Check the stick has at least the free space needed for snapshots (configurable, default 8 GB) [K: driver exports can reach several GB].

### S01 Preflight (read-only)
| Check | Method | Fail action |
|---|---|---|
| Identity | Win32_ComputerSystem (maker, model), Win32_BIOS (serial, version), Win32_OperatingSystem (version, build, numeric `OperatingSystemSKU`: 101 Home, 48 Pro, 161 Pro Workstation, 4 Enterprise, 121 Education; Win11 = build >= 22000; never the localized Caption/ProductName, which says "Windows 10" on Win11) [R 2026-11-25], chassis Win32_SystemEnclosure.ChassisTypes + Win32_Battery presence (a UPS can appear as a battery) | - |
| **BitLocker / Device Encryption** | each internal fixed volume: `GetConversionStatus` not 0 (FullyDecrypted) = BLOCK; a locked volume (0x80310000 / ProtectionStatus 2) also blocks. NEVER decide on ProtectionStatus alone: Home Device Encryption often leaves a volume fully encrypted with protection off ("clear key") [R 2026-11-25]. Source: WMI `Win32_EncryptableVolume` (root\cimv2\Security\MicrosoftVolumeEncryption), admin required [D; works on Home still unverified, P1 test], cross-checked against `manage-bde -status` (locale-dependent text, cross-check only). Win11 24H2 relaxed auto-encryption hardware rules, so expect more refusals | **Exit 2 with instructions** to turn off BitLocker / Device encryption and re-run when decryption reaches 100% |
| Pending reboot | CBS `RebootPending`, CBS `PackagesPending`, WU `Auto Update\RebootRequired` (reliable, clears at reboot), computer rename pending (ActiveComputerName vs ComputerName), Netlogon `JoinDomain`/`AvoidSpnSet`; `PendingFileRenameOperations` and `UpdateExeVolatile` informational only (noisy) [R 2026-11-25] | refuse write stages; tell the operator to RESTART first |
| Power | laptop: on AC via `GetSystemPowerStatus` ACLineStatus = 1 (primary); Win32_Battery BatteryStatus 2 = on AC is a cross-check only (other values ambiguous) [R 2026-11-25] | refuse write stages |
| Free space | C: >= 20 GB (tool's own design margin, configurable; Microsoft quotes 2-3 GB+ for monthly and 6-11 GB+ for feature updates) [R 2026-11-25] | warn; S06 temp cleanup runs; S10 Windows Update skipped if still < threshold |
| Internet | plain HTTP GET `http://www.msftconnecttest.com/connecttest.txt`, body must equal `Microsoft Connect Test`, plus DNS resolve of `dns.msftncsi.com` [R 2026-11-25] | skip online-only stages, log |
| Tooling | winget present/version; WUA COM creates [V 2026-11-25 G16]; bundled tools hash-match their SOURCE records | log missing; dependent stages skip |
| Time | clock offset vs an NTP source [K] | queued for S08 network rule |

### S02 Health gate (read-only)
| Check | Source | Result |
|---|---|---|
| Physical disk health | `Get-PhysicalDisk` HealthStatus/OperationalStatus [V] (primary, and the only signal for NVMe); `MSStorageDriver_FailurePredictStatus` (root\wmi) is IDE/SCSI SMART only, may have no instance on NVMe/RAID/VMs [R 2026-11-25] | Unhealthy, or Warning on an internal disk, or predict-failure => **REPORT-ONLY RUN** |
| Reliability counters | `Get-StorageReliabilityCounter` (errors, wear, temperature, power-on hours); blank/zero fields are normal; PowerOnHours can wrap and counters can reset, so a DROP is "unknown", not an improvement [R 2026-11-25; admin need unverified] | saved to stick history (#25); a rising uncorrected-error count or Wear >= 90 fails; Wear >= 80 warns |
| Disk/storage events, last 30 days | provider + ID, Level Error/Critical only: disk 7, 11, 51, 52 (SMART predicts failure), 153, 157 (surprise removal); 129 under the miniport's own provider name (not only storahci/stornvme); Ntfs 50, 55, 140, and 98 at ERROR level only (Information 98 = "volume is healthy"); Ntfs 137 is mostly a VSS artifact. volmgr 161 is a crash-dump failure -> S03, not the gate [R 2026-11-25]. Queries split into batches (a filter breaks above ~22 IDs) | over threshold => report-only run |
| Hardware errors | WHEA-Logger 18 fatal; 17, 19, 47 corrected (Warning); WHEA 1 unverified; Dell reports harmless 17 on 12th-gen Intel laptops [R 2026-11-25, community-level] | fatal WHEA => report-only run |
| Unexpected shutdowns | Kernel-Power 41 (BugcheckCode is DECIMAL; nonzero PowerButtonTimestamp = power button held), EventLog 6008 [R 2026-11-25] | counted, passed to S03 |
| RAM speed (#23) | Win32_PhysicalMemory Speed vs ConfiguredClockSpeed (SMBIOS Type 17; values are MT/s despite the doc's units; ConfiguredClockSpeed needs Win10+) [R 2026-11-25] | report only. "Rated = JEDEC, not XMP" wording is unsourced; verify vs CPU-Z before using it |
| Battery (#24) | `powercfg /batteryreport /xml`: BatteryReport/Batteries/Battery/{DesignCapacity, FullChargeCapacity, CycleCount}; two batteries = array; CycleCount may be missing [R 2026-11-25] | report only; > 40% wear = "replace" |

Disk identity for history: NVMe `SerialNumber` returns the EUI/NGUID; key on `AdapterSerialNumber` (the printed serial), falling back to SerialNumber, plus FriendlyName and Size [R 2026-11-25].

Scope: internal fixed disks only. External/USB disks are listed but never gate
the run, and the tool's own stick is excluded.

### S03 Diagnose (read-only)
1. Event logs, last 30 days (configurable): System + Application, Levels Critical/Error, grouped by provider + event ID with counts and the last occurrence.
2. Reliability Monitor: `Win32_ReliabilityRecords` [K; can be slow].
3. Device Manager: `Win32_PnPEntity` where ConfigManagerErrorCode != 0, plus hardware IDs.
4. Blue screens (#18): BugCheck event 1001 (code + parameters + dump path). Each minidump in `C:\Windows\Minidump` is analysed with `cdb.exe -z <dump> -c "!analyze -v; q"` using a symbol cache on the stick [K, verify P8]. MODULE_NAME / IMAGE_NAME / BUGCHECK_CODE are extracted and mapped to the owning driver package and device.
5. Windows Update history: WUA `QueryHistory` with ResultCode and HResult per entry.
   [R 2026-11-25]: code meanings from Microsoft's Device Manager error-code table (the WMI doc covers 0-31 only); code 45 (not present) is benign, 22 (disabled) informational; `Get-PnpDevice -PresentOnly`. cdb: `cdb -z <dump> -y srv*<stick>\Symbols*https://msdl.microsoft.com/download/symbols -logou <log> -c "!analyze -v -xml -xmf <file>; q"` (XML output is safer to parse); documented fields MODULE_NAME, IMAGE_NAME, BUCKET_ID, BUGCHECK_STR; offline -> event 1001 + Kernel-Power 41. cdb licence for stick carriage unverified.
6. Services: StartMode Auto and State Stopped, minus an ignore list of services that legitimately stop. Starter list = Zabbix official Windows template exclusions (28 entries, incl. per-user `CDPUserSvc_`/`cbdhsvc_` prefixes), plus trigger-start services (`sc qtriggerinfo`) and delayed-start services (`Win32_Service.DelayedAutoStart`) within ~10 min of boot. BITS, wuauserv and DoSvc are rule targets and are NOT ignored outright [R 2026-11-25].
7. Integrity (#8): `DISM /Online /Cleanup-Image /ScanHealth`, then `sfc /verifyonly`. SFC console output is UTF-16 with nulls when captured [K], so results are parsed from `C:\Windows\Logs\CBS\CBS.log` lines written during this run window.
8. Signature audit (#9), scope: drivers loaded/installed, service binaries, autostart targets, executables in user-writable locations (`%TEMP%`, `%APPDATA%`, `%LOCALAPPDATA%`, `C:\ProgramData`, `C:\Users\Public`). `Get-AuthenticodeSignature` first: in PS 5.1 it DOES check catalog signatures and exposes `SignatureType` and `IsOSBinary` [R 2026-11-25, corrects v1.0]. Sysinternals `sigcheck` (bundled; personal use allowed) stays as a backstop. Current sigcheck says Win11+ only: test on Win10 22H2 and pin an older build if needed [R].
9. Winbindex (#11): only for files that are still unsigned/invalid after step 8 AND sit in Windows system directories. Data URL `https://winbindex.m417z.com/data/by_filename_compressed/<filename>.json.gz`: gzip JSON keyed by lowercase SHA256; entry `fileInfo` (sha256, size, version, signingStatus...) + `windowsVersions` (BASE or KBxxxxxxx). Look up by SHA256 only; IGNORE `signingStatus` (catalog-signed files show "Unsigned"). Coverage includes base ISO files. No stated rate limit: cache per filename on the stick [R 2026-11-25, settles the P9 [U]]. Result per file: match / no match / not indexed. All results go to the Decision Queue with a "grain of salt" note. Never deleted, never quarantined.
10. Persistence audit (#13), report only: services; scheduled tasks (actions + run-as); Run/RunOnce (HKLM, HKCU, WOW6432Node); Startup folders; WMI subscriptions (`root\subscription` filters/consumers/bindings); Winlogon Shell/Userinit; IFEO Debugger; AppInit_DLLs; browser extensions (Chrome, Edge, Firefox profiles). Flags: unsigned, user-writable path, missing target, suspicious command lines (encoded PowerShell, mshta, rundll32/regsvr32 with URLs, wscript/cscript from temp).
11. Tamper audit (#14), report only, labelled "may be legitimate": Defender exclusions (paths/processes/extensions; can be hidden even from an elevated admin by `HideExclusionsFromLocalAdmins` -> registry read fallback), hosts file non-default lines (default file is all comments), WinINET proxy / PAC URL (per user) and WinHTTP proxy (`netsh winhttp show advproxy`; `show proxy` is deprecated), DNS servers per adapter, members of local Administrators (by SID S-1-5-32-544; `Get-LocalGroupMember` throws on orphaned/Azure AD SIDs, so an ADSI WinNT fallback is required) [R 2026-11-25].
12. Norton detection (#35): uninstall registry (both views) by DisplayName/Publisher patterns in `config\norton-signatures.json`, services, `root\SecurityCenter2 AntiVirusProduct`.
13. Defender state: `Get-MpComputerStatus` (AMRunningMode, signature age).
14. Current DNS per adapter, privacy settings current values, firewall rules snapshot (for S11), winget upgrade list (for S10 planning), Windows.old presence + `DISM /Online /Get-OSUninstallWindow` [D].
15. Rule engine: match findings to rules -> **Fix Plan** (ordered, with guardrail evaluation). In `-Audit`, the run ends here and goes to S15.

### S04 Snapshot (first write stage) (#28, #1)
1. Detection [R 2026-11-25]: the WMI `SystemRestore` class has NO enabled flag and an empty `Get-ComputerRestorePoint` is ambiguous. Order: policy `HKLM\Software\Policies\Microsoft\Windows NT\SystemRestore\DisableSR` set -> exit 3, do not enable; then read `SPP\Clients` for C: (format unverified); a created-and-verified point is the final proof. If off on C:, enable it (`Enable-ComputerRestore`) and log it as a change; enabling is not instant, so wait/retry before step 3. It stays enabled after the run.
2. Set `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore\SystemRestorePointCreationFrequency = 0` (DWORD, minutes) for the run. The value does NOT exist by default (Windows behaves as 1440) [R 2026-11-25]. Record whether it existed; S15 DELETES it if it was absent, else restores the old value.
3. Capture the highest existing restore-point SequenceNumber, then `Checkpoint-Computer -Description "AutoUpdateTool <runId>" -RestorePointType MODIFY_SETTINGS` (value 12; PS 5.1 client only). A frequency-blocked call reports success and returns the OLD point, likely as a WARNING, so `-ErrorAction Stop` won't catch it [R].
4. **Verify**: newest entry matches the description, was created in the last 5 minutes, AND has a SequenceNumber above the pre-run maximum. Not found => **abort all write stages** (exit 3). Note: Win11 24H2+ keeps points 60 days, and since July 2026 an older point must pass a security check to be usable [R].
5. Exports into `logs\<run>\snapshot\`:
   - `winget export -o apps_before.json --include-versions --accept-source-agreements --disable-interactivity` (#1); apps not from any source are omitted with a warning [R 2026-11-25]
   - `pnputil /export-driver * drivers\` (Win10 1607+, so 19045 and 26xxx; third-party packages; stick space checked first) [R 2026-11-25]
   - `netsh advfirewall export firewall_before.wfw` (FULL-policy fallback only: import replaces the whole policy) PLUS `firewall_rules_before.json` with every rule's full properties for per-rule undo [R 2026-11-25]
   - DNS per adapter -> JSON. Static vs DHCP from registry `Tcpip\Parameters\Interfaces\{GUID}`: non-empty `NameServer` = static (wins over `DhcpNameServer`); `Get-NetIPInterface` DHCP flag is about the IP, NOT DNS [R 2026-11-25]
   - Active power scheme GUID; service start types incl. delayed start from `Win32_Service.DelayedAutoStart` (PS 5.1 Get-Service can't show it); `reg export` of every key a planned rule will touch, plus a list of keys/values that did NOT exist (reg import never deletes, so undo must) [R 2026-11-25]
6. Every export is checked: the file exists and is non-empty; JSON parses.

### S05 Norton removal (#35)
Section 7.2.

### S06 Basic performance (fast, low risk, speeds later stages)
| Action | Detail | Restored at S15 |
|---|---|---|
| Temp cleanup | current user `%TEMP%` and `C:\Windows\Temp`; files older than 48 h AND older than the ORIGINAL run start (so resumed runs / S05 files survive); manual walk, skip reparse points, delete file by file (PS 5.1 `Remove-Item -Recurse` mishandles symlinks); locked files skipped and logged; count + bytes logged [R 2026-11-25] | no (deleted) |
| Power plan | High performance `8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c` for the run (laptops on AC only) [D]. Modern Standby devices (`powercfg /a` "S0 Low Power Idle") only allow Balanced: do NOT duplicatescheme High performance; set the Best performance overlay `ded574b5-45a0-4f42-8737-46345c09c238` (Balanced active, per AC/DC) via undocumented powrprof `PowerSetActiveOverlayScheme` [R 2026-11-25; setter unverified on 24H2/25H2]. Energy saver on 24H2+ blocks mode changes. S15 restores scheme first, then the "actual" overlay | **yes** |
| Retrim | `Optimize-Volume -ReTrim` on drive-lettered NTFS/ReFS volumes on internal non-USB SSDs only. Low value: Windows already retrims weekly [R 2026-11-25] | n/a |
| Pause indexing | stop WSearch WITHOUT changing its start type (default Automatic (Delayed Start)); stop again after each reboot. Benefit unproven; S06 stage timings will show whether it helps [R 2026-11-25] | **yes** (start) |

Open: the operator's own manual routine (D-01) may add items here.

### S07 Defender (#15)
1. If Defender is in passive or disabled mode because another antivirus is registered, skip and report.
2. `Update-MpSignature`, then verify the signature age is now < 24 h, computed in HOURS from `AntivirusSignatureLastUpdated` (null = never). `AntivirusSignatureAge` counts whole days and 65535 = never, so it is not used [R 2026-11-25]. Fallback: `MpCmdRun.exe -SignatureUpdate -MMPC` from the newest `ProgramData\Microsoft\Windows Defender\Platform\<ver>`.
3. `Start-MpScan -ScanType QuickScan`; read `Get-MpThreatDetection` for this run window; record each threat and Defender's own action. The tool adds no action of its own.

### S08 Advanced repair (rule engine + guardrails)
Bottom-up order. Each step runs only if S03 found the fault it fixes:
1. Component store: `DISM /Online /Cleanup-Image /RestoreHealth`, then `sfc /scannow`; verify with ScanHealth + verifyonly.
   DISM repairs from Windows Update by default, so when both faults exist the WU reset (step 2) runs first; this is an explicit exception to guardrail 2 [R 2026-11-25]. A broken WU gives 0x800F0906; a local source only works if it matches version, edition, language and CU level (else 0x800F081F) -> fallback is "in-place repair install needed" in the report [R].
2. Windows Update components, if WU history shows known component errors (Microsoft procedure, 2026-02-12) [R 2026-11-25]: FIRST save WU history evidence to stick state (the reset empties it and guardrail 6 needs it); stop bits, wuauserv, cryptsvc only; delete `qmgr*.dat`; RENAME `SoftwareDistribution\DataStore`, `SoftwareDistribution\Download` and `catroot2` to `.aut-<runId>`; start services; verify a WUA search succeeds. The optional `sc sdset`, regsvr32 and winsock steps of Microsoft's article are NOT used.
3. Services: start stopped Auto services (not on the ignore list; some, e.g. edgeupdate, stop by design and would trip the kill switch); verify Running after 60 s.
4. Device Manager (#19): `pnputil /scan-devices` (Win10 2004+), re-check the code; then WUA driver search; `DriverHardwareID` may be a hardware OR compatible ID, so match against both device ID lists and auto-install only on a HARDWARE-ID match; install that driver only; verify the code is cleared [R 2026-11-25].
5. Network (#21): `ipconfig /flushdns`; `w32tm /resync` (no `/force` switch; W32Time must be running; non-domain PCs won't correct offsets > 15 h, so the fix widens MaxPos/MaxNegPhaseCorrection for the resync and puts them back) if the offset is over 60 s or time sync is switched off; [OP 2026-12-04] time servers by IP first (`settings.json` `time.ntp_servers`: NIST 129.6.15.28, 129.6.15.29, then time.windows.com), and time + DNS run FIRST, right after S04; winsock reset / `netsh int ip reset` ONLY if a connectivity rule fires: `int ip reset` WIPES static IP and gateway settings, so the S04 snapshot must be restored after it; both need a reboot -> resume [R 2026-11-25].
6. Driver Store cleanup (#20): from `Get-WindowsDriver -Online` (structured; pnputil text is localized), group by original INF name + provider + class; keep the newest version, every package in use, packages for currently-unplugged devices (docks, printers), boot-critical packages, and printer/network/antivirus classes; each package is in the S04 driver export before deletion; `pnputil /delete-driver oemNN.inf` WITHOUT `/force` (Microsoft: `/force` deletes "even when it is in use by devices"); decide by exit code, not message text [R 2026-11-25].

### S09 Configure
Privacy (#36) and DNS (#21): section 8.

### S10 Updates
Order: **winget -> Patch My PC -> Store -> Windows Update (software) -> OEM driver tool -> Windows Update (drivers)**. Detail in `02_ROADMAP.md` P3, P4, P14, P15.

### S11 Firewall reconcile (#7)
Section 7.1.

### S12 Verify (read-only)
Re-run winget upgrade list, a WUA search, the OEM tool scan, Device Manager, S03 event and integrity checks for the run window, privacy read-back, DNS resolution. Compare with S03:
FIXED / UNCHANGED / NEW / REGRESSED. `winget export -o apps_after.json`.

### S13 Cleanup gate (read-only)
Deep cleanup is allowed only if ALL hold:
1. S12 shows no NEW or REGRESSED errors and no unresolved Critical findings.
2. No feature update was installed in THIS run (Windows.old is never removed in the same run that created it).
3. No update installed this run is failing or flagged.
4. Health gate S02 passed.
If Windows.old exists and its rollback window is still open, it is removed only
if 1-4 hold. Otherwise it is kept and the reason logged. "Still open" =
Windows.old exists AND `DISM /Online /Get-OSUninstallWindow` succeeds AND the
days since the upgrade are fewer than the returned window. The command returns
the window LENGTH (default 10, range 2-60), not the days left, so the v1.0 test
"> 0 days" was wrong [R 2026-11-25].
5. (added) If a cumulative update was installed this run, `StartComponentCleanup`
   is skipped this run (it bypasses the 30-day grace period; uninstallability of
   same-run updates is unverified) [R 2026-11-25].

### S14 Deep cleanup
- `cleanmgr /sagerun:<N>` with the tool's own StateFlags profile from `config\cleanmgr-profile.json`, written to `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches\*\StateFlags<NNNN>` (DWORD 2 = run, 0 = skip; 4-digit N <= 9999, use a unique one e.g. 4217) [D]. The profile's StateFlags values are removed afterwards. [R 2026-11-25]:
  - `/sagerun` runs on EVERY drive (`/d` is ignored), including the stick and externals.
  - Write 0 to every handler not on the allowlist. NEVER on: Recycle Bin, DownloadsFolder, User file versions, Offline Files, Old ChkDsk Files, Windows ESD installation files. Left out: Update Cleanup (DISM covers it), Device Driver Packages (S08 covers it), minidumps unless S03 archived them. Gate-only: Previous Installations, Upgrade Discarded Files.
  - Completion = wait for BOTH `cleanmgr.exe` and `dismhost.exe` to exit; a known bug can hang cleanmgr at 100% until input, so only a hung cleanmgr may be stopped, never dismhost.
  - cleanmgr is not deprecated (absent from Microsoft's 2026-11-11 deprecated list).
- `DISM /Online /Cleanup-Image /StartComponentCleanup` (NEVER `/ResetBase`).
- HDD defrag: `Optimize-Volume -Defrag` on internal HDDs only. MediaType `Unspecified` is skipped [V 2026-11-25: three USB disks reported Unspecified]. External drives and the stick are never touched.
- Free space before/after recorded.

### S15 Finalize
1. Restore run-only settings: power plan (scheme, then overlay), WSearch, restore-point frequency value (DELETE it if it did not exist before the run) [R 2026-11-25].
2. Remove the resume logon task and `C:\ProgramData\AutoUpdateTool\` if the run is complete.
3. Write `summary.json`; print the console summary.
4. Show the **Operator Decision Queue** (R2). Unanswered items persist in stick state.
5. Exit with the tool's exit code (10.4).

## 7. Feature behaviour specs that need extra precision

### 7.1 Firewall reconcile (#7): "open if new, blocked if already blocked"
For each app UPDATED in S10 (old path P_old, new path P_new, from install
location before/after):

| Case | Before update | After update | Action |
|---|---|---|---|
| A | P_old allowed or no rule; app worked | a rule BLOCKS P_new | the block came from the version path change -> DISABLE the block (not delete) and add an ALLOW matching the old rule's direction/profile/protocol |
| B | P_old BLOCKED (operator's choice) | P_new has no rule or ALLOW | create a BLOCK for P_new matching the old rule (keep the user's intent) |
| C | app is brand new (no P_old) | a rule blocks it | "open if new" -> DISABLE the block and add an ALLOW, **outbound only** |

[R 2026-11-25] Block rules always beat allow rules (Microsoft), so an allow alone
does nothing in A/C. Rules are read in bulk (`Get-NetFirewallRule -All` +
`Get-NetFirewallApplicationFilter -All`, ActiveStore, joined in memory; Program
paths expanded from `%ProgramFiles%` etc. and compared case-insensitively).
Program rules need full paths (no wildcard/folder rules). Tool rules use a fixed
`-Name` prefix and `-Group` (DisplayName is not unique).
| D | anything | no rules reference either path | nothing |

- Inbound rules are only ever MIRRORED from the old path (cases A/B). A new inbound allow is never created.
- Detected third-party firewall manager (e.g. Windows Firewall Control, which wrote the WebView2 block on .209 [I .209 handoff 2026-08-26]) -> changes are still applied, but the report warns that the manager may re-create its rule. Its own settings are the real fix.
- Windows Firewall Control (v6.41, 2026-11-22; UI process `wfcUI.exe`) "Secure Rules" can disable rules added by others, including this tool's. simplewall/TinyWall block outside Windows Firewall rules and are invisible to the inventory: detect and warn [R 2026-11-25].
- Every created/removed/disabled rule is logged with full properties. Revert is PER RULE from `firewall_rules_before.json` (Remove/Set/New). `firewall_before.wfw` is a full-policy fallback only, because import replaces the whole policy [R 2026-11-25, corrects v1.0].
- Authorship [R 2026-11-25, partly corrects v1.0]: the rule object has no author field, but the firewall event log records the creating program and user when a rule is added (event 2004, or 2071/2097 on newer builds; which ID per build is unverified). Use it while the events exist; otherwise the old-path rule's state is the proxy for the operator's intent.

### 7.2 Norton removal (#35)
1. Detect (S03). Not present -> stage skipped.
2. Norton Family present -> remove it FIRST [D: Norton guidance]. Its uninstall asks for the PARENT ACCOUNT email and password (operator types them; the tool never handles them), and needs a restart before the remover runs. The remover does not remove Family [R 2026-11-25].
3. Attempt order: (a) the product's registered `QuietUninstallString`, if present; (b) its `UninstallString` (pattern `...NortonInstaller\{0C55C096-...}\<N360|NGC>\...\InstStub.exe /X /ARP` [D-community]) with silent switches, ONLY if a switch is verified in P11 [U: none documented or reported]; (c) "Norton 360 Remover" (norton.com/nortonremover; Remove -> Uninstall -> Restart Now; GUI only, may ask for a verification code). If (a) and (b) fail, the tool launches it and queues "complete Norton removal in the window". **Correction [R 2026-11-25]: with Family present there are at least TWO interactive steps and possibly two restarts, not one.** Norton Private Browser is not removed by the remover and needs its own uninstall.
4. Restart is required [D, three Norton pages] -> resume (#30).
   Detection rule: DisplayName must START WITH "Norton". Publisher "Gen Digital" alone would match Avast/AVG; "Symantec" alone would match Symantec Endpoint Protection [R 2026-11-25].
5. Verify after resume: no Norton uninstall entries/services; SecurityCenter2 shows Defender (a leftover Norton entry in SecurityCenter2 is a WARNING, not a failure: removed AVs can stay listed); Defender AMRunningMode = Normal (Defender re-enables itself after removal; Microsoft gives no timing; with Smart App Control on it shows Passive while Norton is installed). If Defender does not come back -> Critical finding; the tool does NOT apply the community fix of deleting policy trees [R 2026-11-25].
6. Warn in the report: Norton Password Manager / cloud backup data is tied to the Norton account, not the machine.
Other Gen Digital brands (Avast, AVG, Avira) are NOT included. [OP: "any Norton products"]

### 7.3 BitLocker refusal (#17)
- Any internal volume encrypted, including suspended protection and decryption in progress -> exit 2.
- Message: which volumes, their status and `EncryptionPercentage`, and the instruction: Home: Settings > Privacy & security > Device encryption > Off. Pro: Control Panel > BitLocker Drive Encryption ("Manage BitLocker") > Turn off BitLocker (NOT Settings > Privacy & security) [R 2026-11-25, corrects v1.0]. Settings shows no decryption progress, so the tool shows the percentage itself; wait for 100% decrypted; re-run. Win10 Settings path unverified.
- The tool never runs `manage-bde -off` / `Disable-BitLocker` itself.
- Recorded in stick state so the next run shows the history.

## 8. Configuration specs

### 8.1 DNS rule (#21)
For each adapter that is Up, physical (not Hyper-V/VPN/Tailscale/VirtualBox/loopback), with a default gateway:
1. "Local-network DNS" = ANY configured DNS server is private (corrected from "every" [R 2026-11-25]: a router advertising an ISP IPv6 resolver beside the Pi-hole would otherwise make home look public and overwrite the Pi-hole). Private: IPv4 10/8, 172.16/12, 192.168/16, 169.254/16, 127/8; IPv6 fc00::/7, fe80::/10, ::1; or the gateway itself. NOT private: 100.64/10 (carrier/hotel shared space). Windows `fec0:0:0:ffff::1-3` placeholders are ignored [unverified].
2. If local -> leave it alone (e.g. Pi-hole 192.168.2.3 at home [I handoffs]).
3. If any server is public, or none is configured -> set the tool's DNS. **[OP 2026-12-04] "DNS server is 8.8.8.8 as a default until user changes it"**: `settings.json` `dns.servers_ipv4` = `8.8.8.8`, `8.8.4.4`; IPv6 `2001:4860:4860::8888`, `::8844` only if the adapter has a global IPv6 address. (Until 2026-12-04 this was OpenDNS `208.67.222.222`, `208.67.220.220`; the notes below on OpenDNS are history.) Dead DNS: an adapter whose DNS does not answer goes back to the network's DHCP DNS, else to the default DNS when that answers (laptops too), in the S04 time/DNS step.
   [R 2026-11-25]: IPv4 confirmed on OpenDNS's page; IPv6 only weakly confirmed, and OpenDNS dashboard filtering reportedly doesn't apply over IPv6. OpenDNS is NOT in Windows' built-in DoH list (Cloudflare, Google, Quad9 only): replacing one of those silently drops encrypted DNS, so the report says so.
4. Verify: `Resolve-DnsName` of 3 known names against each new server. Any failure -> revert that adapter to its snapshot (DHCP or the prior static set).
5. Before-state is in the S04 snapshot.
- **OPEN D-02**: on a laptop, a static DNS stays on the adapter. Set while away (hotel DNS = public) and it overrides Pi-hole when back home, and can break hotel/airport captive portals. Pending the operator's choice, the default is: **apply on desktops; on laptops, report only.**

### 8.2 Privacy (#36): maximum, within these limits
- Settings are data, not code: `config\privacy.json`. Each entry: id, path, name, type, value, scope (HKLM policy / HKCU / service / scheduled task), editions it takes effect on, what it disables, what it may break, source.
- Facts [D]: on Home and Pro the lowest diagnostic level is "Required". `AllowTelemetry=0` only takes effect on Enterprise/Education/Server. The tool sets the edition's floor and reports that Home/Pro can't reach zero.
- Applied areas (draft list, finalized in P13): diagnostic data floor + optional diagnostic data off; DiagTrack (Connected User Experiences and Telemetry) service disabled; telemetry scheduled tasks (the set applied to .209 on 2026-08-26: Consolidator, UsbCeip, DmClient, DmClientOnScenarioDownload [I .209 handoff]); advertising ID; tailored experiences; activity history; feedback prompts; tips/suggestions/"consumer experiences"; Start/Search web and Bing results; inking and typing personalization; online speech recognition; Recall / AI data analysis; Copilot where a policy exists; Delivery Optimization limited to LAN peers.
- **Never changed** (security/function floor): Windows Update service, Defender real-time and cloud protection, SmartScreen, firewall, time service, activation. App camera/microphone permissions are not blanket-disabled.
- **OPEN D-04** boundary items: location services (off breaks automatic time zone and Find My Device); Defender automatic sample submission (off reduces protection slightly). Defaults pending: location OFF, sample submission "send safe samples" (unchanged).
- Feature updates may reset settings [D-community; only partly official, R 2026-11-25] -> S12 reads every value back, and every run re-applies. Reverted values are logged as DRIFT and re-applied, not flagged RECURRING (guardrail 6). Add `DisablePrivacyExperience=1` so the post-upgrade privacy screen doesn't push defaults back.
- [R 2026-11-25] corrections for `privacy.json`:
  - Write `AllowTelemetry=1` on Home/Pro (0 is treated as 1 there; writing 0 would read back 0 and falsely report zero).
  - Enterprise/Education ONLY (no effect on Home/Pro): DisableWindowsConsumerFeatures, DisableSoftLanding, Spotlight policies, DisableCloudOptimizedContent, ConnectedSearchUseWeb, RemoveMicrosoftCopilotApp. On Home/Pro use the per-user HKCU equivalents and report "not effective on this edition".
  - Correct name is `AllowDeviceNameInDiagnosticData` (default already does not send the name).
  - Copilot on Home/Pro: only the deprecated TurnOffWindowsCopilot (old pane). Removing the app package is an operator opt-in with no undo.
  - Recall: `AllowRecallEnablement=0` + `DisableAIDataAnalysis=1` need Win11 24H2 build 26100.3915+; needs a restart.
  - DisableOneSettingsDownloads: Win11 21H2+, opt-in only (Microsoft warns apps may break; tied to safeguard-hold data).
  - Delivery Optimization: 1 (LAN) is already default; 99 = no DO cloud; NEVER 100 (deprecated on Win11, breaks downloads).
  - Do NOT disable the Compatibility Appraiser or ProgramDataUpdater tasks (they feed feature-update safeguard holds and re-enable themselves) or WerSvc (S03 crash analysis needs it).
  - Defender `SubmitSamplesConsent` (0 prompt, 1 safe [default], 2 never, 3 all): READ ONLY; Tamper Protection ignores policy writes; MAPS never touched.
  - Whether Home honours the Pro-documented policies is undocumented: the Home VM test checks behaviour, not just the stored value.

## 9. Repair guardrails (#27), mandatory for every write rule

1. **Preconditions** declared per rule; any failure -> skip + report.
2. **Declared `touches`**; two faults touching the same component -> neither is auto-fixed, both reported.
3. **Time, DNS, then bottom-up**: time -> DNS -> hardware -> storage -> OS integrity -> services -> drivers -> network -> apps; re-diagnose before moving up a layer. [OP 2026-12-04] "fix the time sync first because a lot of other things depend on an accurate clock. fix the dns after the time sync because all web services depend on DNS." Time and DNS repairs run right after the S04 restore point and snapshot, before S05-S08 (docs\DECISIONS.md).
4. **One fix at a time**, with a re-check between fixes.
5. **Verify or revert**: a failed verify, or NEW errors after the fix -> restore the before-state, mark the rule failed for this machine (stick state).
6. **No loops**: a fault that returns after a fix in a previous run is not re-fixed. Reported as RECURRING.
7. **Kill switch**: 2 failed fixes in a run -> all repair stops. Updates still run only if the failures were not in OS integrity or storage.
8. **Report-only tier** for hardware, BIOS, partitions, boot config, tamper/persistence/signature findings.
9. Rules are JSON with a FIXED set of detector and fixer types implemented in code. Rule files cannot contain executable code.

## 10. Logging and evidence (#29)

### 10.1 Files per run (`logs\<HOST>_<yyyyMMdd-HHmmss>\`)
| File | Content |
|---|---|
| `events.jsonl` | THE log: one JSON object per line, appended immediately (survives a crash or power loss) |
| `summary.json` | derived at S15: counts, findings, changes, fixes, decisions, exit code |
| `snapshot\` | S04 exports (apps, drivers, firewall, DNS, registry, power, services) |
| `artifacts\` | raw outputs that back up a conclusion: DISM/SFC excerpts, cdb analyses, winget/DCU output, battery XML |
| `console.txt` | `Start-Transcript` of the console |

### 10.2 Event schema (every line)
`ts` (ISO-8601 UTC), `run_id`, `seq`, `stage`, `module`, `kind`
(`found` | `touched` | `fixed` | `failed` | `skipped` | `decision` | `info` | `error`),
`target` (what: path / key / service / package / device), `before`, `after`,
`method` (exact command or API), `exit_code`, `duration_ms`, `evidence`
(artifact file), `revert` (how to undo), `rule_id`, `message`.

Rules: every write logs `before` and `after`. Every conclusion cites
`evidence`. **No secret values are ever logged** (master instructions 6.10):
for passwords, keys and tokens, the location and presence are logged, never
the value.

### 10.3 Before/after measurements
Boot time (Diagnostics-Performance event 100, last value; reportedly not logged after Win10 20H2, so a missing event = "unavailable" [R 2026-11-25]), free space per
internal volume, startup entry count, failed-service count, error event count
(7 days), Device Manager problem count, pending updates count (winget / WU /
OEM). Recorded in S03 and S12. The summary shows the deltas. A single
measurement is labelled as such (master instructions 10.4).

### 10.4 Tool exit codes
| Code | Meaning |
|---|---|
| 0 | Completed, no reboot needed |
| 1 | Completed, reboot required (resume armed if stages remain) |
| 2 | Refused at a gate (no USB, not elevated, BitLocker, pending reboot, laptop on battery) |
| 3 | Aborted: restore point failed, kill switch, health gate (report-only run) |
| 4 | Internal error (bug); see events.jsonl |
| 5 | Audit run completed (no changes by design) |

## 11. Stick layout

```
AutoUpdateTool\                     (stick root, exFAT - never set a sector size)
  Start-AutoUpdate.cmd
  AutoUpdate.ps1                    orchestrator
  config\   settings.json  pins.json  privacy.json  cleanmgr-profile.json
            norton-signatures.json  service-ignore.json  firewall-managers.json
  rules\    *.json                  rule table
  src\Core\     Log  State  Guard  Exec  Config  Rules  Snapshot  Queue  Report
  src\Stages\   S00 ... S15
  src\Modules\  Winget PatchMyPC StoreApps WindowsUpdate OemDell OemLenovo OemHP
                Firewall Integrity Signatures Winbindex Persistence Tamper Defender
                Norton Dns Privacy Cleanup Performance DeviceManager BugCheck
                DriverStore Network Health
  tools\    <tool>\  + SOURCE.json (url, version, sha256, licence, date)
  state\machines\<BIOS-serial>\  history.json  trusted.json  queue.json  resume.json
  logs\
```
Development-only (never on a release stick): `dev\`, `tests\`, `build\`.
