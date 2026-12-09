# P12 Advanced repair (S08): DISM/SFC, WU reset, services, Device Manager fixer, network fixers, Driver Store cleanup, guardrails

Research date: 2026-11-25. Web research only (nothing was run on any machine). Target: Windows PowerShell 5.1, elevated, from USB; Win10 22H2 (build 19045), Win11 24H2/25H2 x64. Plan inputs read: `02_ROADMAP.md` P12 (P12.1-P12.8, A12.1-A12.5), `01_SCOPE_CHART.md` S08 steps 1-6 and section 9 (guardrails 1-9).

Labels: [D-official] = Microsoft documentation; [D-community] = forum/blog/GitHub. Three pages could not be fetched (thewindowsclub 403, elevenforum 403, learn.microsoft.com fix-windows-update-errors 404). Facts seen only in search snippets are kept in Gaps. Source numbers [n] refer to the list at the end.

---

## P12.1 Fixer implementations for rule table v1 (verify + revert per fixer)

### Takeaway
Every S08 fixer has a documented verify signal. Several have no command-level revert (DISM, SFC, winsock reset, a driver package deleted without an export). For those, the revert must be a pre-fix snapshot or export. Fixers also overlap in what they touch: the official WU reset includes `netsh winsock reset`, and DISM's default repair source is Windows Update. Guardrail 2 has to account for both overlaps.

### Cited Findings
- DISM `/RestoreHealth` uses WU as its default repair source; `/LimitAccess` stops it from using WU — [1], [16] [D-official]
- Microsoft's manual WU reset includes `netsh winsock reset` (step 7) and an optional `sc.exe sdset` ACL reset — [2] [D-official]
- A deleted driver package "is no longer available for installation on a device"; reinstall must come from the original source — [9] [D-official]
- `pnputil /export-driver <oem#.inf | *> <dir>` exists since Win10 1607 (basis for a Driver Store revert via `/add-driver`) — [3] [D-official]
- `netsh interface ip reset`: "previous IP address and default gateway settings are reset, and you can reconfigure" — [10] [D-official]
- Winsock reset backs up the old catalog to the `Protocol_Catalog_Before_Reset` key; a reboot is needed — [11] [D-community]

### Inferences
| Fixer | Verify | Revert | Reboot |
|---|---|---|---|
| DISM RestoreHealth | `/CheckHealth` healthy + `/ScanHealth` | VM snapshot / restore point only | normally no |
| sfc /scannow | `sfc /verifyonly` + CBS.log `[SR]` | none | sometimes |
| WU reset (rename) | WUA Search succeeds | stop services, move the new folders aside, rename `.aut-<runId>` back, start | no |
| Service start | Running after the wait | stop the service again | no |
| Device driver from WU | problem code cleared | roll back / delete the new oem INF (VM test) | maybe |
| flushdns | resolution test | not needed | no |
| w32tm resync | Last Sync Error 0, small offset | not needed | no |
| winsock / int ip reset | connectivity rule clears after reboot | re-apply the S04 static IP/DNS/route snapshot | **yes** |
| Driver Store delete | package gone; devices OK after reboot | `pnputil /add-driver <exported>.inf` | verify after reboot |

- DISM and the WU reset both touch Windows Update. If both a component-store fault and a WU fault are found, guardrail 2 blocks both fixes. The rule table needs an explicit order exception: WU reset first, then DISM. Read-only WU use by DISM should not count as a conflict.
- The tool's WU reset must omit Microsoft's regsvr32, sdset and winsock steps. They act outside the WU component, and Microsoft itself says to skip sdset unless the other steps failed.

### Gaps
- No Microsoft "undo" exists for DISM, SFC or winsock reset. A12.3 relies on a VM snapshot, which real machines don't have; a restore point is the closest substitute (not researched).

---

## P12.2 DISM RestoreHealth -> sfc /scannow -> verify

### Takeaway
Microsoft's order is DISM first, then SFC. DISM repairs from Windows Update by default; when WU can't be reached the error is 0x800F0906 (download failure). A local `/Source` works only when it matches the installed version, edition and language and is at the same or a later cumulative-update level. Otherwise the error is 0x800F081F (source missing). A stock ISO is usually older than a patched machine, so "needs a source ISO" becomes "needs a matching repair source, else a repair install".

### Cited Findings
- `Dism /Online /Cleanup-Image /ScanHealth` ("several minutes"), `/CheckHealth` (healthy / repairable / non-repairable), `/RestoreHealth /Source:... /LimitAccess`. With several `/Source` values, the first location that has the files wins. `/LimitAccess` blocks WU as primary or backup source. Repair source = the FoD source set by Group Policy. ms.date 2017-05-02, Win10/11 — [1] [D-official]
- WU is the default source. WIM sources need the `Wim:` prefix plus an index (`Wim:\\server\images\x.wim:3`). Use RTM media only. The source must be "patched to the latest Cumulative Update", because "if the target OS is patched to a higher level than the source ... repairing ... may fail". All language packs must be present. GP: Computer Configuration > Administrative Templates > System > "Specify settings for optional component installation and component repair". ms.date 2021-10-12 — [16] [D-official]
- Error codes (ms.date 2026-02-12) — [18] [D-official]:
  - **0x800F0906 CBS_E_DOWNLOAD_FAILURE**: cannot download the files from WU (network, proxy, firewall, or WSUS instead of WU).
  - **0x800F081F CBS_E_SOURCE_MISSING**: the source lacks the files, there is no read access, or the files are invalid for the running Windows version.
  - **0x800F0907 CBS_E_GROUPPOLICY_DISALLOWED**: policy says "Never attempt to download payload from Windows Update".
  - Log: `C:\Windows\Logs\DISM\dism.log`.
- Run DISM before SFC. If WU is broken, use `/Source:C:\RepairSource\Windows /LimitAccess`. Four SFC results:
  - "did not find any integrity violations"
  - "found corrupt files and successfully repaired them"
  - "found corrupt files but was unable to fix some of them"
  - "could not perform the requested operation" (Safe Mode; check WinSxS\Temp PendingDeletes/PendingRenames)

  Log: `%windir%\Logs\CBS\CBS.log`; `findstr /c:"[SR]"` extracts every run, so filter by date. Win10/11, no page date — [15] [D-official]
- sfc switches: `/scannow`, `/verifyonly`, `/scanfile`, `/verifyfile`, `/offwindir`, `/offbootdir`, `/offlogfile`. No exit codes documented. ms.date 2022-10-19 — [6] [D-official]
- Community, Feb 2024, Win10: 0x800f081f persisted with both `.esd` and `.wim` sources. Helpers said the source must match the version and fell back to an in-place repair install. Example: `/Source:wim:C:\source\install.wim:1 /limitaccess` — [21] [D-community]
- Win11 22H2+ with the Feb 2024 update or later: Settings > System > Recovery > "Fix problems using Windows Update". It reinstalls the current version and keeps apps, files and settings. Needs internet; not on managed devices; not on Win10 — [26] [D-official]

### Inferences
- Map 0x800F0906 to "WU source unreachable: repair WU or supply a matching source". Map 0x800F081F to "source mismatch: wrong index, edition, language or CU level".
- Pick the WIM/ESD index by edition name (`Get-WindowsImage -ImagePath`, Dism module, PS 5.1; not checked against its doc page). Media Creation Tool sticks carry `install.esd`, which needs the `esd:` prefix (community usage; Microsoft's page shows only `Wim:`).
- A realistic outcome when WU is broken and no matching source exists: report-only, "repair install recommended".
- Parse exit codes and logs, not console text, which is localized (same principle as Microsoft's pnputil warning [19]).
- Doc slip: [1] calls CheckHealth an "sfc argument"; it is a DISM switch.

### Gaps
- No official durations for RestoreHealth or sfc. Record them in A12.1 and set timeouts from that.
- sfc exit codes are undocumented. VM test: clean vs repaired vs unrepairable runs.
- Unknown whether a stopped or disabled wuauserv alone makes RestoreHealth fail. VM test: disable wuauserv, then RestoreHealth; record the HRESULT.
- `Repair-WindowsImage -Online -RestoreHealth` (PS 5.1 cmdlet) was not checked against its doc page.

---

## P12.3 WU component reset (rename, never delete) -> verify by WUA search

### Takeaway
Microsoft still publishes the manual reset (ms.date 2026-02-12, updated 2026-08-28, applies to Win10 and Win11). The official version:
- stops only **bits, wuauserv, cryptsvc** (msiserver and appidsvc appear only in community scripts);
- deletes `qmgr*.dat`;
- renames **`SoftwareDistribution\DataStore`, `SoftwareDistribution\Download` and `System32\catroot2`** to `.bak`, not the whole SoftwareDistribution folder.

Microsoft marks the rename as a step for when the first attempt failed. The plan's procedure is CONFIRMED in substance, with two corrections: follow the official folder list, and omit the extra steps.

### Cited Findings
- Official steps — [2] [D-official]:
  1. `net stop bits`, `net stop wuauserv`, `net stop cryptsvc`.
  2. Delete `%ALLUSERSPROFILE%\Application Data\Microsoft\Network\Downloader\qmgr*.dat`.
  3. Rename DataStore, Download and catroot2 to `.bak` (only if a first attempt failed). Optional 4.2 is `sc.exe sdset bits/wuauserv`, which "will overwrite your existing security ACLs ... Skip this step unless...".
  4. Re-register about 36 DLLs with regsvr32.
  5. `netsh winsock reset`.
  6. `net start` the three services.

  `proxycfg` (XP) and `bitsadmin /reset` (Vista) are legacy steps. A separate "if all else fails" variant runs `rd /s /q %systemroot%\SoftwareDistribution`, a delete the plan forbids. The page still links the WU Troubleshooter first.
- MSDT troubleshooters are deprecated on Win11 releases after 22H2: redirect to Get Help from 2023, the rest removed in 2024, MSDT removed in 2025. Win10 and Win11 22H2 keep the legacy troubleshooters. The WU row says "Link coming soon" — [17] [D-official]
- Microsoft's Win11 consumer route is "Fix problems using Windows Update" (reinstall); that page does not mention a manual reset — [26] [D-official]
- `IUpdateSearcher::Search` returns S_OK or a COM error (e.g. WU_E_INVALID_CRITERIA). Default criteria are `IsInstalled = 0 and IsHidden = 0` — [13] [D-official]

### Inferences
- catroot2 is locked while CryptSvc runs, so stop CryptSvc first, as Microsoft's order does. CryptSvc can restart on demand: retry the rename once, and on failure abort with nothing renamed and the services restarted.
- What is lost (inferred from what the folders hold; Microsoft does not say):
  - DataStore: the WU database, so Update history in Settings goes empty.
  - Download: pending payloads, which are re-downloaded.
  - qmgr*.dat: all queued BITS jobs, including other apps' jobs.

  Installed updates stay installed.
- The tool's S03 detector and guardrail 6 both read WU history. Persist the WU error evidence (HRESULTs, KBs, times) to stick state BEFORE renaming.
- Revert: stop the three services, move the newly created folders aside, rename `.aut-<runId>` back, start the services. Skipping "move aside" gives "target already exists".
- Verify in PS 5.1:
  ```powershell
  $s = New-Object -ComObject Microsoft.Update.Session
  $r = $s.CreateUpdateSearcher().Search("IsInstalled=0 and Type='Software'")
  ```
  Pass if it doesn't throw and ResultCode = 2 (Succeeded; the enum page was not fetched). The first scan after a DataStore reset is a full scan, so use a long timeout.
- Verdict for Win11 24H2/25H2: the manual procedure is still published and applies, but Microsoft's consumer guidance has moved to Get Help and the reinstall option.

### Gaps
- Search snippets only (pages not read): MS Q&A users report "Access to the path ...catroot2 is denied" and "target exists" rename errors. VM test: rename with CryptSvc running vs stopped.
- No Microsoft statement on msiserver or appidsvc.

---

## P12.4 Start stopped Automatic services with verify

### Takeaway
`Start-Service` only sends a start request. Microsoft documents that some services stop themselves when idle, and PowerShell then reports "start failed". Automatic (Delayed Start) updaters such as edgeupdate start, check and stop by design. A self-stopper list must exist at the detector, or benign services trip the kill switch.

### Cited Findings
- Start-Service "sends a start message to the Windows Service Controller". Already running: ignored without error. Disabled services fail with "Cannot start service ..."; check StartMode with `Get-CimInstance Win32_Service`. Services such as SysmonLog "stop automatically if they have no work to do"; PowerShell then shows `Service <display-name> start failed.` Needs elevation. PS 5.1 doc ms.date 2024-10-15 — [23] [D-official]
- edgeupdate: Automatic (Delayed Start); starts, checks for updates, stops shortly after; Server Manager flags it as an error; changes to Manual reverted to Automatic. Thread 2021-2022 — [24] [D-community]

### Inferences
- Pattern for PS 5.1:
  ```powershell
  $s = Get-Service X                 # skip if $s.StartType -eq 'Disabled'
  Start-Service -InputObject $s -ErrorAction Stop
  $s.WaitForStatus('Running', [TimeSpan]::FromSeconds(30))   # .NET method, works in 5.1
  Start-Sleep 60
  (Get-Service X).Status             # re-read after the wait
  ```
  `sc.exe start` returns at START_PENDING with no wait, so prefer Start-Service + WaitForStatus.
- Default ignore list: build it on a clean Win10 22H2 and Win11 25H2 VM from the Auto services that are not Running 10 minutes after boot. Include edgeupdate/edgeupdatem, other vendor updaters, and trigger-start services.
- Classify these as not-fixable, not FAILED (guardrail 7).

### Gaps
- No Microsoft list of by-design self-stopping Automatic services. Trigger-start detection (`sc qtriggerinfo`) was not researched.

---

## P12.5 Device Manager fixer (#19)

### Takeaway
- `pnputil /scan-devices`: Win10 2004+, so it covers Win10 22H2 and Win11. CONFIRMED.
- `/enum-devices /problem`: 1903+. But `/deviceids` is Win11 21H2+ only, so on Win10 22H2 the IDs must come from PowerShell device properties.
- `DriverHardwareID` is "the hardware ID **or compatible ID**" the update must match. Matching must cover both ID lists: CORRECTED.

### Cited Findings
- pnputil version table — [3] [D-official], ms.date 2024-01-08, updated 2025-11-12:
  - `/scan-devices [/instanceid <id>] [/async]`: 2004+
  - `/enum-devices` 1903+: `/problem [<code>]`, `/connected`, `/disconnected`, `/instanceid`, `/class`
  - `/drivers`: 2004
  - `/deviceids`, `/properties`, `/stack`: Win11 21H2
  - `/deviceid`, `/resources`: Win11 22H2
  - `/restart-device <instance ID>`: 2004+ (`/deviceid` Win11 21H2+)
  - `/add-driver /install` "will not force" a driver that isn't the highest ranked
- Examples: `pnputil /enum-devices /problem 28`, `/enum-devices /problem /deviceids`; after `/scan-devices` use `/enum-devices /connected`. ms.date 2025-11-05 — [22] [D-official]
- IWindowsDriverUpdate (QueryInterface on IUpdate, driver updates only) — [4] [D-official]:
  - `DeviceProblemNumber`, `DeviceStatus`: of the matching device
  - `DriverClass`
  - `DriverHardwareID`: "hardware ID or compatible ID that the Windows driver update must match to be installable"
  - `DriverManufacturer`, `DriverModel`, `DriverProvider`: language-invariant
  - `DriverVerDate`

  IWindowsDriverUpdate5 adds AutoDownload and AutoSelection — [5].
- Search criteria: `Type='Driver'`. `IsAssigned=1` returns "at most, one assigned Windows-based driver update ... for each local device". `BrowseOnly=1` = optional. OR is allowed only at the top level — [13] [D-official]
- `ExcludeWUDriversInQualityUpdate` (HKLM `Software\Policies\Microsoft\Windows\WindowsUpdate`, 1 = exclude), GP "Do not include drivers with Windows Updates", Win10 1607+. The page doesn't say whether direct WUA scans honour it. `SetPolicyDrivenUpdateSourceForDriverUpdates` matters only with WSUS. ms.date 2026-11-20 — [14] [D-official]
- `DEVPKEY_Device_DriverInfPath` = the OemNnn.inf that installed the device; not localized — [25] [D-official]

### Inferences
- Collect `DEVPKEY_Device_HardwareIds` and `DEVPKEY_Device_CompatibleIds` with `Get-PnpDeviceProperty` (PS 5.1). Compare case-insensitively with DriverHardwareID.
- Auto-install only on a hardware-ID match. A compatible-ID-only match (generic IDs such as `USB\Class_03`) is report-only.
- One update can match several identical devices; declare all of them in `touches`.
- Install only that update (standard WUA pattern; downloader/installer pages not fetched): add it to a `Microsoft.Update.UpdateColl`, run the downloader, then the installer; check ResultCode and RebootRequired.
- When WU offers no driver for the device, that is report-only, not a failure.
- Verify with `Get-PnpDevice`/CIM `ConfigManagerErrorCode`, not by parsing pnputil text. If the code persists, re-check after reboot.

### Gaps
- Does ExcludeWUDriversInQualityUpdate=1 suppress `Type='Driver'` results in a direct WUA search? VM test.
- IWindowsDriverUpdate4 `WindowsDriverUpdateEntries` semantics for multi-device matches: not fetched.
- Whether to also search BrowseOnly/optional drivers for devices with problem codes: VM test.

---

## P12.6 Network fixers (#21)

### Takeaway
`w32tm /resync` has no `/force` switch: CORRECTED. Its options are /nowait, /rediscover, /soft, and it waits by default. On stand-alone PCs, Windows Time refuses corrections larger than 15 h. `netsh int ip reset` DOES wipe static IP and gateway configuration: pitfall CONFIRMED. Both resets need a reboot. The Settings Network reset is a heavier operation and should not be used.

### Cited Findings
- `w32tm /resync [/computer:] [/nowait] [/rediscover] [/soft]` "throwing out all accumulated error statistics". `/rediscover` "Redetects the network configuration, rediscovers network sources". UDP 123. `/query /status /verbose` shows Last Sync Error and Phase Offset. Stand-alone defaults: NtpServer `time.windows.com,0x1`, MaxAllowedPhaseOffset 1 s, Max Pos/Neg PhaseCorrection **54,000 s (15 h)**: "it logs an event instead". ms.date 2025-09-18 — [12] [D-official]
- `netsh interface ip reset`: IP address and gateway settings "are reset, and you can reconfigure". Registry `...\services\Tcpip`. ms.date 2026-02-12 — [10] [D-official]
- woshub, 2024-03-16 — [11] [D-community]:
  - Winsock reset rewrites `WinSock2\Parameters` (backup key `Protocol_Catalog_Before_Reset`); reboot.
  - `int ip reset` / `int ipv6 reset` rewrite `Tcpip\Parameters` and `DHCP\Parameters`; static IPs and routes are lost; reboot.
  - Settings Network reset removes all adapters, auto-restarts after about 5 min, and loses Wi-Fi profiles and driver settings. In the author's test, VPN settings and the Wintun adapter survived.
  - `netcfg -d` removes all adapters, and VPN didn't work afterwards.
- The official WU reset bundles winsock reset — [2]

### Inferences
- Time fixer:
  1. Start w32time (often Manual/trigger-start on workgroup PCs).
  2. Run `w32tm /resync` (or `/rediscover`).
  3. Verify Last Sync Error 0 and the measured offset.

  If the offset is over 15 h: report-only, or a separate, explicitly declared set-date rule.
- `int ip reset`: snapshot static IPs, DNS and routes (S04) and re-apply them after the reboot. If any static configuration, VPN or virtual switch exists, make it report-only.
- Winsock reset removes third-party catalog/LSP entries that VPN, AV and filters rely on. Gate it only on a named connectivity rule, run it last in the run, set the reboot/resume flag, and verify post-reboot.
- flushdns has nothing to revert. The PS 5.1 equivalent is `Clear-DnsClientCache` (not doc-checked).

### Gaps
- Seen only in search snippets: the "no time data was available" error and 0x80070426 "service has not been started" (official article not fetched). VM test: stop w32time and resync; block UDP 123 and resync; record exit codes and text.
- No official statement on VPN or virtual adapter bindings after `int ip reset` / winsock reset. VM test with a Hyper-V vSwitch, WireGuard and a static IP; compare `Get-NetIPConfiguration` and `Get-NetAdapterBinding` before and after.

---

## P12.7 Driver Store cleanup (#20)

### Takeaway
Microsoft defines the two flags:
- `/force` = "delete driver package even when it is in use by devices"
- `/uninstall` = "uninstall driver package from any devices using it"

Therefore plain `/delete-driver` refuses in-use packages: CONFIRMED in semantics. The exact error text was not read, and it is localized anyway. Never pass `/uninstall` or `/force`. Microsoft says not to script against pnputil's default/text output because it is localized; use `Get-WindowsDriver -Online`, or XML/CSV output where it exists. Key pitfall: "not in use" ≠ "not needed". Packages for unplugged docks, printers, phones and cameras look unused.

### Cited Findings
- `/delete-driver <oem#.inf> [/uninstall] [/force] [/reboot]` (1607+). `/enum-drivers [/class (Win11 21H2)] [/files (Win11 22H2)]`. `/export-driver` (1607+) — [3] [D-official]
- Deleting a package means ensuring no devices are installed with it, then removing it. `/delete-driver ... /uninstall` does both. Afterwards the package is unavailable; reinstall from the original source. Manual deletion leads to "unpredictable behavior". An uninstalled device stays in the PnP tree and is reinstalled from the store on re-enumeration. ms.date 2025-07-11 — [9] [D-official]
- "Don't use scripts to process the default output or the 'text' /format option since that output can change and is localized." Inventory example: `pnputil /enum-drivers /files /format CSV /output-file ...`. Unused-package example: `[xml]$x = pnputil /enum-drivers /devices /format xml; $x.pnputil.driver | where {$_.devices.count -eq 0}`. Test removals on a non-critical PC, with backups and a restore point. `driverquery` "can produce misleading output". ms.date 2025-11-15 — [19] [D-official]
- `Get-WindowsDriver -Online` returns third-party drivers unless `-All`; `-Driver oemN.inf` gives detail; Dism module, works in 5.1 — [7] [D-official]
- `DEVPKEY_Device_DriverInfPath` maps a device to its oemNnn.inf — [25] [D-official]
- DriverStore Explorer — [8] [D-community]:
  - "Old drivers" = drivers for which a newer version of the same driver exists.
  - Boot-critical drivers are skipped by default.
  - Grayed device names are not-connected devices (cameras, phones, drives); removing their drivers means reinstalling later.
  - "Unused" can include AV, network and printer drivers, with a warning first.
  - Force deletion may fail for print drivers.
- woshub, 2026-09-29: cleanmgr "Device driver packages" keeps only the latest version and disables Roll Back Driver. Don't delete DriverStore files manually. Export with `Export-WindowsDriver` and make a restore point first. Treat BootCritical with care — [20] [D-community]

### Inferences
- Data sources:
  - Packages: `Get-WindowsDriver -Online` (typed Version and Date; property names not confirmed from the doc page).
  - In-use map: `Get-PnpDevice` (all devices, not `-PresentOnly`) + `DEVPKEY_Device_DriverInfPath`, or `Win32_PnPSignedDriver.InfName`.
- Grouping and deletion rules:
  - Group by the plan's key; compare versions as `[version]` objects, not strings.
  - Keep: the newest package; anything referenced by present OR non-present devices; BootCritical packages; Printer, Net and AV/filter classes unless explicitly allowed.
- Per package:
  1. Export it to the stick.
  2. Measure its FileRepository folder size (bytes freed).
  3. Delete without flags.
  4. Check the result by exit code plus re-enumeration, not by message text.

  Revert = `pnputil /add-driver <export>.inf`.
- One INF name can cover several hardware generations. Delete an older package only if the kept package covers its hardware IDs (needs INF parsing), or at least only if no devnode references it.

### Gaps
- Exact message and exit code of an in-use refusal: the commonly quoted "One or more devices are presently installed using the specified INF" was seen only in a search snippet. VM test, in en-US and one other language.
- Critical: does pnputil (no flags) refuse a package bound only to a NON-PRESENT device? VM test with an unplugged USB device.
- `/enum-drivers /devices /format xml|csv` appears in Microsoft's sample [19] but not in the syntax reference [3], which documents `/format` only for `/enum-containers` (Win11 23H2+). Minimum build unknown, probably Win11 only. Test on Win10 22H2 and Win11 24H2.

---

## P12.8 Guardrail integration end to end (#27)

### Takeaway
The findings expose four integration points:
- shared `touches` (DISM reads WU; winsock inside the WU reset);
- fixes that need a reboot (winsock/IP reset);
- evidence destroyed by a fix (WU history);
- benign non-fixes that must not consume kill-switch strikes.

### Cited Findings
- DISM's default source is WU — [16]. The WU reset bundles winsock and ACL resets — [2]. Winsock/IP resets need a reboot — [11]. Self-stopping services report "start failed" — [23]. Deleted packages are gone, and cleanup disables rollback — [9], [20].

### Inferences
- `touches` declarations:
  - DISM = {component-store, WU:read}
  - WU reset = {WU, bits, cryptsvc}
  - Service start = {service:<name>}
  - Device fixer = {device:<id>, WU:read}
  - Winsock = {net-stack}
  - IP reset = {net-stack, ip-config}
  - Driver Store = {driver-store}
- Order: WU reset before DISM; Device fixer before Driver Store cleanup; network resets last (reboot).
- Not-fixable outcomes don't count toward the kill switch: no WU driver match, service stops by design, 0x800F081F with no source.
- Store fingerprints in stick state before fixing (device ID + problem code, WU HRESULTs, DISM state). These feed guardrail 6.
- Report-only tier: network resets when static IP, VPN or a vSwitch exists; packages for non-present devices; clock offsets over 15 h.

### Gaps
- A12.3/A12.4 depend on reverts that DISM, SFC and winsock don't have; only a VM snapshot covers them.

---

## Verdicts on [K]/[U] facts

| # | Plan fact | Verdict | Evidence / correction | Source |
|---|---|---|---|---|
| 1 | WU component reset procedure (S08.2/P12.3) [K] | **CONFIRMED with corrections** | Stop bits, wuauserv, cryptsvc (not msiserver or appidsvc). Delete qmgr*.dat. Rename DataStore, Download, catroot2. Restart. Omit Microsoft's optional sdset, regsvr32 and winsock steps. Still published for Win10/11 (2026). History loss is inferred. | [D-official] [2] |
| 2 | `/delete-driver` without `/force` refuses in-use packages [K] | **CONFIRMED (semantics)**; message/exit code and non-present-device behaviour **STILL UNVERIFIED** | Per the flag definitions. VM test: (a) present device, (b) unplugged device; record `$LASTEXITCODE`. | [D-official] [3], [9] |
| 3 | WU broken -> "needs a source ISO" [K] | **CORRECTED** | 0x800F0906 = download failure. The source must match version, edition, language and be at the same or a later CU level, else 0x800F081F. Use the correct `wim:`/`esd:` index and `/LimitAccess`. Fallback: repair install; on Win11, "Fix problems using WU" (needs working WU). | [D-official] [16], [18]; [D-community] [21] |
| 4 | `pnputil /scan-devices` [K] | **CONFIRMED** | Win10 2004+, so Win10 22H2 and all Win11. | [D-official] [3] |
| 5 | Match `DriverHardwareID` against device hardware IDs [K] | **CORRECTED** | It is the hardware ID **or compatible ID**. Match both lists; auto-install only on a hardware-ID match. | [D-official] [4] |
| 6 | Group from `pnputil /enum-drivers` text (S08.6) | **CORRECTED** | Localized output; use Get-WindowsDriver or XML/CSV. | [D-official] [19] |
| 7 | `/enum-drivers /devices /format xml` on all targets | **STILL UNVERIFIED** | Sample only; test on Win10 22H2 and Win11 24H2. | [D-official] [19], [3] |
| 8 | Keep newest + in-use is enough | **CORRECTED** | Also keep non-present-device packages, BootCritical packages, and printer/net/AV classes; export first. | [D-community] [8], [20] |
| 9 | `w32tm /resync` fixes offset > 60 s | **CORRECTED** | No `/force`. The service must run. More than 15 h is not corrected on stand-alone PCs. | [D-official] [12] |
| 10 | winsock/IP reset need a reboot | **CONFIRMED** | `int ip reset` also wipes static IP and gateway. | [D-official] [10]; [D-community] [11] |
| 11 | IP reset effect on VPN/virtual adapters | **STILL UNVERIFIED** | VM test with a vSwitch, WireGuard and a static IP. | — |
| 12 | Start Auto services, verify after 60 s | **CONFIRMED with pitfall** | Self-stoppers report "start failed"; edgeupdate stops by design; ignore list required. | [D-official] [23]; [D-community] [24] |
| 13 | DISM then sfc; verify with ScanHealth + verifyonly | **CONFIRMED** | sfc exit codes undocumented; use CBS.log `[SR]`. | [D-official] [1], [6], [15] |
| 14 | Policy may hide WU drivers | **PARTLY CONFIRMED** | ExcludeWUDriversInQualityUpdate exists; its effect on a direct WUA search is unverified (VM test). | [D-official] [14] |
| 15 | WU troubleshooter usable | **CORRECTED** | Deprecated on Win11 after 22H2 (Get Help); Win10 keeps it. | [D-official] [17] |

### Pitfalls / known issues
1. Wrong WIM index or an older-CU ISO gives 0x800F081F.
2. Console text (pnputil, sfc, DISM) is localized: use exit codes, logs, XML, CIM.
3. Never pass `/uninstall` or `/force`.
4. Unplugged-device packages look unused.
5. Cleanup kills Roll Back Driver.
6. The WU reset wipes the history the tool relies on.
7. The official WU reset bundles winsock and ACL resets.
8. `int ip reset` wipes static configuration and needs a reboot.
9. No `/force` on w32tm, and a 15 h limit.
10. Self-stopping services.
11. `/deviceids` is Win11-only.
12. Compatible-ID matches can pick generic drivers.

No PS 7-only examples are cited. All cmdlets and COM objects used exist in Windows PowerShell 5.1.

---

## Sources (read in full this session)

1. https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/repair-a-windows-image — Microsoft, official, 2017-05-02 (upd. 2021-12-15) — DISM switches, /Source, /LimitAccess.
2. https://learn.microsoft.com/en-us/troubleshoot/windows-client/installing-updates-features-roles/additional-resources-for-windows-update — Microsoft, official, 2026-02-12 (upd. 2026-08-28) — WU reset procedure.
3. https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax — Microsoft, official, 2024-01-08 (upd. 2025-11-12) — pnputil flags and minimum versions.
4. https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nn-wuapi-iwindowsdriverupdate — Microsoft, official, 2018-12-05 — driver update properties.
5. https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nn-wuapi-iwindowsdriverupdate5 — Microsoft, official, 2018-12-05 — AutoDownload/AutoSelection.
6. https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/sfc — Microsoft, official, 2022-10-19 — sfc switches.
7. https://learn.microsoft.com/en-us/powershell/module/dism/get-windowsdriver — Microsoft, official, 2016-12-21 (upd. 2025-05-14) — Get-WindowsDriver.
8. https://github.com/lostindark/DriverStoreExplorer — GitHub, community, undated — old/unused driver logic and warnings.
9. https://learn.microsoft.com/en-us/windows-hardware/drivers/install/how-devices-and-driver-packages-are-uninstalled — Microsoft, official, 2025-07-11 — package deletion semantics.
10. https://learn.microsoft.com/en-us/troubleshoot/windows-server/networking/ip-default-gateway-settings-assigned-incorrectly — Microsoft KB2473489, official, 2026-02-12 — int ip reset wipes IP/gateway.
11. https://woshub.com/reset-network-windows/ — Windows OS Hub, community, 2024-03-16 — what the network resets change.
12. https://learn.microsoft.com/en-us/windows-server/networking/windows-time-service/windows-time-service-tools-and-settings — Microsoft, official, 2025-09-18 — w32tm options and limits.
13. https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdatesearcher-search — Microsoft, official, 2018-12-05 — search criteria.
14. https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-update — Microsoft, official, 2026-11-20 — ExcludeWUDriversInQualityUpdate.
15. https://support.microsoft.com/en-us/topic/use-the-system-file-checker-tool-to-repair-missing-or-corrupted-system-files-79aa86cb-ca52-166a-92a3-966e85d4094e — Microsoft Support, official, undated — DISM before SFC, SFC results, CBS.log.
16. https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/configure-a-windows-repair-source — Microsoft, official, 2021-10-12 — repair source requirements.
17. https://support.microsoft.com/en-us/windows/deprecation-of-microsoft-support-diagnostic-tool-msdt-and-msdt-troubleshooters-0c5ac9a2-1600-4539-b9d0-069e71f9040a — Microsoft Support, official, undated — troubleshooter deprecation.
18. https://learn.microsoft.com/en-us/troubleshoot/windows-client/application-management/dotnet-framework-35-installation-error — Microsoft KB2734782, official, 2026-02-12 — CBS error codes.
19. https://learn.microsoft.com/en-us/windows-hardware/drivers/driversecurity/create-a-driver-inventory — Microsoft, official, 2025-11-15 — localized-output warning, XML inventory.
20. https://woshub.com/how-to-remove-unused-drivers-from-driver-store/ — Windows OS Hub, community, 2026-09-29 — cleanmgr behaviour, cautions.
21. https://learn.microsoft.com/en-us/answers/questions/4057371/dism-error-0x800f081f-couldnt-restore-health-with — MS Q&A, community, Feb 2024 — real-world 0x800f081f.
22. https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-examples — Microsoft, official, 2025-11-05 — pnputil examples.
23. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/start-service?view=powershell-5.1 — Microsoft, official, 2024-10-15 — Start-Service semantics.
24. https://learn.microsoft.com/en-us/answers/questions/297547/edgeupdate-service-on-windows-server-2016-1607 — MS Q&A, community, 2021-2022 — edgeupdate stops by design.
25. https://learn.microsoft.com/en-us/windows-hardware/drivers/install/devpkey-device-driverinfpath — Microsoft, official, 2018-10-17 — device-to-INF property.
26. https://support.microsoft.com/en-us/windows/resolve-windows-update-issues-497ac6da-7cac-4641-82a5-f50398d879a0 — Microsoft Support, official, undated — Win11 "Fix problems using Windows Update".
