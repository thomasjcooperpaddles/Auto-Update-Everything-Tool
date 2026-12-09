# P4 - Patch My PC Home Updater + Microsoft Store app updates (stage S10) - research notes

Research date: 25-Nov-2026. Web research only; nothing was run on, queried from, or downloaded to any machine.
Labels: [D-official] = vendor or Microsoft documentation; [D-community] = forum, blog, GitHub issue or third-party post. Patch My PC forum posts by PMPC staff are marked [D-community, vendor staff].
PS note: every command below is Windows PowerShell 5.1 unless flagged. `Get-WmiObject` exists only in 5.1, not in PS7. `Get-CimInstance`/`Invoke-CimMethod` work in both.

---

## P4.1 Patch My PC Home Updater: version, packaging, runtime, switches, files, licence

### Takeaway
v5 is current: the latest stable build is 5.4.5.0 (09-Jul-2026). v4 was deprecated on 19-Aug-2025, and its last build auto-migrated users to v5. v5 is 64-bit only and needs Windows Desktop Runtime 8.0 x64, which the MSI installs silently. The plan's "MSI-only" is out of date: v5.0 dropped portable, but 5.2.1.0 (14-May-2025) brought back an official portable v5 that can run from USB. The official FAQ still lists `/s` and `/auto`, but v5 logs show the app's own scheduled task using `/silent`, plus internal `/silentall -nofreqcheck`. Literal `/s` on v5 is still unverified.

### Cited Findings
**Version and v4 vs v5**
- Latest release is 5.4.5.0, dated 09-Jul-2026 (scheduler UI improvements, "better matching for multiple installed versions"). The release-notes page was updated 20-Jul-2026. No newer build is listed as of this research — [PMPC release notes](https://patchmypc.com/home-updater/release-notes/) [D-official]
- 4.5.0.9 (19-Aug-2025): "We expect this to be the final release of the legacy (version 4)…". It "will automatically migrate users to the new version 5" and "Automatically installs .NET 8 if it is not already present on the system which is required for version 5" — [release notes](https://patchmypc.com/home-updater/release-notes/) [D-official]
- FAQ: v4 has been deprecated since 19-Aug-2025 and gets no further updates or support. 32-bit users are not auto-migrated. The v4 beta channel started migrating on 15-Mar-2025 — [PMPC FAQ, Home Updater](https://patchmypc.com/faq/category/home-updater/) [D-official]
- v5 vs v4 differences, per 5.0.0.0 (22-Oct-2024):
  - new UI with dark mode, plus My Apps and App Library tabs
  - "now installed with an MSI installer" and "No longer Portable"
  - "now exclusively a 64-bit application"
  - "no longer requires .NET Framework 4.5"; instead "requires the latest Microsoft Windows Runtime 8.0, which installs silently with the Home Updater installer"
  
  Source: [release notes](https://patchmypc.com/home-updater/release-notes/) [D-official]

**Packaging: MSI vs portable (the conflict, settled)**
- 5.2.1.0 (14-May-2025): "Introduced a portable version of Home Updater for users who want to run it without installation". Later portable fixes:
  - 5.2.3.0: portable app removal
  - 5.3.2.0: fix for a portable path containing spaces
  - 5.4.1.0: portable apps keep the old version after an update
  
  Source: [release notes](https://patchmypc.com/home-updater/release-notes/) [D-official]
- FAQ: "Is there a portable version?" Yes. It needs no installation and can run on demand from a USB drive. Beta builds come as both MSI and portable — [PMPC FAQ](https://patchmypc.com/faq/category/home-updater/) [D-official]
- Why sources conflict: pages from Oct 2024 to May 2025 correctly describe v5 as MSI-only. Pages from May 2025 onward describe the portable v5.

**Architecture and runtime**
- System requirements:
  - Internet access
  - "Microsoft Windows Desktop Runtime 8.0 (64-Bit)"
  - 64-bit Windows 10 or later (client), or Server 2016 or later
  
  The FAQ does not say whether the portable build needs the runtime pre-installed — [PMPC FAQ](https://patchmypc.com/faq/category/home-updater/) [D-official]
- v5 fails to install on Windows 8.1 because it depends on .NET 8.0. Staff said they had not tested 8.1 (Mar-Apr 2025) — [PMPC forum msg 21622](https://forum.patchmypc.com/index.php?msg=21622) [D-community, vendor staff]
- ARM entries in the v5 notes (5.3.0.3, 5.3.1.0, 5.3.2.0) cover ARM installers for the apps it updates, not Home Updater itself — [release notes](https://patchmypc.com/home-updater/release-notes/) [D-official]

**Command-line switches**
- Official FAQ "What command line options are available" (posted 09-Aug-2024, updated 24-Jun-2025, no version stated):
  - `/s` = "Will run any needed updates automatically with no graphical interface"
  - `/auto` = "…automatically with a graphical interface"
  
  Source: [PMPC FAQ: command line](https://patchmypc.com/faq/what-command-line-options-are-available/) [D-official]
- No v5 release note mentions command-line switches. The `/s` and `/auto` switches appear only in the v4-era 4.0.1.1 notes — [release notes](https://patchmypc.com/home-updater/release-notes/) [D-official]
- v5.2.1.1 log (22-May-2025): the scheduled task runs `C:\Program Files\Patch My PC\Patch My PC Home Updater\PatchMyPC-HomeUpdater.exe` with arguments `/silent`, start-in being that folder. Staff said the line "Scheduled task has been invalidated" can be ignored — [PMPC forum msg 21753](https://forum.patchmypc.com/index.php?msg=21753) [D-community, vendor staff]
- v5 log (23-Apr-2025): "Starting updater with following args: /silentall -nofreqcheck" (the auto-updater task). The task is named "Patch My PC Home Updater - Update Apps". A "path is empty" scheduled-task bug was fixed in 5.2.0.1, after which scheduled silent updates worked — [PMPC forum msg 21592](https://forum.patchmypc.com/index.php?msg=21592) [D-community, vendor staff]
- v5.3.x (Aug-Oct 2025): staff listed three scheduled tasks:
  - "- Check Apps": every 2 h by default, can be disabled
  - "- Update Apps": configured in the Scheduler view
  - "- Self Updater": "cannot be disabled or removed"
  
  The SYSTEM-context task failed to update apps for one user. A task they created under their own account with `/silent` worked. A "start in" value broke the task again after the upgrade to 5.3.1.0 — [PMPC forum msg 21979](https://forum.patchmypc.com/index.php?msg=21979) [D-community, vendor staff]

**Settings and logs**
- Logs folder defaults to `C:\ProgramData\PatchMyPC\`. It also holds `local.dat`, and `Updater.ini` is referenced. The "View Logs Folder" button is on the About panel. On 5.4.4.0/5.4.5.0 (May-Nov 2026), many users get "Access denied to …\local.dat". Deleting the file clears it only temporarily, and no staff fix had been posted — [PMPC forum msg 22551](https://forum.patchmypc.com/index.php?msg=22551) [D-community]
- Staff asked for `%programdata%\PatchMyPC\PatchMyPCHomeUpdater.log`. They acknowledged a bug where "a few actions may log to the 'PatchMyPC' folder" (May 2025) — [PMPC forum msg 21592](https://forum.patchmypc.com/index.php?msg=21592) [D-community, vendor staff]
- A different path, `C:\ProgramData\Patch My PC\PatchMyPCHomeUpdater.log` (with spaces), was requested for v5 in Mar-Apr 2025 — [PMPC forum msg 21416](https://forum.patchmypc.com/index.php?msg=21416) [D-community, vendor staff]. The two paths conflict, so the log path must be found at runtime.
- Release-note items that help on a USB stick:
  - 5.1.3.0: settings export/import as JSON, and app-list export/import
  - 5.0.3.0 and 5.3.1.0: log file names include the computer name (suffix or prefix option)
  - 5.1.0.0: option to keep installers
  - 5.2.1.0: "log file was being written to the wrong folder" fixed
  
  Source: [release notes](https://patchmypc.com/home-updater/release-notes/) [D-official]

**Detection, silent behaviour, skips**
- "Over 500" apps, including portable variants (for example "AnyDesk Portable"). Apps "install/update silently by default", and silent install can be turned off per app. It "Suppresses restarts when performing application updates" and has an "Option to automatically close programs before updating it". The detection method is not described — [PMPC supported products](https://patchmypc.com/home-updater-supported-products) [D-official]
- Portable apps are detected and updated only if Home Updater originally downloaded them. Per-app "Disable Auto Updating" is under the three-dot menu in My Apps — [PMPC FAQ](https://patchmypc.com/faq/category/home-updater/) [D-official]
- Example of an app it cannot update silently: the "Dashboard" app's installer appeared to have "lost its silent install option". Support said it might be removed from the catalog, and the user had to update it manually (Mar-Apr 2025) — [PMPC forum msg 21416](https://forum.patchmypc.com/index.php?msg=21416) [D-community, vendor staff]

**Licence**
- Free, but only for non-commercial, consumer use. Commercial or business use is not allowed, and details are in section 7 of the Terms of Service shown in the installer — [PMPC FAQ](https://patchmypc.com/faq/category/home-updater/) [D-official]. The ToS was last updated 10/22/24 (5.0.5.0 note) — [release notes](https://patchmypc.com/home-updater/release-notes/) [D-official]. The owner's personal use fits.

### Inferences
- **Conflict with rule B11 ("never kill running apps").** PMPC has an option to close programs automatically before updating. The tool must make sure it is off, using an exported settings JSON carried on the stick and verified before each run. Otherwise PMPC could close an app that P3.7/P3.10 deliberately deferred.
- **Switch to use.** `/silent` is the argument PMPC v5 itself writes into its task, so it is the strongest candidate for headless runs. Literal `/s` (FAQ) may still be accepted as a legacy alias, but nothing confirms that for v5.
- **Elevation context.** The SYSTEM-context failure report suggests running PMPC as the elevated operator account (the tool's own context), not as SYSTEM.
- **No completion signal or per-app result.** None was found in the CLI documentation, so P4.3's registry diff is the right way to verify what changed. Log lines such as "No applications to update/install. Exit task." could be parsed as a secondary signal.
- **Installed (MSI) footprint.** A Program Files install, three scheduled tasks (one cannot be removed), and the .NET 8 Desktop Runtime. This is persistent change on every machine and the core of D-06.

### Gaps
- No official v5 command-line reference exists beyond the version-less FAQ. Exit codes are undocumented.
- Whether the portable v5 bundles the .NET runtime (self-contained) or needs Desktop Runtime 8.0 installed was not stated anywhere.
- Whether portable mode creates the three scheduled tasks, including the "Self Updater", is unknown.
- Where portable mode keeps settings and logs is unknown.
- A search snippet mentioned `%AppData%\Roaming\Patch My PC\app-settings.json` as the settings file. I did not read that page, so this is UNVERIFIED.
- How installed apps are detected (presumably uninstall registry and file versions) is not documented officially.
- **.NET 8 lifecycle, not checked in this session.** My background knowledge is that .NET 8 LTS support ended around 10-Nov-2026, which would mean PMPC currently depends on an out-of-support runtime. This could not be confirmed here. Check dotnet.microsoft.com/platform/support/policy and the PMPC release notes for a .NET 10 move before deciding D-06.
- No Reddit r/software or r/PatchMyPC threads were read. The Neowin v5 article returned HTTP 403. Community evidence comes mainly from the vendor forum.

---

## P4.2 Run order (after winget)

### Takeaway
No source contradicts running PMPC after winget. PMPC's own scheduled tasks can race with the tool, so they should be disabled or checked during a run.

### Cited Findings
- On an MSI install, PMPC runs a "Check Apps" task every 2 h by default and an "Update Apps" task on a schedule. The "Self Updater" task cannot be disabled — [PMPC forum msg 21979](https://forum.patchmypc.com/index.php?msg=21979) [D-community, vendor staff]
- Home Updater checks for its own updates daily via a scheduled task and when the app closes. Auto-update can be turned off in the options panel — [PMPC FAQ](https://patchmypc.com/faq/category/home-updater/) [D-official]

### Inferences
- If installed (MSI), PMPC may self-update or update apps outside the tool's run. That would muddy the before/after diff unless the tool turns off PMPC's app scheduler and self-update in the settings it carries.

### Gaps
- No source was found on how PMPC and winget interact when both manage the same app, for example version-string mismatches.

---

## P4.3 Before/after uninstall-registry diff

### Takeaway
Read four 64-bit-view locations:
- HKLM `...\Uninstall`
- HKLM `WOW6432Node\...\Uninstall`
- HKCU `...\Uninstall`
- each loaded `HKU\<SID>\...\Uninstall`

Do this from a 64-bit PowerShell 5.1 process, or open explicit Registry64/Registry32 views. DisplayVersion is reliable for MSI products (derived from ProductVersion) and only as good as the installer for everything else.

### Cited Findings
- MSI writes uninstall values under `HKEY_LOCAL_MACHINE\Software\Microsoft\Windows\CurrentVersion\Uninstall`, in a subkey named by the ProductCode GUID. DisplayVersion, VersionMajor/VersionMinor/Version are "Derived from ProductVersion". InstallDate is replaced on each patch or repair — [MS Learn: Uninstall registry key](https://learn.microsoft.com/en-us/windows/win32/msi/uninstall-registry-key) [D-official]
- Redirection on Win7 and later:
  - `HKEY_LOCAL_MACHINE\SOFTWARE` is "Redirected" under WOW64, and Wow6432Node is the redirected location for x86 processes on AMD64.
  - `HKEY_CURRENT_USER\SOFTWARE` is "Shared", meaning not split.
  - HKCU is a symbolic link to `HKEY_USERS\[SID]`.
  
  Source: [MS Learn: Registry keys affected by WOW64](https://learn.microsoft.com/en-us/windows/win32/winprog64/shared-registry-keys) [D-official]
- PMPC 5.4.5.0 added "better matching for multiple installed versions", so multiple uninstall entries for one app do occur in practice — [release notes](https://patchmypc.com/home-updater/release-notes/) [D-official]

### Inferences
- Paths to snapshot:
  - (1) `HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*`
  - (2) `HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*`
  - (3) `HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*`
  - (4) `Registry::HKEY_USERS\<SID>\Software\Microsoft\Windows\CurrentVersion\Uninstall\*` for each loaded user SID
  
  Users who are not logged on have no loaded hive. Loading NTUSER.DAT means writing to the registry, so skip it and log the user instead.
- **Pitfall (32-bit host).** If the tool is ever started from 32-bit PowerShell (SysWOW64), path (1) silently returns the WOW6432Node view. Assert `[Environment]::Is64BitProcess`, or use `[Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine','Registry64')` and `'Registry32'`.
- **Diff key.** Use the subkey name plus hive and view, not DisplayName alone. Treat these as version changes:
  - a key that disappears and is replaced by a new GUID (MSI major upgrade)
  - a change to DisplayVersion
  
  Skip entries with `SystemComponent=1` or no DisplayName, which is the usual ARP convention (not verified from a source this session).
- **When DisplayVersion is unreliable.** Non-MSI installers write it themselves and some never update it. Fall back to the file version of the DisplayIcon/InstallLocation executable when DisplayVersion is unchanged but PMPC logged an install.

### Gaps
- No official document lists every per-user uninstall location (for example MSIX apps, which do not appear here).
- No authoritative statement on DisplayVersion reliability for non-MSI installers was found.

---

## P4.4(a) `winget upgrade --source msstore`

### Takeaway
The plan's [K] is CORRECTED, because it is only partly true. winget can upgrade msstore packages whose version it knows, which in practice means mostly Win32 apps distributed through the Store. For packaged UWP/MSIX Store apps the msstore REST source still gives no version, so they show "Unknown" and winget reports "No applicable upgrade found". This was confirmed open as of Jul 2026. Expect `--source msstore` to cover only a minority of Store apps. Steps (b) and (c) carry the rest.

### Cited Findings
- msstore is a default source ("The Microsoft Store catalog"), at `https://storeedgefd.dsx.mp.microsoft.com/v9.0`. Source agreements must be accepted before use (`--accept-source-agreements`) and are shown again after `winget source reset --force`. `source reset/add/remove` need administrator rights. Page ms.date 2026-07-19 — [MS Learn: winget source](https://learn.microsoft.com/en-us/windows/package-manager/winget/source) [D-official]
- `winget upgrade` options include:
  - `-s/--source`, `-h/--silent`
  - `--accept-package-agreements`, `--accept-source-agreements`, `--disable-interactivity`
  - `-u/--include-unknown`, `--authentication-mode` (silent/silentPreferred/interactive), `--force`
  
  Apps with no version "are always latest" and are not upgraded unless `--include-unknown` is given. Page ms.date 2026-07-19 — [MS Learn: winget upgrade](https://learn.microsoft.com/en-us/windows/package-manager/winget/upgrade) [D-official]
- Issue #2374, "MS Store shows an update, but Winget does not" (opened 26-Jul-2022, still open, last comment Jul 2026):
  - The maintainer says winget gets no version for traditional UWP Store apps, so they show as "Unknown".
  - In Oct 2025 the maintainer said the msstore source is run by the Store team. winget now gets versions for unpackaged Win32 apps but not packaged UWP apps.
  - `winget show <id> -s msstore` may display a version.
  
  Source: [winget-cli #2374](https://github.com/microsoft/winget-cli/issues/2374) [D-community, Microsoft maintainers on GitHub]
- WinGet 1.4 blog comments (Jan-Feb 2023):
  - MS PM: "The 'No applicable upgrade found.' message is due to the version being 'Unknown'" and suggested `--force`. The user reported `--force` did not work.
  - Errors seen with msstore: "Data required by the source is missing" (0x8a15000f) and "The server certificate did not match any of the expected values" (certificate pinning, 0x8a15005e).
  
  Source: [MS devblogs: Windows Package Manager 1.4](https://devblogs.microsoft.com/commandline/windows-package-manager-1-4/) [D-official post; comments D-community]

### Inferences
- Run `winget upgrade --source msstore --accept-source-agreements --disable-interactivity` in audit mode to list what is versionable. Upgrade per id with the P3.8 flag set.
- Do not use `--include-unknown` for msstore by default. It would reinstall every "Unknown" Store app on every run.
- The elevated context sees only the operator's own per-user Store apps (P3.2).

### Gaps
- No source was found on whether an MSA/Store sign-in is needed for `winget upgrade -s msstore` of free apps.
- No source covers how msstore behaves on Home vs Pro.

---

## P4.4(b) Triggering a Store update scan via the MDM WMI bridge (`UpdateScanMethod`)

### Takeaway
CONFIRMED as a long-standing community method (2016 to 2022), and asynchronous: it returns at once, with ReturnValue 0, before any app update finishes. Community users run it from an elevated admin PowerShell, not SYSTEM, including one Windows 10 Home user (2020). Officially, the CSP's edition table does not list Home and the docs only say it starts "the Windows Update scan". One report says it does nothing when the Store's "Update apps automatically" is off. Behaviour on Win11 24H2/25H2 Home is STILL UNVERIFIED.

### Cited Findings
- CSP node `./Device/Vendor/MSFT/EnterpriseModernAppManagement/AppManagement/UpdateScan`:
  - "Used to start the Windows Update scan"
  - Format null, Access Type Exec, scope Device and User
  - editions listed: Pro, Enterprise, Education, IoT Enterprise/LTSC. Home is not listed.
  - Windows 10 1511 and later
  
  `LastScanError` (int, Get) "Reports the last error code returned by the update scan". `AppInventoryQuery`/`AppInventoryResults` support `Source="AppStore"` inventory. Page ms.date 2026-10-14 — [MS Learn: EnterpriseModernAppManagement CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/enterprisemodernappmanagement-csp) [D-official]
- WMI class `MDM_EnterpriseModernAppManagement_AppManagement01` is `[InPartition("local-system","local-user"), dynamic, provider("DMWmiBridgeProv")]`, in namespace `Root\cimv2\mdm\dmmap`. Methods are RemovePackageMethod and UpdateScanMethod ("Method for starting the Windows Update scan"); properties include LastScanError. Minimum client is "Windows 10 [desktop apps only]". Updated 2024-10-28 — [MS Learn: WMI class](https://learn.microsoft.com/en-us/windows/win32/dmwmibridgeprov/mdm-enterprisemodernappmanagement-appmanagement01) [D-official]
- 2016 TechNet thread:
  - Original poster: `(Get-WmiObject -Namespace root\cimv2\mdm\dmmap -Class MDM_EnterpriseModernAppManagement_AppManagement01).UpdateScanMethod()` "seems to be the equivalent of clicking 'Check for Updates' and 'Update All'". It "doesn't wait for the updates to complete before returning", with no completion method found.
  - Microsoft staff pointed to the scheduled task `\Microsoft\Windows\WindowsUpdate\Automatic App Update`.
  - 2019 reply: the `Get-CimInstance … | Invoke-CimMethod -MethodName UpdateScanMethod` one-liner "Works great".
  
  Source: [MS Learn archive: TechNet forum](https://learn.microsoft.com/en-us/archive/msdn-technet-forums/5ac7daa9-54e6-43c0-9746-293dcb8ef2ec) [D-community]
- Feb 2020 Tech Community:
  - A Windows 10 Home user ran it daily as a scheduled task; the account context was not stated.
  - Another user, running elevated, got ReturnValue 0.
  - With Store "Update apps automatically" OFF nothing happened. With it ON the Store downloaded a Mail and Calendar update. The poster cautioned this might have been coincidence.
  
  Source: [Tech Community thread](https://techcommunity.microsoft.com/t5/windows-10/how-to-change-the-frequency-of-windows-store-app-updates-on/m-p/1175665) [D-community]
- PowerShell Gallery `PSSystemDiagnostics` `Update-StoreApps.ps1` requires admin ("This command must be run as an administrator"). It calls the method through a CIM session, treats `ReturnValue -ne 0` as failure, and does no polling — [PSGallery script](https://www.powershellgallery.com/packages/PSSystemDiagnostics/0.1.0/Content/Public%5CUpdate-StoreApps.ps1) [D-community]
- Microsoft Q&A (Jul 2022): an MVP suggested the Get-WmiObject variant and winget. No confirmed outcome was posted — [MS Q&A 912234](https://learn.microsoft.com/en-us/answers/questions/912234/forcing-ms-store-apps-updates) [D-community]
- Alternative or controlling policy: "Turn off Automatic Download and Install of updates", at `HKLM\SOFTWARE\Policies\Microsoft\WindowsStore\AutoDownload` REG_DWORD. Value 2 means apps are not updated; 4 means they update automatically. If not configured, the user's Store setting decides. "Turn off Store application" (`RemoveWindowsStore`) in computer context "turns off app updates", and "Access to the Store is required for installing app updates" — [MS Learn: Group Policy and packaged apps](https://learn.microsoft.com/windows/msix/group-policy-msix) [D-official]

### Inferences
- PS 5.1 call, flagged as community, not official:

  ```powershell
  $r = Get-CimInstance -Namespace root\cimv2\mdm\dmmap -ClassName MDM_EnterpriseModernAppManagement_AppManagement01 |
       Invoke-CimMethod -MethodName UpdateScanMethod
  ```
  
  Log `$r.ReturnValue` and, afterwards, the instance's `LastScanError`. Wrap it in try/catch, because the class may not be present or may throw on some editions.
- **Pre-check.** Read `AutoDownload` under the policy key, and report "Store auto-update disabled by policy". The tool should not change it, because that would be a persistent configuration change. Possibly also check the user's Store setting.
- **Fallback for Home or failure.** `Start-Process 'ms-windows-store://downloadsandupdates'` would open the Store's updates page for the operator to click. No source was read for this URI; see Gaps.

### Gaps
- No official statement on SYSTEM vs admin. Community evidence says elevated admin works. The WMI-bridge PowerShell how-to page returned 404.
- No official statement on Home. The single community Home report is from Win10 in 2020.
- No source on Win11 24H2/25H2 behaviour, or on whether the "Automatic App Update" scheduled task still exists there.
- No source read for `ms-windows-store://downloadsandupdates`.

---

## P4.4(c) Polling `Get-AppxPackage`

### Takeaway
Poll the operator's own packages: the default per-user view works in the elevated admin session. Key on PackageFamilyName and compare Version. Use `-AllUsers` only for audit, since it needs admin and returns per-user data. No source gives a typical Store update duration, so the plan's 10-minute default stays a design choice.

### Cited Findings
- `Get-AppxPackage` lists packages in a user profile. Listing another profile's packages, or using `-AllUsers`, requires administrator rights. `-User` accepts domain\user, UPN, user or SID. By default only `Main` and `Framework` types are returned (`-PackageTypeFilter` also takes Bundle, Resource, Optional, Xap). Output is an `AppxPackage` object containing the full name — [MS Learn: Get-AppxPackage](https://learn.microsoft.com/en-us/powershell/module/appx/get-appxpackage) [D-official]
- The UpdateScan call does not wait for updates to finish, and no completion signal is known (2016) — [TechNet archive](https://learn.microsoft.com/en-us/archive/msdn-technet-forums/5ac7daa9-54e6-43c0-9746-293dcb8ef2ec) [D-community]

### Inferences
- Snapshot `Get-AppxPackage -PackageTypeFilter Main | Select Name, PackageFamilyName, Version, PackageFullName, SignatureKind` before the scan. Poll every 30-60 s up to N minutes. Report each family whose `[version]` increased. Filter on `SignatureKind -eq 'Store'` to focus on Store apps (property not verified from the doc this session).
- Use `-PackageTypeFilter Main` so framework packages (VCLibs, .NET Native) do not flood the change log. They can be logged separately.
- The Appx module is native in Windows PowerShell 5.1. On PS7 it needs Windows PowerShell compatibility, which does not affect this 5.1-only tool.

### Gaps
- No source on how long Store updates take, or how to detect "still downloading" from PowerShell.

---

## P4.5 Audit mode

### Takeaway
Store candidates can be listed in two parts:
- the versionable subset, via `winget upgrade --source msstore` (list only)
- a Store-app inventory, via Get-AppxPackage or CSP AppInventoryQuery, but with no "update available" flag

PMPC has no documented list-only or scan-only CLI, so in audit mode PMPC candidates are "not determinable without the GUI". The inventory can still be logged.

### Cited Findings
- No documented PMPC switch lists outdated apps without updating them. Only `/s` and `/auto` are documented — [PMPC FAQ: command line](https://patchmypc.com/faq/what-command-line-options-are-available/) [D-official]
- `winget upgrade` with no arguments lists available upgrades — [MS Learn: winget upgrade](https://learn.microsoft.com/en-us/windows/package-manager/winget/upgrade) [D-official]
- AppInventoryQuery accepts `Source="AppStore"` and `Output="PackageDetails"` — [MS Learn: CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/enterprisemodernappmanagement-csp) [D-official]

### Inferences
- Audit output for PMPC:
  - "apps winget marked Unknown or unavailable" (from P3.6) as likely PMPC candidates
  - plus the uninstall-registry inventory
  
  Do not launch PMPC in audit mode, since `/s` and `/silent` both apply updates.

### Gaps
- Whether PMPC writes a machine-readable outdated-app list (for example in local.dat or a log after a "Check Apps" run) that could be read safely is unknown.

---

## Verdicts on [K]/[U]/[D] facts listed for P4

| # | Plan fact | Verdict | Evidence | Exact test if unverified |
|---|---|---|---|---|
| 1 | "v4 deprecated" | **CONFIRMED** | Deprecated 19-Aug-2025; 4.5.0.9 is the final v4 build and auto-migrates to v5 [D-official] [FAQ](https://patchmypc.com/faq/category/home-updater/), [notes](https://patchmypc.com/home-updater/release-notes/) | - |
| 2 | "v5 is current" (Nov 2026) | **CONFIRMED** | 5.4.5.0, 09-Jul-2026, is the newest listed [D-official] [notes](https://patchmypc.com/home-updater/release-notes/) | Re-check the notes page when building `SOURCE.json` |
| 3 | "v5 is MSI-based" / "portable status conflicting" | **CORRECTED** | v5.0 (Oct 2024) was MSI-only. A portable v5 has existed since 5.2.1.0 (14-May-2025), and the FAQ says it runs from USB with no install [D-official] [notes](https://patchmypc.com/home-updater/release-notes/), [FAQ](https://patchmypc.com/faq/category/home-updater/) | - |
| 4 | "64-bit" | **CONFIRMED** | "now exclusively a 64-bit application"; 64-bit Win10+ required [D-official] | - |
| 5 | "installs .NET 8 if missing" | **CONFIRMED for the MSI and the v4→v5 migration; STILL UNVERIFIED for portable** | 5.0.0.0: runtime "installs silently with the Home Updater installer"; 4.5.0.9 auto-installs .NET 8 [D-official]. Requirement is "Windows Desktop Runtime 8.0 (64-Bit)" [FAQ] | On a clean Win10 22H2 VM with no .NET 8 Desktop Runtime (`dotnet --list-runtimes` absent, no `C:\Program Files\dotnet\shared\Microsoft.WindowsDesktop.App\8.*`), run the portable EXE from the stick. Record whether it starts, shows a ".NET required" dialog, or installs the runtime |
| 6 | "v5 still supports `/s`" | **STILL UNVERIFIED** (FAQ lists `/s` and `/auto`, version-less, updated Jun-2025. v5's own task uses `/silent`, and the internal updater uses `/silentall -nofreqcheck`) | [FAQ cmd](https://patchmypc.com/faq/what-command-line-options-are-available/) [D-official]; [forum 21753](https://forum.patchmypc.com/index.php?msg=21753), [forum 21592](https://forum.patchmypc.com/index.php?msg=21592) [D-community, vendor staff] | On the test VM with one outdated PMPC-supported app, from elevated PS 5.1 run `Start-Process <portable>\PatchMyPC-HomeUpdater.exe -ArgumentList '/s' -Wait -PassThru`, then the same with `/silent`. For each: exit code, whether it returns, no UI, "Starting updater with following args" line in `C:\ProgramData\PatchMyPC\*.log`, and the registry diff shows the app updated |
| 7 | "Which apps does it skip silently?" | **STILL UNVERIFIED (no list exists)** | No published list. Per-app silent install can be turned off; portable apps are only updated if PMPC downloaded them; example of a vendor installer losing its silent option [D-official/D-community] | After a `/silent` run on the VM, diff the registry and compare with PMPC's "My Apps" outdated list in the GUI. Anything still outdated is "skipped silently" |
| 8 | `winget upgrade --source msstore` for Store apps winget knows [K] | **CORRECTED (partial)** | Works only where msstore supplies a version, mostly Win32 Store apps. Packaged UWP apps show "Unknown" and get "No applicable upgrade found". Issue still open Jul-2026 [D-community, MS maintainers] [#2374](https://github.com/microsoft/winget-cli/issues/2374); [devblog 1.4](https://devblogs.microsoft.com/commandline/windows-package-manager-1-4/) | On G16, compare `winget upgrade --source msstore` with the Store app's Library/updates page. Count Store apps with "Unknown" in `winget list --source msstore` |
| 9 | UpdateScanMethod = community method | **CONFIRMED** | Community since 2016. Official docs describe UpdateScan only as starting "the Windows Update scan" [D-official] [CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/enterprisemodernappmanagement-csp), [class](https://learn.microsoft.com/en-us/windows/win32/dmwmibridgeprov/mdm-enterprisemodernappmanagement-appmanagement01); [TechNet](https://learn.microsoft.com/en-us/archive/msdn-technet-forums/5ac7daa9-54e6-43c0-9746-293dcb8ef2ec) [D-community] | - |
| 10 | UpdateScanMethod is async, no completion signal | **CONFIRMED** | "doesn't wait for the updates to complete before returning" [D-community, TechNet 2016]; PSGallery script does no polling [D-community]. Only `LastScanError` exists officially [D-official] | - |
| 11 | UpdateScanMethod needs SYSTEM? | **CORRECTED (community): elevated admin is enough; officially unspecified** | Elevated admin runs returning 0 [D-community] [TechCommunity](https://techcommunity.microsoft.com/t5/windows-10/how-to-change-the-frequency-of-windows-store-app-updates-on/m-p/1175665), [PSGallery](https://www.powershellgallery.com/packages/PSSystemDiagnostics/0.1.0/Content/Public%5CUpdate-StoreApps.ps1); class partitions are local-system and local-user [D-official] | On G16 (Win11) and .153 (Win10), elevated PS 5.1: invoke it, record ReturnValue and LastScanError, and poll Appx versions. Repeat non-elevated to see if it is refused |
| 12 | UpdateScanMethod works on Home? | **STILL UNVERIFIED** | CSP edition table omits Home [D-official]. One Win10 Home user ran it in 2020 [D-community] | Same test on a Win11 24H2/25H2 Home machine with an outdated inbox app (for example Photos). Pass = version change within 10 min with auto-update ON |
| 13 | Store auto-update setting affects the scan | **CONFIRMED as relevant (policy, official); dependency of the scan only community-reported** | `AutoDownload` 2 = off, 4 = on; not configured = user Store setting [D-official] [MSIX GP](https://learn.microsoft.com/windows/msix/group-policy-msix); scan did nothing with auto-update OFF [D-community] | Test 12 with Store "App updates" toggled off, then on |

---

## Input for open decision D-06 (installing PMPC + .NET 8 on each machine)

### Takeaway
D-06 can probably be avoided: an official portable v5 exists and is documented for USB use. What remains open is whether the portable build still needs the .NET 8 Desktop Runtime on the host, and possibly whether .NET 8's support status matters.

### Cited Findings
- Portable v5 exists and runs without installation from USB — [PMPC FAQ](https://patchmypc.com/faq/category/home-updater/) [D-official]; [release notes 5.2.1.0](https://patchmypc.com/home-updater/release-notes/) [D-official]
- MSI install footprint:
  - `C:\Program Files\Patch My PC\Patch My PC Home Updater\` — [forum 21753](https://forum.patchmypc.com/index.php?msg=21753)
  - three scheduled tasks, including a Self Updater that "cannot be disabled or removed" — [forum 21979](https://forum.patchmypc.com/index.php?msg=21979)
  - silent install of the .NET 8 Desktop Runtime — [release notes](https://patchmypc.com/home-updater/release-notes/)
- Known v5 bugs that affect unattended use:
  - "path is empty" scheduled-task bug, fixed in 5.2.0.1 — [forum 21592](https://forum.patchmypc.com/index.php?msg=21592)
  - SYSTEM-context task not updating; "start in" breakage in 5.3.1.0 — [forum 21979](https://forum.patchmypc.com/index.php?msg=21979)
  - "Access denied to local.dat" on 5.4.4.0/5.4.5.0, unresolved as of Nov-2026 — [forum 22551](https://forum.patchmypc.com/index.php?msg=22551)

### Inferences
Options for the operator:
- **(A) Portable from the stick.** No PMPC install and no tasks, if portable does not create them. .NET 8 Desktop Runtime is needed only if the portable build is not self-contained. This is the preferred option if test 5 passes.
- **(B) Portable plus the .NET 8 Desktop Runtime installed once per machine.** The runtime is a Microsoft component that winget can also manage later.
- **(C) MSI install.** Persistent tasks and self-updating, which can conflict with the tool's run order and B11. Least preferred.

In every case, export a PMPC settings JSON to the stick:
- auto-close programs OFF
- scheduler OFF
- hostname in log names
- keep installers OFF

### Gaps
- Test 5 (portable without runtime) and portable task creation are unverified.
- .NET 8 end-of-support date was not verified this session; see the P4.1 Gaps.

---

## Pitfalls and known bugs

### Takeaway
These items need defensive code or test coverage in P4.

### Cited Findings
- Literal `/s` (documented) vs `/silent` (actually used by v5) — [FAQ](https://patchmypc.com/faq/what-command-line-options-are-available/); [forum 21753](https://forum.patchmypc.com/index.php?msg=21753)
- Log folder inconsistency (`ProgramData\PatchMyPC` vs `ProgramData\Patch My PC`); staff-acknowledged bug — [forum 21592](https://forum.patchmypc.com/index.php?msg=21592); [forum 21416](https://forum.patchmypc.com/index.php?msg=21416)
- `local.dat` access-denied errors on 5.4.4.0+ — [forum 22551](https://forum.patchmypc.com/index.php?msg=22551)
- PMPC can auto-close apps before updating, which conflicts with B11 — [supported products](https://patchmypc.com/home-updater-supported-products)
- Running PMPC as SYSTEM reportedly fails to update; run it as the operator — [forum 21979](https://forum.patchmypc.com/index.php?msg=21979)
- msstore UWP "Unknown" version means no upgrade — [#2374](https://github.com/microsoft/winget-cli/issues/2374)
- msstore 0x8a15005e certificate pinning breaks behind SSL inspection — [devblog 1.4](https://devblogs.microsoft.com/commandline/windows-package-manager-1-4/)
- Source agreements re-prompt after a reset — [winget source](https://learn.microsoft.com/en-us/windows/package-manager/winget/source)
- UpdateScanMethod returns 0 even when nothing happens (auto-update OFF) — [TechCommunity](https://techcommunity.microsoft.com/t5/windows-10/how-to-change-the-frequency-of-windows-store-app-updates-on/m-p/1175665)
- WOW64 redirection hides `HKLM\SOFTWARE` 64-bit entries from a 32-bit host — [WOW64 keys](https://learn.microsoft.com/en-us/windows/win32/winprog64/shared-registry-keys)
- `Get-AppxPackage -AllUsers` needs admin, and the default view is the current user only — [Get-AppxPackage](https://learn.microsoft.com/en-us/powershell/module/appx/get-appxpackage)

### Inferences
- "Exit 0 is not proof" (P3.11) applies doubly to both PMPC and UpdateScanMethod. Verify only by registry diff or Appx version diff.

### Gaps
- PMPC exit codes are undocumented.

---

## Sources

### Takeaway
21 distinct pages read: 11 official, 10 community.

### Cited Findings
1. https://patchmypc.com/home-updater/release-notes/ — Patch My PC, official, updated 20-Jul-2026. Version history 4.5.0.9 to 5.4.5.0; MSI to portable; 64-bit; .NET 8; v4 end; ToS date.
2. https://patchmypc.com/faq/category/home-updater/ — Patch My PC, official, current 2026. v4 deprecation date; portable/USB; system requirements; non-commercial licence; switches.
3. https://patchmypc.com/faq/what-command-line-options-are-available/ — Patch My PC, official, updated 24-Jun-2025. `/s` and `/auto` (version-less).
4. https://patchmypc.com/home-updater-supported-products — Patch My PC, official, undated. 500+ apps; silent default; auto-close option; restart suppression.
5. https://forum.patchmypc.com/index.php?msg=21753 — PMPC forum, community plus staff, May-2025. v5.2.1.1 task: exe path plus `/silent`.
6. https://forum.patchmypc.com/index.php?msg=21592 — PMPC forum, community plus staff, Apr-May-2025. `/silentall -nofreqcheck`; Update Apps task; log path; 5.2.0.1 fix.
7. https://forum.patchmypc.com/index.php?msg=21979 — PMPC forum, community plus staff, Aug-Oct-2025. Three tasks; Self Updater cannot be removed; SYSTEM vs user; "start in" bug.
8. https://forum.patchmypc.com/index.php?msg=22551 — PMPC forum, community, Aug-Nov-2026. `C:\ProgramData\PatchMyPC\` logs; local.dat access-denied bug.
9. https://forum.patchmypc.com/index.php?msg=21416 — PMPC forum, community plus staff, Mar-Apr-2025. Alternate log path; app that lost its silent option.
10. https://forum.patchmypc.com/index.php?msg=21622 — PMPC forum, community plus staff, Mar-Apr-2025. v5 needs .NET 8, so no Windows 8.1.
11. https://learn.microsoft.com/en-us/windows/client-management/mdm/enterprisemodernappmanagement-csp — Microsoft, official, ms.date 14-Oct-2026. UpdateScan (Exec, editions without Home); LastScanError; AppInventoryQuery.
12. https://learn.microsoft.com/en-us/windows/win32/dmwmibridgeprov/mdm-enterprisemodernappmanagement-appmanagement01 — Microsoft, official, updated 28-Oct-2024. WMI class, namespace, methods, partitions.
13. https://learn.microsoft.com/en-us/archive/msdn-technet-forums/5ac7daa9-54e6-43c0-9746-293dcb8ef2ec — TechNet archive, community plus MSFT staff, 2016-2020. UpdateScanMethod origin; async; Automatic App Update task.
14. https://techcommunity.microsoft.com/t5/windows-10/how-to-change-the-frequency-of-windows-store-app-updates-on/m-p/1175665 — Microsoft Tech Community, community, Feb-2020. Win10 Home use; ReturnValue 0; auto-update dependency.
15. https://www.powershellgallery.com/packages/PSSystemDiagnostics/0.1.0/Content/Public%5CUpdate-StoreApps.ps1 — PowerShell Gallery, community, undated. Admin check; return handling; no polling.
16. https://learn.microsoft.com/en-us/answers/questions/912234/forcing-ms-store-apps-updates — Microsoft Q&A, community (MVP), Jul-2022. Method repeated; no confirmed result.
17. https://learn.microsoft.com/en-us/windows/package-manager/winget/upgrade — Microsoft, official, ms.date 19-Jul-2026. Upgrade options; unknown-version behaviour.
18. https://learn.microsoft.com/en-us/windows/package-manager/winget/source — Microsoft, official, ms.date 19-Jul-2026. msstore source URL; agreements; admin for reset/add/remove.
19. https://github.com/microsoft/winget-cli/issues/2374 — GitHub (Microsoft maintainers), community/issue, 2022 to Jul-2026. UWP Store apps "Unknown" version; still open.
20. https://devblogs.microsoft.com/commandline/windows-package-manager-1-4/ — Microsoft devblog, official post plus community comments, Jan-Feb-2023. "No applicable upgrade found" equals Unknown version; `--force` did not work; msstore errors.
21. https://learn.microsoft.com/windows/msix/group-policy-msix — Microsoft, official, updated Jan-2025. AutoDownload 2/4 policy; RemoveWindowsStore; Store needed for updates.
22. https://learn.microsoft.com/en-us/powershell/module/appx/get-appxpackage — Microsoft, official, updated May-2025. Per-user default; `-AllUsers` needs admin; PackageTypeFilter default.
23. https://learn.microsoft.com/en-us/windows/win32/msi/uninstall-registry-key — Microsoft, official, updated Apr-2025. Uninstall key path; DisplayVersion derived from ProductVersion.
24. https://learn.microsoft.com/en-us/windows/win32/winprog64/shared-registry-keys — Microsoft, official, updated Oct-2025. `HKLM\SOFTWARE` redirected (Wow6432Node); `HKCU\SOFTWARE` shared; HKCU → `HKU\SID`.

### Inferences
- Counts: 13 official (1-4, 11, 12, 17, 18, 20-24) and 11 community (5-10, 13-16, 19). Both requirements are met.

### Gaps
- Pages that failed:
  - Neowin v5 article (HTTP 403)
  - wiert.me blog (body not extracted)
  - Tech Community m-p/1173617 (empty)
  - MS Learn "Using PowerShell scripts with the WMI Bridge Provider" (HTTP 404)
- No Reddit threads were read.
