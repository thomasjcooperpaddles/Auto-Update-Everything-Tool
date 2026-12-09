# P16 Verify, cleanup gate, deep cleanup (S12, S13, S14) - research notes

Research date: 2026-11-25. Web research only; nothing was run on any machine. Labels: [D-official] = Microsoft Learn/Support page read; [D-community] = forum/blog/GitHub/press page read; "(search summary)" = page refused fetch, content taken from search results (weaker). [K] = background knowledge not confirmed by a source read here, so it needs testing. Win10 = 22H2, Win11 = 24H2/25H2. All code notes are for Windows PowerShell 5.1; nothing here needs PS7.

Plan context: 02_ROADMAP.md P16 (lines 339-347); 01_SCOPE_CHART.md S12/S13/S14 (lines 261-279); B9 "Never deletes user data".

---

## P16.3a - cleanmgr /sageset /sagerun mechanism, waiting for completion, cleanmgr status on Win11

### Takeaway
The StateFlags mechanism is CONFIRMED (DWORD `StateFlagsNNNN` under `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches\<handler>`, 2 = run, 0 = skip). Two corrections:
- `/d` is ignored with `/sagerun`, which runs the profile on EVERY drive, including the USB stick and external disks.
- `cleanmgr` spawns `dismhost.exe` children and can hang at 100% until the mouse moves, so waiting on `cleanmgr.exe` alone is not enough.

Disk Cleanup is not on Microsoft's deprecated-features list (dated 2026-11-11) and still ships on 24H2.

### Cited Findings
- Syntax `cleanmgr [/d <driveletter>] [/sageset:n] [/sagerun:n] [/TUNEUP:n] [/LOWDISK] [/VERYLOWDISK]`, plus `/autoclean` ("deletes the files that are left behind after you upgrade Windows"). `/verylowdisk` = default settings, no prompts. n = 0-9999 — [cleanmgr, Microsoft Learn, updated 2025-10-22](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/cleanmgr) [D-official]
- "The /d option isn't utilized with /sagerun:n". With /sagerun, "All drives on the computer are enumerated and the selected profile runs against each drive". On non-system drives only Recycle Bin and Content Indexer catalog are available — [cleanmgr](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/cleanmgr); same in [KB 253597, updated 2026-02-18](https://learn.microsoft.com/en-us/troubleshoot/windows-server/backup-and-storage/automating-disk-cleanup-tool) [D-official]
- REG_DWORD `StateFlagsNNNN` (e.g. `/sageset:9` -> `Stateflags0009`): 0 = unchecked, 2 = checked. "Offline Pages Files" has no StateFlags. KB gives n 0-65535, which conflicts with 0-9999 on the command page — [KB 253597](https://learn.microsoft.com/en-us/troubleshoot/windows-server/backup-and-storage/automating-disk-cleanup-tool) [D-official]
- `/sageset` writes StateFlagsnnnn to ALL VolumeCaches subkeys; the plain `StateFlags` value stores the last interactive state (0/1). Handlers are in-process COM objects. In scheduled (settings) mode, "only those files that are extremely safe to clean up should be touched". DataDrivenCleaner {C0E13E61-0CC6-11d1-BBB6-0060978B2AE6} deletes what `Folder`/`FileList`/`LastAccess`/`Flags` describe — [Creating a Disk Cleanup Handler, updated 2025-03-13](https://learn.microsoft.com/en-us/windows/win32/lwef/disk-cleanup) [D-official]
- The 4-digit name is needed: `StateFlags001` failed, `StateFlags0001` worked. The script waits for BOTH cleanmgr and dismhost, with a 900 s timeout because "the processes never ended" on a server — [Niehaus, oofhours, 2021-04-03](https://oofhours.com/2021/04/03/automating-disk-cleanup-on-windows-10/) [D-community]
- Hang bug: `/sagerun:1` reaches 100%, then sits idle (0% CPU) until the mouse moves. Reported on Server 2016-2022 and on Win10/Win11 workstations. No Microsoft fix. `/verylowdisk` is no substitute (default settings) — [MS Q&A 2197296, 2024-09-29..12-13](https://learn.microsoft.com/en-us/answers/questions/2197296/disk-cleanup-(cleanmgr)-wont-close-at-end-until-th) [D-community]
- A corporate script polls HasExited every 5 s, force-kills CleanMgr AND DISMHOST after a timeout (default 300 s), and removes `StateFlags<ID>` before and after — [ChadSimmons Clean-SystemDiskSpace.ps1, changelog to 2024-09-05](https://github.com/ChadSimmons/Scripts/blob/main/Windows/Clean-SystemDiskSpace.ps1) [D-community]
- Modules use `Start-Process ... -Wait`, then `Get-Process cleanmgr,dismhost | Wait-Process`, noting that CleanMgr "spins off separate processes" (search summary) — [Invoke-Cleanmgr.ps1](https://powershellgallery.com/packages/Analyth.PowerShell/0.0.34/Content/Functions/Invoke-Cleanmgr.ps1) [D-community]
- The deprecated-features list (ms.date 2026-11-11, updated 2026-11-23) has no entry for Disk Cleanup, cleanmgr, Storage Sense or Optimize Drives — [Deprecated features](https://learn.microsoft.com/en-us/windows/whats-new/deprecated-features) [D-official]
- Press calls Disk Cleanup "legacy" (Microsoft steers to Settings > Storage), but it still works on Win10 22H2 and Win11 24H2 (search summary) — [Computerworld](https://www.computerworld.com/article/3696315/how-to-clean-windows-computer-disk-cleanup.html), [TechTarget](https://www.techtarget.com/enterprise-software/tip/How-to-use-Disk-Cleanup-in-Windows-11) [D-community]
- 24H2 (Oct 2024): "Windows Update Cleanup" kept showing about 8.63 GB after a run. Microsoft called it a reporting error tied to checkpoint cumulative updates; the space is freed on the first run — [Tom's Hardware (body truncated)](https://www.tomshardware.com/software/windows/microsoft-says-the-undeletable-8-63gb-cache-in-windows-11-24h2-is-a-reporting-error-space-is-freed-by-disk-cleanup) [D-community]. Checkpoint CUs start with 24H2 — [Learn (search summary)](https://learn.microsoft.com/en-us/windows/deployment/update/catalog-checkpoint-cumulative-updates) [D-official]
- 25H2 = 24H2 core with identical system files, turned on by eKB KB5054156 with one restart — [KB5054156](https://support.microsoft.com/en-us/help/5054156) [D-official]

### Inferences
- Because /sagerun hits every drive, setting Recycle Bin to 0 protects the stick and external disks as well as C: (B9).
- cleanmgr ships on 25H2 because it shares the 24H2 file set (inference).
- Runner (PS 5.1): `Start-Process "$env:windir\System32\cleanmgr.exe" -ArgumentList "/sagerun:$n" -WindowStyle Hidden -PassThru`, then poll every 10-30 s until no cleanmgr or dismhost process remains, logging CPU time. If only cleanmgr remains, with no CPU change for about 5 minutes, treat it as the 100% hang and stop cleanmgr only. Never kill dismhost; on an overall timeout, log `failed`.
- Leave "Update Cleanup" out of the cleanmgr profile and use DISM /StartComponentCleanup (P16.4) instead. Microsoft says the two overlap ("helps reduce the size of the component store", [WinSxS page](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/clean-up-the-winsxs-folder)), and DISM gives exit codes and logs. This also avoids the dismhost waits and the 24H2 reporting bug.
- Use a unique profile number (e.g. 4217). Abort if any key already has `StateFlags4217`. Write 2 for allowlisted handlers and 0 to EVERY other subkey. Remove the value afterwards and verify it is gone.

### Gaps
- Update Cleanup runtime: no sourced figure (scripts use 300-900 s timeouts). Measure in a VM.
- Whether PS 5.1 `Start-Process -Wait` waits for child processes: not established. Wait on both names explicitly.
- How cleanmgr treats a missing StateFlagsNNNN value: undocumented. Write explicit 0.
- Handler sets used by /autoclean and /verylowdisk: undocumented. Do not use these switches.
- Read-only test: `Test-Path "$env:windir\System32\cleanmgr.exe"`; `(Get-Item "$env:windir\System32\cleanmgr.exe").VersionInfo.FileVersion` on Win10 22H2 / 24H2 / 25H2.

---

## P16.3b - Vetted handler list and user-data exclusions

### Takeaway
No Microsoft page lists the VolumeCaches keys per build; the names below come from community scripts plus Microsoft descriptions. The item "category list verified on Win10 + Win11 registry [K]" stays STILL UNVERIFIED until the registry dump below is run on each OS.
- Hard excludes: Recycle Bin, DownloadsFolder, User file versions, Offline Files, Old ChkDsk Files, Windows ESD installation files.
- Gate-only: Previous Installations and Upgrade Discarded Files.

### Cited Findings
- Key names marked "generally safe for corporate computers": Active Setup Temp Folders, BranchCache, Content Indexer Cleaner, Delivery Optimization Files, D3D Shader Cache, Device Driver Packages, Downloaded Program Files, GameNewsFiles, GameStatisticsFiles, GameUpdateFiles, Internet Cache Files, Memory Dump Files, Offline Pages Files, Old ChkDsk Files, Previous Installations, RetailDemo Offline Content, Service Pack Cleanup, Setup Log Files, System error memory dump files, System error minidump files, Temporary Files, Temporary Setup Files, Temporary Sync Files, Thumbnail Cache, Update Cleanup, Upgrade Discarded Files, Windows Defender, Windows Error Reporting Archive/Files/Queue/System Archive/System Queue/Temp Files, Windows ESD installation files, Windows Upgrade Log Files — [ChadSimmons](https://github.com/ChadSimmons/Scripts/blob/main/Windows/Clean-SystemDiskSpace.ps1) [D-community]
- "User file versions", "Upgrade Discarded Files" and "Windows ESD installation files" appear as categories in a WAPT script (search summary) — [WAPT](https://wapt.tranquil.it/store/fr/details/tis-windows10-upgrade-template_0-113_windows_6.1_PROD.wapt) [D-community]
- Microsoft descriptions:
  - Temporary Files: safe to delete when not modified for over a week.
  - Recycle Bin: files are "aren't permanently removed until you empty the Recycle Bin".
  - Old Chkdsk Files: "lost file fragments".
  - Offline Files: user-chosen offline copies of network files.

  Source: [cleanmgr](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/cleanmgr) [D-official]
- The Downloads handler was added in Win10 1809 and removed "based on feedback" in build 19018 / 2004. Users reported wiping their Downloads folder by ticking every box (search summary) — [ghacks 2019-11-09](https://www.ghacks.net/2019/11/09/microsoft-will-remove-option-to-clear-downloads-folder-using-disk-cleanup), [Winaero](https://winaero.com/microsoft-removes-downloads-from-disk-cleanup), [TechRadar](https://www.techradar.com/news/windows-10-may-2020-update-gets-fixed-to-stop-users-accidentally-deleting-files-they-need) [D-community]
- Win11 Settings > Storage > Temporary files still offers "Downloads", which "will erase everything in the Downloads folder" (search summary) — [Pureinfotech](https://pureinfotech.com/reclaim-disk-space-after-windows-upgrade) [D-community]
- Storage Sense:
  - It is off by default.
  - It cleans temp files and Recycle Bin.
  - It touches Downloads only if the user sets an age threshold.
  - It does not remove previous installations.

  Source: [Storage Sense, Microsoft Support](https://support.microsoft.com/en-us/windows/manage-drive-space-with-storage-sense-654f6ada-7bfc-45e5-966b-e24aded96ad5) [D-official]
- Win11 Cleanup recommendations = Temporary files, Large or unused files, Files synced to the cloud, Unused apps. Win10 Disk Cleanup preselects Downloaded Program Files, Temporary Internet Files and Thumbnails — [Free up drive space](https://support.microsoft.com/en-us/help/12425) [D-official]

### Handler table (allowlist proposal for `config\cleanmgr-profile.json`)

| Key name | What it deletes | User-data risk | Recommendation |
|---|---|---|---|
| Recycle Bin | Recycle Bin on every drive | **HIGH** | **EXCLUDE (0)** |
| DownloadsFolder | Downloads folder (1809-1909; may linger after upgrade) | **HIGH** | **EXCLUDE (0)** if present |
| User file versions | File History versions [K] | **HIGH** | **EXCLUDE** |
| Offline Files / Temporary Offline Files | CSC copies of network files | **HIGH** | **EXCLUDE** |
| Old ChkDsk Files | FOUND.nnn fragments | MEDIUM | **EXCLUDE** (B9 conservatism) |
| Windows ESD installation files | ESD used by Reset this PC [K] | removes a recovery path | **EXCLUDE** |
| Language Pack | unused language resources [K] | can break language switching | EXCLUDE |
| Previous Installations | Windows.old | removes rollback | **Gate-only** |
| Upgrade Discarded Files | upgrade leftovers [K] | rollback-related | **Gate-only** |
| Update Cleanup | superseded updates (via dismhost) | old updates may become non-uninstallable [K] | **EXCLUDE**; DISM does this in P16.4 |
| Device Driver Packages | old driver versions | removes driver rollback | **EXCLUDE** (S08 handles the Driver Store) |
| System error minidump files | C:\Windows\Minidump | S03 evidence | EXCLUDE unless archived first |
| System error memory dump files | MEMORY.DMP | diagnostic | INCLUDE only after S03 has analysed it |
| Windows Error Reporting * | WER reports | diagnostic | INCLUDE after S03/S12 saved |
| Windows Upgrade Log Files / Setup Log Files | setup logs | diagnostic | INCLUDE after logs are archived |
| Temporary Setup Files | setup leftovers | none | INCLUDE |
| Delivery Optimization Files | DO cache | none | INCLUDE |
| Temporary Files | temp folders, files older than 7 days | LOW | INCLUDE |
| Internet Cache Files / Downloaded Program Files | WinINET / ActiveX caches | none | INCLUDE |
| Thumbnail Cache / D3D Shader Cache | regenerated caches | none | INCLUDE |
| Temporary Sync Files, Service Pack Cleanup, Active Setup Temp Folders, RetailDemo Offline Content, Content Indexer Cleaner, BranchCache, Windows Defender, Feedback Hub / Diagnostic Data Viewer files, Game* | caches and logs | none/low | INCLUDE (optional) |
| Offline Pages Files | has no StateFlags | n/a | do not write |
| **Any other key** | unknown or third-party | unknown | **0 (default deny)** |

### Inferences
- Use an allowlist with default deny. Log each key name, its `(default)` CLSID and the value written.

### Gaps
- Read-only test per OS (elevated PS 5.1):
  `Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches' | ForEach-Object { $p = Get-ItemProperty $_.PSPath; [pscustomobject]@{Key=$_.PSChildName; Clsid=$p.'(default)'; Folder=$p.Folder; FileList=$p.FileList; StateFlags=($p.PSObject.Properties.Name -like 'StateFlags*') -join ','} } | Export-Csv volumecaches_<build>.csv -NoTypeInformation`
  Diff the CSVs across builds. Check any `Folder` that points into a user profile.
- The [K] descriptions should be confirmed from the on-screen text in `cleanmgr /sageset:4217`. That writes only StateFlags4217; remove it afterwards.

---

## P16.2 - Cleanup gate (S13) and Windows.old

### Takeaway
"Default 10 days" is CONFIRMED. The gate wording is CORRECTED: `Get-OSUninstallWindow` returns the window LENGTH, not the days remaining, so "> 0" cannot tell whether the window is open. Removing Windows.old is irreversible. Whether an eKB or cumulative update creates Windows.old is STILL UNVERIFIED (inference: no).

### Cited Findings
- `/Get-OSUninstallWindow` shows "how many days after an upgrade that an uninstall can be initiated".
- `/Set-OSUninstallWindow /Value:<days>`: a value below 2 or above 60 falls back to "the default value of 10". If days elapsed exceed the value, "you cannot go back".
- Also documented: `/Remove-OSUninstall`; `/Initiate-OSUninstall` (1168 on re-run).

  Source: [DISM uninstall options, ms.date 2023-06-13](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/dism-uninstallos-command-line-options?view=windows-11) [D-official]
- "In most cases, you have 10 days to go back". Rollback needs windows.old and $windows.~bt intact, and user accounts added after the upgrade removed. Personal files are kept; apps and drivers installed after the upgrade are removed — [Go back, Microsoft Support](https://support.microsoft.com/windows/deployment/install-upgrade/go-back-to-the-previous-version-of-windows) [D-official]
- Deleting Previous Windows installation(s) "can't be undone" — [Free up drive space](https://support.microsoft.com/en-us/help/12425) [D-official]
- With the uninstall files gone, the DISM commands reportedly fail (1168); a TechCommunity thread reports 1638 (search summary) — [TechTarget](https://www.techtarget.com/searchenterprisedesktop/blog/Windows-Enterprise-Desktop/OSUninstallWindow-DISM-Difficulties), [TechCommunity](https://techcommunity.microsoft.com/discussions/windows11/dism-error-1638---osuninstallwindow/4415847) [D-community]
- KB5054156 does not mention Windows.old or a rollback window — [KB5054156](https://support.microsoft.com/en-us/help/5054156) [D-official]. Guides undo 25H2 through Update history > Uninstall updates (search summary) — [Pureinfotech](https://pureinfotech.com/uninstall-windows-11-25h2/) [D-community]

### Inferences
- Window open = `Test-Path C:\Windows.old` AND DISM succeeds AND (now - upgrade time) < window. Upgrade time = Windows.old CreationTime, or Win32_OperatingSystem.InstallDate [K]. Log all four values.
- Treat a DISM error as "no rollback". Windows.old may still exist as a leftover; it can then be removed through the gate, with that reason logged.
- Gate condition 2 should count an eKB as a feature update.

### Gaps
- Test A (no recent upgrade): `DISM /Online /Get-OSUninstallWindow; $LASTEXITCODE`. Test B (VM within 10 days of an ISO upgrade): expect 10, and record the Windows.old CreationTime and InstallDate. Test C (after the 24H2->25H2 eKB): `Test-Path C:\Windows.old` plus the DISM command.
- Which task removes Windows.old automatically after the window: not researched.

---

## P16.4 - DISM component cleanup without /ResetBase

### Takeaway
CONFIRMED: without /ResetBase, existing updates stay uninstallable, while /ResetBase makes them permanent. Open risk: interactive DISM skips the 30-day grace, so whether THIS run's LCU stays uninstallable is STILL UNVERIFIED. Default: skip component cleanup in a run that installed an LCU or checkpoint CU.

### Cited Findings
- The scheduled task `\Microsoft\Windows\Servicing\StartComponentCleanup` waits at least 30 days after an updated component is installed, has a 1 h timeout, and "may not completely clean up all files" — [Clean Up the WinSxS Folder, updated 2025-03-10](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/clean-up-the-winsxs-folder) [D-official]
- DISM `/StartComponentCleanup`: "previous versions of updated components will be immediately deleted (without a 30 day grace period)", with no 1 h limit — same page [D-official]
- `/ResetBase`: "All existing update packages can't be uninstalled after this command is completed" — same page [D-official]
- `/AnalyzeComponentStore` reports actual size, Backups and Disabled Features, Cache and Temporary Data, Date of Last Cleanup, Number of Reclaimable Packages, and "Component Store Cleanup Recommended" — [Determine actual size of WinSxS](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/determine-the-actual-size-of-the-winsxs-folder) [D-official]
- A community script uses `/ResetBase` by default and kills DISMHOST on timeout — [ChadSimmons](https://github.com/ChadSimmons/Scripts/blob/main/Windows/Clean-SystemDiskSpace.ps1) [D-community]. Updates reportedly failed after ResetBase (2019, search summary) — [TechCommunity](https://techcommunity.microsoft.com/t5/System-Center-Configuration/Windows-10-0-18362-145-KB4498523-DISM-fails-offline-ResetBase/td-p/661335) [D-community]. No r/sysadmin threads were found.

### Inferences
- Sequence: Analyze (before) -> skip if "Recommended: No" and 0 reclaimable packages -> StartComponentCleanup -> Analyze (after) -> record deltas. Output labels are localized [K], so parse by position.
- Add a static test that fails if the string "ResetBase" appears in the S14 module.

### Gaps
- VM test after an LCU plus cleanup: `dism /online /get-packages /format:table` should still show the LCU as Installed, and Update history > Uninstall updates should still list it.
- Durations: not sourced. Measure.

---

## P16.5 - HDD defrag internal-only; Unspecified skipped

### Takeaway
"Unspecified skipped" is CONFIRMED as correct and safe. By default Optimize-Volume does nothing on Unknown media, and a community case shows an Unspecified SSD RAID treated as an HDD and scheduled for defrag. Hyper-V cannot give a virtual disk a media type, so VMs only exercise the skip path.

### Cited Findings
- Default operation by media type: HDD/Fixed VHD/Storage Space = -Analyze -Defrag; SSD with TRIM = -ReTrim; thin/dynamic/differencing = -Analyze -SlabConsolidate -ReTrim; "SSD without TRIM support, Removable FAT, Unknown. No operation." Default priority is low. No output unless -Verbose — [Optimize-Volume, updated 2025-05-14](https://learn.microsoft.com/en-us/powershell/module/storage/optimize-volume) [D-official]
- MediaType 0 Unspecified / 3 HDD / 4 SSD / 5 SCM. BusType 7 USB, 8 RAID, 11 SATA, 15 File Backed Virtual, 16 Storage Spaces, 17 NVMe. SpindleSpeed = 0 for SSD, 0xFFFFFFFF for rotating media of unknown speed — [MSFT_PhysicalDisk, updated 2024-07-11](https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-physicaldisk) [D-official]
- An AMD RAID of SSDs reported Unspecified and no TRIM; Optimize Drives treated it as an HDD and scheduled weekly defrag — [MS Q&A 2021-11-06](https://learn.microsoft.com/en-us/answers/a/6329909) [D-community]
- Hyper-V cannot set a VHD's media type (search summary) — [MS Q&A 1038991](https://learn.microsoft.com/en-us/answers/questions/1038991/can-hyper-v-creat-a-virtual-disk-with-type-ssd) [D-community]. `Set-PhysicalDisk -MediaType` works only on pooled disks (search summary) — [gist](https://gist.github.com/progre/c145bda005083e4823e93a95a8efec58) [D-community]

### Inferences
- Eligibility, all conditions logged:
  - MediaType = 3.
  - BusType not in {0, 7, 8, 12, 13, 15, 16}.
  - The disk is not the stick's disk.
  - SpindleSpeed != 0.
  - The volume is NTFS, DriveType Fixed (`Get-Partition -DiskNumber n | Get-Volume`).
- Run `-Analyze -Verbose` first; run `-Defrag` only if the analysis recommends it. An explicit `-Defrag` overrides Windows' defaults, so the tool's filter is the only SSD guard.
- In VMs, expect "skipped: Unspecified". The execute path must be tested on a physical internal HDD.

### Gaps
- MediaType in VirtualBox/VMware/Hyper-V guests is unconfirmed. Read-only test: `Get-PhysicalDisk | Select FriendlyName,MediaType,BusType,SpindleSpeed`; `Get-Disk | Select Number,BusType,IsBoot,IsSystem`; `Optimize-Volume -DriveLetter C -Analyze -Verbose`.

---

## P16.1 / P16.6 - Verify classifier and after-measurements

### Takeaway
I found no published standard for before/after finding diffs (research gap); the design below is inference. For measurements, use Get-Volume free space and AnalyzeComponentStore fields, not cleanmgr's own estimates.

### Cited Findings
- AnalyzeComponentStore fields are a documented, repeatable metric — [WinSxS size](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/determine-the-actual-size-of-the-winsxs-folder) [D-official]
- cleanmgr's estimate can be wrong (24H2 8.63 GB bug) — [Tom's Hardware](https://www.tomshardware.com/software/windows/microsoft-says-the-undeletable-8-63gb-cache-in-windows-11-24h2-is-a-reporting-error-space-is-freed-by-disk-cleanup) [D-community]
- A Win11 case (Nov-Dec 2025): "Clean up system files" freed nothing; the growth was in SoftwareDistribution, which cleanmgr does not reach — [MS Q&A 5622934](https://learn.microsoft.com/en-us/answers/questions/5622934/clean-up-system-files-not-working?page=0) [D-community]

### Inferences
- Fingerprint = rule_id + target + normalized key.
  - In S03 and not in S12 = FIXED.
  - In both = UNCHANGED.
  - Only in S12 = NEW.
  - Marked fixed this run but present again, or severity/count rose = REGRESSED.
- Compare event findings within time windows (S03: 30 days; S12: run window). Treat counts as deltas.
- Record free space before S14 and after each sub-step (cleanmgr, DISM, defrag).

### Gaps
- Established practices for remediation before/after diffs (e.g. SCAP diffing) were not researched.

---

## Verdicts on [K]/[D]/[U]/[V] facts

### Takeaway
The plan's facts mostly hold. Corrections: the uninstall-window test, /sagerun covering all drives, the cleanmgr wait/hang behaviour, and which handlers to exclude.

### Cited Findings

| # | Plan fact | Verdict | Evidence / read-only test |
|---|---|---|---|
| 1 | [D] StateFlags mechanism | **CONFIRMED** (2 run / 0 skip, 4-digit, n<=9999) | [cleanmgr](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/cleanmgr), [KB 253597](https://learn.microsoft.com/en-us/troubleshoot/windows-server/backup-and-storage/automating-disk-cleanup-tool), [Win32](https://learn.microsoft.com/en-us/windows/win32/lwef/disk-cleanup) [D-official]; [oofhours](https://oofhours.com/2021/04/03/automating-disk-cleanup-on-windows-10/) [D-community] |
| 2 | [K] category list verified on Win10+Win11 registry | **STILL UNVERIFIED** | registry dump test (P16.3b) |
| 3 | sagerun only touches C: (implicit) | **CORRECTED** (all drives; /d ignored) | [cleanmgr](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/cleanmgr) [D-official] |
| 4 | cleanmgr can simply be awaited | **CORRECTED** (dismhost child; 100% hang) | [MS Q&A 2197296](https://learn.microsoft.com/en-us/answers/questions/2197296/disk-cleanup-(cleanmgr)-wont-close-at-end-until-th), [oofhours](https://oofhours.com/2021/04/03/automating-disk-cleanup-on-windows-10/) [D-community] |
| 5 | cleanmgr on 24H2/25H2 | **CONFIRMED 24H2** (not deprecated as of 2026-11-23); **25H2 STILL UNVERIFIED** | [Deprecated](https://learn.microsoft.com/en-us/windows/whats-new/deprecated-features), [KB5054156](https://support.microsoft.com/en-us/help/5054156); test `Test-Path` cleanmgr.exe |
| 6 | [D] Get-OSUninstallWindow default 10 days | **CONFIRMED** (range 2-60) | [DISM](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/dism-uninstallos-command-line-options?view=windows-11), [Go back](https://support.microsoft.com/windows/deployment/install-upgrade/go-back-to-the-previous-version-of-windows) [D-official] |
| 7 | "window open = Get-OSUninstallWindow > 0" | **CORRECTED** (it returns the window length; use window - elapsed) | DISM doc; tests A/B |
| 8 | DISM behaviour without rollback | **STILL UNVERIFIED** (1168 or 1638 reported) | test A |
| 9 | Previous Installations only via gate | **CONFIRMED necessary** (irreversible); add Upgrade Discarded Files | [Free up space](https://support.microsoft.com/en-us/help/12425) [D-official] |
| 10 | eKB / CU creates Windows.old | **STILL UNVERIFIED** (inference: no) | test C |
| 11 | StartComponentCleanup without ResetBase | **CONFIRMED** | [WinSxS](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/clean-up-the-winsxs-folder) [D-official] |
| 12 | This run's LCU stays uninstallable after cleanup | **STILL UNVERIFIED** (no 30-day grace) | VM `dism /online /get-packages`; default: skip in LCU runs |
| 13 | [V] MediaType Unspecified skipped | **CONFIRMED** | [Optimize-Volume](https://learn.microsoft.com/en-us/powershell/module/storage/optimize-volume) [D-official], [MS Q&A 6329909](https://learn.microsoft.com/en-us/answers/a/6329909) [D-community] |
| 14 | S06 [D] retrim SSD only | **CONFIRMED** | Optimize-Volume |
| 15 | B9 no user data | **CONFIRMED achievable** with allowlist + default deny | Downloads history (search summary); [cleanmgr](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/cleanmgr) |
| 16 | VM test of the defrag rule | **CORRECTED expectation** (VMs exercise only the skip path) | [MS Q&A 1038991](https://learn.microsoft.com/en-us/answers/questions/1038991/can-hyper-v-creat-a-virtual-disk-with-type-ssd) (search summary); guest Get-PhysicalDisk test |

### Inferences
Pitfalls and known bugs:
- /sagerun runs on all drives.
- cleanmgr hangs at 100% until mouse input.
- dismhost outlives `-Wait`.
- Community scripts kill dismhost mid-servicing.
- StateFlags names that are not 4 digits are ignored.
- Stale StateFlags from other tools may exist; use a unique N and default deny.
- The 24H2 Update Cleanup estimate over-reports.
- Community scripts commonly add /ResetBase.
- Win11 Settings > Temporary files still offers Downloads.
- An Unspecified SSD can be treated as an HDD.

### Gaps
- Update Cleanup runtime, guest MediaType, per-build key list, the DISM no-rollback code, eKB Windows.old behaviour and LCU uninstallability are all open; each has a test above.

---

## Source list

### Takeaway
21 sources: 13 official pages read in full (#1-13); 5 community pages read (#14-17, #21); #18 was fetched but its body was truncated; #19 and #20 are search summaries only.

### Cited Findings
1. https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/cleanmgr — Microsoft, official, updated 2025-10-22 — switches; /d ignored with /sagerun; all drives; n 0-9999.
2. https://learn.microsoft.com/en-us/troubleshoot/windows-server/backup-and-storage/automating-disk-cleanup-tool — Microsoft KB 253597, official, updated 2026-02-18 — StateFlagsNNNN 0/2, path.
3. https://learn.microsoft.com/en-us/windows/win32/lwef/disk-cleanup — Microsoft, official, updated 2025-03-13 — handler model, StateFlags written to all keys.
4. https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/clean-up-the-winsxs-folder — Microsoft, official, updated 2025-03-10 — task vs DISM, ResetBase.
5. https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/determine-the-actual-size-of-the-winsxs-folder — Microsoft, official, updated 2022-06-24 — AnalyzeComponentStore.
6. https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/dism-uninstallos-command-line-options?view=windows-11 — Microsoft, official, 2023-06-13 — OS uninstall window.
7. https://learn.microsoft.com/en-us/windows/whats-new/deprecated-features — Microsoft, official, 2026-11-11 — Disk Cleanup not deprecated.
8. https://learn.microsoft.com/en-us/powershell/module/storage/optimize-volume — Microsoft, official, updated 2025-05-14 — per-media defaults.
9. https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-physicaldisk — Microsoft, official, updated 2024-07-11 — MediaType/BusType enums.
10. https://support.microsoft.com/windows/deployment/install-upgrade/go-back-to-the-previous-version-of-windows — Microsoft Support, official, undated — 10 days, rollback conditions.
11. https://support.microsoft.com/en-us/help/12425 — Microsoft Support, official, undated — Windows.old deletion irreversible; Win11 cleanup recommendations.
12. https://support.microsoft.com/en-us/windows/manage-drive-space-with-storage-sense-654f6ada-7bfc-45e5-966b-e24aded96ad5 — Microsoft Support, official, undated — Storage Sense scope.
13. https://support.microsoft.com/en-us/help/5054156 — Microsoft Support, official, refs 2025-08-29 — 25H2 eKB.
14. https://oofhours.com/2021/04/03/automating-disk-cleanup-on-windows-10/ — Niehaus blog, community, 2021-04-03 — wait on dismhost; 4-digit StateFlags.
15. https://github.com/ChadSimmons/Scripts/blob/main/Windows/Clean-SystemDiskSpace.ps1 — GitHub, community, 2024-09-05 — key names; anti-patterns.
16. https://learn.microsoft.com/en-us/answers/questions/2197296/disk-cleanup-(cleanmgr)-wont-close-at-end-until-th — MS Q&A, community, 2024 — 100% hang.
17. https://learn.microsoft.com/en-us/answers/a/6329909 — MS Q&A, community, 2021-11-06 — Unspecified SSD treated as HDD.
18. https://www.tomshardware.com/software/windows/microsoft-says-the-undeletable-8-63gb-cache-in-windows-11-24h2-is-a-reporting-error-space-is-freed-by-disk-cleanup — press, Oct 2024 (truncated) — 24H2 reporting bug.
19. https://www.ghacks.net/2019/11/09/microsoft-will-remove-option-to-clear-downloads-folder-using-disk-cleanup (+ Winaero, TechRadar) — press, 2019-2020, search summary — Downloads handler history.
20. https://learn.microsoft.com/en-us/windows/deployment/update/catalog-checkpoint-cumulative-updates — Microsoft, official, search summary — checkpoint CUs.
21. https://learn.microsoft.com/en-us/answers/questions/5622934/clean-up-system-files-not-working?page=0 — MS Q&A, community, Nov-Dec 2025 — cleanmgr freed nothing on Win11.

### Inferences
- The minimum of 10 sources is met with pages actually read, both official and community.

### Gaps
- elevenforum, tenforums, ghacks, Winaero and eddiejackson.net refused automated fetches (403/reset). No r/sysadmin or r/Windows11 thread was read.
