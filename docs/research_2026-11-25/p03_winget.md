# P3 winget module (S10 first update source) - research notes

Research date 2026-11-25. Web research only; no on-machine commands were run. Tags: [D-official] = Microsoft docs, source code or tracker maintainers; [D-community] = third-party.

## P3.1 Inventory interface: Microsoft.WinGet.Client vs parsing `winget upgrade`

### Takeaway
The module runs under Windows PowerShell 5.1 in a normal user session, elevated or not. It fails under 5.1 only as SYSTEM or from a service. Its objects give Id, Name, InstalledVersion, IsUpdateAvailable, AvailableVersions and Source, but no scope and no install location. Option (a) is viable for an elevated admin operator. Text parsing (b) is the fallback: winget 1.29 still has no JSON output for list/upgrade, but redirected output is no longer truncated.

### Cited Findings
- Gallery: current version 1.29.380 (published 2026-09-21), minimum PowerShell 5.1.0, editions Desktop and Core, no dependencies. The 20 cmdlets include Get-, Find-, Update-, Export- and Repair-WinGetPackage, and Repair-/Assert-WinGetPackageManager. The module version tracks the winget client version (1.29.380 on both). — [D-official] [PSGallery](https://www.powershellgallery.com/packages/Microsoft.WinGet.Client)
- Search snippets say the package ships net48 and net8.0 builds. I did not open the package contents, so the net48 build is reported, not checked by me. — [D-official, search summary] [PSGallery 1.29.380](https://www.powershellgallery.com/packages/microsoft.winget.client/1.29.380)
- Issue #4820 (open, labelled Context-System): as SYSTEM under PS 5.1, Get-/Find-/Install-WinGetPackage throw "This cmdlet is not supported in Windows PowerShell." Reported on module 1.9.2411, 1.9.25190 and 1.10.340. Workaround: call PS7 with -MTA. — [D-official tracker] [#4820](https://github.com/microsoft/winget-cli/issues/4820)
- Issue #4838: same message from a Windows Service under powershell.exe. The same command works from a normal console. A maintainer blames the System context. Labelled Area-External, still open. — [D-official tracker] [#4838](https://github.com/microsoft/winget-cli/issues/4838)
- Search summary of PR #3816: system-context use needs the in-process COM server, which needs PS7 with -MTA. — [D-official, search summary] [PR #3816](https://github.com/microsoft/winget-cli/pull/3816)
- Microsoft says the CLI is not supported as SYSTEM; the module can be used in system context only for machine-wide apps. — [D-official] [Troubleshooting](https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting)
- Object properties, from source code:
  - PSCatalogPackage: Name, Id, IsUpdateAvailable, Source, AvailableVersions (string[]), plus CheckInstalledStatus() and GetPackageVersionInfo(). — [D-official] [PSCatalogPackage.cs](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/PowerShell/Microsoft.WinGet.Client.Engine/PSObjects/PSCatalogPackage.cs)
  - PSInstalledCatalogPackage adds InstalledVersion and CompareToVersion(). There is no install-location or scope property. — [D-official] [PSInstalledCatalogPackage.cs](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/PowerShell/Microsoft.WinGet.Client.Engine/PSObjects/PSInstalledCatalogPackage.cs)
  - Update-WinGetPackage returns PSInstallResult: Id, Name, Source, CorrelationData, InstallerErrorCode (uint), ExtendedErrorCode (Exception), RebootRequired (bool), Status (string), plus Succeeded() and ErrorMessage(). ErrorMessage() throws if ExtendedErrorCode is null. — [D-official] [PSInstallResult.cs](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/PowerShell/Microsoft.WinGet.Client.Engine/PSObjects/PSInstallResult.cs)
- Update-WinGetPackage parameters: -Mode Default|Silent|Interactive, -Force, -IncludeUnknown, -AllowHashMismatch, -Scope Any|User|System|UserOrUnknown|SystemOrUnknown, -Log, -SkipDependencies, and pipeline input via PSCatalogPackage. In non-interactive sessions, agreements are "currently accepted" with a warning; a future release will require the switches. — [D-official] [Update-WinGetPackage.md](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/PowerShell/Help/Microsoft.WinGet.Client/Update-WinGetPackage.md)
- Get-WinGetPackage: -Id matches a case-insensitive substring by default, so use -MatchOption Equals. IDs starting with ARP or MSIX did not match any source. — [D-official] [Get-WinGetPackage.md](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/PowerShell/Help/Microsoft.WinGet.Client/Get-WinGetPackage.md)
- Microsoft's documented repair sequence: Install-PackageProvider NuGet, then Install-Module Microsoft.WinGet.Client, then `Repair-WinGetPackageManager -Force -Latest`. — [D-official] [Troubleshooting](https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting)
- Release notes:
  - Stable 1.29.380 (21 Sep 2026); 1.30.310 is a release candidate (24 Nov 2026).
  - 1.29.x: `list` no longer truncates when output is redirected, spinners are suppressed without a console, `--no-progress` added, `list --sort` added (default order is now alphabetical by name), installer-type preference follows a fixed order, sources get `--priority`.
  - 1.30: `--output-locale` and the `output.locale` setting.
  - No JSON output for list or upgrade. — [D-official] [Releases](https://github.com/microsoft/winget-cli/releases)
- Requests for a JSON/CSV output switch (#1753, #3051) appear unfulfilled. — [D-official tracker, search summary] [#3051](https://github.com/microsoft/winget-cli/issues/3051)
- Community parsers:
  - Use the dashes line as the column anchor, because headers are localized.
  - Handle "…" in truncated Id and Available values.
  - Set `[Console]::OutputEncoding` to UTF-8.
  - Widen output (for example `Out-String -Width 5000`).

  — [D-community, search summary] [discussion #4090](https://gh.r-mj.com/microsoft/winget-cli/discussions/4090), [WinGet-Essentials](https://www.powershellgallery.com/packages/WinGet-Essentials/1.12.0/Content/modules%5CWinGet-Update.psm1)

### Inferences
- The tool runs as the operator's own elevated admin token, not SYSTEM, so the 5.1 blocker in #4820 should not apply. This still needs the A3.1-style on-machine test.
- Importing a Save-Module copy by path should work because the module has no dependencies. It talks to the installed App Installer COM server, so a module far newer or older than the client's App Installer may fail. Keep the module version close to the client version (1.29.x).
- Scope (user/machine) for P3.4 is not exposed by the module. Get it from the CLI `--scope` filter or the ARP hive (HKCU vs HKLM).

### Gaps
- No source I read confirms or refutes 5.1 behaviour in an elevated, non-SYSTEM session. Test: in powershell.exe elevated, `Import-Module <stick>\Microsoft.WinGet.Client; (Get-WinGetPackage).Count`, and compare with `winget list`.
- I could not open the COM factory source file (404), so the exact in-proc vs out-of-proc rules are not checked.

## Winget version and `winget upgrade` flags (P3.8)

### Takeaway
Every flag in the P3.8 command line exists in the current documentation. Use `-o/--log <file>` for a per-package log and `--verbose-logs` for a fuller one.

### Cited Findings
- Upgrade documentation (2026-07-19) lists these options:
  - `--id`, `-e/--exact`, `-h/--silent`, `--accept-package-agreements`, `--accept-source-agreements`, `--disable-interactivity`
  - `-u/--unknown/--include-unknown`, `--pinned/--include-pinned`, `--scope user|machine`
  - `--force` ("continue with non security related issues"), `-o/--log`, `--verbose/--verbose-logs`
  - `--uninstall-previous`, `--allow-reboot`, `--skip-dependencies`, `-r/--all`, `--nowarn`

  The page notes that unknown-version apps are upgraded only with `--include-unknown`. — [D-official] [upgrade](https://learn.microsoft.com/en-us/windows/package-manager/winget/upgrade)
- Default log folder is `%LOCALAPPDATA%\Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\DiagOutputDir`; `winget --info` shows the path. Logs older than 7 days or over 128 MB in total are deleted, and files wrap at 16 MB. — [D-official] [Troubleshooting](https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting)

### Inferences
- Add `--no-progress` (new in 1.29) to keep captured output clean.
- Optionally add `--source winget` so the Store source is not consulted in P3.

### Gaps
- Not yet checked against `winget upgrade --help` on 1.29.380 itself.

## P3.9 Return codes and installer pass-through

### Takeaway
winget does NOT pass installer exit codes through as its own exit code.
- MSI 3010 becomes exit 0 with an internal reboot flag.
- MSI 1641 becomes 0x8A15010B, which goes down the failure path.
- Unmapped installer codes become winget's generic failure HRESULT. The raw installer code only appears in the output text and in the PS module's InstallerErrorCode.

### Cited Findings
- Codes to map (hex / signed decimal as $LASTEXITCODE where captured / symbol):

| Hex | Decimal | Symbol |
|---|---|---|
| 0x8A15002B | -1978335189 | UPDATE_NOT_APPLICABLE |
| 0x8A150010 | -1978335216 | NO_APPLICABLE_INSTALLER |
| 0x8A150011 | -1978335215 | INSTALLER_HASH_MISMATCH |
| 0x8A15003A | -1978335174 | BLOCKED_BY_POLICY |
| 0x8A150101 | -1978334975 | INSTALL_PACKAGE_IN_USE |
| 0x8A150103 | | INSTALL_FILE_IN_USE |
| 0x8A150111 | | PACKAGE_IN_USE_BY_APPLICATION |
| 0x8A150102 | | INSTALL_IN_PROGRESS |
| 0x8A150104 | | MISSING_DEPENDENCY |
| 0x8A150105 | | DISK_FULL |
| 0x8A150107 | | NO_NETWORK |
| 0x8A150109 | -1978334967 | REBOOT_REQUIRED_TO_FINISH |
| 0x8A15010A | | REBOOT_REQUIRED_FOR_INSTALL |
| 0x8A15010B | | REBOOT_INITIATED |
| 0x8A15010C | | CANCELLED_BY_USER |
| 0x8A15010D | | ALREADY_INSTALLED |
| 0x8A15010E | | DOWNGRADE |
| 0x8A15010F | | INSTALL_BLOCKED_BY_POLICY |
| 0x8A150113 | | SYSTEM_NOT_SUPPORTED |
| 0x8A150114 | | UPGRADE_NOT_SUPPORTED |
| 0x8A150115 | -1978334955 | INSTALL_CUSTOM_ERROR |
| 0x8A150006 | | SHELLEXEC_INSTALL_FAILED |
| 0x8A150049 | | MSI_INSTALL_FAILED |
| 0x8A150008 | | DOWNLOAD_FAILED |
| 0x8A15002D | | INSTALLER_SECURITY_CHECK_FAILED |
| 0x8A15002E | | DOWNLOAD_SIZE_MISMATCH |
| 0x8A150014 | | NO_APPLICATIONS_FOUND |
| 0x8A150016 | | MULTIPLE_APPLICATIONS_FOUND |
| 0x8A15002C | | UPDATE_ALL_HAS_FAILURE |
| 0x8A150019 | | COMMAND_REQUIRES_ADMIN |
| 0x8A150041 | | PACKAGE_AGREEMENTS_NOT_ACCEPTED |
| 0x8A150046 | | SOURCE_AGREEMENTS_NOT_ACCEPTED |
| 0x8A15004F | | UPGRADE_VERSION_NOT_NEWER |
| 0x8A150050 | | UPGRADE_VERSION_UNKNOWN |
| 0x8A150056 | | INSTALLER_PROHIBITS_ELEVATION |
| 0x8A150068 | | PACKAGE_IS_PINNED |
| 0x8A15006A | | APPTERMINATION_RECEIVED |
| 0x8A15007D | | ADMIN_CONTEXT_ACTION_PROHIBITED |
| 0x8A15001E | | MSSTORE_INSTALL_FAILED |
| 0x8A150005 | | CTRL_SIGNAL_RECEIVED |

  — [D-official] [returnCodes.md](https://raw.githubusercontent.com/microsoft/winget-cli/master/doc/windows/package-manager/winget/returnCodes.md)
- Default known installer codes in winget's source:
  - MSI/WiX/Burn: ERROR_SUCCESS_REBOOT_REQUIRED (3010) maps to RebootRequiredToFinish; ERROR_SUCCESS_REBOOT_INITIATED (1641) to RebootInitiated; ERROR_INSTALL_ALREADY_RUNNING (1618) to InstallInProgress; ERROR_PRODUCT_VERSION to AlreadyInstalled; the MSI policy rejections to BlockedByPolicy.
  - Inno: 2 and 5 map to Cancelled; 8 maps to RebootRequiredForInstall.
  - MSIX: ERROR_PACKAGES_IN_USE maps to PackageInUse.

  — [D-official] [ManifestCommon.cpp](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/AppInstallerCommonCore/Manifest/ManifestCommon.cpp)
- How winget reports the installer result:
  - RebootRequiredToFinish is treated as success (terminationHR = S_OK) with a RebootRequired flag.
  - RebootRequiredForInstall and RebootInitiated go down the failure path.
  - Codes listed in InstallerSuccessCodes are treated as success.
  - Unmapped non-zero codes use the caller's default HRESULT (for example MSI_INSTALL_FAILED). The raw installer code is printed in the "installer failed with code" message.

  — [D-official] [InstallFlow.cpp](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/AppInstallerCLICore/Workflows/InstallFlow.cpp)
- Manifest ExpectedReturnCodes and InstallerSuccessCodes give per-package mappings, mainly for EXE installers. The schema says the client "does not currently handle reboots". — [D-official] [installer schema 1.12.0](https://raw.githubusercontent.com/microsoft/winget-pkgs/master/doc/manifest/schema/1.12.0/installer.md)
- `winget error <code>` decodes winget, MSIX and MSI codes. — [D-official] [Troubleshooting](https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting)
- A community Q&A answer says winget surfaces the installer's code as a failure. — [D-community] [MS Q&A](https://learn.microsoft.com/en-us/answers/questions/5879155/winget-gives-exit-code-while-software-has-already)

### Inferences
- $LASTEXITCODE in PS 5.1 holds these values as negative Int32. Convert with `'0x{0:X8}' -f $LASTEXITCODE`, or key winget-codes.json by signed decimal.
- With the CLI, a reboot-pending success (3010) returns 0. The only reboot evidence is the output text "Restart your PC…". With the PS module, use PSInstallResult.RebootRequired instead, which is better for P3.12.
- Treat 1641 / 0x8A15010B as "succeeded, reboot initiated/needed", not as a failure, and verify through P3.11.

### Gaps
- How the HRESULT becomes the process exit code was not traced in source; returnCodes.md implies it is the HRESULT. Test: run an MSI upgrade that returns 3010 and log $LASTEXITCODE.

## P3.2 Elevated context and per-user packages

### Takeaway
UAC elevation of the same admin account keeps the same profile and HKCU, so per-user packages should be visible. This is likely but undocumented. A different admin account (over-the-shoulder UAC) sees its own HKCU and its own App Installer registration; winget may not even be on its PATH. SYSTEM is unsupported for the CLI.

### Cited Findings
- App Installer is an MSIX package registered per user; it cannot be registered for SYSTEM, so the CLI is unsupported as SYSTEM. — [D-official] [Troubleshooting](https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting)
- On a different admin account, winget was "not recognized" until that account had logged on interactively. The forum's workaround ran AppInstallerCLI.exe directly from WindowsApps. (Thread is from 2022.) — [D-community] [Lawrence Systems forum](https://forums.lawrencesystems.com/t/running-winget-from-another-admin-account-than-the-one-actually-logged-in/12816)
- winget cannot elevate as a different user, and running it as another admin installs user-scope packages for that admin. — [D-community, search summary] [discussion #962](https://github.com/microsoft/winget-cli/discussions/962)
- Packages with ElevationRequirement elevationProhibited are blocked when winget is elevated (code 0x8A150056). — [D-official] [installer schema](https://raw.githubusercontent.com/microsoft/winget-pkgs/master/doc/manifest/schema/1.12.0/installer.md)
- EXE installers' scope is not deterministic. — [D-official] [Troubleshooting](https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting)

### Inferences
- The tool should log `whoami` and the interactive console user (Win32_ComputerSystem.UserName), and warn when they differ.
- Expect some elevationProhibited packages to fail. Map 0x8A150056 to "skipped: needs non-elevated run".

### Gaps
- No official statement that elevated same-user sessions list user-scope packages. Test: compare `winget list --scope user` elevated vs non-elevated.

## P3.3 Source update and agreements

### Takeaway
`winget source update` (alias `refresh`) refreshes all sources or one named source. Agreements are presented again after a reset or terms change, so always pass `--accept-source-agreements`.

### Cited Findings
- Default sources: msstore, winget, and winget-font (explicit by default).
- If any configured source needs agreements, winget prompts before using it. Agreements appear again when terms change or after `source reset --force`.
- `source add`, `source remove` and `source reset` require admin.

  — [D-official] [source](https://learn.microsoft.com/en-us/windows/package-manager/winget/source)
- WAU: the Microsoft Store source is not supported in system context. — [D-community] [WAU README](https://github.com/Romanitho/Winget-AutoUpdate)

### Gaps
- `source update` has no documented exit codes of its own. Log $LASTEXITCODE and the output text.

## P3.5 Pins

### Takeaway
The tool-owned pins.json design is sound. winget pins live per machine and per user, and only "blocking" and "gating" pins stop `upgrade --id`.

### Cited Findings
- A plain pin only excludes the package from `--all`; `winget upgrade <pkg>` still upgrades it.
- A blocking pin stops both; `--force` overrides it.
- A gating pin limits the package to a version range.
- "A pinned package may still upgrade on its own."

  — [D-official] [pin](https://learn.microsoft.com/en-us/windows/package-manager/winget/pinning)
- A blocked attempt returns 0x8A150068 PACKAGE_IS_PINNED. — [D-official] [returnCodes.md](https://raw.githubusercontent.com/microsoft/winget-cli/master/doc/windows/package-manager/winget/returnCodes.md)

### Inferences
- P3.8 upgrades by `--id`, so existing plain winget pins on a machine will NOT stop it. Optionally read `winget pin list` and honour it too, and never pass `--force` (it overrides pins).

## P3.6 Unknown-version packages

### Takeaway
Confirmed: winget does not upgrade unknown-version apps unless `--include-unknown` is passed. WAU also skips them.

### Cited Findings
- Unknown-version apps need `-u/--include-unknown`. — [D-official] [upgrade](https://learn.microsoft.com/en-us/windows/package-manager/winget/upgrade)
- WAU design reference:
  - It skips apps whose version cannot be detected.
  - It runs as SYSTEM, with an optional user-context pass (USERCONTEXT=1).
  - It uses excluded_apps.txt / included_apps.txt with wildcards (lists can come from GPO).
  - It supports per-AppID mods and override files.
  - It tries `upgrade --id`, then `install --id`.

  — [D-community] [WAU README](https://github.com/Romanitho/Winget-AutoUpdate)
- Unknown versions come from a missing ARP DisplayVersion. Maintainers will not invent the value, and an unknown-version app once stopped `upgrade --all`. — [D-official tracker] [#1375](https://github.com/microsoft/winget-cli/issues/1375)

## P3.7 / B11 Running apps and force-close

### Takeaway
winget itself does not close Win32 apps. For MSIX, winget does not pass a force-shutdown option; an in-use package gets staged with registration deferred. However, installers can close or break running apps on their own: Inno's Restart Manager closes apps when the installer's CloseApplications setting is on, even silently, and MSI uses Restart Manager. The tool's own pre-check (P3.7) is therefore necessary, and it cannot be relied on for everything.

### Cited Findings
- winget's default Inno switches are "/SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART", with no /CLOSEAPPLICATIONS. MSI gets "/quiet /norestart". — [D-official] [ManifestCommon.cpp](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/AppInstallerCommonCore/Manifest/ManifestCommon.cpp)
- Inno has /CLOSEAPPLICATIONS, /FORCECLOSEAPPLICATIONS and /NOCLOSEAPPLICATIONS on its command line. — [D-official vendor] [Inno Setup cmdline](https://jrsoftware.org/ishelp/topic_setupcmdline.htm)
- With CloseApplications set to yes, a silent Inno run "will always close and restart such applications". One user reports that under /verysilent only services were closed. — [D-community, search summary] [Inno CloseApplications](https://documentation.help/Inno-Setup/topic_setup_closeapplications.htm)
- MSIX: winget passes no ForceApplicationShutdown option. On ERROR_PACKAGES_IN_USE it stages the package and defers registration. — [D-official] [Deployment.cpp](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/AppInstallerCommonCore/Deployment.cpp)
- Real incident (2025-11): a module-driven update ran while VS Code and Storage Explorer were open. Files were in use, a suppressed dialog defaulted to Abort, the installer rolled back, and the apps were UNINSTALLED. — [D-community] [MS Q&A](https://learn.microsoft.com/en-us/answers/questions/5619190/applications-which-are-running-during-package-upda)
- Package-in-use codes (0x8A150101, 0x8A150103, 0x8A150111) are produced only when the installer's exit code is mapped by defaults or the manifest; there is no proactive detection. — [D-official] [InstallFlow.cpp](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/AppInstallerCLICore/Workflows/InstallFlow.cpp)
- Manifests may carry InstallationMetadata.DefaultInstallLocation and Files, plus AppsAndFeaturesEntries (ProductCode). — [D-official] [installer schema](https://raw.githubusercontent.com/microsoft/winget-pkgs/master/doc/manifest/schema/1.12.0/installer.md)

### Inferences
- Get the install location from the ARP InstallLocation, then the DisplayIcon directory, then the manifest DefaultInstallLocation (`winget show` prints it only if present). For MSIX use Get-AppxPackage InstallLocation.
- Match processes by Path prefix. Some processes have a null Path under elevation (protected processes), and an empty InstallLocation is common.
- Defer any package without a resolvable location only if its name matches a running process. Otherwise flag it as "location unknown".
- A force-close remains possible because of manifest-level overrides that add /CLOSEAPPLICATIONS. Check them with `winget show --id X` (Installer Switches) during audit.

### Gaps
- I found no survey of how many winget-pkgs manifests add /FORCECLOSEAPPLICATIONS (the winget-pkgs search failed).

## P3.11 Verifying the upgraded version

### Takeaway
"Exit 0 is not proof" is confirmed by multiple cases: ARP DisplayVersion not updated, version format mismatch, apps that update themselves. Re-query, and also compare the executable's file version if the ARP version is unchanged.

### Cited Findings
- Some installers or upgraders do not update DisplayVersion, so winget keeps offering the same upgrade. Android Studio's version-format mismatch causes an endless upgrade offer. — [D-community, search summary] [winget-pkgs #82335](https://github.com/microsoft/winget-pkgs/issues/82335), [rustup #3739](https://github.com/rust-lang/rustup/issues/3739)
- MSIX installs can be "successful" with registration deferred while the app is in use. — [D-official] [Deployment.cpp](https://raw.githubusercontent.com/microsoft/winget-cli/master/src/AppInstallerCommonCore/Deployment.cpp)

### Inferences
- Classify "unchanged + exit 0" as `failed (unverified)`, and record the ARP version alongside the file version to tell a real failure from an ARP mismatch.

## P3.12 / P3.13

### Takeaway
- Reboot aggregation: use PSInstallResult.RebootRequired when using the module. With the CLI, use exit codes 0x8A150109, 0x8A15010A and 0x8A15010B plus the 3010 output text.
- Audit mode: `winget upgrade` with no arguments lists candidates; combine it with the pin list, the running-app check and unknown-version detection.

## Verdicts on [K]/[U] facts

| Plan fact | Verdict | Evidence / exact test |
|---|---|---|
| Microsoft.WinGet.Client min PS 5.1 and net48 build [D] | CONFIRMED (min 5.1.0, Desktop edition); net48 seen only in search snippets | [D-official] PSGallery |
| Real 5.1 behaviour [U] | PARTLY CORRECTED: broken as SYSTEM or service (#4820, #4838); user/elevated-user context not documented as broken | STILL UNVERIFIED for the elevated admin session: run Get-WinGetPackage in elevated powershell.exe and compare the count with `winget list` |
| Objects give Id, InstalledVersion, IsUpdateAvailable [K] | CONFIRMED, plus Name, Source, AvailableVersions; NO scope or location | [D-official] source code |
| winget upgrade flags on v1.29 | CONFIRMED (docs 2026-07); add `--no-progress` (1.29) | Check `winget upgrade --help` on 1.29.380 |
| Return codes from Microsoft file; 0x8A15002B = no applicable update | CONFIRMED: UPDATE_NOT_APPLICABLE, -1978335189 | [D-official] returnCodes.md |
| MSI 3010/1641 passed through as success + reboot [K] | CORRECTED: not passed through. 3010 becomes exit 0 with an internal reboot flag; 1641 becomes 0x8A15010B (failure path); other codes become the generic winget HRESULT | [D-official] InstallFlow.cpp. Test the exit code on a 3010 MSI |
| Elevated same admin sees per-user packages [K] | STILL UNVERIFIED (likely: same profile/HKCU) | Compare elevated vs non-elevated `winget list --scope user` |
| Different elevating account cannot see the user's per-user apps [K] | CONFIRMED (community); winget may be missing entirely | [D-community] forum, #962 |
| Unknown versions skipped by winget [D: WAU] | CONFIRMED (official + WAU) | upgrade docs |
| winget pin unsuitable; own list [design] | Sound; note plain pins do not block `upgrade --id` | pin docs |
| Install location from ARP / `winget show` [K] | PARTLY: ARP InstallLocation is often empty; `show` gives DefaultInstallLocation only if the manifest has it; the module has no location | Test on 10 packages |
| winget never force-closes apps (B11 assumption) | CORRECTED: winget doesn't, but installers can (Inno CloseApplications in silent mode, Restart Manager); a failed in-use install can roll back and uninstall the app | MS Q&A 2025-11 |
| Latest winget | 1.29.380 stable (2026-09-21); 1.30.310 RC (2026-11-24) | Releases |

## Source list
1. https://learn.microsoft.com/en-us/windows/package-manager/winget/upgrade — Microsoft, official, 2026-07-19: upgrade flags, unknown and pinned behaviour.
2. https://raw.githubusercontent.com/microsoft/winget-cli/master/doc/windows/package-manager/winget/returnCodes.md — Microsoft, official, current master: return codes.
3. https://www.powershellgallery.com/packages/Microsoft.WinGet.Client — Microsoft/PSGallery, official, 2026-09-21: module version, minimum PowerShell, cmdlets.
4. https://github.com/microsoft/winget-cli/releases — Microsoft, official, through 2026-11-24: versions and changes.
5. https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting — Microsoft, official, 2026-07-19: logs, system context, repair.
6. https://github.com/microsoft/winget-cli/issues/4820 — Microsoft tracker, 2024-2025: PS 5.1 fails as SYSTEM.
7. https://github.com/microsoft/winget-cli/issues/4838 — Microsoft tracker: PS 5.1 fails in a service.
8. https://raw.githubusercontent.com/microsoft/winget-cli/master/src/AppInstallerCommonCore/Manifest/ManifestCommon.cpp — official source: default switches and return codes.
9. https://raw.githubusercontent.com/microsoft/winget-cli/master/src/AppInstallerCLICore/Workflows/InstallFlow.cpp — official source: how reboot results become exit codes.
10. https://raw.githubusercontent.com/microsoft/winget-cli/master/src/AppInstallerCommonCore/Deployment.cpp — official source: MSIX deployment options and in-use handling.
11. PS object sources: https://raw.githubusercontent.com/microsoft/winget-cli/master/src/PowerShell/Microsoft.WinGet.Client.Engine/PSObjects/PSCatalogPackage.cs, …/PSInstalledCatalogPackage.cs, …/PSInstallResult.cs — official: object properties.
12. https://raw.githubusercontent.com/microsoft/winget-cli/master/src/PowerShell/Help/Microsoft.WinGet.Client/Get-WinGetPackage.md and …/Update-WinGetPackage.md — official: cmdlet parameters.
13. https://learn.microsoft.com/en-us/windows/package-manager/winget/pinning — official, 2026-07-19: pin types.
14. https://learn.microsoft.com/en-us/windows/package-manager/winget/source — official, 2026-07-19: sources and agreements.
15. https://raw.githubusercontent.com/microsoft/winget-pkgs/master/doc/manifest/schema/1.12.0/installer.md — official: manifest schema.
16. https://github.com/microsoft/winget-cli/issues/1375 — official tracker, 2021-22: unknown versions.
17. https://github.com/Romanitho/Winget-AutoUpdate — community: WAU design.
18. https://jrsoftware.org/ishelp/topic_setupcmdline.htm — vendor (Inno Setup): close-application switches.
19. https://learn.microsoft.com/en-us/answers/questions/5619190/applications-which-are-running-during-package-upda — community, 2025-11: running app rolled back and uninstalled.
20. https://forums.lawrencesystems.com/t/running-winget-from-another-admin-account-than-the-one-actually-logged-in/12816 — community, 2022: different admin account.
21. Search-summary-only (pages not opened): https://github.com/microsoft/winget-cli/issues/3051, https://gh.r-mj.com/microsoft/winget-cli/discussions/4090, https://www.powershellgallery.com/packages/WinGet-Essentials/1.12.0/Content/modules%5CWinGet-Update.psm1, https://github.com/microsoft/winget-pkgs/issues/82335 — parsing pitfalls and version mismatch.
