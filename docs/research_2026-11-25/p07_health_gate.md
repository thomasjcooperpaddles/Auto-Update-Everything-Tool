# P7 Health gate (S02): research notes (#23 RAM speed, #24 battery, #25 disk health trend)

Research date 2026-11-25. Target: Windows PowerShell 5.1, elevated, Win10 22H2 / Win11 24H2-25H2 x64. Labels: [D-official] means Microsoft or a hardware vendor; [D-community] means forum, blog or tool author. These are web-only findings. Nothing was run on any machine.

## P7.1 Disk enumeration, identification, internal vs external, stick exclusion

### Takeaway
Enumerate with Get-PhysicalDisk and classify by BusType (7 = USB means external, so it never gates the run). Join to Get-Disk via PhysicalDisk.DeviceId = Disk.Number. On NVMe, SerialNumber is an EUI/NGUID, not the printed serial, so the history key should be a composite.

### Cited Findings
- BusType codes: 0 Unknown, 1 SCSI, 2 ATAPI, 3 ATA, 4 1394, 5 SSA, 6 FC, 7 USB, 8 RAID, 9 iSCSI, 10 SAS, 11 SATA, 12 SD, 13 MMC, 15 File Backed Virtual, 16 Storage Spaces, 17 NVMe. MediaType: 0 Unspecified, 3 HDD, 4 SSD, 5 SCM. SpindleSpeed is 0 for an SSD and 0xFFFFFFFF for a rotating disk of unknown speed. UniqueIdFormat preference order is 8 > 3 > 2 > 1 > 0. — [MSFT_PhysicalDisk](https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-physicaldisk) [D-official] (2018, updated 2024-07)
- The MSFT_StorageReliabilityCounter page says DeviceId "will be the same as" the PhysicalDisk DeviceId, and the same as the Disk Number when associated with MSFT_Disk. That makes DeviceId the join key between the two. — [MSFT_StorageReliabilityCounter](https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-storagereliabilitycounter) [D-official]
- NVMe: `Get-PhysicalDisk SerialNumber` returns the EUI/NGUID "by design to ensure that the serial number field is unique in multiple namespace environments". The printed serial is in `AdapterSerialNumber`. Dell lists Server 2016-2022 and Azure HCI as affected (article modified 2026-05-19). — [Dell KB 000218659](https://www.dell.com/support/kbdoc/en-in/000218659/windows-server-el-n&) [D-official vendor]. A Win10 user reports the same format (E823_8FA6_..._1EF4). — [Tranquil forum](https://forum.tranquil.it/en/viewtopic.php?p=15857) [D-community, search snippet only]
- RAID or VM setups can hide physical disk properties, which leaves the SMART/WMI classes missing. — [woshub](https://woshub.com/check-hard-drive-health-smart-windows/) [D-community] (2026-11-25)

### Inferences
- History key: `AdapterSerialNumber` when it is non-empty, otherwise SerialNumber, plus FriendlyName and Size. Store UniqueId as well. ObjectId contains volatile GUIDs, so do not key on it.
- Stick exclusion: resolve the tool's own drive letter with Get-Partition -DriveLetter, then Get-Disk to get the Number, then exclude the PhysicalDisk whose DeviceId equals that Number. Also treat BusType 7 as external.
- Intel RST in RAID mode can report BusType 8 (RAID) and hide the member disks. Show these as "health unknown" rather than "healthy".

### Gaps
- Whether client Win10/11 also put the NVMe EUI in SerialNumber is supported only by a community snippet. Exact test: `Get-PhysicalDisk | select FriendlyName,SerialNumber,AdapterSerialNumber,BusType,UniqueId` on G16 and .209.
- I found no doc on UniqueId stability across driver changes (for example stornvme vs a vendor NVMe driver).

## P7.2 Health signals: Get-PhysicalDisk, reliability counters, FailurePredictStatus, thresholds

### Takeaway
HealthStatus 2 (Unhealthy) and 1 (Warning) are the primary gate signals. Reliability counters often come back blank or zero, so treat a null as "unknown", never as 0. MSStorageDriver_FailurePredictStatus is ATA/SCSI SMART based and is not reliable for NVMe. For NVMe, Windows' own health monitor covers the Critical Warning conditions.

### Cited Findings
- HealthStatus: 0 Healthy, 1 Warning, 2 Unhealthy, 5 Unknown. OperationalStatus is a UInt16[] "further explaining a given health status", and OperationalDetails is a string[]. — [MSFT_PhysicalDisk](https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-physicaldisk) [D-official]
- Reliability counter properties:
  - Temperature: UInt8, in °C.
  - TemperatureMax: "maximum temperature ... capable of normal operation". This is a rating, not a recorded peak.
  - Read/Write Errors Total/Corrected/Uncorrected: UInt64.
  - Wear: UInt8 percent; 100 means the estimated wear limit has been reached.
  - PowerOnHours: UInt16, so it wraps above 65535.
  - Also: StartStopCycleCount(+Max), LoadUnloadCycleCount(+Max), ManufactureDate.
  - Read/Write/FlushLatencyMax: in ms; "greater than 10 seconds may indicate a problem".
  - The class says the data is "dynamic" and has a Reset method.
  — [MSFT_StorageReliabilityCounter](https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-storagereliabilitycounter) [D-official]
- Microsoft's own example output shows PowerOnHours 0 and a blank Wear. The cmdlet page has no admin statement. — [Get-StorageReliabilityCounter](https://learn.microsoft.com/en-us/powershell/module/storage/get-storagereliabilitycounter) [D-official] (2016-12-20). Reset-StorageReliabilityCounter zeroes the counters. — [Reset-StorageReliabilityCounter](https://learn.microsoft.com/en-us/powershell/module/storage/reset-storagereliabilitycounter) [D-official]
- IOCTL_STORAGE_PREDICT_FAILURE, which backs the root\wmi FailurePredictStatus class:
  - It "works with the IDE disk drives that support SMART". For SCSI, the class driver checks the Information Exception Control page.
  - A nonzero PredictFailure means the disk "is predicting a failure".
  - An unsupported device returns STATUS_INVALID_DEVICE_REQUEST.
  - NVMe is not mentioned.
  — [IOCTL_STORAGE_PREDICT_FAILURE](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntddstor/ni-ntddstor-ioctl_storage_predict_failure) [D-official] (2018)
- PredictFailure FALSE means OK, and the Reason code is vendor-specific. A "Not supported" error on Win11 with PS 5.1 means the class instance is missing. The page states SMART only for local ATA/SATA disks. — [woshub](https://woshub.com/check-hard-drive-health-smart-windows/) [D-community]. An NVMe system returned "Disk Driver Not Supported". — [BigFix forum](https://forum.bigfix.com/t/disk-predict-failure-value-issue/39048) [D-community]
- Windows storage health monitoring covers NVMe only: "Spare capacity is low", "Reliability is degraded", "Drive is set to read-only". The page says "Windows only monitors NVM SSD and not SATA SSD or HDD". The Settings path differs (Win11: Advanced storage settings > Disks & volumes; Win10: Manage disks and volumes). — [MS Support 4564625](https://support.microsoft.com/en-us/help/4564625/what-to-do-about-a-critical-warning-for-a-storage-device) [D-official]
- NVMe health log:
  - Critical Warning bits: 0 spare below threshold, 1 temperature, 2 reliability degraded, 3 read-only, 4 volatile backup failed.
  - Available Spare is compared with the Spare Threshold (10% on Intel).
  - Percentage Used can exceed 100 (capped at 255), and 100 does not mean failure.
  - Also: Media Errors, Unsafe Shutdowns, Warning/Critical temperature time.
  — [Intel 000056596](https://www.intel.com/content/www/us/en/support/articles/000056596/memory-and-storage/client-ssds.html) [D-official vendor] (2022-10-31)
- CrystalDiskInfo: Caution on an HDD when 05, C5 or C6 exceed the configured threshold. Bad when a normalized value falls below the vendor threshold. Caution on an SSD at remaining life ≤ 10%. — [Crystal Dew World](https://crystalmark.info/en/2026/07/18/crystaldiskinfo-caution-bad/) [D-community/dev] (2026-07-18)
- Backblaze: SMART 5, 187, 188, 197 and 198, using RAW > 0 as the investigate trigger. 76.7% of failed drives and 4.2% of operational drives had one of these above 0. HDD only. — [Backblaze](https://www.backblaze.com/blog/what-smart-stats-indicate-hard-drive-failures/) [D-community] (c. 2016)
- smartd reportedly warns on NVMe only for a nonzero Critical Warning, an increasing error-log count, or critical temperature. This comes from a search snippet; the page was blocked by bot protection. — smartmontools ticket 1715 [D-community, NOT read]

### Inferences (proposed settings.json thresholds)
- **Fail the gate (report-only run):**
  - HealthStatus = 2, or HealthStatus = 1 on an internal disk.
  - PredictFailure = True.
  - ReadErrorsUncorrected or WriteErrorsUncorrected > 0 and rising.
  - Wear ≥ 90 (matches CrystalDiskInfo's 10% remaining).
- **Warn:** Wear ≥ 80, any corrected-error increase, Temperature ≥ TemperatureMax − 5.
- Null values are "unknown" and do not fail the gate.
- PowerOnHours is UInt16, so it can wrap. Reliability counters can be Reset, so a decrease means "reset/wrap; rebaseline", not an improvement.

### Gaps
- Admin requirement for Get-StorageReliabilityCounter: no official statement found. Exact test: a non-elevated PS 5.1 run of `Get-PhysicalDisk | Get-StorageReliabilityCounter`; record whether it errors or returns blanks. Repeat elevated.
- Whether MSStorageDriver_FailurePredictStatus has instances for stornvme disks on Win10 22H2 / Win11 24H2: test `Get-CimInstance -Namespace root\wmi MSStorageDriver_FailurePredictStatus` on G16 (NVMe) and on a SATA machine.
- Which reliability fields stornvme fills in, and whether USB bridges and Intel RST fill any: I found no source. Capture them on the test machines.

## P7.3 Event ID table (provider + ID is the key)

### Takeaway
Most IDs in the plan are confirmed. Four corrections: Ntfs 98 has an Informational "healthy" variant, so the gate must filter by Level. Disk 153 and 129 are timeouts or retries that come in benign bursts, so count them rather than failing on one. volmgr 161 is a dump-creation failure, not disk health. Disk 52 and disk 157 are missing and should be added.

### Event table
| Provider (ProviderName) | ID | Meaning | Gate weight | Source |
|---|---|---|---|---|
| disk | 7 | Device has a bad block | Serious; any occurrence on an internal disk = fail | [Atera KB, via search snippet only, 403 on fetch] (D-community) |
| disk | 11 | Driver detected a controller error on \Device\HarddiskN | Serious if repeated | [EventTracker / HPE threads, search snippet] (D-community) |
| disk | 51 | Error detected during a paging operation | Medium; strong only together with 129/153/157/7 | search snippet (D-community) |
| disk | 52 (ADD) | Driver detected the device predicts it will fail (SMART) | Fail | search snippet (D-community) |
| disk | 153 | IO at LBA X for Disk N was retried (miniport timeout; class driver retries) | Count; threshold e.g. >5 in 30 days, or any in 2+ runs | [ntdebugging](https://learn.microsoft.com/en-us/archive/blogs/ntdebugging/interpreting-event-153-errors), [MS guide](https://learn.microsoft.com/en-us/troubleshoot/windows-server/backup-and-storage/troubleshoot-data-corruption-and-disk-errors) (D-official) |
| disk | 157 (ADD) | Disk N has been surprise removed | Medium on internal disks; benign for USB/VHD | [MS guide](https://learn.microsoft.com/en-us/troubleshoot/windows-server/backup-and-storage/troubleshoot-data-corruption-and-disk-errors) (D-official) |
| storahci / stornvme / iaStorAC etc. (the miniport name) | 129 | Reset to device \Device\RaidPortN was issued (storport timeout) | Count, same as 153 | same two (D-official) |
| Ntfs (in the XML the provider can be "Microsoft-Windows-Ntfs"; Event Viewer shows "Ntfs (Microsoft-Windows-Ntfs)") | 55 | File system structure corrupt | Fail | MS guide (D-official) |
| Ntfs | 98 | Level Error: "needs to be taken offline to perform a Full Chkdsk". Level Info: "Volume is healthy. No action is needed." | Count only Level 2/3 | [Q&A 3181998](https://learn.microsoft.com/en-us/answers/questions/3181998/about-error-of-event-id-98), [Q&A 2684007](https://learn.microsoft.com/en-us/answers/questions/2684007/error-msg-in-event-logs) (D-community) |
| Ntfs | 137 | Default transaction resource manager hit a non-retryable error | Low; often caused by VSS/snapshots | [Broadcom KB 316528](https://knowledge.broadcom.com/external/article/316528) (D-official vendor, snippet) |
| Ntfs | 50, 140, 57 (ADD) | Delayed write lost / failed to flush to the transaction log | Medium; 50/140 = corruption family | MS guide (D-official); Broadcom says benign during snapshots |
| volmgr | 161 | Dump file creation failed due to error during dump creation | NOT disk health; pass to S03 with Kernel-Power 41 | [TheWindowsClub](https://thewindowsclub.com/dump-file-creation-failed-due-to-error-during-dump-creation) (D-community, snippet) |
| volmgr | 46 (ADD to S03) | Crash dump initialization failed | S03 context | [KP41 article](https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/event-id-41-restart) (D-official) |
| Microsoft-Windows-WHEA-Logger | 17, 19, 47 | "A corrected hardware error has occurred" (17 typically PCIe, 19 CPU/cache, 47 memory) | Count and report; a flood is a warning; never fail on its own. Dell: 12th-gen Intel laptops log 17 benignly. | [Dell KB 000216115](https://www.dell.com/support/kbdoc/en-ca/000216115/laptops-with-12th-gen-and-12th-gen-hx-intel-core-processors-may-display-warning-message-whea-loggerid17?lang=de) (snippet), [MS Q&A 2755739](https://learn.microsoft.com/en-us/answers/questions/2755739/whea-logger-error-19) (snippet) |
| Microsoft-Windows-WHEA-Logger | 18 | Fatal hardware error (machine check) | Fail | [MS Q&A 806371](https://learn.microsoft.com/en-us/answers/questions/806371/a-fatal-hardware-error-has-occurred) (snippet) |
| Microsoft-Windows-WHEA-Logger | 1 | Classically paired with 19 ("Event 19 and 1"); meaning unconfirmed | Report only until verified | [HPE thread](https://community.hpe.com/t5/operating-system-microsoft/whea-logger-event-19-and-1/m-p/4491857) (snippet) |
| Microsoft-Windows-Kernel-Power | 41 | Rebooted without a clean shutdown; Level Critical | Count; pass to S03 | [KP41](https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/event-id-41-restart) (D-official, 2026-02-12) |
| EventLog | 6008 | Previous shutdown was unexpected | Count; pass to S03 | same (D-official) |

### Cited Findings (details)
- 153 happens when the miniport times out a request; 129 happens when storport times out a request and resets the device. 153 was new in Win8.
- 153 binary data: offset 29 is the SCSI status, 30 the SRB status (09 TIMEOUT, 0B CMD_TIMEOUT, 0E BUS_RESET, 04 ERROR, 08 NO_DEVICE, 0A SELECTION_TIMEOUT, the last two meaning the device was removed), 31 the opcode (28 read, 2A write).
- "An occasional timeout may be part of the normal operation ... frequent need to retry ... should be corrected." — [ntdebugging 2013](https://learn.microsoft.com/en-us/archive/blogs/ntdebugging/interpreting-event-153-errors) [D-official archive]
- Kernel-Power 41:
  - BugcheckCode is decimal (159 = 0x9F).
  - A nonzero PowerButtonTimestamp means the power button was held.
  - All zeros suggests a power or PSU fault.
  — [KP41](https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/event-id-41-restart) [D-official]
- Get-WinEvent in PS 5.1:
  - FilterHashtable keys: LogName, ProviderName, Path, Keywords, ID, Level, StartTime, EndTime, UserID, Data. Wildcards work only in LogName and ProviderName.
  - The doc warns of errors when not run as admin.
  - SuppressHashFilter is not in the 5.1 doc (PS7 only).
  — [Get-WinEvent 5.1](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.diagnostics/get-winevent?view=powershell-5.1) [D-official] (2026-08-12)
- "No events were found that match the specified selection criteria" is a non-terminating error. Use `-ErrorAction Stop` inside try/catch and treat it as 0 events. — [MS Q&A 1162173](https://learn.microsoft.com/en-ca/answers/questions/1162173/powershell-get-winevent) [D-community]
- A single XPath selector stops working at roughly 22-23 IDs, so split the queries. — [Elastic forum](https://discuss.elastic.co/t/unable-to-filter-more-than-22-eventids/48358) [D-community]

### Inferences
- Query once per provider: `@{LogName='System'; ProviderName='disk'; Id=7,11,51,52,153,157; StartTime=(Get-Date).AddDays(-30)}`. Use ProviderName `'storahci','stornvme','iaStorAC','iaStorAVC','iaStorVD'` for 129. Use `'Ntfs','Microsoft-Windows-Ntfs'` with Level 1,2,3.
- 153 and 129 reference "Disk N" or RaidPortN. Map N to the disk Number so that events on the USB stick or a removed disk are excluded. Ignore 153 events whose SRB status is 08 or 0A.

### Gaps
- No official Microsoft per-ID WHEA-Logger reference was found. Disk 7, 11, 51 and 52 meanings come from community sources. The Atera page returned 403 and Stack Overflow was not read directly.
- Whether Ntfs events on Win10/11 carry ProviderName "Ntfs" or "Microsoft-Windows-Ntfs" is unverified. Exact test: `Get-WinEvent -ListProvider *ntfs*` and `(Get-WinEvent -FilterHashtable @{LogName='System';Id=98} -MaxEvents 1).ProviderName` on each OS.

## P7.4 Trend history (#25)

### Takeaway
Raw "any increase means flagged" works, provided nulls, resets and the PowerOnHours UInt16 wrap are handled.

### Cited Findings
- Counters are dynamic and resettable, and PowerOnHours is UInt16. — [MSFT_StorageReliabilityCounter](https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-storagereliabilitycounter), [Reset cmdlet](https://learn.microsoft.com/en-us/powershell/module/storage/reset-storagereliabilitycounter) [D-official]
- Backblaze's model is RAW > 0 on error-type attributes, with a rising count as the signal. — [Backblaze](https://www.backblaze.com/blog/what-smart-stats-indicate-hard-drive-failures/) [D-community]

### Inferences
- Store per run: timestamp, the counters, HealthStatus/OperationalStatus, PredictFailure, and event counts by provider+ID. Compute a delta only for monotonic error fields. Do not flag Temperature or latency increases; record them instead.

### Gaps
- No field data on how often clean disks show ReadErrorsCorrected increments. This risks false positives, so the first runs on the test machines should be used as a baseline.

## P7.5 RAM speed (#23)

### Takeaway
Use ConfiguredClockSpeed as the "configured" value and Speed as the "rated" value. Both come from SMBIOS Type 17 and are MT/s in practice, despite the MS doc labels. The rated value is usually the JEDEC/SPD base, not XMP/EXPO.

### Cited Findings
- The Microsoft doc says Speed is "in nanoseconds" (mapped to SMBIOS Type 17 Speed), which is a documentation error. ConfiguredClockSpeed is "in megahertz (MHz), or 0 if unknown", from Type 17 "Configured Memory Clock Speed", and is only supported from Win10 / Server 2016. — [Win32_PhysicalMemory](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-physicalmemory) [D-official] (2018, updated 2023-11)
- The SMBIOS 3.x speed fields are in MT/s; earlier revisions used MHz. dmidecode prints "Speed: 2400 MT/s, Configured Memory Speed: 2400 MT/s". In SMBIOS terms, Speed is the maximum capable speed and Configured is the current one. — coreboot gerrit and LKML (search snippets) [D-community]; [DSP0134 3.7.1](https://dmtf.org/sites/default/files/standards/documents/DSP0134_3.7.1.pdf) was fetched but the PDF text was unreadable.

### Inferences
- Wording: "configured X MT/s, module rated Y MT/s (WMI rated speed is the module's SPD/JEDEC value, not XMP/EXPO)". If X equals Y and both are a JEDEC speed, XMP may simply be off, which is not a fault. A 0 value means unknown.

### Gaps
- The exact DSP0134 wording ("maximum capable speed", MT/s since 3.1.x?) was not verified from the spec text. The claim that firmware puts the JEDEC rather than the XMP value in Type 17 Speed is common knowledge but has no source here. Exact test: compare `Get-CimInstance Win32_PhysicalMemory | select Speed,ConfiguredClockSpeed,PartNumber` with CPU-Z SPD/XMP tabs on a machine with XMP enabled.

## P7.6 Battery (#24)

### Takeaway
`powercfg /batteryreport /xml /output <path>` gives BatteryReport > Batteries > Battery > DesignCapacity, FullChargeCapacity, CycleCount (mWh). Expect multiple batteries and a missing CycleCount. The doc does not state that admin is required. The tool runs elevated anyway.

### Cited Findings
- Syntax `powercfg /batteryreport [/output file] [/xml]` and `/duration days`. Admin is stated only for /systemsleepdiagnostics and /systempowerreport. — [powercfg options](https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options) [D-official] (2017)
- Parsing: `$b.BatteryReport.Batteries | % { $_.Battery.DesignCapacity ... }`. With two batteries each property becomes an array. WMI alternatives: root\wmi BatteryStaticData (DesignedCapacity) and BatteryFullChargedCapacity. — [MS Q&A 666760](https://learn.microsoft.com/en-us/answers/questions/666760/using-powershell-to-get-a-battery-health-report-wi) [D-community] (2021)
- CycleCount can show "-" when the machine does not provide it. — [NinjaOne](https://www.ninjaone.com/script-hub/check-windows-device-battery-health-powershell/) [D-community, snippet]
- A full charge below 40% of design means significantly degraded. — [Dell 000130117](https://www.dell.com/support/kbdoc/en-us/000130117) [D-official vendor, snippet]
- "Unable to perform operation" errors happen even when elevated (Surface). — [MS Answers](https://answers.microsoft.com/en-us/windows/forum/all/cannot-run-powercfg-batteryreport/12220b30-87ba-4664-a48b-04681f1261ea) [D-community, snippet]

### Inferences
- Wear % = 100 × (1 − Full/Design). Suggested bands: below 20% OK, 20-40% worn, above 40% replace (per the Dell threshold). Write the XML to %TEMP%, not the stick root.
- Desktops have no Batteries node, which means "no battery", not an error.

### Gaps
- The XML namespace and the exact element casing on Win11 24H2 are unverified. Test on G16 (A7.3). The root\wmi BatteryCycleCount class was not researched.

## P7.7 Report-only mode

### Takeaway
No external research is needed. It is a design rule. Gate inputs to fail: HealthStatus Unhealthy, PredictFailure, NVMe critical conditions, disk 7/52, Ntfs 55 or Ntfs 98 at Error level, WHEA 18, and storage timeout counts over threshold.

### Gaps
- None. (Design decision.)

## Verdicts on [K]/[U] facts

| Plan fact | Verdict | Evidence |
|---|---|---|
| MSStorageDriver_FailurePredictStatus (root\wmi) as a disk signal | CORRECTED: ATA/SCSI SMART only; may have no instance on NVMe, RAID or VMs; Reason is vendor-specific. Keep it as a secondary signal. For NVMe rely on HealthStatus and Windows' NVMe health. STILL UNVERIFIED on NVMe: test `Get-CimInstance -Namespace root\wmi MSStorageDriver_FailurePredictStatus` on G16. | [IOCTL doc](https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntddstor/ni-ntddstor-ioctl_storage_predict_failure) [D-official]; [woshub](https://woshub.com/check-hard-drive-health-smart-windows/), [BigFix](https://forum.bigfix.com/t/disk-predict-failure-value-issue/39048) [D-community]; [MS 4564625](https://support.microsoft.com/en-us/help/4564625/what-to-do-about-a-critical-warning-for-a-storage-device) [D-official] |
| Get-StorageReliabilityCounter needs admin | STILL UNVERIFIED: no doc states it. Test non-elevated vs elevated on Win10 and Win11. Blank or zero fields are normal per Microsoft's own example. | [cmdlet doc](https://learn.microsoft.com/en-us/powershell/module/storage/get-storagereliabilitycounter) [D-official] |
| Disk event list (disk 7, 11, 51, 153; storahci/stornvme 129; Ntfs 55, 98, 137; volmgr 161) | PARTLY CONFIRMED / CORRECTED: 153, 129 and 55 confirmed (official). Ntfs 98 has an Info "healthy" variant, so filter Level ≤ 3. 137 is mostly a snapshot/VSS artifact. volmgr 161 is a dump failure and belongs in S03. ADD disk 52, disk 157, Ntfs 50/140. 129's provider is the miniport name, not only storahci/stornvme. Disk 7/11/51 are community-sourced. | see P7.3 table |
| WHEA-Logger 1, 17, 18, 19, 47 | PARTLY CONFIRMED: 17/19/47 are corrected (Warning), 18 is fatal (community and Q&A level). ID 1 is STILL UNVERIFIED: capture it from a real log. No official per-ID Microsoft page found. | P7.3 table |
| Kernel-Power 41, EventLog 6008 | CONFIRMED (provider Microsoft-Windows-Kernel-Power, Critical; 6008 means unexpected shutdown) | [KP41](https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/event-id-41-restart) [D-official] |
| RAM Speed vs ConfiguredClockSpeed | CONFIRMED with correction: both come from SMBIOS Type 17. The MS doc mislabels the units (ns / MHz); real values are MT/s. ConfiguredClockSpeed needs Win10 or later. The JEDEC-vs-XMP wording is STILL UNVERIFIED (CPU-Z comparison test). | [Win32_PhysicalMemory](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-physicalmemory) [D-official]; coreboot/LKML snippets [D-community] |
| Battery report XML fields | CONFIRMED: BatteryReport/Batteries/Battery/{DesignCapacity, FullChargeCapacity, CycleCount, id}; multi-battery arrays; CycleCount may be missing. The admin requirement is not documented. Verify on G16 (A7.3). | [powercfg](https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options) [D-official]; [Q&A 666760](https://learn.microsoft.com/en-us/answers/questions/666760/using-powershell-to-get-a-battery-health-report-wi) [D-community] |

## Pitfalls / known bugs
1. Ntfs 98 Information events ("healthy") flood the log, and external drives log them repeatedly. Filter by Level.
2. Get-WinEvent "no events" is a non-terminating error. Wrap it with -ErrorAction Stop in try/catch.
3. Keep each FilterHashtable to about 20 IDs or fewer.
4. Get-PhysicalDisk SerialNumber returns the NVMe EUI/NGUID; the real serial is in AdapterSerialNumber.
5. PowerOnHours is UInt16 and wraps. Counters are resettable, and TemperatureMax is a rating.
6. The Win32_PhysicalMemory doc's unit labels are wrong (Speed "nanoseconds").
7. 153/129 events with SRB 08/0A, or events on removed or USB disks, are benign.
8. Ntfs 50/57/137/140 can appear around VSS or hypervisor snapshots.
9. WHEA 17 is benign on some 12th-gen Intel laptops (Dell KB).
10. The PS7 FilterHashtable key SuppressHashFilter is not available in 5.1.

## Source list
1. https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-physicaldisk — Microsoft, official, 2018 (upd. 2024-07): HealthStatus, BusType, MediaType codes
2. https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-storagereliabilitycounter — Microsoft, official, 2018: counter properties and DeviceId mapping
3. https://learn.microsoft.com/en-us/powershell/module/storage/get-storagereliabilitycounter — Microsoft, official, 2016 (upd. 2025-05): cmdlet, blank fields in example, no admin note
4. https://learn.microsoft.com/en-us/powershell/module/storage/reset-storagereliabilitycounter — Microsoft, official: counters can be reset
5. https://learn.microsoft.com/en-us/windows-hardware/drivers/ddi/ntddstor/ni-ntddstor-ioctl_storage_predict_failure — Microsoft, official, 2018: FailurePredict is IDE/SCSI SMART
6. https://support.microsoft.com/en-us/help/4564625/what-to-do-about-a-critical-warning-for-a-storage-device — Microsoft, official: NVMe-only health warnings
7. https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/event-id-41-restart — Microsoft, official, 2026-02-12: KP41, 6008, volmgr 46
8. https://learn.microsoft.com/en-us/troubleshoot/windows-server/backup-and-storage/troubleshoot-data-corruption-and-disk-errors — Microsoft, official, 2026-02-12: 55/98/129/153/157 and the Ntfs corruption family
9. https://learn.microsoft.com/en-us/archive/blogs/ntdebugging/interpreting-event-153-errors — Microsoft (archived blog), official, 2013: 153 vs 129, decoding
10. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.diagnostics/get-winevent?view=powershell-5.1 — Microsoft, official, 2026-08-12: FilterHashtable keys in 5.1
11. https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-physicalmemory — Microsoft, official, 2018 (upd. 2023-11): Speed/ConfiguredClockSpeed
12. https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options — Microsoft, official, 2017: /batteryreport syntax and admin notes
13. https://www.intel.com/content/www/us/en/support/articles/000056596/memory-and-storage/client-ssds.html — Intel, official vendor, 2022-10-31: NVMe health log fields
14. https://www.dell.com/support/kbdoc/en-in/000218659/windows-server-el-n& — Dell, official vendor, 2026-05-19: NVMe SerialNumber is EUI; use AdapterSerialNumber
15. https://crystalmark.info/en/2026/07/18/crystaldiskinfo-caution-bad/ — Crystal Dew World, community/dev, 2026-07-18: Caution/Bad logic
16. https://www.backblaze.com/blog/what-smart-stats-indicate-hard-drive-failures/ — Backblaze, community, c. 2016: 5 SMART attributes, RAW > 0
17. https://woshub.com/check-hard-drive-health-smart-windows/ — Windows OS Hub, community, 2026-11-25: FailurePredictStatus usage and limits
18. https://forum.bigfix.com/t/disk-predict-failure-value-issue/39048 — BigFix forum, community: NVMe predict-failure not supported
19. https://learn.microsoft.com/en-us/answers/questions/3181998/about-error-of-event-id-98 — MS Q&A, community, 2019: Ntfs 98 Error variant and provider naming
20. https://learn.microsoft.com/en-us/answers/questions/2684007/error-msg-in-event-logs — MS Q&A, community, 2014: Ntfs 98 Info "healthy" variant
21. https://learn.microsoft.com/en-us/answers/questions/666760/using-powershell-to-get-a-battery-health-report-wi — MS Q&A, community, 2021-2023: battery XML parsing
22. https://learn.microsoft.com/en-ca/answers/questions/1162173/powershell-get-winevent — MS Q&A, community: no-match error handling (search snippet)
23. https://discuss.elastic.co/t/unable-to-filter-more-than-22-eventids/48358 — Elastic forum, community: ~22 ID limit (search snippet)
24. https://knowledge.broadcom.com/external/article/316528 — Broadcom/VMware, vendor: Ntfs 50/57/137/140 during snapshots (search snippet)
