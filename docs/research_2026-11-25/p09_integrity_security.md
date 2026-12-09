# P9 Integrity and security audits (#8 #9 #11 #13 #14; S03 steps 7-11)

Research date: 2026-11-25. Target: Windows PowerShell 5.1, run elevated, report-only, on Win10 22H2 and Win11 24H2/25H2 x64.

Labels:
- [D-official]: Microsoft, MITRE, or the project owner.
- [D-community]: forums, vendors, blogs.
- "snippet": the claim comes only from a search-result excerpt and the page itself was not opened.

## P9.1 Integrity: DISM, SFC and CBS.log

### Takeaway
- `/CheckHealth` only reads whether the image is already flagged as corrupt. It is quick.
- `/ScanHealth` actually scans the component store and "will take several minutes".
- `sfc /verifyonly` scans without repairing.
- Parse results from the `[SR]` lines in `%windir%\Logs\CBS\CBS.log`.
- Neither tool's exit codes are documented.

### Cited Findings
- **DISM options** [D-official] [DISM servicing options (updated 2024-09-10)](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/dism-operating-system-package-servicing-command-line-options):
  - CheckHealth "Checks whether the image has been flagged as corrupted by a failed process and whether the corruption can be repaired."
  - ScanHealth "Scans the image for component store corruption. This operation will take several minutes."
  - RestoreHealth is the repair option.
  - `/LimitAccess` stops DISM from contacting Windows Update.
  - Win11 24H2 introduced checkpoint cumulative updates.
- CheckHealth reports one of three states: healthy, repairable, or non-repairable. [D-official] [Repair a Windows Image (updated 2021-12-15)](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/repair-a-windows-image)
- **sfc switches** [D-official] [sfc (updated 2026-02-16)](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/sfc):
  - `/verifyonly` "Scans the integrity of all protected system files, without performing repairs".
  - `/verifyfile=` does the same for a single file.
  - It requires the Administrators group.
  - The page lists no exit codes.
- **SFC entries in CBS.log** [D-official] [KB928228 (ms.date 2026-02-12)](https://learn.microsoft.com/en-us/troubleshoot/windows-client/installing-updates-features-roles/analyze-sfc-program-log-file-entries):
  - SFC writes `[SR]` entries to `%windir%\Logs\CBS\CBS.log`. The Windows Modules Installer service writes to the same file.
  - Line format is `<date> <time>, Info CSI <seq> [SR] ...`, and SFC verifies in groups of 100.
  - A clean run logs `Verifying 100 (0x00000064) components`, `Beginning Verify and Repair transaction`, then `Verify complete`.
  - A problem logs `Repairing corrupted file ... from store`. The KB says that in verify mode "no actual repair operation occurs".
  - Other problem messages are `Cannot repair member file ...` and `Repaired file ... by copying from backup`.
- **SFC console output** is UTF-16. When PowerShell captures it, null characters appear between the letters. Two workarounds:
  - Remove them with `-replace "`0"`. This only partly works, because non-ASCII text stays garbled.
  - Set the console output encoding to Unicode while capturing.

  [D-community, snippet] [Stack Overflow mirror](https://kiwix.lema.org/stackoverflow.com_en_all_2023-11/questions/74031970/trim-powershell-output-after-a-specific-line). A Microsoft Q&A user reads the redirected file with `Get-Content -Encoding Unicode` [D-community] [MS Q&A 2023-01-24](https://learn.microsoft.com/en-us/answers/questions/4286213/script-issue-with-sfc).
- **Win11 24H2 SFC false positive**: SFC flagged WebView2 files with hash mismatches on every run. Microsoft acknowledged it and fixed it in 26100.2152 / KB5044384 (October 2024 optional update, then November 12, 2024). [D-community] [Windows Latest 2024-10-11](https://www.windowslatest.com/2024/10/11/microsoft-admits-windows-11-24h2-issue-with-file-checker-fix-in-november/amp/)

### Inferences
- Run order: CheckHealth, then ScanHealth, then `sfc /verifyonly`. Log the duration of each.
- Before SFC starts, record the byte length of CBS.log. Afterwards, parse only the bytes appended after that offset. Open the file with `FileShare.ReadWrite` because TrustedInstaller may have it open.
- These lines count as corruption: `Repairing corrupted file`, `Cannot repair member file`, `Repaired file`, or any line containing `corrupt`. Despite its wording, "Repairing" in verify mode does not mean a repair happened.
- On 24H2 builds older than 26100.2152, label WebView2-only findings as a known false positive.
- Use the CBS.log content as the verdict. Treat `$LASTEXITCODE` as information only.

### Gaps
- Exit codes are undocumented. Test: record `$LASTEXITCODE` on a clean VM and on a VM with a corrupted file.
- The `dism.log` path (`%windir%\Logs\DISM\dism.log`) is unverified. Test: check that its LastWriteTime changes after a run.
- CBS.log rollover (CbsPersist) during a run is unverified. Test: if the file size shrinks, read the newest CbsPersist file.

## P9.2 Signature audit

### Takeaway
- `Get-AuthenticodeSignature` in PS 5.1 does use catalog signatures, and it exposes `SignatureType` and `IsOSBinary`.
- So `NotSigned` on a catalog-covered OS file is unexpected, but it is still possible. Keep sigcheck as the cross-check.
- The current sigcheck page lists Windows 11 only, which is a risk on Win10.
- The licence allows any number of copies on your own devices.

### Cited Findings
- **Cmdlet behaviour** [D-official] [Get-AuthenticodeSignature 5.1](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.security/get-authenticodesignature?view=powershell-5.1):
  - "If the file is both embedded signed and Windows catalog signed, the Windows catalog signature is used."
  - Unsigned files return blank fields.
  - The doc's Example 4 uses `-AsByteStream`, which only exists in PS 6 and later. In 5.1 use `-Encoding Byte`.
- **The 5.1 `Signature` class** has these properties: `IsOSBinary` ("signed as part of an operating system release"), `SignatureType`, `SignerCertificate`, `Status`, `StatusMessage`, `TimeStamperCertificate`, `Path`. [D-official] [Signature class (powershellsdk-1.1.0 = 5.1 reference assemblies)](https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.signature?view=powershellsdk-1.1.0)
- **Status values** [D-official] [SignatureStatus](https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.signaturestatus?view=powershellsdk-1.1.0):
  - Valid = 0, meaning only that the signature is syntactically valid. It does not imply trust.
  - UnknownError = 1, meaning the signature is invalid.
  - NotSigned = 2.
  - HashMismatch = 3, meaning the file's hash does not match the signed hash.
  - NotTrusted = 4.
  - NotSupportedFileFormat = 5.
  - Incompatible = 6.
- Tools that inspect only the file itself miss catalog signatures. [D-community, snippet] [VirusTotal docs](https://docs.virustotal.com/docs/why-does-my-signed-file-appear-as-not-signed-on-virustotal)
- **sigcheck** (page published 2026-10-15) [D-official] [Sigcheck](https://learn.microsoft.com/en-us/sysinternals/downloads/sigcheck):
  - Switches:

    | Switch | Effect |
    |---|---|
    | `-accepteula` | Accept the EULA silently |
    | `-nobanner` | Hide the startup banner |
    | `-c`, `-ct` | CSV output, comma or tab separated |
    | `-e` | Executable images only, whatever the extension |
    | `-h` | Show file hashes |
    | `-i` | Show catalog name and signing chain |
    | `-f` | Look for the signature in a named catalog file |
    | `-s` | Recurse into subfolders |
    | `-r` | Skip the revocation check |
    | `-u` | Show only unsigned files (or only VirusTotal unknowns/detections when VirusTotal is on) |
    | `-v[rs]` | Query VirusTotal; `s` uploads unknown files |
    | `-vt` | Accept the VirusTotal terms |

  - Microsoft's example is `sigcheck -u -e c:\windows\system32`.
  - "Runs on: Client: Windows 11 and higher".
- **Sysinternals licence** (updated 2023-05-24) [D-official] [Sysinternals license](https://learn.microsoft.com/en-us/sysinternals/license-terms):
  - "You may install and use any number of copies of the software on your devices."
  - You may not publish it for others to copy, rent, lease or lend it, transfer it to a third party, or use it for commercial hosting.
  - The tools collect no data.

### Inferences
- The cmdlet alone can fill the "catalog vs embedded" column, using `SignatureType`, `IsOSBinary` and the signer subject.
- Run sigcheck only on files that come back NotSigned, UnknownError or HashMismatch: `sigcheck -accepteula -nobanner -ct -i -h -e <file>`. Never use `-v`; with `s` it uploads files to VirusTotal.
- Possible causes of a false NotSigned are CryptSvc being stopped or a damaged catroot2. These are hypotheses only.
- Carrying sigcheck on your personal stick for use on your own machines is allowed. Do not publish a repo or stick image that bundles sigcheck.exe.

### Gaps
- It is not confirmed that the October 2026 sigcheck build runs on Win10 22H2. Test on a Win10 VM. If it fails, pin an older build for Win10.
- The `SignatureType` enum names are unverified. Test: `[enum]::GetNames([System.Management.Automation.SignatureType])`.
- It is unverified whether `-accepteula` writes `HKCU\Software\Sysinternals\Sigcheck`. Test: diff that key before and after a run.

## P9.3 Winbindex spike (SETTLED)

### Takeaway
- The per-file data URL for x64 is `https://winbindex.m417z.com/data/by_filename_compressed/<filename>.json.gz`.
- Each file is gzip-compressed JSON keyed by lowercase hex SHA256. Each value is `{fileInfo, windowsVersions}`.
- Look files up by SHA256 only.
- Ignore Winbindex's `signingStatus`: catalog-signed OS files show as "Unsigned".

### Cited Findings
- The database is in the `gh-pages` branch, served by GitHub Pages and updated by Python scripts in `data/`. Binaries themselves are on msdl.microsoft.com. The licence is GPL-3.0. The README gives no API or rate-limit guidance. [D-official, project owner] [m417z/winbindex](https://github.com/m417z/winbindex)
- **How the site builds the URL** [D-official] [winbindex.js](https://raw.githubusercontent.com/m417z/winbindex/main/winbindex.js):
  - `baseDataUrl = 'data'`. For arm64 and insider it is `'https://m417z.com/winbindex-data-' + architecture`.
  - The file list is `filenames.json`.
  - Per-file data is `baseDataUrl + '/by_filename_compressed' + '/' + name + '.json.gz'`. Insider builds add a two-hex-digit shard folder in between: `djb2Hash(name) & 0xFF`.
  - The page decodes it with `JSON.parse(pako.ungzip(buf, {to:'string'}))`.
  - Download links take the form `https://msdl.microsoft.com/download/symbols/<name>/<TIMESTAMP 8 hex><virtualSize hex>/<name>`.
- **Live check, 2026-11-25** [D-official, primary data] (fetched and decoded `notepad.exe.json.gz`):
  - The response was `application/gzip`, 79.1 KB, and held 147 entries.
  - Every key is a 64-character lowercase SHA256.
  - `fileInfo` holds: description, machineType (332 = x86, 34404 = x64), md5, sha1, sha256, signingStatus ("Signed" or "Unsigned"), an optional signatureType ("Catalog file" or "Overlay"), size, timestamp, version, virtualSize.
  - 6 entries are partial: they have only sha256, size, machineType, timestamp, virtualSize and lastSection*.
  - Signing status: 127 entries say "Unsigned", 10 say "Signed", and 10 have none.
  - Version keys are 1507 through 22H2 for Windows 10, and 11-21H2 through 11-26H1 for Windows 11.
  - Inner keys come in two kinds:
    - `BASE` entries hold sourcePaths and windowsVersionInfo (isoSha256, releaseDate).
    - `KBnnnnnnn` entries hold updateInfo (heading, releaseDate, releaseVersion, updateUrl) and assemblies (assemblyIdentity and attributes[name, destinationPath]).
- **Original method** (blog, 2020-07-12) [D-official, author] [Introducing Winbindex](https://m417z.com/Introducing-Winbindex-the-Windows-Binaries-Index/):
  - Hashes come from the SHA256 `DigestValue` in each update manifest.
  - At launch it covered Win10 x64 only, about 355 of 502 updates.
  - Files that exist only in the base release were not indexed then.
  - The author warns: "never trust the version of a file you download from the Microsoft Symbol Server".
  - The current data corrects this: `BASE` (ISO) entries now exist.

### Inferences
- Lookup steps:
  1. Hash the file: `(Get-FileHash -Algorithm SHA256 $f).Hash.ToLower()`.
  2. Download the data file with `Invoke-WebRequest -UseBasicParsing -OutFile` and decompress it with `System.IO.Compression.GZipStream`.
  3. Read the result:
     - **match**: the hash is a key. Also check that machineType matches the folder (System32 = 34404, SysWOW64 = 332).
     - **no match**: the data file exists but the hash is not in it.
     - **not indexed**: the request returns HTTP 404.
- Cache each data file on the stick per filename, and only query flagged files.
- The GPL covers the site's code. Fetching the data for personal use does not trigger GPL obligations.
- The "grain of salt" text should say:
  - Coverage is limited to update packages and base ISO images. Third-party, driver and Store files show as "not indexed".
  - A "no match" can be legitimate: a very new CU, a partial index entry, 24H2 checkpoint CUs, or language variants.

### Gaps
- No rate-limit policy or author guidance on programmatic use was found.
- Filename case is unverified: the site uses lowercase names. Test whether `Notepad.exe.json.gz` returns 404.
- The data's licence is not stated separately from the code's GPL.
- No community discussion of using Winbindex for integrity checking was found.

## P9.4 Persistence audit

### Takeaway
- The plan's list holds up. Add these locations: RunOnceEx, Policies\Explorer\Run, the `load` value, BootExecute, SilentProcessExit, Winlogon Notify, HKCU Winlogon, and the Wow6432Node variants.
- Enumerate WMI subscriptions through the `root\subscription` classes.
- Read browser extensions from Chrome/Edge `Secure Preferences` for every profile, and from Firefox `extensions.json`.

### Cited Findings
- **T1547.001, Run keys and Startup folder** (v2.1, modified 2026-11-04) [D-official] [T1547.001](https://attack.mitre.org/techniques/T1547/001/):
  - HKCU and HKLM `...\CurrentVersion\Run` and `RunOnce`.
  - HKLM `RunOnceEx`, which can load a DLL through `Depend`.
  - `RunServices` and `RunServicesOnce`.
  - `Policies\Explorer\Run`.
  - `User Shell Folders` and `Shell Folders`, which can redirect the Startup folder.
  - Startup folders: `%APPDATA%\...\Startup` and `C:\ProgramData\...\StartUp`.
  - `BootExecute`, whose default is "autocheck autochk *".
  - The `load` value under HKCU `...\Windows NT\CurrentVersion\Windows`.
- **T1547.004, Winlogon helper** (v1.3) [D-official] [T1547.004](https://attack.mitre.org/techniques/T1547/004/): `Winlogon\{Shell, Userinit, Notify}` under HKLM (including Wow6432Node) and under HKCU.
- **T1546.012, IFEO** (v1.2, 2026-05-12) [D-official] [T1546.012](https://attack.mitre.org/techniques/T1546/012/): `Debugger` values under `Image File Execution Options\<exe>` (including Wow6432Node), plus the `SilentProcessExit` key.
- **T1546.010, AppInit DLLs** [D-official] [T1546.010](https://attack.mitre.org/techniques/T1546/010/):
  - `AppInit_DLLs` under `HKLM\...\Windows NT\CurrentVersion\Windows`, plus the Wow6432Node copy.
  - `LoadAppInit_DLLs`.
  - The feature is disabled on Windows 8 and later when Secure Boot is on.
- **T1546.003, WMI event subscription** (v1.5, 2025-10-24) [D-official] [T1546.003](https://attack.mitre.org/techniques/T1546/003/):
  - A subscription is a filter, a consumer and a binding.
  - Subscriptions can be installed with `mofcomp.exe`.
  - They run via WmiPrvSE.exe, possibly as SYSTEM.
- `__FilterToConsumerBinding` has `Filter` and `Consumer` references and a `CreatorSID` (uint8[]). [D-official] [MS docs](https://learn.microsoft.com/en-us/windows/win32/wmisdk/--filtertoconsumerbinding)
- Elastic's rule flags ActiveScriptEventConsumer and CommandLineEventConsumer creation, and warns that legitimate admin and security tools also use WMI. [D-community, snippet] [Elastic](https://www.elastic.co/guide/en/security/current/persistence-via-wmi-event-subscription.html)
- **Autoruns** (published 2026-06-17) [D-official] [Autoruns](https://learn.microsoft.com/en-us/sysinternals/downloads/autoruns):
  - `autorunsc -a` category letters:

    | Letter | Category | Letter | Category |
    |---|---|---|---|
    | b | Boot execute | m | WMI entries |
    | d | AppInit DLLs | n | Winsock and network providers |
    | e | Explorer add-ons | o | Codecs |
    | g | Sidebar gadgets | p | Print monitor DLLs |
    | h | Image hijacks | r | LSA security providers |
    | i | Internet Explorer add-ons | s | Services and non-disabled drivers |
    | k | Known DLLs | t | Scheduled tasks |
    | l | Logon startups (default) | w | Winlogon entries |

  - Output and filtering switches: `-c`, `-ct`, `-x`, `-h`, `-m`, `-s`, `-t`, `-u`, `-z`, and a user name or `*`.
  - It serves as a reference list of locations.
- **Browser extension files** [D-community] [Citrix uberAgent doc (2026-11-10)](https://docs.citrix.com/us/en/uberagent/archive/7-2-1/practice-guides/building-a-browser-extension-inventory-report-chro.html):
  - Chrome lives in `%LocalAppData%\Google\Chrome\User Data` and Edge in `%LocalAppData%\Microsoft\Edge\User Data`. The profile list is in `Local State` → `profile.info_cache`.
  - In each profile, read `Secure Preferences` (and `Preferences`) → `extensions.settings.<id>`. Useful fields: from_webstore, install_time, path, location (1 = profile folder, 5 = install folder), state (1 = enabled), was_installed_by_default, version.
  - Firefox lives in `%AppData%\Mozilla\Firefox\Profiles\*\extensions.json` → `addons[]`. Useful fields: sourceURI, updateDate, location, active, version.

### Inferences
- WMI enumeration in PS 5.1:
  - `Get-CimInstance -Namespace root/subscription -ClassName __EventFilter`, `__EventConsumer` (this returns the subclasses) and `__FilterToConsumerBinding`.
  - Report `CommandLineTemplate`/`ExecutablePath` and `ScriptText`/`ScriptFileName`.
  - Convert `CreatorSID` with `SecurityIdentifier($bytes,0)`.
  - Allow-list the default entries seen on a clean VM, such as the "SCM Event Log" consumer. That default is unverified.
- Scheduled tasks: read `Get-ScheduledTask` `Actions` (Execute/Arguments, or ClassId for COM handlers) and `Principal` (UserId/RunLevel).
- An elevated session sees the admin's HKCU. To cover other users, enumerate `HKEY_USERS\<SID>` for loaded hives. Do not `reg load` unloaded hives in report-only mode; report "profile not loaded" instead.
- Heuristics for `persistence-heuristics.json` (standard DFIR patterns; no single source):
  - `-enc` / `-EncodedCommand` / `FromBase64String`
  - Hidden window
  - `IEX` or `DownloadString`
  - `mshta` with http, javascript: or vbscript:
  - `rundll32` or `regsvr32 /i:` with a URL or a user-writable path
  - `wscript` or `cscript` from `%TEMP%` or `%APPDATA%`
  - `certutil -urlcache`
  - `bitsadmin /transfer`
  - `\Users\Public\`

### Gaps
- The MITRE pages for T1053.005, T1543.003 and T1176 were not read.
- No Mozilla schema for `extensions.json` was found.
- The default WMI subscriptions on a clean Windows install were not verified.

## P9.5 Tamper audit

### Takeaway
- Defender exclusions need an elevated session. If `HideExclusionsFromLocalAdmins` is set, fall back to reading the registry.
- The default hosts file contains only comments.
- `netsh winhttp show proxy` is deprecated in favour of `show advproxy`.
- WinINET proxy settings are per user.
- `Get-LocalGroupMember -SID S-1-5-32-544` works, but it throws when the group has orphaned or Entra ID members, so it needs an ADSI fallback.

### Cited Findings
- **Defender exclusions in the registry** [D-community] [Huntress (2026-09-30)](https://www.huntress.com/blog/you-can-run-but-you-cant-hide-defender-exclusions):
  - Local exclusions are stored in `HKLM\SOFTWARE\Microsoft\Windows Defender\Exclusions`. Group Policy exclusions are in `HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\Exclusions`.
  - `HideExclusionsFromLocalAdmins` hides exclusions from PowerShell queries, even ones run as SYSTEM.
  - The registry stays readable by Administrators and SYSTEM.
- `HideExclusionsFromLocalUsers` defaults to True, so non-admin users see blank exclusion fields. [D-community] [MS Q&A 2024-05-22](https://learn.microsoft.com/en-us/answers/questions/4022028/why-is-hideexclusionsfromlocalusers-true) Since platform 4.18.2008.4, exclusions are visible to administrators only. [D-community, snippet] [Tech Community](https://techcommunity.microsoft.com/t5/microsoft-defender-atp/feature-request-block-readaccess-to-windows-defender-exclusions/m-p/1663586)
- **Default hosts file** (Win10/11): only `#` lines, including `# localhost name resolution is handled within DNS itself.` and the commented-out `127.0.0.1` and `::1` localhost lines. [D-official] [KB972034](https://support.microsoft.com/en-us/help/972034)
- **netsh winhttp** (updated 2025-04-15) [D-official] [netsh winhttp](https://learn.microsoft.com/en-us/windows/win32/winhttp/netsh-exe-commands):
  - "`show proxy` is deprecated. Use show advproxy", and the same applies to `set proxy`.
  - `advproxy` returns JSON with Proxy, ProxyBypass, AutoconfigUrl and AutoDetect, scoped to user or machine.
- **WinINET vs WinHTTP** [D-official, archived 2013] [IEInternals](https://learn.microsoft.com/en-us/archive/blogs/ieinternals/understanding-web-proxy-configuration):
  - WinINET proxy settings are per user. The policy `HKLM\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\Internet Settings\ProxySettingsPerUser` = 0 makes them machine-wide.
  - Precedence order: WPAD, then the PAC URL, then a fixed proxy.
  - netsh WinHTTP sets only fixed proxies.
  - WinHTTP never uses `file://` PAC files.
- WinINET values live under `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`: `ProxyEnable`, `ProxyServer`, `ProxyOverride`. [D-official, snippet] [WinInet](https://learn.microsoft.com/en-us/windows/desktop/WinInet/enabling-internet-functionality)
- **Get-LocalGroupMember 5.1** (updated 2025-07-24) [D-official] [Get-LocalGroupMember](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.localaccounts/get-localgroupmember?view=powershell-5.1):
  - It has a `-SID` parameter set.
  - `PrincipalSource` can be Local, Active Directory, Microsoft Entra group or Microsoft Account.
  - The module is not available in 32-bit PowerShell on 64-bit Windows.
- **The orphaned-SID bug**:
  - "Failed to compare two elements in the array" with Entra ID members in Administrators. [D-community] [powershell.org 2023-07-31](https://forums.powershell.org/t/remove-azuread-user-from-localgroup-administrators/22688)
  - Error 1332 with orphaned SIDs. [D-community, snippet] [r/PowerShell 2025-02-18](https://axebps-redlib.hf.space/r/PowerShell/comments/1isn20h/removing_orphanedbad_accounts_from_a_local)
  - A fallback via `[ADSI]"WinNT://localhost/<group>,group"` → `.Members()` → `InvokeMember('Adspath')`. In its output, the domain `WinNT:` marks an orphaned member, and no SID is returned. [D-community] [rileyz gist](https://gist.github.com/rileyz/40ec2e8ca9c15c85ce2de70bd1f5fdea)

### Inferences
- **Defender**: run `Get-MpPreference` elevated and collect ExclusionPath, ExclusionProcess, ExclusionExtension and ExclusionIpAddress. If they are empty and the Hide policy is set, read the `Exclusions\{Paths,Processes,Extensions,IpAddresses}` value names from both the local and the policy keys. If a value starts with "N/A", treat it as "not visible".
- **hosts**: report every trimmed, non-empty line that does not start with `#`.
- **WinHTTP**: try `show advproxy` first; if it is not available, use `show proxy`. The output is localized, so detect a proxy by finding a host:port pattern rather than matching text.
- **WinINET**: for each loaded `HKU\<SID>`, read `ProxyEnable`, `ProxyServer`, `ProxyOverride` and `AutoConfigURL`, plus the HKLM policy.
- **Administrators**:
  - Get the localized group name with `SecurityIdentifier('S-1-5-32-544').Translate([NTAccount])`.
  - Try the cmdlet first; on failure use ADSI and read `objectSid` to get each member's SID (unverified).
  - Use `net localgroup` as a last resort.
  - Flag orphaned SIDs, and mark `S-1-12-1-*` members as Entra ID.
- Check `[Environment]::Is64BitProcess` at startup, because the module is missing in 32-bit PowerShell.

### Gaps
- The exact string "N/A: Must be an administrator to view exclusions" was not found.
- It is not known whether `advproxy` exists on Win10 22H2.
- No official issue tracks the Get-LocalGroupMember bug.
- Win32_GroupUser was not tested as an alternative.

## P9.6 Report section "Security findings - no action taken"

### Takeaway
Every step is read-only, with three exceptions:
- sigcheck's `-accepteula` may write a registry value (unverified).
- `reg load` would be a change, so it is avoided.
- The Winbindex cache writes to the stick only.

### Cited Findings
- `sfc /verifyonly` makes no repairs. [D-official] [sfc](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/sfc)
- CheckHealth and ScanHealth only scan; RestoreHealth is the repair. [D-official] [DISM](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/dism-operating-system-package-servicing-command-line-options)
- sigcheck `-vs` uploads files. [D-official] [Sigcheck](https://learn.microsoft.com/en-us/sysinternals/downloads/sigcheck)

### Inferences
- Report columns: Category, Location, Item, Evidence (signature, hash, Winbindex result, heuristic), Source tool, Confidence, and the label "report only; may be a legitimate custom/work configuration".
- For A9.3, diff these before and after the run: the Defender, Internet Settings and Winlogon registry exports, the hosts file hash, the netsh output, and the WMI lists.

### Gaps
- None beyond those listed per task.

## Verdicts on [K]/[U] facts

| # | Plan statement | Verdict | Evidence / test |
|---|---|---|---|
| V1 | [U] Winbindex per-file data URL and format | **CONFIRMED / SETTLED** | `https://winbindex.m417z.com/data/by_filename_compressed/<name>.json.gz`, gzip JSON keyed by SHA256 [D-official] winbindex.js plus the live decode on 2026-11-25. |
| V2 | Winbindex GPL-3.0 | **CONFIRMED** (code). The data licence is STILL UNVERIFIED. | [repo](https://github.com/m417z/winbindex) |
| V3 | Winbindex = update-package hashes only | **CORRECTED**: it also has BASE (ISO) entries, Win11 up to 26H1, and arm64/insider datasets | live data; [blog](https://m417z.com/Introducing-Winbindex-the-Windows-Binaries-Index/) |
| V4 | No stated rate limit | **CONFIRMED (none found)** | Test: log any HTTP 429 or 403 responses. |
| V5 | NotSigned is not proof (catalog signatures missed) | **CORRECTED/nuanced**: the 5.1 cmdlet uses catalog signatures and exposes SignatureType/IsOSBinary. Keep sigcheck as a backstop. | [cmdlet](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.security/get-authenticodesignature?view=powershell-5.1), [class](https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.signature?view=powershellsdk-1.1.0). Test: check notepad.exe → Valid/Catalog; then stop CryptSvc and retest. |
| V6 | sigcheck runs on all targets | **STILL UNVERIFIED (risk)**: the page says Windows 11 and higher | [Sigcheck](https://learn.microsoft.com/en-us/sysinternals/downloads/sigcheck). Test it on Win10 22H2. |
| V7 | sigcheck may be carried on a personal stick | **CONFIRMED** for your own devices | [licence](https://learn.microsoft.com/en-us/sysinternals/license-terms) |
| V8 | `-accepteula` makes no change | **STILL UNVERIFIED** | Diff `HKCU\Software\Sysinternals` before and after. |
| V9 | SFC console output is UTF-16 with nulls [K] | **CONFIRMED [D-community]** | SO snippet and MS Q&A. Test: `sfc /? \| Out-String \| Format-Hex`. |
| V10 | Parse CBS.log `[SR]` lines | **CONFIRMED**, with the caveat that "Repairing" appears in verify mode | [KB928228](https://learn.microsoft.com/en-us/troubleshoot/windows-client/installing-updates-features-roles/analyze-sfc-program-log-file-entries) |
| V11 | ScanHealth takes many minutes | **CONFIRMED** ("several minutes") | [DISM](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/dism-operating-system-package-servicing-command-line-options) |
| V12 | DISM/SFC exit codes | **STILL UNVERIFIED** | Record `$LASTEXITCODE` on a clean VM and a corrupted VM. |
| V13 | Get-LocalGroupMember by SID S-1-5-32-544 | **CONFIRMED, but has a known bug → needs the ADSI fallback** | [doc](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.localaccounts/get-localgroupmember?view=powershell-5.1), [forum](https://forums.powershell.org/t/remove-azuread-user-from-localgroup-administrators/22688), [gist](https://gist.github.com/rileyz/40ec2e8ca9c15c85ce2de70bd1f5fdea). Test: create an admin user, delete it, then enumerate. |
| V14 | Defender exclusions hidden from non-admins | **PARTLY CONFIRMED**. The "N/A" string is STILL UNVERIFIED. | [Q&A](https://learn.microsoft.com/en-us/answers/questions/4022028/why-is-hideexclusionsfromlocalusers-true), [Huntress](https://www.huntress.com/blog/you-can-run-but-you-cant-hide-defender-exclusions). Test: add an exclusion on the VM, then run Get-MpPreference both elevated and non-elevated. |
| V15 | `netsh winhttp show proxy` | **CORRECTED**: deprecated, use `show advproxy`. advproxy on Win10 is unverified. | [netsh](https://learn.microsoft.com/en-us/windows/win32/winhttp/netsh-exe-commands) |
| V16 | WinINET proxy is per user | **CONFIRMED** | [IEInternals](https://learn.microsoft.com/en-us/archive/blogs/ieinternals/understanding-web-proxy-configuration) |
| V17 | Hosts file non-default lines | **CONFIRMED**: the default is comments only | [KB972034](https://support.microsoft.com/en-us/help/972034) |
| V18 | AppInit_DLLs is a persistence location | **CONFIRMED**, with the caveat that it is off when Secure Boot is on | [T1546.010](https://attack.mitre.org/techniques/T1546/010/) |
| V19 | Win11 24H2 SFC behaviour | **Known false positive, fixed by KB5044384** | [Windows Latest](https://www.windowslatest.com/2024/10/11/microsoft-admits-windows-11-24h2-issue-with-file-checker-fix-in-november/amp/) |

**Pitfalls**
- "Repairing" lines appear in verify mode.
- CBS.log is shared and locked, so open it with `FileShare.ReadWrite`.
- SFC console output is UTF-16.
- The 24H2 WebView2 false positive (fixed by KB5044384).
- `-AsByteStream` only exists in PS 7.
- A `Valid` signature does not mean the signer is trusted.
- The sigcheck page lists Windows 11 and higher only.
- sigcheck `-vs` uploads files.
- Winbindex `signingStatus` is misleading, and some entries are partial.
- Get-LocalGroupMember breaks on orphaned or Entra ID SIDs, and its module is missing in 32-bit PowerShell.
- `HideExclusionsFromLocalAdmins` can hide exclusions even when elevated.
- netsh output is localized.
- An elevated session sees only the admin's HKCU.

## Sources
1. https://github.com/m417z/winbindex, m417z, official (project), read 2026-11-25: gh-pages database, GPL-3.0.
2. https://raw.githubusercontent.com/m417z/winbindex/main/winbindex.js, m417z, official: data URL construction and fields.
3. https://winbindex.m417z.com/data/by_filename_compressed/notepad.exe.json.gz, m417z, primary data, 2026-11-25: live format.
4. https://m417z.com/Introducing-Winbindex-the-Windows-Binaries-Index/, m417z, official (author), 2020-07-12: method and limits.
5. https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/dism-operating-system-package-servicing-command-line-options, Microsoft, official, 2024-09-10: CheckHealth and ScanHealth.
6. https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/repair-a-windows-image, Microsoft, official, 2021-12-15: DISM health states.
7. https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/sfc, Microsoft, official, 2026-02-16: sfc switches.
8. https://learn.microsoft.com/en-us/troubleshoot/windows-client/installing-updates-features-roles/analyze-sfc-program-log-file-entries, Microsoft, official, 2026-02-12: `[SR]` CBS.log parsing.
9. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.security/get-authenticodesignature?view=powershell-5.1, Microsoft, official, 2026-06-15: catalog signature behaviour.
10. https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.signature?view=powershellsdk-1.1.0, Microsoft, official: IsOSBinary and SignatureType in 5.1.
11. https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.signaturestatus?view=powershellsdk-1.1.0, Microsoft, official: status meanings.
12. https://learn.microsoft.com/en-us/sysinternals/downloads/sigcheck, Microsoft, official, 2026-10-15: switches and "Win11+".
13. https://learn.microsoft.com/en-us/sysinternals/license-terms, Microsoft, official, 2023-05-24: licence.
14. https://learn.microsoft.com/en-us/sysinternals/downloads/autoruns, Microsoft, official, 2026-06-17: autostart categories.
15. https://attack.mitre.org/techniques/T1547/001/, MITRE, official, 2026-11-04: Run keys.
16. https://attack.mitre.org/techniques/T1547/004/, MITRE, official, 2026-11-04: Winlogon.
17. https://attack.mitre.org/techniques/T1546/012/, MITRE, official, 2026-05-12: IFEO.
18. https://attack.mitre.org/techniques/T1546/010/, MITRE, official, 2026-11-04: AppInit.
19. https://attack.mitre.org/techniques/T1546/003/, MITRE, official, 2025-10-24: WMI subscriptions.
20. https://learn.microsoft.com/en-us/windows/win32/wmisdk/--filtertoconsumerbinding, Microsoft, official: binding class.
21. https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.localaccounts/get-localgroupmember?view=powershell-5.1, Microsoft, official, 2025-07-24: `-SID` parameter and 32-bit note.
22. https://learn.microsoft.com/en-us/windows/win32/winhttp/netsh-exe-commands, Microsoft, official, 2025-04-15: `show proxy` deprecated.
23. https://learn.microsoft.com/en-us/archive/blogs/ieinternals/understanding-web-proxy-configuration, Microsoft archive, official, 2013: WinINET vs WinHTTP.
24. https://support.microsoft.com/en-us/help/972034, Microsoft, official: default hosts file.
25. https://www.windowslatest.com/2024/10/11/microsoft-admits-windows-11-24h2-issue-with-file-checker-fix-in-november/amp/, Windows Latest, community, 2024-10-11: 24H2 SFC bug.
26. https://learn.microsoft.com/en-us/answers/questions/4286213/script-issue-with-sfc, MS Q&A, community, 2023-01-24: capturing SFC output as Unicode.
27. https://forums.powershell.org/t/remove-azuread-user-from-localgroup-administrators/22688, PowerShell.org, community, 2023-07-31: Get-LocalGroupMember error.
28. https://gist.github.com/rileyz/40ec2e8ca9c15c85ce2de70bd1f5fdea, GitHub gist, community, 2020/2023: ADSI fallback.
29. https://www.huntress.com/blog/you-can-run-but-you-cant-hide-defender-exclusions, Huntress, community, 2026-09-30: exclusion registry paths and the Hide policy.
30. https://learn.microsoft.com/en-us/answers/questions/4022028/why-is-hideexclusionsfromlocalusers-true, MS Q&A, community, 2024-05-22: HideExclusionsFromLocalUsers default.
31. https://docs.citrix.com/us/en/uberagent/archive/7-2-1/practice-guides/building-a-browser-extension-inventory-report-chro.html, Citrix, community (vendor), 2026-11-10: browser extension files.
32. Snippet-only sources (pages not opened):
    - https://kiwix.lema.org/stackoverflow.com_en_all_2023-11/questions/74031970/trim-powershell-output-after-a-specific-line (SFC UTF-16)
    - https://techcommunity.microsoft.com/t5/microsoft-defender-atp/feature-request-block-readaccess-to-windows-defender-exclusions/m-p/1663586 (exclusions admin-only since 4.18.2008.4)
    - https://docs.virustotal.com/docs/why-does-my-signed-file-appear-as-not-signed-on-virustotal (catalog signatures missed by file-only tools)
    - https://www.elastic.co/guide/en/security/current/persistence-via-wmi-event-subscription.html (WMI heuristic)
    - https://axebps-redlib.hf.space/r/PowerShell/comments/1isn20h/removing_orphanedbad_accounts_from_a_local (error 1332)
    - https://learn.microsoft.com/en-us/windows/desktop/WinInet/enabling-internet-functionality (WinINET registry values)
