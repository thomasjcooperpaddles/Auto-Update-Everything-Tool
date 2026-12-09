# P14 - Windows Update module (WUA COM API) - research notes

Research date: 2026-11-25. Scope: Windows PowerShell 5.1, elevated, local run from USB; Win10 22H2 and Win11 24H2/25H2 x64, Home and Pro; one test machine (.153) reached over SSH for read-only audits.
Plan inputs read: `02_ROADMAP.md` P14.1-P14.7 and D-05 (feature upgrades, default "excluded"); `01_SCOPE_CHART.md` S01 row "Free space: C: >= 20 GB recommended for updates (configurable) - warn; S06 temp cleanup runs; S10 Windows Update skipped if still < threshold".
Labels: [D-official] = Microsoft Learn/Support; [D-community] = everything else. Source numbers like [S3] refer to the list at the end.
All WUA COM code here works on Windows PowerShell 5.1 (`New-Object -ComObject`). None of the examples cited need PS7. PSWindowsUpdate is Desktop-edition only (see P14.7).

## P14.1 WUA COM wrapper: Session -> Searcher -> Downloader -> Installer, EULA, logging, remote use

### Takeaway
The planned criterion `IsInstalled=0 and IsHidden=0 and Type='Software'` is valid. It is in fact the default criterion of Microsoft's own sample script [S5]. Downloader, Installer, AcceptEula and ISystemInformation are **officially unavailable to remote callers** [S3], so over SSH/WinRM on .153 only search and read-only work will run. Downloading or installing needs a local SYSTEM scheduled task.

### Cited Findings
- **Criteria language** [D-official, S2, updated 2024-02-22]: syntax is modelled on a SQL WHERE clause. `=` and `!=` are supported, but on WUA "`!=` ... can be used only with the type criterion". OR is allowed only at the top level ("(x=1 and y=1) or (z=1)" is valid; "(x=1) and (y=1 or z=1)" is not). Strings go in single quotes and compare case-insensitively. Integers are base 10. A bad criterion returns WU_E_INVALID_CRITERIA, which the error list gives as 0x80240032 [S7]. — [IUpdateSearcher::Search](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdatesearcher-search)
- **Criteria list** (precedence order) [D-official, S2]: Type (=, !=; 'Software'/'Driver'); DeploymentAction (=; 'Installation'/'Uninstallation'); IsAssigned; BrowseOnly; AutoSelectOnWebSites; UpdateID (=, !=); RevisionNumber (must be combined with UpdateID); **CategoryIDs (operator `contains`, uuid string)**; IsInstalled; IsHidden; IsPresent; RebootRequired. — [S2](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdatesearcher-search)
- Exact doc text [D-official, S2]: "BrowseOnly=1" finds updates "that are considered optional"; "BrowseOnly=0" finds those "not considered optional". If DeploymentAction is omitted, "each group of criteria that is joined to an AND operator implies DeploymentAction='Installation'". IsAssigned=1 finds updates "intended for deployment by Automatic Updates", with at most one assigned driver per device. The default criterion is `( IsInstalled = 0 and IsHidden = 0 )`. — [S2](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdatesearcher-search)
- **Microsoft's search/download/install sample** [D-official, S5, ms.date 2020-01-16, updated 2025-03-11]:
  - Default criteria `"IsInstalled=0 and Type='Software' and IsHidden=0"`.
  - Sets `ClientApplicationID`, which "appears in the Windows Update logs".
  - ServerSelection: 0 default, 1 WSUS, 2 WU, 3 other. For 3, set `ServiceId` (MU = `7971f918-a847-4430-9279-4a52d1efe18d`, DCAT = `855E8A7C-ECB4-4CA3-B045-1DFA50104289`, STORE = `117cab2d-82b1-4b5a-a08c-4d62dbee7782`).
  - Skips updates where `InstallationBehavior.CanRequestUserInput` is true. Checks `EulaAccepted` and calls `AcceptEula()`.
  - Treats `InstallationBehavior.Impact = 2` as **exclusive** and installs it alone.
  - Flags a possible reboot when `InstallationBehavior.RebootBehavior > 0`.
  - After `Install()`, reads `ResultCode`, `RebootRequired`, and per update `GetUpdateResult(i).ResultCode` and `.HResult`. HResult -2145116147 means "An update needed additional downloaded content. Please rerun the script." That value is 0x8024200D, WU_E_UH_NEEDANOTHERDOWNLOAD [S7].
  - DeploymentAction text map: 0 None (Inherit), 1 Installation, 2 Uninstallation, 3 Detection, 4 Optional Installation.
  - The sample notes that "When conducting scans, you may experience higher than normal memory usage."
  - Restart uses `installer.Commit(0)`, then `shutdown /r`. — [Searching, Downloading, and Installing Updates](https://learn.microsoft.com/en-us/windows/win32/wua_sdk/searching--downloading--and-installing-updates)
- **Remote restriction** [D-official, S3, updated 2025-03-11]: remote callers must be administrators. Not available remotely:
  - `IUpdateSession::CreateUpdateDownloader` and `CreateUpdateInstaller`
  - the WebProxy property
  - `IUpdateSearcher::BeginSearch`/`EndSearch` (async)
  - setting `IUpdate.IsHidden` (it is read-only remotely)
  - `IUpdate::AcceptEula`, `CopyFromCache`/`CopyToCache`
  - `IUpdateServiceManager::AddService`, `RegisterServiceWithAU`/`UnregisterServiceWithAU`
  - `IAutomaticUpdates` Pause/Resume/Settings/ServiceEnabled/EnableService
  - **`ISystemInformation`**
  Available remotely: IUpdateSession, IUpdateSearcher (synchronous Search), ISearchResult, IUpdate, ICategory, IInstallationBehavior, IUpdateHistoryEntry, IUpdateServiceManager, IUpdateService, IWindowsUpdateAgentInfo. — [Using WUA From a Remote Computer](https://learn.microsoft.com/en-us/windows/win32/wua_sdk/using-wua-from-a-remote-computer)
- The error code: the AddService2 reference names **E_ACCESSDENIED** for remote calls ("This method cannot be called from a remote computer if the authorizationCabPath parameter is set to a null string") [D-official, S4]. Community reports show 0x80070005 E_ACCESSDENIED from `Install-WindowsUpdate` (PSWindowsUpdate 2.2.1.5) under AWS SSM Session Manager. It fails right after the "Accepted" stage and before download. The same command in an elevated RDP session succeeded. The author ties this to [S3], and says the link is an inference [D-community, S12, 2026-05-18]. — [AddService2](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdateservicemanager2-addservice2); [classmethod.jp](https://dev.classmethod.jp/articles/ssm-install-windowsupdate-eaccessdenied-cause-fix/)
- Community explanations and workarounds I saw only in search-result summaries, without opening the threads: remote PowerShell is a network logon (type 3); reported fixes are `psexec -s`, a scheduled task, or a JEA endpoint running as a virtual account [D-community, search summary only]. — [TechCommunity thread](https://techcommunity.microsoft.com/t5/windows-powershell/run-windows-updates-with-powershell-remotely/td-p/3442643)

### Inferences
- Wrapper design for PS 5.1:
  1. `$s = New-Object -ComObject Microsoft.Update.Session`, then set `$s.ClientApplicationID = 'AutoUpdateTool'`.
  2. `$q = $s.CreateUpdateSearcher()`. Set `ServerSelection`/`ServiceID`, then `$r = $q.Search($criteria)`.
  3. Filter (P14.2), then build `Microsoft.Update.UpdateColl`.
  4. `$d = $s.CreateUpdateDownloader()`, then `$d.Updates = $coll; $d.Download()`.
  5. Collect the updates where `IsDownloaded`. Install exclusive items (Impact = 2) alone.
  6. `$i = $s.CreateUpdateInstaller()`, then `$i.Updates = ...; $res = $i.Install()`.
  7. Log per update: `KBArticleIDs`, `Title`, `Categories` (Name + CategoryID), `MaxDownloadSize`, `GetUpdateResult(i).ResultCode`, `HResult` (format as 0x{0:X8}), `RebootRequired`, `Identity.UpdateID` and `RevisionNumber`.
  8. Skip any update with `CanRequestUserInput = $true` and log the reason.
  9. On HResult 0x8024200D, run the next cycle again.
- For the SSH audit on .153: search-only. Read reboot state from the registry, not from `Microsoft.Update.SystemInfo`, which is unavailable remotely [S3]. Never call AcceptEula remotely. To test download or install on .153, register a one-shot SYSTEM scheduled task that runs the module locally and logs to disk, then read the log over SSH. That is the same pattern as PSWindowsUpdate's Invoke-WUJob (P14.7).
- Installer properties not checked in this pass: `IUpdateInstaller.ForceQuiet` and `AllowSourcePrompts`. They exist in wuapi, but I didn't fetch their pages (see Gaps).

### Gaps
- No Microsoft page says whether OpenSSH-server sessions count as "remote" for WUA. **Test:** on .153 over SSH, elevated, run `(New-Object -ComObject Microsoft.Update.Session).CreateUpdateDownloader()`; expect 0x80070005. Then run the same code from a SYSTEM scheduled task and expect an object back.
- ForceQuiet, AllowSourcePrompts, `IUpdate.Categories` and the `InstallationBehavior.RebootBehavior` enum values (0 NeverReboots, 1 AlwaysRequiresReboot, 2 CanRequestReboot, from memory) were not verified this pass. **Test:** read the learn.microsoft.com pages for IUpdateInstaller::put_ForceQuiet and InstallationRebootBehavior.

## P14.2 Category policy: classification GUIDs, feature upgrades, enablement packages, optional/preview, checkpoint CUs

### Takeaway
Microsoft's official classification GUID list covers 12 classes. **Upgrades and Drivers are not on it**, so match feature upgrades on category **Name 'Upgrades'**, and drivers on `Type='Software'` or update Type, rather than on GUIDs. 25H2 and 26H2 enablement packages are "Upgrades" in WSUS terms. Optional preview CUs are meant to show as `BrowseOnly=1`, but community reports say that flag isn't always reliable.

### Cited Findings
- **WSUS classification GUIDs** [D-official, S6, archived, ms.date 2016-10-19]:

  | Classification | GUID |
  | --- | --- |
  | Application | 5C9376AB-8CE6-464A-B136-22113DD69801 |
  | Connectors | 434DE588-ED14-48F5-8EED-A15E09A991F6 |
  | CriticalUpdates | E6CF1350-C01B-414D-A61F-263D14D133B4 |
  | DefinitionUpdates | E0789628-CE08-4437-BE74-2495B842F43B |
  | DeveloperKits | E140075D-8433-45C3-AD87-E72345B36078 |
  | FeaturePacks | B54E7D24-7ADD-428F-8B75-90A396FA584F |
  | Guidance | 9511D615-35B2-47BB-927F-F73D8E9260BB |
  | SecurityUpdates | 0FA1201D-4330-4FA8-8AE9-B877473B6441 |
  | ServicePacks | 68C5B0A3-D1A6-4553-AE49-01D3A7827828 |
  | Tools | B4832BD8-E735-4761-8DAF-37F882276DAB |
  | UpdateRollups | 28BC880E-0592-4CBF-8F95-C79B17911D5F |
  | Updates | CD5FFD1E-E932-4E3A-BF74-18BF0B1BBD83 |

  Example criterion from that page: `(IsInstalled = 0 and IsHidden = 0 and CategoryIDs contains 'E0789628-CE08-4437-BE74-2495B842F43B')`. — [WSUS Classification GUIDs](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/ff357803(v=vs.85))
- **25H2 eKB, KB5054156** [D-official, S9, no visible page date]: "enables an update from version 24H2 to version 25H2 with a single restart". Prerequisite: the Aug 29, 2025 KB5064081 (26100.5074) Preview or later. WSUS: Product "Windows 11", **Classification "Upgrades"**. The page also says "This update will be downloaded and installed automatically from Windows Update." — [KB5054156](https://support.microsoft.com/en-us/help/5054156)
- **26H2 eKB, KB5121794. This is new and the plan doesn't cover it** [D-official, S10]:
  - Applies to Windows 11 **24H2 and 25H2**, Home and Pro included.
  - It is a "master switch". The 26H2 features already ship dormant in the monthly update for 24H2/25H2.
  - On Windows Update the user sees "Windows 11, version 26H2 is available" and selects "Download & install".
  - WSUS Classification is "Upgrades". It isn't on the Update Catalog.
  - Prerequisite: the Sept 22, 2026 KB5124010 (26100.9546) Preview or later. A restart is required. — [KB5121794](https://support.microsoft.com/kb/5121794)
- **Optional/preview and the "Get the latest updates as soon as they're available" toggle** [D-official, S11, updated 2025-10-02]:
  - Optional non-security preview releases come mostly on the fourth Tuesday.
  - Controlled feature rollouts (CFRs) are part of optional updates.
  - Policy `HKLM\Software\Policies\Microsoft\Windows\WindowsUpdate\AllowOptionalContent` (REG_DWORD) values: 1 = auto-receive optional plus CFRs, 2 = auto-receive optional, 3 = users choose, absent = don't receive. It applies to Win11 22H2+ with KB5029351 and Win10 22H2 with KB5032278+.
  - If the user turns on "Get the latest updates as soon as they're available", "Optional updates are automatically installed on the device" and CFRs arrive early.
  - In the default "Not configured" state, optional updates aren't installed and the toggle is disabled. That text describes managed devices; the consumer default is not stated there. — [Configure Windows Update client policies](https://learn.microsoft.com/en-us/windows/deployment/update/waas-configure-wufb)
- BrowseOnly reliability [D-community, search summary only; AskWoody returned 403 when fetched]: one AskWoody user found BrowseOnly unreliable for spotting optional updates on Windows 10 and switched to AutoSelectOnWebSites. Another reported a preview release that came with BrowseOnly=False, so a scripted search installed it. — [AskWoody thread](https://askwoody.com/forums/topic/patch-lady-this-is-what-drives-me-insane-about-preview-releases) (not read; UNVERIFIED)
- **Checkpoint cumulative updates** [D-official, S8, ms.date 2026-11-12]:
  - From Win11 24H2 on, monthly CUs are differential against the last checkpoint. "the checkpoint update must be present on the device before you can install the target update."
  - But "For updates sourced from Windows Update and WSUS, this process happens seamlessly", and "General users in non-IT-managed settings get these updates automatically from the Windows Update channel."
  - Example: the July 2026 CU KB5101650 has one preceding checkpoint, KB5043080.
  - For manual .msu installs, use DISM or Add-WindowsPackage with all .msu files in one folder. WUSA is "not fully supported" for that method.
  - Win10 has no checkpoint model. — [Checkpoint cumulative updates and the Microsoft Update Catalog](https://learn.microsoft.com/en-us/windows/deployment/update/catalog-checkpoint-cumulative-updates)

### Inferences
- Recommended filter, applied in code after search:
  - Search `IsInstalled=0 and IsHidden=0 and Type='Software'`. Use `and BrowseOnly=0` as the default **plus** a second guard.
  - Skip an update if any `Categories.Item(i).Name -eq 'Upgrades'` (feature upgrade or eKB), or if its title matches `Feature update to Windows|Windows 11, version \d\dH\d|Upgrade to Windows 11`.
  - Skip an update if `BrowseOnly -eq $true`, or if its title matches `Preview` (non-security preview CU and .NET preview), unless the operator opts in.
  - Include anything whose Categories include SecurityUpdates, CriticalUpdates, UpdateRollups, Updates, DefinitionUpdates (Defender), and servicing-stack or .NET items.
  - Log every skip with its reason.
- Search with `BrowseOnly=0` in the criterion **and** check BrowseOnly per update afterwards. The community reports mean the criterion alone may let a preview through.
- Checkpoint CUs don't need special handling through WUA. But a stale 24H2 machine may need **two install-and-reboot passes**, checkpoint then target LCU. That supports the 3-cycle re-search in P14.6.
- The 26H2 eKB is user-initiated "Download & install". Through WUA it may appear in search results as an Upgrades-classification item and should be skipped under D-05.

### Gaps
- No official GUID for the **Upgrades** classification (I remember `3689BDC8-B205-4AF4-8D4A-A63924C5E9D5`, unverified) or for **Drivers** (from memory `EBFC1FC5-71A4-4F7B-9ACA-3B9A503104A0`, unverified). **Test:** on a Win11 24H2 VM that is offered 25H2/26H2, run the search and dump `$u.Categories | Select Name,CategoryID,Type` for the eKB item. Do the same for a driver item.
- Not verified whether the 25H2/26H2 eKB is returned by a COM `Search('IsInstalled=0 and Type=''Software''')` on an unmanaged Home or Pro device at all. Win11 feature updates are commonly offered only to "seekers". **Test:** on a 24H2 VM, compare search results with and without `BrowseOnly=0`, and log BrowseOnly, AutoSelectOnWebSites, DeploymentAction and Categories for each item.
- Not verified how the fourth-week preview CU appears through COM on Win11 25H2. **Test:** in the fourth week of a month, log BrowseOnly and AutoSelectOnWebSites for the "Preview" CU.

## P14.3 ResultCode map (OperationResultCode)

### Takeaway
**CONFIRMED.** 2 = succeeded, 3 = succeeded with errors, 4 = failed, 5 = aborted, plus 0 = not started and 1 = in progress.

### Cited Findings
- `orcNotStarted = 0` ("The operation is not started"), `orcInProgress = 1`, `orcSucceeded = 2` ("completed successfully"), `orcSucceededWithErrors = 3` ("complete, but one or more errors occurred ... The results might be incomplete"), `orcFailed = 4` ("failed to complete"), `orcAborted = 5` ("The operation is canceled"). The enum covers download, install, uninstall and verification [D-official, S1, updated 2024-02-22]. — [OperationResultCode](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/ne-wuapi-operationresultcode)
- Microsoft's sample maps 2/3/4/5 to Succeeded / Succeeded with errors / Failed / Cancelled [D-official, S5]. — [S5](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdatesearcher-search)

### Inferences
- Map 0 and 1 too. Log them as "not attempted" or "incomplete", not as failures. Use the same map for download results (`IDownloadResult.GetUpdateResult(i)`).

## P14.4 Microsoft Update (other Microsoft products) opt-in via the service manager

### Takeaway
**CONFIRMED.** Microsoft's own PowerShell sample is `(New-Object -ComObject Microsoft.Update.ServiceManager).AddService2('7971f918-a847-4430-9279-4a52d1efe18d', 7, '')`. To search against MU, set ServerSelection = 3 and ServiceID = that GUID [S5]. It must run locally, not over SSH.

### Cited Findings
- The official sample sets `$ServiceManager.ClientApplicationID = "My App"`, then `$ServiceManager.AddService2("7971f918-a847-4430-9279-4a52d1efe18d", 7, "")`. It needs WUA 7.0.6000+. The PendingServiceRegistration registry route is honoured only once, during a WUA upgrade from an older version, so it's irrelevant on Win10/11 [D-official, S4b, updated 2025-04-15]. — [Opt-In to Microsoft Update](https://learn.microsoft.com/en-us/windows/win32/wua_sdk/opt-in-to-microsoft-update)
- AddService2 flags [D-official, S4]: asfAllowPendingRegistration, asfAllowOnlineRegistration and asfRegisterServiceWithAU, ORed together.
  - Pending plus Online: WUA registers immediately. On failure it returns an error HRESULT and still retries later.
  - With either of those two flags, authorizationCabPath must be empty, or the call returns E_INVALIDARG.
  - RegisterServiceWithAU switches AU's default service, and the WU UI, once registration succeeds.
  - Errors: E_ACCESSDENIED (remote with null cab), WU_E_DS_SERVICEEXPIRED, WU_E_DS_INVALIDOPERATION. With the Online flag it can also return networking errors. — [AddService2](https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdateservicemanager2-addservice2)
- Searching MU: the official sample's `/Service:MU` sets `ServerSelection = 3` and `ServiceId = "7971f918-a847-4430-9279-4a52d1efe18d"`. WU is 2 and WSUS is 1. The default (0) is "WSUS if machine is configured to use it, or MU if opted in, or WU otherwise" [D-official, S5]. — [S5](https://learn.microsoft.com/en-us/windows/win32/wua_sdk/searching--downloading--and-installing-updates)
- The policy equivalent is `AllowMUUpdateService`. MU updates then "follow the same deferral and pause rules as all other quality updates" [D-official, S11]. — [S11](https://learn.microsoft.com/en-us/windows/deployment/update/waas-configure-wufb)

### Inferences
- The flag value 7 = 1|2|4 is inferred from "7 combines all three". I didn't fetch the AddServiceFlag enum page.
- Opting in with flag 4 permanently changes the "Receive updates for other Microsoft products" setting. The tool should record the before state (`ServiceManager.Services | ? ServiceID -eq '7971...' | Select IsDefaultAUService, IsRegisteredWithAU`) so the change appears in the run report.
- Once opted in, ServerSelection 0 already uses MU. Setting 3 plus the ServiceID explicitly is still safer and deterministic.

### Gaps
- AddServiceFlag numeric values. **Test:** read learn.microsoft.com `ne-wuapi-addserviceflag`; I expect 1 = AllowPending, 2 = AllowOnline, 4 = RegisterWithAU.

## P14.5 Free-space gate (scope S01)

### Takeaway
Microsoft states **2-3 GB or more for quality updates** and **6-11 GB or more for feature updates**, plus temporary space for about 10 days to support removal. The plan's 20 GB threshold is a conservative design choice, not a Microsoft number. That is fine, but label it [design].

### Cited Findings
- "Typically, feature updates require 6 GB – 11 GB or more of free space, while quality updates require 2 GB – 3 GB or more"; "the quality update can increase in size to 1 GB or more"; "Additional space is temporarily required to support removal of the update (typically for 10 days)"; "For devices with reserved storage, an update will first use the reserved storage space before using other disk space." The Win10 and Win11 tabs give the same figures. The Win10 tab notes "Support for Windows 10 has ended on October 14, 2025." No page date is shown [D-official, S13]. — [Free up space for Windows updates](https://support.microsoft.com/windows/deployment/updates-lifecycle/free-up-space-for-windows-updates)
- A 20 GB figure appears only in a community Q&A answer for servers [D-community, search summary]. — [MS Q&A](https://learn.microsoft.com/en-us/answers/questions/2193045/what-is-the-minimum-disk-space-required-to-install)

### Inferences
- Keep the S01 threshold configurable. A hard-fail floor of about 10 GB (quality updates plus removal headroom plus checkpoint pairs) with a 20 GB warn level is defensible. Note that Win10 22H2 has been out of mainstream support since 2025-10-14, so it gets security updates only if enrolled in ESU.

## P14.6 Reboot -> resume -> re-search (max 3 cycles)

### Takeaway
Use `IInstallationResult.RebootRequired` per run, plus registry checks. `ISystemInformation.RebootRequired` works locally only. Before every cycle, test for a pending reboot, because installs fail with 0x80240016 while a restart is pending.

### Cited Findings
- Registry indicators [D-community-ish: Microsoft Scripting Guy guest post, 2013-06-10, S14]: `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired` (the key exists when a reboot is needed); `HKLM\Software\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending` ("This key will only exist if the system is pending a reboot"); `PendingFileRenameOperations` (REG_MULTI_SZ; the article gives no path, but it is normally `HKLM\SYSTEM\CurrentControlSet\Control\Session Manager`). — [Determine Pending Reboot Status (Part 1)](https://devblogs.microsoft.com/scripting/determine-pending-reboot-statuspowershell-style-part-1/)
- 0x80240016 WU_E_INSTALL_NOT_ALLOWED: "Operation tried to install while another installation was in progress or the system was pending a mandatory restart." 0x80242014 WU_E_UH_POSTREBOOTSTILLPENDING: "The post-reboot operation for the update is still in progress." 0x00240005 WU_S_REBOOT_REQUIRED [D-official, S7]. — [Windows Update error code list](https://learn.microsoft.com/en-us/windows/deployment/update/windows-update-error-reference)
- `ISystemInformation` isn't available remotely [D-official, S3].
- The official sample commits with `installer.Commit(0)` before restarting, and flags a possible reboot from `InstallationBehavior.RebootBehavior > 0` [D-official, S5].

### Inferences
- Resume logic for each cycle:
  1. Check the pending reboot (CBS RebootPending, WU RebootRequired, PendingFileRenameOperations; locally also `(New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired`). If pending, stop and ask the operator to reboot.
  2. Search, filter, download, install.
  3. Persist the cycle number and results to the stick or the state file.
  4. If `$res.RebootRequired`, ask for a reboot.
  5. After the reboot, re-search.
  6. Stop when nothing is applicable or after 3 cycles.
- "Installed, but pending reboot" is normal. The update reports ResultCode 2 while `RebootRequired = $true`, and `IsInstalled` may stay false until after the restart. Don't count it as a failure on re-search.

## P14.7 Fallback: PSWindowsUpdate on the stick, imported by path

### Takeaway
PSWindowsUpdate **2.2.1.5** (2024-07-20) is the current version. It is MIT-licensed (per GitHub), a binary module, needs PS 5.1, and runs on the Desktop edition only. It hits the same remote E_ACCESSDENIED, which is why Invoke-WUJob exists: it uses a scheduled task.

### Cited Findings
- PSGallery [D-community, S15]: version 2.2.1.5, published 2024-07-20, owner Michal Gajda. Minimum PowerShell 5.1.0.0; **PSEditions: Desktop only**. The copyright line reads "(c) 2011-2024 Michal Gajda. All rights reserved." The licence links to the GitHub LICENSE.
  - 19 cmdlets: Add-WUServiceManager, Enable-WURemoting, Get-WindowsUpdate, Get-WUApiVersion, Get-WUHistory, Get-WUInstallerStatus, Get-WUJob, Get-WULastResults, Get-WURebootStatus, Get-WUServiceManager, Get-WUSettings, Invoke-WUJob, Remove-WindowsUpdate, Remove-WUServiceManager, Set-WUSettings, Update-WUModule, Set-PSWUSettings, Reset-WUComponents, Get-WUOfflineMSU.
  - The v2.2.1 notes mention TargetRelease parameters for Set-WUSettings, plus bug fixes.
  - The download counter shows 2,147,474,038, which is suspiciously close to Int32 max; ignore it.
  — [PSGallery PSWindowsUpdate](https://www.powershellgallery.com/packages/PSWindowsUpdate)
- GitHub [D-community, S16]: **MIT license**; 55 open issues; README badge "PowerShell-5.1"; v2.0.0 was rewritten as a "binary module"; README says to set TLS 1.2 (`SecurityProtocol` Tls12) before installing where it isn't native. README examples show -AcceptAll, -MicrosoftUpdate, -AutoReboot, -Install, -ComputerName. **-IgnoreReboot and -NotCategory aren't shown in the README.** — [GitHub mgajda83/PSWindowsUpdate](https://github.com/mgajda83/PSWindowsUpdate)
- Remote failure: `Install-WindowsUpdate -AcceptAll -AutoReboot` fails with E_ACCESSDENIED in a non-interactive remote context (SSM) and works over RDP [D-community, S12]. — [classmethod.jp](https://dev.classmethod.jp/articles/ssm-install-windowsupdate-eaccessdenied-cause-fix/)

### Inferences
- To carry it on the stick: Save-Module on a build machine (not on the targets), copy `PSWindowsUpdate\2.2.1.5\` to the stick, then `Import-Module X:\Modules\PSWindowsUpdate\2.2.1.5\PSWindowsUpdate.psd1`. Ship the LICENSE file with it. Hash-pin the DLL and verify its Authenticode signature before import (not checked here). The module is binary with no public source, so treat it as opaque.
- Fallback command shape, not verified from docs this pass: `Get-WindowsUpdate -MicrosoftUpdate -NotCategory 'Upgrades','Drivers' -NotTitle 'Preview' -AcceptAll -Install -IgnoreReboot -Verbose`. For SSH on .153 use `Invoke-WUJob -ComputerName localhost -Script {...} -RunNow -Confirm:$false`, which creates a scheduled task.

### Gaps
- -IgnoreReboot, -NotCategory, -NotTitle and Invoke-WUJob syntax weren't verified from a page I read. **Test:** after import, run `Get-Help Get-WindowsUpdate -Full` and `Get-Help Invoke-WUJob -Full` offline, and record the parameter sets.
- Known-issue specifics from the 55 GitHub issues weren't read.

## Policies on Home / Pro that may block or defer updates

### Takeaway
Windows Update client policies (formerly WUfB) are set by GPO or MDM registry keys under `HKLM\Software\Policies\Microsoft\Windows\WindowsUpdate`. Pause state lives under `HKLM\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings`. I couldn't confirm from Microsoft docs which policies Home honours. The tool should **read and report** these values rather than assume anything.

### Cited Findings
- Keys under `HKLM\Software\Policies\Microsoft\Windows\WindowsUpdate`:
  - DeferFeatureUpdates/DeferFeatureUpdatesPeriodInDays (0-365) and DeferQualityUpdates/DeferQualityUpdatesPeriodInDays (0-35)
  - PauseFeatureUpdatesStartTime and PauseQualityUpdatesStartTime
  - ExcludeWUDriversInQualityUpdate, AllowOptionalContent, BranchReadinessLevel (legacy, not applicable to Win11)
  - AllowMUUpdateService
  Pause state: `HKLM\SOFTWARE\Microsoft\WindowsUpdate\UpdatePolicy\Settings` PausedQualityStatus / PausedFeatureStatus (0 not paused, 1 paused, 2 auto-resumed), plus PausedQualityDate / PausedFeatureDate. A pause lasts up to 35 days. Pausing through Settings cancels pending installs and restarts [D-official, S11, ms.date 2025-09-26]. — [Configure Windows Update client policies](https://learn.microsoft.com/en-us/windows/deployment/update/waas-configure-wufb)
- Errors when policy blocks: 0x80240025 WU_E_USER_ACCESS_DISABLED ("Group Policy settings prevented access"), 0x8024002F WU_E_CALL_CANCELLED_BY_POLICY (DisableWindowsUpdateAccess), 0x8024A004 WU_E_AU_PAUSED [D-official, S7].
- Community opinion (Computerworld, Susan Bradley; search summary only) is that many deferral settings work on Home through the registry. Not verified.

### Inferences
- A Home "Pause updates" set in Settings probably doesn't stop an explicit COM search and install, since deferral and pause govern automatic offering. That is **STILL UNVERIFIED**. **Test:** pause updates on a Home VM, then run the module and record whether Search returns the LCU and Install succeeds or returns 0x8024A004. The S10 log should note PausedQualityStatus before running.

### Gaps
- No official edition-support table for these policies on Home was read.

## Known pitfalls and error codes (0x8024 family)

### Cited Findings ([S7](https://learn.microsoft.com/en-us/windows/deployment/update/windows-update-error-reference), updated 2025-10-02, [D-official])
- **Must handle:**
  - 0x80240016 INSTALL_NOT_ALLOWED: install in progress or restart pending
  - 0x80240009 OPERATIONINPROGRESS
  - 0x80240019 EXCLUSIVE_INSTALL_CONFLICT: "An exclusive update can't be installed with other updates at the same time"
  - 0x8024200D UH_NEEDANOTHERDOWNLOAD: re-run
  - 0x80242017 UH_NEW_SERVICING_STACK_REQUIRED
  - 0x80242014 UH_POSTREBOOTSTILLPENDING
  - 0x80240022 ALL_UPDATES_FAILED
  - 0x80240023 EULAS_DECLINED
  - 0x80240020 NO_INTERACTIVE_USER
  - 0x80240021 TIME_OUT
  - 0x8024001E SERVICE_STOP
  - 0x8024001B SELFUPDATE_IN_PROGRESS
  - 0x80240032 INVALID_CRITERIA
- **Network:** 0x8024001F NO_CONNECTION; 0x8024402C PT_WINHTTP_NAME_NOT_RESOLVED; 0x80244022 PT_HTTP_STATUS_SERVICE_UNAVAIL (503); 0x80246005 DM_NONETWORK; 0x80246008 DM_FAILTOCONNECTTOBITS; 0x80240034 DOWNLOAD_FAILED.
- **Environment:** 0x80070422, the WU service not running (wuauserv disabled); 0x80070020 InstallFileLocked ("antivirus, antimalware or backup program is currently scanning"); 0x8024200B UH_INSTALLERFAILURE; 0x80248007 DS_NODATA; 0x8024A004 AU_PAUSED.
- **Success codes:** 0x00240005 WU_S_REBOOT_REQUIRED; 0x00240006 WU_S_ALREADY_INSTALLED; 0x00240003 WU_S_UPDATE_ERROR.

### Other pitfalls
- Scans can use "higher than normal memory" [S5].
- `BeginSearch` (async) is unavailable remotely [S3]. Use synchronous Search, and in PS 5.1 put a watchdog timer around it in the calling script, because Search can't be cancelled.
- Optional preview CUs may slip through a BrowseOnly filter (community; see P14.2).
- Microsoft says its samples are "not intended as production code" [S4b, S5].
- I found no verified source on Win11 UUP-specific COM failures. I'm noting the gap rather than claiming any.

## Verdicts on [K]/[U] facts

| # | Plan fact (task) | Verdict | Evidence |
| --- | --- | --- | --- |
| V1 | Search criterion `IsInstalled=0 and IsHidden=0 and Type='Software'` (P14.1) [K] | **CONFIRMED** | Valid syntax [S2]; identical to the default in Microsoft's sample [S5] [D-official] |
| V2 | ResultCode 2 = succeeded, 3 = with errors, 4 = failed, 5 = aborted (P14.3) [K] | **CONFIRMED**, extended | Enum 0-5 [S1]; also map 0 = NotStarted and 1 = InProgress [D-official] |
| V3 | Microsoft Update opt-in via the service manager (P14.4) [K] | **CONFIRMED** | AddService2('7971f918-a847-4430-9279-4a52d1efe18d', 7, '') [S4b]; search with ServerSelection = 3 + ServiceID [S5] [D-official]. Must run locally: E_ACCESSDENIED remotely [S4] |
| V4 | Flag 7 = AllowPending\|AllowOnline\|RegisterWithAU | **CONFIRMED** | AddServiceFlag: asfAllowPendingRegistration = 0x1, asfAllowOnlineRegistration = 0x2, asfRegisterServiceWithAU = 0x4 [S19] [D-official] |
| V5 | Exclude feature upgrades by default (P14.2 / D-05) | **CONFIRMED feasible**; detection method **CORRECTED** | Feature updates and eKBs are the "Upgrades" classification [S9][S10]. The Upgrades GUID is not on the official list [S6], so match on category Name 'Upgrades' plus a title regex. Test on a 24H2 VM, as in P14.2 Gaps |
| V6 | Optional/preview excluded by default (P14.2) [design] | **CONFIRMED with caveat** | BrowseOnly=1 means "optional" [S2]; AllowOptionalContent / "Get the latest updates..." semantics [S11]. Community reports BrowseOnly isn't always set on previews (UNVERIFIED), so add a title "Preview" guard |
| V7 | Downloader/Installer cannot run over a remote session (SSH on .153) | **CONFIRMED** for remote callers [S3] [D-official]; community confirms E_ACCESSDENIED 0x80070005 [S12]. **STILL UNVERIFIED** specifically for OpenSSH | Test: on .153 over SSH, `CreateUpdateDownloader()`; expect 0x80070005. Then from a SYSTEM scheduled task, expect success |
| V8 | AcceptEula and ISystemInformation.RebootRequired usable everywhere | **CORRECTED** | Both are unavailable remotely [S3]; use the registry for the reboot check over SSH |
| V9 | Free space ">= 20 GB recommended for updates" (S01) | **CORRECTED (relabel)** | Microsoft says quality updates need 2-3 GB+ and feature updates 6-11 GB+, plus about 10 days of removal space [S13]. 20 GB is a [design] margin, not Microsoft guidance |
| V10 | Checkpoint CUs need special handling | **CORRECTED: not needed via WUA** | "For updates sourced from Windows Update and WSUS, this process happens seamlessly" [S8]; expect an extra cycle on stale 24H2+ machines |
| V11 | PSWindowsUpdate: PS 5.1, licence, current version | **CONFIRMED**: 2.2.1.5 (2024-07-20), MIT (GitHub), PS 5.1 minimum, Desktop only [S15][S16]. -IgnoreReboot and -NotCategory **STILL UNVERIFIED** | Test: offline `Get-Help Get-WindowsUpdate -Full` |
| V12 | Home pause/deferral blocks a COM-driven install | **STILL UNVERIFIED** | Keys and pause state documented [S11]. Test: Home VM, pause, run the module, record 0x8024A004 or success |
| V13 | Only 24H2 -> 25H2 matters for D-05 | **CORRECTED** | A 26H2 eKB (KB5121794) now applies to 24H2 **and** 25H2, with prerequisite KB5124010 (Sept 22, 2026) [S10] |

### D-05 input (feature upgrades)
- **Recommendation: keep "excluded" as the default.** Add an explicit per-run operator opt-in, and log each skip as "skipped: classification Upgrades (D-05)".
- Reasons:
  1. The 25H2 and 26H2 eKBs are classified "Upgrades" and require a restart [S9][S10]. The plan already notes that feature updates reset settings (P13.6).
  2. Declining the eKB doesn't block security servicing: 26H2 features ship dormant inside the monthly LCU for 24H2/25H2 [S10], and checkpoint/LCU servicing continues through WU [S8], for as long as the installed version is in support.
  3. Win10 22H2 -> Win11 is a full OS upgrade (6-11 GB+ [S13], hardware eligibility), so it isn't suitable for unattended runs.
- **Risk to note:** 24H2 has an end-of-servicing date (not researched here; check Windows release health). Once it's near, the operator should choose to apply the eKB.

## Numbered source list

| # | URL | Publisher | Type | Date | What it establishes |
| --- | --- | --- | --- | --- | --- |
| S1 | https://learn.microsoft.com/en-us/windows/win32/api/wuapi/ne-wuapi-operationresultcode | Microsoft Learn | official | updated 2024-02-22 | OperationResultCode 0-5 |
| S2 | https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdatesearcher-search | Microsoft Learn | official | updated 2024-02-22 | Criteria syntax, BrowseOnly/DeploymentAction/CategoryIDs, defaults |
| S3 | https://learn.microsoft.com/en-us/windows/win32/wua_sdk/using-wua-from-a-remote-computer | Microsoft Learn | official | updated 2025-03-11 | Interfaces unavailable remotely (Downloader, Installer, AcceptEula, ISystemInformation, ...) |
| S4 | https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdateservicemanager2-addservice2 | Microsoft Learn | official | updated 2024-02-22 | AddService2 flags behaviour; E_ACCESSDENIED remotely |
| S4b | https://learn.microsoft.com/en-us/windows/win32/wua_sdk/opt-in-to-microsoft-update | Microsoft Learn | official | updated 2025-04-15 | MU opt-in PowerShell sample, GUID 7971f918-..., flags 7 |
| S5 | https://learn.microsoft.com/en-us/windows/win32/wua_sdk/searching--downloading--and-installing-updates | Microsoft Learn | official | updated 2025-03-11 | Full sample: criteria, ServerSelection/ServiceId values, EULA, exclusive Impact = 2, RebootBehavior, GetUpdateResult, 0x8024200D, Commit |
| S6 | https://learn.microsoft.com/en-us/previous-versions/windows/desktop/ff357803(v=vs.85) | Microsoft Learn (archive) | official | 2016-10-19 | 12 classification GUIDs (no Upgrades/Drivers) |
| S7 | https://learn.microsoft.com/en-us/windows/deployment/update/windows-update-error-reference | Microsoft Learn | official | updated 2025-10-02 | 0x8024xxxx error and success codes |
| S8 | https://learn.microsoft.com/en-us/windows/deployment/update/catalog-checkpoint-cumulative-updates | Microsoft Learn | official | 2026-11-12 | Checkpoint CUs seamless via WU; DISM for .msu |
| S9 | https://support.microsoft.com/en-us/help/5054156 | Microsoft Support | official | no date (prereq Aug 2025) | 25H2 eKB, Upgrades classification, single restart |
| S10 | https://support.microsoft.com/kb/5121794 | Microsoft Support | official | no date (prereq Sept 22, 2026) | 26H2 eKB for 24H2/25H2, Upgrades classification, "Download & install" |
| S11 | https://learn.microsoft.com/en-us/windows/deployment/update/waas-configure-wufb | Microsoft Learn | official | 2025-09-26 | Policy keys, pause status keys, AllowOptionalContent and "Get the latest updates..." semantics, AllowMUUpdateService |
| S12 | https://dev.classmethod.jp/articles/ssm-install-windowsupdate-eaccessdenied-cause-fix/ | Classmethod (blog, JA) | community | 2026-05-18 | E_ACCESSDENIED from remote non-interactive PSWindowsUpdate install; RDP works |
| S13 | https://support.microsoft.com/windows/deployment/updates-lifecycle/free-up-space-for-windows-updates | Microsoft Support | official | no date | Free space: quality 2-3 GB+, feature 6-11 GB+, about 10 days removal space |
| S14 | https://devblogs.microsoft.com/scripting/determine-pending-reboot-statuspowershell-style-part-1/ | Microsoft Scripting Blog (guest author B. Wilhite) | community (Microsoft-hosted) | 2013-06-10 | Pending-reboot registry keys |
| S15 | https://www.powershellgallery.com/packages/PSWindowsUpdate | PowerShell Gallery | community | 2024-07-20 (v2.2.1.5) | Version, PS 5.1 Desktop-only, cmdlet list |
| S16 | https://github.com/mgajda83/PSWindowsUpdate | GitHub (M. Gajda) | community | accessed 2026-11-25 | MIT licence, binary module, 55 open issues, README flags |
| S17 | https://techcommunity.microsoft.com/t5/windows-powershell/run-windows-updates-with-powershell-remotely/td-p/3442643 | Microsoft Tech Community | community | 2022 (search summary only, not read) | Remote-WU workaround discussion; UNVERIFIED |
| S19 | https://learn.microsoft.com/en-us/windows/win32/api/wuapi/ne-wuapi-addserviceflag | Microsoft Learn | official | updated 2024-02-22 | AddServiceFlag values 0x1/0x2/0x4 (closes the P14.4 gap) |
| S18 | https://askwoody.com/forums/topic/patch-lady-this-is-what-drives-me-insane-about-preview-releases | AskWoody | community | not read (HTTP 403) | BrowseOnly unreliable for previews; UNVERIFIED, search summary only |
