# P10 Basic performance (stage S06; restore in S15): research notes

Scope: P10.2 temp cleanup, P10.3 power plan / power-mode overlay, P10.4 SSD retrim, P10.5 WSearch pause, plus evidence on which "performance tweaks" actually matter. Target: Windows PowerShell 5.1, elevated, from USB; Win10 22H2 + Win11 24H2/25H2 x64; Dell G16 7630 (probably Modern Standby).
Research date: 2026-11-25. Web research only. Nothing was run on any machine. Source numbers [n] refer to the source list at the end. Labels: [D-official] = Microsoft or Dell documentation; [D-community] = forum, Q&A or issue tracker.
P10.1 (operator routine D-01) is operator input and has no research content.

---

## P10.3 Power plans and Modern Standby power-mode overlays

### Takeaway
The High performance GUID `8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c` is CONFIRMED, and so are Balanced `381b4222-f694-41f0-9685-ff5bb260df2e` and Power saver `a1841308-3541-4fab-bc81-f71556f20b4a`. Microsoft states that Modern Standby devices "only allow the Balanced power plan, or power plans derived from Balanced". On those devices the supported lever is the Balanced-only power-mode overlay (Best performance = `ded574b5-45a0-4f42-8737-46345c09c238`). That overlay can only be set through undocumented powrprof.dll exports. No documented powercfg switch sets it. Do not re-add High performance with `/duplicatescheme` on Modern Standby machines, and never use the PlatformAoAcOverride hack.

### Cited Findings
**Scheme GUIDs and Modern Standby restriction**
- Power plan personalities: Power Saver `a1841308-3541-4fab-bc81-f71556f20b4a`, Balanced `381b4222-f694-41f0-9685-ff5bb260df2e`, High Performance `8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c`. Note on the same page: "Devices that support Modern Standby mode only allow the Balanced power plan, or power plans derived from Balanced." [D-official] [1]
- The power slider (power mode) appears only when Balanced, or a plan derived from Balanced, is active. Once the user picks Balanced, "there is no way for them to go back to using the High Performance plan from the UI, although it is possible from the cmd line (via powercfg)". This applies to the general (non-Modern-Standby) case. Upgrades leave existing High Performance or OEM plans in place. [D-official] [2]
- Microsoft's guidance to OEMs for high-performance devices such as gaming machines is to copy the High Performance settings into Balanced, and to tune the slider modes in firmware or a provisioning package. This is the intended route in place of shipping High Performance. [D-official] [2]
- A volunteer moderator on Microsoft Q&A says that on Modern Standby PCs only Balanced is available, and suggests "Best performance" power mode instead, "for essentially the same" result. The original poster found a fix (`reg add ... Control\Power /v PlatformAoAcOverride /d 0`, which disables Modern Standby) in a Dell Community thread. The moderators did not endorse it (2022-01-21). [D-community] [17]

**Overlay (power mode) GUIDs**
- Microsoft names the slider modes Battery Saver (DC only, and not an overlay default), Better Battery, Better Performance (the Windows default on both AC and DC) and Best Performance. GUIDs:
  - Better Battery: `961cc777-2547-4f9d-8174-7d86181b8a7a` (SchemeAlias BetterBatteryLifeOverlay)
  - Better Performance: in INF terms this is Balanced itself, `381B4222-F694-41F0-9685-FF5BB260DF2E`, so there is no separate overlay
  - Best Performance: `ded574b5-45a0-4f42-8737-46345c09c238` (MaxPerformanceOverlay)

  Provisioning settings DefaultOverlayAcPowerScheme and DefaultOverlayDcPowerScheme set the defaults separately for AC and DC. [D-official] [2]
- Overlays are "lite" plans. They carry only PPM (CPU) settings and power throttling, not disk or display timeouts. In Best Performance, all apps are opted out of power throttling. [D-official] [2]
- Windows 11 names the modes "Best power efficiency", "Balanced" and "Best performance". A Microsoft Community Support answer maps them to `961cc777-...`, an all-zero GUID, and `ded574b5-...`. The all-zero GUID in that answer is malformed (too many groups). [D-community] [16]

**Reading and setting the overlay**
- Documented powercfg can read overlay schemes (`powercfg /q <overlay_alias> [sub] [setting]`). If no overlay is named, "it will be assumed to be the currently active overlay scheme (if active) or the current power scheme". It can also write overlay values with `/setacvalueindex` and `/setdcvalueindex`, but only in SUB_PROCESSOR and SUB_GRAPHICS. The documented option list has no switch that makes an overlay active. [D-official] [3]
- The documented options the tool needs: `/list`, `/getactivescheme`, `/setactive <GUID>`, `/duplicatescheme <GUID> [destination_GUID]` (prints the new GUID; without a destination GUID a new random GUID is created), `/aliases`, `/export`, `/import`, `/availablesleepstates` (`/a`). [D-official] [3]
- Community PowerShell P/Invokes three undocumented powrprof.dll exports through Add-Type/DllImport. This works in PS 5.1, which needs no PS7-only feature.
  ```
  [DllImport("powrprof.dll", EntryPoint="PowerSetActiveOverlayScheme")]   int PowerSetActiveOverlayScheme(Guid OverlaySchemeGuid);
  [DllImport("powrprof.dll", EntryPoint="PowerGetActualOverlayScheme")]   int PowerGetActualOverlayScheme(out Guid ActualOverlayGuid);
  [DllImport("powrprof.dll", EntryPoint="PowerGetEffectiveOverlayScheme")] int PowerGetEffectiveOverlayScheme(out Guid EffectiveOverlayGuid);
  ```
  GUIDs used: better_battery `961cc777-...`; better_performance = all zeros (`00000000000000000000000000000000`, i.e. `[Guid]::Empty`); best_performance `ded574b5-...`. The thread (2023-03-29) has no accepted answer. Its only answer was deleted, and it does not say on which build the script was tested. [D-community] [15]
- A Microsoft Community Support agent proposed `powercfg /setacvalueindex scheme_current overlay ...` plus `powercfg /setactiveoverlay SCHEME_CURRENT` and `/getactiveoverlay`. A user replied that powercfg rejects `OVERLAY` and that `/setactiveoverlay` does not exist. The thread was not resolved (2025-01/02), so treat the method as unreliable. [D-community] [16]
- Since Win10 1809 there is an official effective-power-mode notification API in Powrprof.dll. V1 (1809) tracks the slider and battery saver. V2 (1903) adds game mode and Mixed Reality. It only reports the mode and cannot set it. [D-official] [4]

**Windows 11 24H2+ Energy saver**
- Energy saver "replaces battery saver and exists on Windows 11 24H2 and later". The user can set it to run always, even on AC. While it is on, "Users cannot change the power mode in Windows Settings". Brightness drops 30% and transparency is turned off. On low battery it also blocks non-critical Windows Update downloads and delays most scheduled tasks. Win10 and Win11 before 24H2 keep Battery saver, which is DC only. [D-official] [5]

**Detecting Modern Standby**
- `powercfg /a` prints `Standby (S0 Low Power Idle) Network Connected`, or `... Network Disconnected` when the NIC is not offload-capable. Either string means a Modern Standby system. [D-official] [6] The output text is localized, so parsing it is locale-dependent.
- Switching between S3 and Modern Standby "is not supported in Windows without a complete OS re-install", and a BIOS setting cannot do it. [D-official] [7] This supports the rule never to use CsEnabled or PlatformAoAcOverride.

**Microsoft's own performance advice**
- On Windows 11, set Power mode to Best performance. On Windows 10, pick the High performance plan. Microsoft warns that "Selecting Best performance increases power consumption" and that laptops run warmer. [D-official] [12]

**Dell G16 7630**
- Dell documents a G16 7630 / G15 5530 "laptop mode" that cuts GPU power when the laptop is tilted or moved. Dell treats it as working as designed (KB modified 2026-11-05). The KB does not cover Windows power modes or AWCC thermal modes. [D-official] [14]

### Inferences
- **Algorithm for S06 (PS 5.1):**
  1. Record before-state: `powercfg /getactivescheme` (parse the GUID with a regex so the output language does not matter); the actual overlay via `PowerGetActualOverlayScheme`; and the effective overlay via `PowerGetEffectiveOverlayScheme`, for the log only.
  2. Check AC power, as S01 already does.
  3. If the active scheme is Balanced (or derived from it) and the machine is Modern Standby, or High performance is missing from `/list`, call `PowerSetActiveOverlayScheme(ded574b5-...)`. Otherwise run `powercfg /setactive 8c5e7fda-...`.
  4. S15: restore the scheme with `/setactive <original GUID>` first, then the overlay with `PowerSetActiveOverlayScheme(<original actual overlay>)`, where all zeros means Better performance / Balanced. Read both back to verify.
- **Restore the "actual" overlay, not the "effective" one.** The effective mode can differ temporarily because of Energy saver, game mode and similar states [4][5]. Restoring the effective value could make a temporary state permanent.
- **AC vs DC.** The slider is stored separately for AC and DC [2]. The tool only runs on AC, so set and restore while on AC. If the laptop is unplugged between S06 and S15, the Set call may write to the DC slot. This is unverified and is listed under Gaps.
- **Energy saver on 24H2+.** If Energy saver is forced on while plugged in, changing the power mode may have no effect or be blocked [5]. Log the effective overlay after setting it and accept "not applied" as a non-fatal result.
- **Do not duplicate High performance on Modern Standby machines.**
  - Microsoft says these devices "only allow" Balanced-derived plans [1]. A duplicated plan is unsupported and may not show up.
  - `/duplicatescheme` creates a scheme with a new GUID [3]. That leaves a permanent extra plan the tool would have to delete in S15.
  - Best performance is Microsoft's own advice for performance [12].
- On non-Modern-Standby desktops where High performance exists, `/setactive 8c5e7fda-...` is documented and safe. If High performance is missing on an S3 machine, `/duplicatescheme 8c5e7fda-...` works there. It adds a persistent plan, so the tool would need to record and delete it.
- **Ultimate Performance.** None of the pages I read confirms its GUID (`e9a42b02-...`), and it is not in the official persona table [1]. The tool should not use it.

### Gaps
- PowerSetActiveOverlayScheme, PowerGetActualOverlayScheme and PowerGetEffectiveOverlayScheme are undocumented. I found no official page with their signatures, return codes, or whether they write the AC slot, the DC slot or both. I found no page showing that they work on 24H2/25H2.
- I found no page that confirms `powercfg /overlaysetactive` (named in the brief) or `/setactiveoverlay` in any Windows build. The second was reported as non-existent [16].
- I found no source for registry values that hold the overlay (from memory: `ActiveOverlayAcPowerScheme` / `ActiveOverlayDcPowerScheme` under `HKLM\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes`). This is unverified.
- I found nothing on how AWCC thermal modes on the G16 interact with the Windows power mode.
- The ElevenForum "Power mode via command line" thread and Winhelponline returned HTTP 403, so I could not read them.

---

## P10.4 Optimize-Volume -ReTrim

### Takeaway
Retrim is documented and harmless. Windows already runs it weekly through the Optimize Drives schedule, so a run-time retrim brings little benefit. Keep it, but treat it as low value. Run it only on drive-lettered NTFS/ReFS volumes on internal disks reporting MediaType SSD. Expect no output unless `-Verbose` is used.

### Cited Findings
- `-ReTrim` "Generates TRIM and Unmap hints for all currently unused sectors of the volume, notifying the underlying storage that the sectors are no longer needed and can be purged." [D-official] [8]
- Default operation by media type:
  - SSD with TRIM support: Retrim.
  - Thin-provisioned spaces and dynamic VHDs: Analyze + SlabConsolidate + Retrim.
  - "SSD without TRIM support, Removable FAT, Unknown": no operation. [D-official] [8]
- The cmdlet runs at low priority by default (`-NormalPriority` raises it). It returns no output by default. Example 1 uses `Optimize-Volume -DriveLetter H -ReTrim -Verbose`. Parameter sets accept DriveLetter, ObjectId, Path, FileSystemLabel, or an MSFT_Volume InputObject from the pipeline. `-AsJob` is available. It is a Storage-module CDXML cmdlet, which ships in PS 5.1. [D-official] [8]
- Windows optimizes drives once a week by default, and SSDs are "trimmed" by that schedule. The page covers both Win10 and Win11 and shows no differences. [D-official] [9]
- Microsoft's performance tips list "optimize drives" among general suggestions. [D-official] [12]

### Inferences
- Select volumes with `Get-Volume` where the DriveLetter is not null, the FileSystemType is NTFS or ReFS, and the DriveType is Fixed. Join to `Get-Partition` / `Get-Disk`, and keep only BusType other than USB, the disk is not the tool's stick, and `Get-PhysicalDisk` MediaType is `SSD`. Pass `-DriveLetter`.
- This avoids FAT32 EFI partitions and exFAT volumes. The doc lists only "Removable FAT" as a no-op and says nothing about fixed exFAT or FAT32 volumes, so do not rely on them working.
- Wrap the call in try/catch. Capture the verbose stream (`4>&1`) into the log. Before and after the call, record a timestamp and the volume's `LastRetrim` if available (see Gaps).
- NVMe drives need no special handling. The cmdlet works at the volume level and decides by media type [8].
- Usefulness: real-time TRIM plus the weekly retrim [9] mean a manual retrim mostly repeats work already done. It has no rollback impact, so the risk is close to zero, and so is the expected gain.

### Gaps
- No official source I read gives retrim duration. From memory it takes seconds to a few minutes; unverified.
- The pages I read do not say whether admin rights are required. The tool runs elevated anyway.
- I found no official statement on exFAT or FAT32 behaviour on fixed SSDs.
- I found no measured evidence that a manual retrim speeds up later update stages.

---

## P10.5 Pausing Windows Search (WSearch)

### Takeaway
The default start type, Automatic (Delayed Start), is CONFIRMED for Win10 and Win11. Stopping the service and restoring it is easy. However, Microsoft documents that the indexer already backs off when the CPU or disk is busy, and that it pauses during upgrades. Microsoft also discourages "optimizer" tools that disable it. The speed-up is unproven and probably marginal.

### Cited Findings
- Expected configuration: "Status: Running - Startup Type: Automatic (Delayed Start)". "Some anti-virus programs and 'Optimize your PC' applications disable the Windows Search service. We recommend that you don't run such applications if you want to use Search." [D-official] [10] (ms.date 2026-02-12)
- Microsoft's own sequence for maintaining the index database: `Sc config wsearch start=disabled`, `Net stop wsearch`, ..., `Sc config wsearch start=delayed-auto`, `Net start wsearch`. This is the documented restore pair. [D-official] [10]
- Built-in back-off, as described by Microsoft:
  - "Indexing speed is reduced because of user activity."
  - "If the disk or CPU use is high, the indexer stops running to maximize the resources for foreground activities."
  - It pauses on low battery.
  - "paused by an external application ... during Game mode or during an upgrade".
  - After an upgrade, "The service automatically pauses during an upgrade."
  - A pause made from Settings resumes after 15 minutes. [D-official] [10]
- Index sizes: a typical user has under 30,000 items and a power user up to 300,000. Problems start above 400,000, and the limit is 1 million. The database is `Windows.edb` on Win10 and `Windows.db` on Win11, under `C:\ProgramData\Microsoft\Search\Data\Applications\Windows`. [D-official] [10]

### Inferences
- **Implementation (PS 5.1):**
  1. Record `(Get-Service WSearch).Status` and the start mode. Use `Get-CimInstance Win32_Service -Filter "Name='WSearch'"` for StartMode, and the `DelayedAutostart` value under `HKLM\SYSTEM\CurrentControlSet\Services\WSearch`. In PS 5.1, `Get-Service` has no StartType "AutomaticDelayedStart"; that value appeared in PS 6+, so it is PS7-only.
  2. `Stop-Service WSearch -Force`.
  3. Do not change the start type.
  4. In S15, `Start-Service WSearch` if it was running before. Restore the start type only if it was changed, using `sc.exe config WSearch start= delayed-auto` (space after `=`).
- **Reboots and resume.** With an unchanged delayed-auto start type, WSearch restarts after every reboot. The resume path should stop it again after each reboot, rather than setting it to Disabled. Disabled would persist if the run crashed.
- **Side effects while stopped.** Start menu file results, Explorer search and Outlook (classic) Instant Search lose the index. They fall back to slow search or return incomplete results. This comes from general knowledge and secondary snippets; no page I read states it directly. It is harmless for an unattended run.
- **Benefit.** Because of the documented back-off [10], stopping WSearch mainly saves the work of indexing files that updates churn. That is probably small. Mark the benefit as unproven, and log the bytes and CPU used by SearchIndexer, if wanted, as evidence.

### Gaps
- I found no benchmark showing that stopping WSearch speeds up Windows Update, winget or DISM.
- The official page I read about stopping WSearch and Outlook is not relevant. KB 2768662 covers "Allow service to interact with desktop", not stopping the service. I found no official statement on the Outlook impact.

---

## P10.2 Temp cleanup

### Takeaway
The plan's rules are sound and should be kept: current user `%TEMP%` plus `C:\Windows\Temp`, files older than 48 h, locked files skipped. Add the following:
- enumerate with `Get-ChildItem -Force` and never recurse through reparse points;
- delete per file, and only then empty directories;
- never use `Remove-Item -Recurse` on a tree;
- log errors instead of using `-ErrorAction SilentlyContinue`.

The 48-hour filter is also what protects in-progress installers. That includes Norton removal (S05), which runs before S06 and may resume after a reboot.

### Cited Findings
- The PS 5.1 Remove-Item doc says `-Recurse` "has a known issue". Its example uses `Get-ChildItem ... -Recurse | Remove-Item` instead. With `-Recurse`, `-Exclude` only filters the top directory, so matching files in subfolders "are removed along with its parent directory". `-Force` is needed for hidden or read-only files and "can't override security restrictions". Deleting a non-empty folder without `-Recurse` prompts, and `-Confirm:$false` does not suppress the prompt. [D-official] [11] (ms.date 2026-08-10)
- PowerShell issue #621: Remove-Item treats a directory symbolic link as a real directory. Without `-Recurse` it asks to delete the link's "children". With `-Recurse` it fails with a reparse-tag mismatch. The fix shipped in 6.0.0-beta1, and a 2021 comment says Windows PowerShell 5.1 still errors on directory symlinks (not on junctions). [D-community] [18]
- Storage Sense "will clean up unnecessary temporary files". It works "on your system drive only", and files marked "Always keep on this device" are exempt. The page does not explain how Storage Sense handles in-use files. [D-official] [13]
- Microsoft's performance tips recommend clearing temporary files through Settings > System > Storage > Temporary files, Storage Sense, or Disk Cleanup. [D-official] [12]

### Inferences
- **Safe enumeration (PS 5.1).** Run
  `Get-ChildItem -LiteralPath $root -Force -Recurse -Attributes !ReparsePoint`.

  **Important:** `-Attributes !ReparsePoint` stops the listing from returning links, but `-Recurse` in 5.1 can still descend into a junction's target. The safer pattern is a manual stack-based walk that skips any directory where `($_.Attributes -band [IO.FileAttributes]::ReparsePoint)` is set. Then:
  1. delete files whose `LastWriteTime` and `CreationTime` are both older than 48 h, one at a time with `Remove-Item -LiteralPath -Force`, in try/catch;
  2. count a locked file as "skipped" (IOException / UnauthorizedAccessException);
  3. remove empty directories deepest-first, only if they are also older than 48 h.
- **Whose `%TEMP%`.** With UAC elevation of the same account, `$env:TEMP` is the operator's own profile temp. With over-the-shoulder elevation under a different admin account, it is that account's temp. If the resume logon task runs as SYSTEM, `$env:TEMP` points to a SYSTEM path (typically `C:\Windows\Temp` or `C:\Windows\SystemTemp` on newer builds; unverified). This comes from general knowledge, not from a page I read. Resolve the path once in S00, store it in run state, and log it.
- **Protecting work in progress.**
  - Exclude the tool's own working folders.
  - Exclude anything created since the run started. The 48 h filter covers this if the run is younger than 48 h, but a resumed run could be older. Compare against the original run start time as well.
  - Skip cleanup if `msiexec.exe`, `TrustedInstaller.exe` or `TiWorker.exe` is busy, or if the CBS `RebootPending` / `PendingFileRenameOperations` value lists paths under the temp roots. Pending-rename entries in temp mean a deferred installer operation. This is an inference; no source read covers it.
- Windows Update downloads go to `SoftwareDistribution`, not temp, so the risk from WU is low. winget and installers use `%TEMP%`. S06 runs before S10, so S10 downloads are not at risk inside the run.

### Gaps
- I found no documented case of an update breaking because of temp cleanup, and no specific community horror story. The search returned only generic cleanup scripts.
- I found no official statement on whether `Remove-Item -Recurse` in 5.1 follows NTFS junctions into their targets. The evidence is conflicting community reports [18]. Avoid relying on it.
- The SYSTEM-context temp path on 24H2+ (`C:\Windows\SystemTemp`) comes from memory and is unverified.

---

## Evidence: which tweaks matter vs placebo

### Takeaway
I found no rigorous recent benchmark showing that plan or mode changes, retrim or indexer pausing speed up an update or repair run. Microsoft's own list of performance tips puts updates, restart, startup apps, disk space, power mode, visual effects and malware scanning first. The owner's own measurement (delayed-start services made no boot difference) fits the general picture that most "tweaks" have small effects on modern hardware.

### Cited Findings
- Microsoft's tip list: install updates, restart, disable startup apps, free disk space (Storage Sense / Disk Cleanup), set Best performance / High performance, adjust visual effects, scan for malware, limit background apps, optimize drives. It says nothing about search indexing. [D-official] [12]
- Microsoft says Best Performance removes power throttling for all apps and raises PPM bias. It does not change disk or display timeouts. [D-official] [2] This is the one documented mechanism by which the power-mode change can speed up CPU-bound work such as DISM, SFC and installers.
- The indexer already yields to foreground load [10], so stopping it brings little.
- A Microsoft Tech Community thread (June 2026) asking for measured Balanced vs Best performance differences on Modern Standby laptops got no data, only an unquantified claim. [D-community] [19]

### Inferences
- In order of expected value for this tool:
  1. Power mode or plan on AC. There is a real mechanism [2], but the gain is probably small or moderate on a gaming laptop and depends on the workload.
  2. Temp cleanup. It frees space, and S01 gates on free space; it has little speed effect.
  3. WSearch stop. Marginal.
  4. Retrim. Close to none, because the weekly schedule already does it.
- The tool could log wall-clock time per stage, so the owner can compare runs with and without S06 and settle this from real data.

### Gaps
- I found no reputable-outlet benchmark (Tom's Hardware, Puget, Phoronix and so on) on Win11 24H2/25H2 comparing Balanced and Best performance for update or servicing workloads. The search results were forum anecdotes I did not read in full, so they are not cited.

---

## Verdicts on [K]/[U] facts and assumptions

| # | Plan item | Verdict | Evidence | Exact read-only on-machine test if unverified |
|---|---|---|---|---|
| V1 | High performance GUID `8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c` [K] (P10.3) | **CONFIRMED** | [1] [D-official] | - |
| V2 | Balanced `381b4222-f694-41f0-9685-ff5bb260df2e`, Power saver `a1841308-3541-4fab-bc81-f71556f20b4a` | **CONFIRMED** | [1] [D-official] | - |
| V3 | Ultimate Performance `e9a42b02-d5df-448d-aa00-03f14749eb61` | **STILL UNVERIFIED**; it is not in the official persona table [1]. Do not use. | none read | `reg query "HKLM\SYSTEM\CurrentControlSet\Control\Power\User\Default\PowerSchemes" /s /f e9a42b02` |
| V4 | "If the scheme is absent (Modern Standby devices)" | **CONFIRMED**, with refinement: Modern Standby devices "only allow" Balanced-derived plans [1]. Detect with `powercfg /a` showing "S0 Low Power Idle" [6]. Also check `/list` for the GUID, because on S3 machines a user can delete a plan too. | [1][6] [D-official] | `powercfg /a` and `powercfg /list` on the G16 |
| V5 | `/duplicatescheme` re-adds High performance on Modern Standby | **CORRECTED**: it is documented in general [3], but Microsoft says Modern Standby devices only allow Balanced-derived plans [1]. Community results are mixed and the Q&A fix needed PlatformAoAcOverride [17]. It creates a new GUID [3]. **Not advisable**; use the overlay instead. | [1][3][17] | - |
| V6 | "Modern Standby overlay path" = best-performance power mode [K, verify on G16] | **CONFIRMED** that the mechanism exists. GUID `ded574b5-...` [2], Microsoft recommends Best performance [12], and it is available only under Balanced [2]. **STILL UNVERIFIED** that the setter API works on the G16 / 24H2-25H2. | [2][12] [D-official]; [15] [D-community] | PS 5.1: Add-Type the `PowerGetActualOverlayScheme` and `PowerGetEffectiveOverlayScheme` P/Invokes from [15], then call them (read-only) and compare with Settings > Power mode. `powercfg /getactivescheme`. |
| V7 | Overlay-setting command `powercfg /overlaysetactive` (named in the brief) | **STILL UNVERIFIED**; no source found. A related `/setactiveoverlay` was reported as non-existent [16]. | [3][16] | `powercfg /?` and check the option list for "overlay" (read-only) |
| V8 | Better performance = "no overlay" (all-zero GUID) | **CONFIRMED (community)**; it is consistent with the official doc mapping Better Performance to Balanced itself [2] | [2][15] | read the actual overlay with the slider at the default (see V6) |
| V9 | Win11 24H2+ Energy saver can block power-mode changes | **CONFIRMED** | [5] [D-official] | Settings > System > Power & battery > Energy saver state; `PowerGetEffectiveOverlayScheme` |
| V10 | Retrim `Optimize-Volume -ReTrim` on internal SSD (MediaType SSD) [D] | **CONFIRMED** for the mechanism [8]. **CORRECTED** on value: Windows already retrims weekly [9], so the benefit is low. Add filters: drive letter present, NTFS/ReFS, not USB. | [8][9] [D-official] | `Get-PhysicalDisk \| Select FriendlyName,MediaType,BusType`; `Get-Volume \| Select DriveLetter,FileSystemType,DriveType`; Optimize Drives UI "Last analyzed or optimized" |
| V11 | Retrim on exFAT/FAT32 | **STILL UNVERIFIED**; only "Removable FAT" is documented as a no-op [8]. Exclude these volumes by rule. | [8] | `Optimize-Volume -DriveLetter X -Analyze -Verbose` is read-only per [8]; run it on an exFAT volume and read the message |
| V12 | Stop WSearch for the run [K]; restore "start + original start type" | **CONFIRMED** for the mechanism and the default Automatic (Delayed Start) [10]. **CORRECTED** on benefit: the indexer already backs off under load and during upgrades [10], and Microsoft discourages optimizer tools that disable it. Do not set it to Disabled; re-stop it after each reboot. | [10] [D-official] | `Get-CimInstance Win32_Service -Filter "Name='WSearch'" \| Select State,StartMode,DelayedAutoStart`; `reg query HKLM\SYSTEM\CurrentControlSet\Services\WSearch /v DelayedAutostart` |
| V13 | Temp cleanup: `%TEMP%` + `C:\Windows\Temp`, 48 h, lock skip | **CONFIRMED as safe practice, with additions**: no recursion through reparse points, delete per file, no `Remove-Item -Recurse` [11][18], and compare against the run start time across resumes | [11][13][18] | elevated vs non-elevated `$env:TEMP`; `Get-ChildItem $env:TEMP -Force -Attributes ReparsePoint -Recurse -Depth 3` (5.1 supports `-Depth`) |
| V14 | Laptops on AC only for High perf / overlay | **CONFIRMED** as prudent. Overlays are stored per AC/DC [2], and Microsoft warns about battery and heat [12]. | [2][12] | - |
| V15 | Power modes on Dell G16 interact with AWCC | **STILL UNVERIFIED**; Dell documents only "laptop mode" GPU limiting [14] | [14] | Note the AWCC thermal mode and the Windows power mode before and after a test set in Settings |

## Pitfalls and known bugs
1. powercfg output is localized. Parse GUIDs with a regex, never with English text. The same applies to the `powercfg /a` strings [6].
2. The overlay applies only while Balanced (or a plan derived from it) is active [2]. If S06 switches to High performance on an S3 machine, the overlay is irrelevant. Restore the scheme first, then the overlay.
3. Energy saver (24H2+) can lock the power mode [5]. Read the effective overlay after setting it and log the result as best-effort.
4. Undocumented powrprof exports can change without notice [15][16]. Wrap them in try/catch and check the HRESULT. On failure, leave the system unchanged and log "overlay not applied".
5. `/duplicatescheme` leaves a permanent new GUID [3]. Avoid it, or record it and delete it in S15.
6. Do not use the PlatformAoAcOverride or CsEnabled hacks. Switching the standby model is unsupported without a reinstall [7].
7. PS 5.1 `Remove-Item -Recurse` has a known issue and mishandles directory symlinks [11][18]. Use a manual walk.
8. `-Exclude` with `-Recurse` deletes matching files in subfolders [11].
9. `Get-Service` StartType "AutomaticDelayedStart" exists only in PS6+ (from memory). In 5.1, read `DelayedAutostart` from the registry or WMI.
10. `sc.exe` needs a space after `start=`. Call it as `sc.exe`, because in PowerShell `sc` is an alias for Set-Content.
11. Optimize-Volume returns nothing without `-Verbose` [8]. Capture stream 4 into the log.
12. Windows Search pause from Settings auto-resumes after 15 minutes [10]. A service stop does not, but a reboot restarts the service.

## Sources
| # | URL | Publisher | Type | Date | Establishes |
|---|---|---|---|---|---|
| 1 | https://learn.microsoft.com/en-us/windows/win32/power/power-policy-settings | Microsoft Learn | official | ms.date 2025-07-14 | Scheme GUIDs; Modern Standby allows only Balanced-derived plans |
| 2 | https://learn.microsoft.com/en-us/windows-hardware/customize/desktop/customize-power-slider | Microsoft Learn | official | 2019-10-18, upd. 2025-02-25 | Slider/overlay GUIDs; Balanced-only; AC/DC defaults; Best Performance disables power throttling |
| 3 | https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options | Microsoft Learn | official | 2017-10-27, upd. 2021-12-15 | powercfg options; overlay read/write limited to PPM/graphics; no documented overlay-activate switch |
| 4 | https://learn.microsoft.com/en-us/windows/win32/api/powersetting/nf-powersetting-powerregisterforeffectivepowermodenotifications | Microsoft Learn | official | upd. 2025-07-01 | Effective power mode API (1809/1903), read-only |
| 5 | https://learn.microsoft.com/en-us/windows-hardware/design/component-guidelines/energy-saver | Microsoft Learn | official | 2024-06-19 | Energy saver replaces battery saver on 24H2+; blocks power-mode changes |
| 6 | https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/overview-of-modern-standby-validation | Microsoft Learn | official | 2020-04-22, upd. 2021-03-22 | `powercfg /a` Modern Standby detection strings |
| 7 | https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/modern-standby | Microsoft Learn | official | 2020-04-23, upd. 2021-03-03 | S3 and Modern Standby switching unsupported without reinstall |
| 8 | https://learn.microsoft.com/en-us/powershell/module/storage/optimize-volume | Microsoft Learn | official | upd. 2025-05-14 | ReTrim semantics; per-media defaults; no output; low priority |
| 9 | https://support.microsoft.com/en-us/help/4026701/windows-defragment-your-windows-10-pc | Microsoft Support | official | undated | Weekly automatic optimize; SSDs trimmed |
| 10 | https://learn.microsoft.com/en-us/troubleshoot/windows-client/shell-experience/windows-search-performance-issues | Microsoft Learn | official | 2026-02-12 | WSearch default Delayed Start; sc commands; indexer back-off; advice against optimizer tools |
| 11 | https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/remove-item?view=powershell-5.1 | Microsoft Learn | official | 2026-08-10 | Remove-Item 5.1 known Recurse issue; Exclude pitfall; Force semantics |
| 12 | https://support.microsoft.com/en-us/windows/tips-to-improve-pc-performance-in-windows-b3b3ef5b-5953-fb6a-2528-4bbed82fba96 | Microsoft Support | official | undated (after Oct 2025) | Microsoft's performance tips; Best performance (Win11) / High performance (Win10) |
| 13 | https://support.microsoft.com/en-us/windows/manage-drive-space-with-storage-sense-654f6ada-7bfc-45e5-966b-e24aded96ad5 | Microsoft Support | official | undated | Storage Sense cleans temp files on the system drive only |
| 14 | https://www.dell.com/support/kbdoc/en-us/000215120 | Dell | official (OEM) | modified 2026-11-05 | G16 7630 "laptop mode" GPU power limit |
| 15 | https://learn.microsoft.com/en-us/answers/questions/1194268/edit-a-posh-script-to-adjust-the-power-mode-slider | Microsoft Q&A | community | 2023-03-29 | P/Invoke signatures for the overlay get/set exports; overlay GUIDs incl. all-zero |
| 16 | https://learn.microsoft.com/en-us/answers/questions/3919778/changing-overlay-power-mode-with-script | Microsoft Q&A | community | 2025-01-28 to 2025-02-02 | `/setactiveoverlay` proposed, then reported non-existent; unresolved |
| 17 | https://learn.microsoft.com/en-us/answers/questions/4355101/windows-11-high-preformance-power-plan | Microsoft Q&A | community | 2022-01-21 | Modern Standby shows only Balanced; moderator advises Best performance; PlatformAoAcOverride hack (not to be used) |
| 18 | https://github.com/PowerShell/PowerShell/issues/621 | PowerShell GitHub | community (issue tracker) | 2016-03-04 to 2021-10-21 | Remove-Item directory-symlink bug; fixed in 6.0, still present in 5.1 per a 2021 comment |
| 19 | https://techcommunity.microsoft.com/discussions/windows11/is-there-a-big-difference-between-the-balanced-and-best-performance-power-modes-/4526470 | Microsoft Tech Community | community | 2026-06-08/15 | No measured data on Balanced vs Best performance |

Read but not relevant: https://learn.microsoft.com/en-us/outlook/troubleshoot/user-interface/windows-search-service-setting-results-in-no-matches-found (2024-01-30). It is about "Allow service to interact with desktop", not about stopping WSearch.

Could not read (HTTP 403): winhelponline.com power-options-only-balanced-plan; winhelponline.com ultimate-performance; elevenforum.com power-mode-via-command-line thread.
