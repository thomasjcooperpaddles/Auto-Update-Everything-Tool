# P2 Snapshot and verified restore point (S04) - research notes (as of 2026-11-25)

Scope: Windows PowerShell 5.1, elevated, Win10 22H2 (19045) and Win11 24H2/25H2 (26100/26200), Home and Pro. Labels: [D-official] = Microsoft page read; [D-community] = third-party page read; "(snippet)" = search-result summary only, page not readable (treat as weaker).

## P2.1 System Protection detection / enable

### Takeaway
No single documented "is protection on" API exists. The WMI SystemRestore class has no enabled property, and an empty Get-ComputerRestorePoint result is ambiguous. Use a combined check: policy DisableSR, then the SPP\Clients registry value (unverified), then the real proof, which is creating a point and verifying it (P2.4).

### Cited Findings
- The root\default SystemRestore class has only Description, RestorePointType, EventType, SequenceNumber and CreationTime, and the methods CreateRestorePoint, Disable, Enable, GetLastRestoreStatus and Restore. It has no enabled/disabled property. [D-official] [SystemRestore class](https://learn.microsoft.com/en-us/windows/win32/sr/systemrestore)
- Enable-ComputerRestore -Drive "C:\" needs a drive letter, colon and backslash. The system drive must be enabled first or at the same time. It does not work on external or network drives. It needs admin rights and returns no output. The doc tells users to see state with Rstrui.exe / SystemPropertiesProtection, so there is no cmdlet that reads the state. [D-official] [Enable-ComputerRestore](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/enable-computerrestore?view=powershell-5.1)
- SystemRestore.Enable "does not wait for monitoring to be enabled completely before it returns". It returns right after starting the SR service and filter driver, and it fails in safe mode. [D-official] [Enable method](https://learn.microsoft.com/en-us/windows/win32/sr/enable-systemrestore)
- Policy: HKLM\Software\Policies\Microsoft\Windows NT\SystemRestore\DisableSR non-zero = System Restore fully disabled by policy. The System Protection tab disappears. [D-official blog, 2019 repost of 2007] [Why is my System Protection tab missing](https://techcommunity.microsoft.com/blog/filecab/why-is-my-system-protection-tab-missing/423370). GPO path: Computer Configuration > Administrative Templates > System > System Restore > Turn off System Restore. [D-community] [woshub 2024](https://woshub.com/system-restore-points-windows/)
- A Tenforums .reg file turns protection on for C: by writing a value named {09F7EDC5-294E-4180-AF6A-FB0E6A0E9513} under HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SPP\Clients (snippet; the page returned 403).
- Community scripts use "Get-ComputerRestorePoint returns nothing" to mean disabled. This is flawed: protection can be on with zero points. The same scripts also start the VSS service first. [D-community] [level.io script](https://level.io/library/scripts/script-windows-create-restore-point); MS Q&A offers only Get-ComputerRestorePoint / -LastStatus. [D-community] [MS Q&A 2020](https://learn.microsoft.com/en-us/answers/a/173404)
- Shadow storage size: `vssadmin resize shadowstorage /on=c: /for=c: /maxsize=15%` (or `50GB`). woshub says restore data "can occupy up to 10%". [D-community] [woshub](https://woshub.com/system-restore-points-windows/)

### Inferences
- Recommended order: (1) If DisableSR (or DisableConfig) is set, do not try to enable; exit 3 (matches A2.3). (2) Read SPP\Clients for the C: volume entry. (3) If it is off, run Enable-ComputerRestore -Drive 'C:\', then wait/retry because Enable is asynchronous. (4) The final authority is P2.3+P2.4 succeeding.
- Get-ComputerRestorePoint needs elevation and is client-only. Wrap it in try/catch and treat an empty result as "unknown", not "off".

### Gaps
- No readable source documents the SPP\Clients value format, or whether Get-ComputerRestorePoint throws when protection is off. Test on a VM: toggle protection in SystemPropertiesProtection, and diff `reg query "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SPP\Clients"`, `vssadmin list shadowstorage` and `Get-ComputerRestorePoint` output before and after.
- The DisableConfig registry value and its UI effect were not found in any readable source. The default max usage % set by Enable-ComputerRestore was also not established.

## P2.2 SystemRestorePointCreationFrequency

### Takeaway
The DWORD lives in minutes under HKLM\Software\Microsoft\Windows NT\CurrentVersion\SystemRestore. It does not exist by default; when it is absent, the throttle behaves as 24 h. 0 = never skip. When creation is skipped, the API reports success, so the cmdlet warns rather than fails.

### Cited Findings
- From Windows 8: "Applications should create this key... it will not preexist". With no value, a new point is skipped if any point exists from the last 24 h. In that case the call returns TRUE / ERROR_SUCCESS with the earlier point's sequence number. 0 = do not skip; N = skip if a point exists in the previous N minutes. [D-official] [SRSetRestorePointW](https://learn.microsoft.com/en-us/windows/win32/api/srrestoreptapi/nf-srrestoreptapi-srsetrestorepointw)
- The MS cmdlet doc calls the blocked case an "error": "A new system restore point cannot be created because one has already been created within the past 24 hours." [D-official] [Checkpoint-Computer](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/checkpoint-computer?view=powershell-5.1). The community shows a WARNING instead: "...within the past 1440 minutes." The default is 1440 and 0 removes the limit. [D-community] [woshub](https://woshub.com/system-restore-points-windows/). These conflict; the API page supports the warning (non-error) reading.

### Inferences
- S15 restore: if the value was absent, delete it; do not write 1440. The plan's "default 1440" describes behaviour, not an existing value.
- `-ErrorAction Stop` will not catch the skip. Capture `-WarningVariable` and always verify (P2.4).

### Gaps
- The exact stream (warning or error) on 19045 and 26xxx. Test: delete the value, run Checkpoint-Computer twice with `-WarningVariable w -ErrorVariable e`, then inspect both variables.
- Whether the new value takes effect without restarting the SR/VSS service (expected yes; not documented).

## P2.3 / P2.4 Checkpoint-Computer and verification

### Takeaway
`Checkpoint-Computer -Description "AutoUpdateTool <runId>" -RestorePointType MODIFY_SETTINGS` is correct. It exists only in Windows PowerShell 5.1 and only on client OSes. Verify by a new SequenceNumber plus the Description plus a converted CreationTime.

### Cited Findings
- Types: APPLICATION_INSTALL (the default), APPLICATION_UNINSTALL, DEVICE_DRIVER_INSTALL, MODIFY_SETTINGS, CANCELLED_OPERATION (accepted but no longer supported). The cmdlet produces no output and uses SystemRestore.CreateRestorePoint with BEGIN_SYSTEM_CHANGE. The doc page has only the powershell-5.1 moniker. [D-official] [Checkpoint-Computer](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/checkpoint-computer?view=powershell-5.1)
- Numeric values: MODIFY_SETTINGS=12, APPLICATION_INSTALL=0, DEVICE_DRIVER_INSTALL=10, BEGIN_SYSTEM_CHANGE=100. SequenceNumber is the key. [D-official] [SystemRestore class](https://learn.microsoft.com/en-us/windows/win32/sr/systemrestore)
- SRSetRestorePoint fails if System Restore is disabled or in safe mode, and takes a full registry snapshot. [D-official] [SRSetRestorePointW](https://learn.microsoft.com/en-us/windows/win32/api/srrestoreptapi/nf-srrestoreptapi-srsetrestorepointw)
- Get-ComputerRestorePoint returns SystemRestore ManagementObjects. CreationTime is a CIM_DATETIME string; convert it with `$_.ConvertToDateTime($_.CreationTime)`. `((Get-ComputerRestorePoint).SequenceNumber)[-1]` gives the newest point. It needs Run as administrator. [D-official] [Get-ComputerRestorePoint](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/get-computerrestorepoint?view=powershell-5.1)
- Windows 11 change (official, updated July 2026): after the July 2026 update, 24H2/25H2/26H1 can restore only from points that pass a VBS CI-policy check, or that fall within the 60-day limit when the policy cannot be compared. Pre-24H2 builds (Win10 19045) are unaffected. [D-official] [Restoring the System](https://learn.microsoft.com/en-us/windows/win32/sr/restoring-the-system). The 60-day retention arrived with June 2025 KB5060842 on 24H2. [D-community] [Windows Latest 2025-06-21](https://windowslatest.com/2025/06/21/windows-11-24h2-system-restore-points-now-expire-after-60-days-microsoft-confirms)
- Point-in-time restore is a separate Win11 feature: about 24 h cadence, 72 h retention, 2% disk cap. It is on by default on unmanaged PCs with an OS volume of 200 GB or more, and is set in Settings > System > Recovery. [D-official] [PITR support page](https://support.microsoft.com/en-US/windows/experience/backup-recovery/point-time-restore-for-windows)

### Inferences
- Verification: record maxSeq before; after the checkpoint, require a point with SequenceNumber > maxSeq, Description equal to the expected text, and converted CreationTime within 5 min. Without the sequence check, a skipped call could wrongly pass on an older point that happens to match.
- PS7 note: do not run under pwsh. The cmdlet is absent there.

### Gaps
- Typical blocking duration of Checkpoint-Computer (not documented). Measure it on the dev box.
- Whether PITR shares shadow storage with System Restore and can evict restore points (the support page does not mention VSS).

## P2.5 winget export

### Takeaway
`winget export -o <file> --include-versions --accept-source-agreements` is valid. Add `--disable-interactivity`. Unmatched apps are skipped with warnings. Exit codes are not documented on the export page.

### Cited Findings
- The full option list is -o/--output, -s/--source, --include-versions, --accept-source-agreements, --nowarn, --disable-interactivity, --verbose-logs, --proxy/--no-proxy, --wait and --logs. The JSON holds Sources, Packages, PackageIdentifier and optional Version. The schema lives at github.com/microsoft/winget-cli/tree/master/schemas/JSON/packages. Apps that do not match a source produce a warning and are left out. [D-official, 2026-07-19] [winget export](https://learn.microsoft.com/en-us/windows/package-manager/winget/export)
- In 1.29.x, export captures --override/--custom install arguments. A bug with hidden destination files was fixed in 1.29.380. The latest release listed was v1.30.310. [D-community] [newreleases v1.29.380](https://newreleases.io/project/github/microsoft/winget-cli/release/v1.29.380); 1.29.240 RC dated 2026-05-30, which also adds --no-progress. [D-community] [ntcompatible](https://www.ntcompatible.com/story/windows-package-manager-129240-release-candidate-adds-source-priority-and-smarter-export-controls/)

### Inferences
- A2.4 ("same packages as winget list") will differ by design: winget list shows ARP-only items that export leaves out. Compare only against list entries that carry a source.

### Gaps
- Exit codes (the return-codes page gave a 503/404). Behaviour of winget when the tool runs elevated as a different user. Test: run the export, read `$LASTEXITCODE`, and diff the result against `winget list --source winget`.

## P2.6 Driver export

### Takeaway
`pnputil /export-driver * <dir>` is documented and available from Windows 10 1607, which covers both 19045 and 26xxx. It exports driver-store (third-party/OEM) packages. Size varies widely.

### Cited Findings
- Syntax: `PNPUTIL /export-driver <oem#.inf | *> <target directory>`, from Win10 1607. /enum-drivers "enumerates all third-party driver packages". [D-official] [PnPUtil syntax](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax); example `pnputil /export-driver * c:\backup`, admin required. [D-official] [PnPUtil examples, 2025-11-05](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-examples)
- Export-WindowsDriver -Online -Destination <dir> "exports all third-party drivers" and outputs AdvancedDriverObject objects (structured). It logs to %WINDIR%\Logs\Dism\dism.log. [D-official] [Export-WindowsDriver](https://learn.microsoft.com/en-us/powershell/module/dism/export-windowsdriver?view=windowsserver2025-ps)
- Reported size ranges from "a few GB" to over 20 GB (snippet; community reports).

### Inferences
- Create the target folder first. Measure the size after export, and pre-check free space using the `pnputil /enum-drivers` count or the size of DriverStore\FileRepository.

### Gaps
- Whether pnputil requires the directory to exist, and its exit codes. Test on 19045 and 26xxx: run `pnputil /export-driver * X:\nonexistent`, then check `$LASTEXITCODE`.

## P2.7 Firewall export/import

### Takeaway
`netsh advfirewall export "<path>.wfw"` is correct. Import REPLACES the whole policy, so it suits full rollback only, never per-rule revert.

### Cited Findings
- `netsh advfirewall export <path\filename>` / `import <path\filename>`. Import "imports firewall policy settings... into the current policy store". `reset [export <file>]` also exists. [D-official, 2025-07-24] [netsh advfirewall](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/netsh-advfirewall)
- Import "will overwrite all existing firewall configuration". The GUI warns first; netsh does not. [D-community, 2017] [rootusers](https://www.rootusers.com/import-and-export-windows-firewall-settings-in-windows-server-2016/)

### Inferences
- Do per-rule undo (P2.12, P5.1) from a Get-NetFirewallRule inventory JSON. Keep the .wfw file only as a last-resort full restore.

### Gaps
- Behaviour under a GPO-managed firewall (snippet only). This is not a concern for these personal Home/Pro machines.

## P2.8 DNS per adapter

### Takeaway
Get-DnsClientServerAddress does not show where addresses came from. Get-NetIPInterface's Dhcp flag covers IP addressing, not DNS. Use the registry NameServer value: non-empty = static, empty = DHCP.

### Cited Findings
- Get-DnsClientServerAddress outputs MSFT_DNSClientServerAddress per interface and address family (IPv4/IPv6), with no source field. [D-official] [Get-DnsClientServerAddress](https://learn.microsoft.com/en-us/powershell/module/dnsclient/get-dnsclientserveraddress?view=windowsserver2025-ps)
- Set-DnsClientServerAddress -ServerAddresses sets addresses statically and overrides DHCP. `-ResetServerAddresses` returns to the DHCP-provided servers. [D-official] [Set-DnsClientServerAddress](https://learn.microsoft.com/en-us/powershell/module/dnsclient/set-dnsclientserveraddress?view=windowsserver2025-ps)
- DhcpNameServer (REG_SZ, under Tcpip\Parameters\Interfaces\<GUID>) is written by the DHCP client. A valid NameServer takes precedence. [D-official archive] [DhcpNameServer](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-2000-server/cc962470(v=technet.10))
- Get-NetIPInterface -Dhcp is "the DHCP value for an IP interface", meaning address configuration. [D-official] [Get-NetIPInterface](https://learn.microsoft.com/en-us/powershell/module/nettcpip/get-netipinterface?view=windowsserver2025-ps)

### Inferences
- Snapshot per interface: alias, index, GUID, IPv4/IPv6 server lists, and NameServer (from both Tcpip and Tcpip6). Revert: if it was static, set the saved lists; if it was DHCP, reset.

### Gaps
- Tcpip6 NameServer semantics, and whether -ResetServerAddresses resets both families. Test: set IPv4 and IPv6 statically on a VM, reset, then re-query both families and both registry keys.

## P2.9 Services and power

### Takeaway
In PS 5.1, Get-Service / Set-Service cannot express Automatic (Delayed Start). Read Win32_Service.DelayedAutoStart and StartMode instead.

### Cited Findings
- In 5.1, Set-Service -StartupType accepts only Boot, System, Automatic, Manual and Disabled. Its examples show a StartType property on ServiceController. [D-official] [Set-Service 5.1](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/set-service?view=powershell-5.1). AutomaticDelayedStart is PS7-only (not offered in 5.1, so flag it).
- Win32_Service.StartMode is Boot/System/Auto/Manual/Disabled. DelayedAutoStart is a boolean, supported from Windows 10 on. [D-official] [Win32_Service](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-service)
- `powercfg /getactivescheme`, `/setactive <GUID>`, `/export <file> <GUID>`, `/import`. [D-official] [powercfg](https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options)

### Inferences
- To restore delayed-auto in 5.1, use `sc.exe config <svc> start= delayed-auto` (not sourced). Parse the scheme GUID from powercfg output with a regex, because the output text is localized.

### Gaps
- The exact powercfg output format, and the sc.exe delayed-auto syntax. Verify both on the machine.

## P2.10 reg export / import

### Takeaway
`reg export <key> <file>.reg /y` returns 0 on success and 1 on failure. reg import only adds or overwrites; it never deletes values or subkeys created later. Revert must remove those extras explicitly.

### Cited Findings
- `reg export <keyname> <filename> [/y]`: the file must have a .reg extension, works on the local machine only, and returns 0/1. [D-official] [reg export](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/reg-export); `reg import <file> [/reg:32|/reg:64]` returns 0/1. [D-official] [reg import](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/reg-import)
- Import adds and changes keys and leaves untouched anything missing from the file, so later additions survive (snippet: O'Reilly, Windows Central; pages unreadable).

### Inferences
- Record "key absent" when export fails because the key does not exist; revert then deletes the key. For an existing key, revert by deleting the key and then importing, or by also storing a value list (JSON) and removing extra values. The same pitfall applies to the firewall the other way round (there, import replaces everything).

### Gaps
- Encoding (expected UTF-16LE with BOM FF FE). Check with `Format-Hex file -Count 2`.

## P2.11 / P2.12 Manifest and undo

### Takeaway
`Get-FileHash -LiteralPath <f>` defaults to SHA256 in 5.1. ConvertTo-Json defaults to Depth 2, so always pass -Depth.

### Cited Findings
- Get-FileHash: SHA256 is the default; -LiteralPath is available; output has Algorithm, Hash and Path. [D-official] [Get-FileHash 5.1](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/get-filehash?view=powershell-5.1)
- ConvertTo-Json -Depth runs 1-100 with a default of 2, and warns when exceeded. Enums serialize as numbers. It uses JavaScriptSerializer. [D-official] [ConvertTo-Json 5.1](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/convertto-json?view=powershell-5.1)

### Inferences
- Manifest entry: {item, relPath, bytes, sha256, kind, restoreMethod, existedBefore}. "Readable" check = re-hash after writing and compare. For the drivers folder, hash each file under it. Restore-AutSnapshot -Item dispatch: dns -> Set-DnsClientServerAddress; power -> powercfg /setactive; services -> Set-Service plus sc.exe delayed; registry -> delete-then-import; firewall -> per-rule from inventory, with .wfw as full fallback.

### Gaps
- None researched further.

## Verdicts on [K]/[U] facts

| Plan fact | Verdict | Basis / on-machine test |
|---|---|---|
| P2.1 "Get-ComputerRestorePoint errors when disabled; WMI SystemRestore class is the better test" | CORRECTED | The class has no enabled property [D-official SystemRestore]. An empty result is ambiguous. Use DisableSR + SPP\Clients + create-and-verify. SPP\Clients format is STILL UNVERIFIED: toggle on a VM and diff `reg query ...\SPP\Clients`. |
| S04 step 2 "value in minutes, default 1440" | CORRECTED (nuance) | Minutes is confirmed. The value is absent by default and behaves as 24 h; 0 = no limit [D-official SRSetRestorePointW]. S15 must delete the value, not write 1440. |
| Blocked Checkpoint-Computer = error | CORRECTED (likely warning) | The API returns success [D-official]; community shows WARNING [D-community woshub]; the MS cmdlet doc says "error". Test: two calls with -WarningVariable/-ErrorVariable. |
| P2.6 `pnputil /export-driver * <dir>` on 19045 + 26xxx | CONFIRMED (doc) | Available from Win10 1607 [D-official]. Still run once per OS and check that the dir pre-exists and `$LASTEXITCODE`. |
| P2.7 `netsh advfirewall export` | CONFIRMED | [D-official]. Import replaces the whole policy [D-community], so no per-rule revert via import. |
| P2.8 DHCP vs static via Get-NetIPInterface / NameServer vs DhcpNameServer | CORRECTED (partly) | Get-NetIPInterface Dhcp covers IP addressing, not DNS [D-official]. NameServer precedence is confirmed [D-official archive]. Tcpip6 is STILL UNVERIFIED. |
| P2.5 winget export flags | CONFIRMED | [D-official 2026-07]. Exit codes STILL UNVERIFIED. |
| Get-ComputerRestorePoint verification newest-entry + 5 min | CONFIRMED with addition | Add a SequenceNumber > pre-run max check. |
| Restore points usable indefinitely on Win11 | CORRECTED | 24H2+: 60-day / VBS CI-policy check [D-official 2026-07]. |

## Sources
1. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/checkpoint-computer?view=powershell-5.1 - Microsoft, official, 2024-07-12 - types, 24 h limit, 5.1/client only.
2. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/get-computerrestorepoint?view=powershell-5.1 - Microsoft, official, 2019-08-13 - output, CreationTime conversion, admin.
3. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/enable-computerrestore?view=powershell-5.1 - Microsoft, official, 2021-09-30 - enable syntax and rules.
4. https://learn.microsoft.com/en-us/windows/win32/api/srrestoreptapi/nf-srrestoreptapi-srsetrestorepointw - Microsoft, official, updated 2025-10-31 - frequency key, skip returns success.
5. https://learn.microsoft.com/en-us/windows/win32/sr/systemrestore - Microsoft, official, 2018 - class has no enabled property; numeric types.
6. https://learn.microsoft.com/en-us/windows/win32/sr/enable-systemrestore - Microsoft, official, 2018 - Enable is asynchronous.
7. https://learn.microsoft.com/en-us/windows/win32/sr/restoring-the-system - Microsoft, official, 2026-07-13 - 60-day / VBS checks.
8. https://support.microsoft.com/en-US/windows/experience/backup-recovery/point-time-restore-for-windows - Microsoft, official, undated - PITR defaults.
9. https://techcommunity.microsoft.com/blog/filecab/why-is-my-system-protection-tab-missing/423370 - Microsoft blog, official, 2019 (orig. 2007) - DisableSR policy.
10. https://learn.microsoft.com/en-us/windows/package-manager/winget/export - Microsoft, official, 2026-07-19 - export flags and schema.
11. https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax - Microsoft, official, 2025-11-12 - /export-driver from 1607.
12. https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-examples - Microsoft, official, 2025-11-05 - export examples.
13. https://learn.microsoft.com/en-us/powershell/module/dism/export-windowsdriver?view=windowsserver2025-ps - Microsoft, official - structured driver export alternative.
14. https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/netsh-advfirewall - Microsoft, official, 2025-07-24 - export/import syntax.
15. https://learn.microsoft.com/en-us/powershell/module/dnsclient/get-dnsclientserveraddress?view=windowsserver2025-ps - Microsoft, official - no source field.
16. https://learn.microsoft.com/en-us/powershell/module/dnsclient/set-dnsclientserveraddress?view=windowsserver2025-ps - Microsoft, official - static override, ResetServerAddresses.
17. https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-2000-server/cc962470(v=technet.10) - Microsoft archive, official, 2008 - NameServer precedence.
18. https://learn.microsoft.com/en-us/powershell/module/nettcpip/get-netipinterface?view=windowsserver2025-ps - Microsoft, official - Dhcp = addressing.
19. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/set-service?view=powershell-5.1 - Microsoft, official, 2026-02-04 - no delayed start in 5.1.
20. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/get-service?view=powershell-5.1 - Microsoft, official, 2024-03-20 - ServiceController.
21. https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-service - Microsoft, official - DelayedAutoStart.
22. https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options - Microsoft, official, 2017 - powercfg.
23. https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/reg-export - Microsoft, official - syntax and return codes.
24. https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/reg-import - Microsoft, official, 2022-10-20 - syntax.
25. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/get-filehash?view=powershell-5.1 - Microsoft, official - SHA256 default.
26. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/convertto-json?view=powershell-5.1 - Microsoft, official - Depth 2 default.
27. https://woshub.com/system-restore-points-windows/ - Windows OS Hub, community, 2024-03-14 - WARNING text, vssadmin, GPO.
28. https://www.rootusers.com/import-and-export-windows-firewall-settings-in-windows-server-2016/ - rootusers, community, 2017-05-22 - import overwrites.
29. https://level.io/library/scripts/script-windows-create-restore-point - Level, community, undated - typical script pattern and its flaws.
30. https://learn.microsoft.com/en-us/answers/a/173404 - MS Q&A, community, 2020-11-24 - no direct on/off check.
31. https://windowslatest.com/2025/06/21/windows-11-24h2-system-restore-points-now-expire-after-60-days-microsoft-confirms - Windows Latest, community, 2025-06-21 - KB5060842 60 days.
32. https://newreleases.io/project/github/microsoft/winget-cli/release/v1.29.380 - newreleases, community, 2026 - 1.29 export changes, v1.30.310 latest.
33. https://www.ntcompatible.com/story/windows-package-manager-129240-release-candidate-adds-source-priority-and-smarter-export-controls/ - NTCompatible, community, 2026-05-30 - export override capture.
