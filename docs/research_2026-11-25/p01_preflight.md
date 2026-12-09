# P1 Preflight (S01): research notes, task by task (P1.1 to P1.11)

Scope read first: 02_ROADMAP.md P1 (P1.1-P1.11, A1.1-A1.4) and 01_SCOPE_CHART.md S01 table + 7.3. Research date 2026-11-25. Target: Windows PowerShell 5.1, elevated, Win10 22H2 (19045) / Win11 24H2-25H2 (26100/26200; dev box 26300), Home and Pro, x64.

Labels: [D-official] = Microsoft or vendor page read in full; [D-community] = community page read in full; [snippet] = seen only in a search-result summary, page not opened (treat as a lead, not proof).

---

## P1.4 BitLocker / Device Encryption check

### Takeaway
Microsoft documents `Win32_EncryptableVolume` with exact ConversionStatus (0-5) and ProtectionStatus (0-2) values, and its methods require administrator rights. The plan's rule (block when ConversionStatus != 0 FullyDecrypted) is the right key. ProtectionStatus must NOT decide, because Home Device Encryption commonly leaves a volume fully encrypted with protection OFF (clear key). No Microsoft page explicitly says the class works on Home, so that stays an on-machine test. The 7.3 Pro wording needs correcting.

### Cited Findings
- Namespace `Root\CIMV2\Security\MicrosoftVolumeEncryption`; "Only NTFS volumes can be encrypted"; no network drives. — [D-official] [Win32_EncryptableVolume](https://learn.microsoft.com/en-us/windows/win32/secprov/win32-encryptablevolume) (updated 2024-01-03)
- "To use the Win32_EncryptableVolume methods ... You must have administrator privileges", plus connection encryption. — [D-official] same page
- Properties (same page):
  - ConversionStatus: 0 FULLY DECRYPTED, 1 FULLY ENCRYPTED, 2 ENCRYPTION IN PROGRESS, 3 DECRYPTION IN PROGRESS, 4 ENCRYPTION PAUSED, 5 DECRYPTION PAUSED. It is "stored when class is instantiated", so use the GetConversionStatus method for real-time values.
  - ProtectionStatus: 0 OFF / 1 ON / 2 UNKNOWN (for example, locked).
  - VolumeType: 0 SYSTEM / 1 FIXED DISK / 2 REMOVABLE.
  - EncryptionMethod: 0 not encrypted, 5 HARDWARE ENCRYPTION, 6 XTS-AES 128 ("default setting for Windows 10"), 7 XTS-AES 256.
  - PersistentVolumeID is empty for a standard fully decrypted NTFS volume. — [D-official]
- GetConversionStatus:
  - Outputs: ConversionStatus, EncryptionPercentage, EncryptionFlags, WipingStatus, WipingPercentage. Input: PrecisionFactor 0-4.
  - "an encryption percentage of 0 or 100 does not necessarily indicate that the disk is fully decrypted or fully encrypted. Always use ConversionStatus."
  - Returns S_OK = 0, or 0x80310000 FVE_E_LOCKED_VOLUME.
  - Minimum client is listed as "Windows Vista Enterprise, Windows Vista Ultimate" (legacy, no Home mention). — [D-official] [GetConversionStatus](https://learn.microsoft.com/en-us/windows/win32/secprov/getconversionstatus-win32-encryptablevolume) (2018-05-31, upd 2021-01-07)
- GetProtectionStatus: 0 = "unencrypted, partially encrypted, or the volume's encryption key is available in the clear on the hard disk" (protectors disabled = suspended, or none added); 1 = fully encrypted and key not in the clear; 2 = cannot be determined (for example, locked). "if the disk is encrypted and ProtectionStatus returns zero ... keys are disabled." — [D-official] [GetProtectionStatus](https://learn.microsoft.com/en-us/windows/win32/secprov/getprotectionstatus-win32-encryptablevolume)
- Device encryption "is available on all Windows versions". The old prerequisites were Modern Standby/HSTI and no DMA ports. "Starting in Windows 11, version 24H2, the prerequisites of DMA and HSTI/Modern Standby are removed. As a result, more devices are eligible for automatic and manual device encryption." It encrypts the OS and fixed drives only, not USB. — [D-official] [BitLocker overview](https://learn.microsoft.com/en-us/windows/security/operating-system-security/data-protection/bitlocker/) (2026-11-03)
- After OOBE, device encryption is initialized "with a clear key that is the equivalent of standard BitLocker suspended state". The clear key is removed when a Microsoft-account admin signs in, or on an Entra/AD join with key backup. "If a device uses only local accounts, then it remains unprotected even though the data is encrypted." — [D-official] same
- "The Settings UI doesn't show device encryption enabled until encryption is complete."
  - Once turned off, device encryption "will no longer automatically enable itself in the future".
  - A device that later qualifies (for example, Secure Boot turned on) is encrypted automatically.
  - Encryption may be delayed while on battery.
  - `HKLM\SYSTEM\CurrentControlSet\Control\BitLocker\PreventDeviceEncryption` = 1 blocks auto encryption.
  - msinfo32 shows "Device Encryption Support: Meets prerequisites".
  - BitLocker enablement editions: Pro, Enterprise, Pro Education/SE, Education. — [D-official] same
- Consumer article: Device Encryption is available on Home; BitLocker on Pro/Enterprise/Education. Path: Settings > Privacy & security > Device encryption. msinfo32 reasons include "TPM is not usable", "WinRE is not configured" and "PCR7 binding is not supported". The article does NOT cover turning it off or decryption progress. — [D-official] [Device encryption in Windows](https://support.microsoft.com/en-us/windows/device-encryption-in-windows-cf7e2b6f-3e70-4882-9532-18633605b7df)
- Win11 turn-off steps. Home: "Device encryption settings" > Off > "Turn off". Pro: "Manage BitLocker" > "Turn off BitLocker" (unlock first if locked). — [D-official vendor] [ASUS FAQ 1047461](https://www.asus.com/support/faq/1047461/) (2026-03-20)
- "Used Space Only Encrypted" appears only in `manage-bde -status` text. Neither Get-BitLockerVolume nor the WMI methods expose it as an object. — [D-community] [MS Q&A 1368356](https://learn.microsoft.com/en-us/answers/questions/1368356/get-bitlocker-used-space-only-encrypted-value-from) (2023-09 to 2024-08)
- "Waiting for activation" means a drive encrypted with no protector armed (clear key). — [snippet] TechCommunity thread 4441883 (not opened)

### Inferences
- **Rule.** Block when ConversionStatus != 0 on any internal volume. This catches:
  - Home clear-key / "waiting for activation" (1 with Protection 0)
  - Suspended BitLocker (1/0)
  - Decrypting (3/5) and encrypting (2/4)
  - Used-space-only (still 1)
- **Locked volume.** Treat a locked volume (method returns 0x80310000, or Protection = 2) as encrypted.
- **Hardware encryption.** For EncryptionMethod 5 (eDrive), treat ConversionStatus 1 as block.
- **Volume coverage.** The class lists only BitLocker-capable volumes; FAT32 ESP and exFAT may be absent, which is not an error. Decide internal vs external by mapping DriveLetter/DeviceID to Get-Volume, then Get-Partition, then Get-Disk BusType. Do not rely on VolumeType alone; USB enclosures may report FIXED (inference).
- **PS 5.1 calls.** `Get-CimInstance -Namespace root/cimv2/Security/MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume`, then `Invoke-CimMethod -InputObject $v -MethodName GetConversionStatus`. Check `.ReturnValue -eq 0`. Non-elevated, expect access denied.
- **Win11 24H2+ effect.** Auto encryption is far more likely after clean installs on both Home and Pro, so the refusal will fire more often on Win11 than Win10.
- **Message text** (replace 7.3):
  - Home, or any device showing the page: Settings > Privacy & security > Device encryption > Off > Turn off. On Win10 it is likely Settings > Update & Security > Device encryption (unverified).
  - Pro: Control Panel > System and Security > BitLocker Drive Encryption ("Manage BitLocker") > Turn off BitLocker.
  - Decryption runs in the background and Settings shows no progress. The tool should show `EncryptionPercentage` falling as ConversionStatus moves 3 to 0.
- **No caching.** Re-check on every run; never cache the result in stick state. A machine can auto-encrypt later if its qualification changes.
- **manage-bde cross-check.** Parse volume letters only. "Fully Decrypted" and "Protection Off" are localized.

### Gaps
- Home support for the WMI class is not stated anywhere. Test elevated on G16 Home: `Get-CimInstance -Namespace root/cimv2/Security/MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume | % { Invoke-CimMethod -InputObject $_ -MethodName GetConversionStatus }`. Compare with `manage-bde -status`, then repeat on Pro .209/.153.
- BitLocker PS module on Home: no source found. Test with `Get-Command Get-BitLockerVolume`. Do not depend on it.
- manage-bde on Home ([D] in S01) was not confirmed by any page read. Test on G16.
- Win10 22H2 Device encryption Settings path: not found. Test on a Win10 machine.

---

## P1.5 Pending reboot detection

### Takeaway
The scope's 3 keys are the core but incomplete. Community-standard PendingReboot 0.9.0.6 checks CBS, WU, ComputerName rename, Netlogon domain join, PFRO and SCCM. Microsoft's HealthChecker adds CBS PackagesPending and UpdateExeVolatile. PFRO is confirmed noisy.

### Cited Findings
- PendingReboot (WMI StdRegProv, HKLM):
  1. `SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\` has subkey `RebootPending`.
  2. `SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\` has subkey `RebootRequired`.
  3. `SYSTEM\CurrentControlSet\Services\Netlogon` has `JoinDomain` or `AvoidSpnSet`.
  4. `SYSTEM\CurrentControlSet\Control\ComputerName\ActiveComputerName\ComputerName` != `...\ComputerName\ComputerName\ComputerName`.
  5. `SYSTEM\CurrentControlSet\Control\Session Manager\PendingFileRenameOperations` (skippable).
  6. SCCM `ROOT\ccm\ClientSDK CCM_ClientUtilities.DetermineIfRebootPending` (skippable).

  Result = OR of all. — [D-community] [pendingreboot.psm1 0.9.0.6](https://www.powershellgallery.com/packages/PendingReboot/0.9.0.6/Content/pendingreboot.psm1)
- PFRO "generates false-positives" (anti-virus uses it), hence the skip switch. — [D-community] [bcwilhite/PendingReboot](https://github.com/bcwilhite/PendingReboot)
- HealthChecker indicators: PendingFileRenameOperations, SccmReboot, SccmRebootPending, ComponentBasedServicingRebootPending, AutoUpdatePendingReboot, UpdateExeVolatile\Flags, and CBS\PackagesPending. "It may take some time after a reboot to have the keys automatically removed." — [D-official] [CSS-Exchange RebootPending](https://microsoft.github.io/CSS-Exchange/Diagnostics/HealthChecker/RebootPending/)
- `Auto Update\RebootRequired` is volatile. WUA creates it when an install returns 3010 (one DWORD per update ID) and it is deleted at reboot. It is NOT set when a patch is installed manually. `HKLM\SOFTWARE\Microsoft\Updates\UpdateExeVolatile` Flags 1 or 2 means pending (legacy update.exe). — [D-official archive] [hansr 2006](https://learn.microsoft.com/en-us/archive/blogs/hansr/how-to-detect-if-a-reboot-is-needed-after-installing-a-patch)
- Orphaned UpdateExeVolatile/PFRO values cause stale positives; Veeam's VSS agent writes PFRO. — [snippet] PDQ, Exchange Analyzer cc164360, Veeam forum

### Inferences
- **Blocking set:**
  - CBS RebootPending
  - CBS PackagesPending
  - WU RebootRequired (volatile, so reliable)
  - ComputerName mismatch
  - Netlogon JoinDomain/AvoidSpnSet
- **Informational only:** PFRO and UpdateExeVolatile.
- **Optional:** WUA COM `Microsoft.Update.SystemInfo.RebootRequired` (not researched).
- **Implementation.** Use local `Test-Path`/`Get-ItemProperty` on `HKLM:` in PS 5.1; no module needed.
- **Message.** Say "reboot, wait a few minutes, re-run", because CBS keys can linger after a reboot.

### Gaps
- No current Microsoft doc lists these keys for Win10/11. A1.4 VM test: install a CU without rebooting and record which keys appear on 19045 and 26100.
- `PostRebootReporting`: no source found. Do not use.

---

## P1.3 Laptop classification

### Takeaway
{8,9,10,11,12,14,18,21,30,31,32} is the legacy MDT/BDD IsLaptop list plus 30-32. By Microsoft/DMTF naming, 12 = Docking Station, 18 = Expansion Chassis and 21 = Peripheral Chassis are not portable PCs. Use {8,9,10,11,14,30,31,32}.

### Cited Findings
- ChassisTypes values:

  | Values | Type |
  |---|---|
  | 1, 2 | Other, Unknown |
  | 3-7 | Desktop / LowProfile / PizzaBox / MiniTower / Tower |
  | **8, 9, 10, 11** | **Portable, Laptop, Notebook, Hand Held** |
  | 12 | Docking Station |
  | **13** | **All in One** |
  | **14** | **Sub Notebook** |
  | 15, 16, 17 | Space-Saving, Lunch Box, Main System Chassis |
  | 18 | Expansion Chassis |
  | 19, 20 | SubChassis, Bus Expansion |
  | 21 | Peripheral Chassis |
  | 22, 23, 24 | Storage, Rack Mount, Sealed-Case PC |
  | **30, 31, 32** | **Tablet, Convertible, Detachable** |

  ChassisTypes is an array taken from the SMBIOS Type field. — [D-official] [Win32_SystemEnclosure](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-systemenclosure) (upd 2023-11-09)
- MDT IsLaptop = 8,9,10,11,12,14,18,21; MDT misses 30/31/32. — [snippet] [BDD 2007 blog](https://learn.microsoft.com/en-us/archive/blogs/benhunter/bdd-2007-tips-and-tricks-identifying-hardware-types)
- DSP0134 section 7.4.1: 34 Embedded PC, 35 Mini PC, 36 Stick PC. — [snippet] MS Q&A 2235768 citing DMTF
- UPS drivers let "the UPS [be treated] as a battery supply". — [D-official] [Win32_Battery](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-battery)
- `BatteryFlag` 128 = "No system battery". — [D-official] [SYSTEM_POWER_STATUS](https://learn.microsoft.com/en-us/windows/win32/api/winbase/ns-winbase-system_power_status)

### Inferences
- **Portable set:** {8,9,10,11,14,30,31,32}. Check every element of the array.
- **Desktop set:** {3,4,5,6,7,13,15,16,24,35,36}.
- **Battery fallback.** Count "battery present" only when the chassis is not in the desktop set, because a UPS can look like a battery. Log the raw values.

### Gaps
- The DMTF spec text was not read directly.
- UPS appearing as a Win32_Battery on Win10/11 client: untested. Check with a UPS on .209 if one is available.

---

## P1.6 Power check (on AC)

### Takeaway
BatteryStatus 2 is officially "access to AC" and 1 is "discharging". The other values are ambiguous about AC. GetSystemPowerStatus ACLineStatus (1 = online) is the authoritative flag, so use it as primary.

### Cited Findings
- BatteryStatus: 1 "The battery is discharging"; 2 "The system has access to AC so no battery is being discharged. However, the battery is not necessarily charging"; 3 Fully Charged; 4 Low; 5 Critical; 6 Charging; 7 Charging and High; 8 Charging and Low; 9 Charging and Critical; 10 Undefined (no battery, object should not exist); 11 Partially Charged. — [D-official] [Win32_Battery](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-battery)
- SYSTEM_POWER_STATUS:
  - ACLineStatus 0 Offline / 1 Online / 255 Unknown.
  - BatteryFlag 1 High, 2 Low, 4 Critical, 8 Charging, 128 none, 255 unknown.
  - SystemStatusFlag 1 = battery saver on (Win10+).
  - BatteryLifeTime -1 on AC. — [D-official] [SYSTEM_POWER_STATUS](https://learn.microsoft.com/en-us/windows/win32/api/winbase/ns-winbase-system_power_status) (upd 2024-02-22)

### Inferences
- **PS 5.1 access.** `Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.SystemInformation]::PowerStatus.PowerLineStatus` (Online/Offline/Unknown) wraps GetSystemPowerStatus. This is from .NET knowledge, not page-verified. Alternative: P/Invoke via Add-Type.
- **Rule.** Laptop AND not Online means refuse write stages. Unknown also refuses, with a reason.
- **Cross-check.** BatteryStatus {2,3,6-9} is consistent with AC. Log disagreements.

### Gaps
- `root\wmi BatteryStatus.PowerOnline` was not researched.

---

## P1.1 / P1.2 Identity and edition

### Takeaway
Classify by numeric `Win32_OperatingSystem.OperatingSystemSKU`, which uses the official GetProductInfo values. Keep `EditionID` as display text. Never use `Caption` (localizable) or `ProductName` (says Windows 10 on Win11) for logic. Treat build >= 22000 as Win11.

### Cited Findings
- SKU values, decimal (OperatingSystemSKU uses the same table):

  | SKU | Edition |
  |---|---|
  | 101 | Home (CORE) |
  | 98 | Home N |
  | 99 | Home China |
  | 100 | Home Single Language |
  | 48 | Pro |
  | 49 | Pro N |
  | 161 | Pro for Workstations |
  | 162 | Pro for Workstations N |
  | 164 | Pro Education |
  | 4 | Enterprise |
  | 27 | Enterprise N |
  | 125 | Enterprise LTSB/LTSC |
  | 121 | Education |
  | 122 | Education N |
  | 188 | IoT Enterprise |
  | 191 | IoT Enterprise LTSC |
  | 175 | Enterprise multi-session |

  Equality tests keep working on future releases. — [D-official] [GetProductInfo](https://learn.microsoft.com/en-us/windows/win32/api/sysinfoapi/nf-sysinfoapi-getproductinfo) (2026-10-27)
- Caption "can be localized" and may carry trailing spaces on older OSes. — [D-official] [Win32_OperatingSystem](https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-operatingsystem)
- ProductName reads "Windows 10" on Win11; detect Win11 by build >= 22000. — [D-community] [TechCommunity 2812649](https://techcommunity.microsoft.com/discussions/windows11/windows-11-registry-still-reports-windows-10-as-os-name/2812649/replies/2815051) (2021-2026)
- EditionID strings: Core, CoreN, CoreSingleLanguage, Professional, ProfessionalN, ProfessionalWorkstation, Education, EducationN. Pro reads `Professional` on both Win10 and Win11. — [snippet] community tables; no official list found
- NVMe `Get-PhysicalDisk.SerialNumber` = EUI/NGUID "by design". The label serial is in `AdapterSerialNumber`. Dell's article covers Server 2016-2022 and Azure HCI only. — [D-official vendor] [Dell KB 000218659](https://www.dell.com/support/kbdoc/en-in/000218659/windows-server-el-n&) (2026-05-19)

### Inferences
- **R4 mapping:**
  - Home = {98,99,100,101}
  - Pro = {48,49,161,162,164}
  - Enterprise = {4,27,125,175,188,191}
  - Education = {121,122}
  - Anything else = Other: log it and apply the strict privacy floor.
- **Version.** Read CurrentBuildNumber.UBR and DisplayVersion from HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion (general knowledge, not page-verified). Ignore ReleaseId.
- **Dev box.** 26300 is a non-GA (Insider) build. Treat it as Win11.
- **Disks.** Store SerialNumber, AdapterSerialNumber and UniqueId, each `.Trim()`-ed, and match on any of them. VM disks may share generic serials.

### Gaps
- No official EditionID list. Record EditionID, CompositionEditionID and OperatingSystemSKU on G16/.209/.153.
- Trailing-space and byte-swapped ATA serials were not documented in any page read. Test: compare Get-PhysicalDisk, Get-Disk and Win32_DiskDrive serials, bracketed `"[$_]"`.

---

## P1.7 Free space

### Takeaway
Microsoft: "feature updates require 6 GB – 11 GB or more of free space, while quality updates require 2 GB – 3 GB or more". Example totals reach 20 GB+. The 20 GB default is justified.

### Cited Findings
- Requirements vary with the update path, optional features/languages, drivers and CUs; examples run 4.5 GB+ to 20 GB+. External storage with 10 GB free can help. Applies to Win10 and Win11. — [D-official] [Free up space for Windows updates](https://support.microsoft.com/en-us/windows/free-up-drive-space-in-windows-429b12ba-f514-be0b-4924-ca6d16fa1d65)

### Inferences
- Read `Get-Volume -DriveLetter C`.SizeRemaining or Win32_LogicalDisk.FreeSpace.
- Resolve the stick drive from `$PSScriptRoot`.
- Log raw bytes, and format GB with InvariantCulture.

### Gaps
- None material.

---

## P1.8 Internet check

### Takeaway
Microsoft's probe is plain **HTTP** (`http://www.msftconnecttest.com/connecttest.txt`, body "Microsoft Connect Test"), followed by a DNS lookup of `dns.msftncsi.com`. The plan's "HTTPS GET" is not what Microsoft documents.

### Cited Findings
- Win10+ NCSI probe:
  1. DNS `www.msftconnecttest.com`.
  2. HTTP GET `/connecttest.txt`.
  3. Content must be "Microsoft Connect Test".
  4. DNS `dns.msftncsi.com`.

  Win8.1 used msftncsi.com/ncsi.txt ("Microsoft NCSI"). Captive portals send you to `/redirect`. Firewall must allow *.msftncsi.com and *.msftconnecttest.com on port 80. Probes can be disabled by EnableActiveProbing=0 or NoActiveProbe=1. — [D-official] [KB 4494446](https://learn.microsoft.com/en-us/troubleshoot/windows-client/networking/internet-explorer-edge-open-connect-corporate-public-network) (2026-02-12)
- NCSI sends "a DNS request and HTTP query to http://www.msftconnecttest.com/connecttest.txt"; before Win10 1607 it used msftncsi.com. — [D-official] [Manage connections §14](https://learn.microsoft.com/en-us/windows/privacy/manage-connections-from-windows-operating-system-components-to-microsoft-services) (2026-02-12)

### Inferences
- **Check:**
  - `[Net.Dns]::GetHostAddresses('www.msftconnecttest.com')`, timed.
  - `Invoke-WebRequest http://www.msftconnecttest.com/connecttest.txt -UseBasicParsing -TimeoutSec 10`, then `.Content.Trim() -eq 'Microsoft Connect Test'`. This catches captive portals.
  - Time both with a Stopwatch.
- **TLS.** If TLS reachability matters, add a separate HTTPS request to a host later stages actually use. In PS 5.1, set `[Net.ServicePointManager]::SecurityProtocol` to TLS 1.2 (general knowledge).

### Gaps
- An IPv6 host (ipv6.msftconnecttest.com) and the expected dns.msftncsi.com IPs (often cited as 131.107.255.255 / fd3e:4f5a:5b81::1) are not in any page read. Do not hard-code them.
- HTTPS validity on msftconnecttest.com: test with `Invoke-WebRequest https://www.msftconnecttest.com/connecttest.txt -UseBasicParsing`.

---

## P1.9 Tooling inventory

### Takeaway
winget ships in App Installer (`Microsoft.DesktopAppInstaller_8wekyb3d8bbwe`), registered per user. Its alias is `%LOCALAPPDATA%\Microsoft\WindowsApps\winget.exe`. Elevating as the same user keeps it. Elevating as a different admin account often gives "not recognized". Running winget.exe directly from Program Files\WindowsApps is a community workaround that Microsoft does not support.

### Cited Findings
- winget is "not recognized" in an elevated PowerShell while it works non-elevated; the post got no replies. — [D-community] [TechCommunity 3285076](https://techcommunity.microsoft.com/discussions/windows-management/winget-works-from-limited-user-but-not-from-administrative-user/3285076) (2022-04-13)
- Fix: `Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe`. The alias shim lives in %LOCALAPPDATA%\Microsoft\WindowsApps. — [snippet] MS Q&A 1305372, winget-cli issue 1793
- SYSTEM scripts `Resolve-Path` `C:\Program Files\WindowsApps\Microsoft.DesktopAppInstaller_*_x64__8wekyb3d8bbwe`. This is called unsupported and fragile; ACL changes are sometimes needed; exit -1073741515 (0xC0000135, DLL not found) is seen under SYSTEM. Microsoft.WinGet.Client is the supported route. — [snippet] JumpCloud, Splashtop, winget-cli issues 3049/4378

### Inferences
- **Resolution order:**
  1. `Get-Command winget.exe`
  2. `$env:LOCALAPPDATA\Microsoft\WindowsApps\winget.exe`
  3. `(Get-AppxPackage Microsoft.DesktopAppInstaller).InstallLocation\winget.exe` (current user; `-AllUsers` needs admin and returns other users)
  4. Otherwise skip and log.
- **Version.** Run `--version` with a timeout.
- **Preflight is read-only.** Do NOT register the package here; only recommend it.
- **Log identities.** Record the console user (Win32_ComputerSystem.UserName) and the elevated identity. A mismatch explains a missing alias.
- **Other checks.** WUA: `New-Object -ComObject Microsoft.Update.Session`. Hashes: `Get-FileHash -Algorithm SHA256`.

### Gaps
- Direct execution of InstallLocation\winget.exe as an elevated admin (not SYSTEM): untested. Test on G16.

---

## P1.10 Clock offset

### Takeaway
The syntax is confirmed by Microsoft. Stripchart sends from an ephemeral UDP source port to server UDP 123. The text output format and locale behaviour are undocumented. `error: 0x800705B4` (timeout) is the failure signature.

### Cited Findings
- `/stripchart /computer:<target> [/period:<refresh>] [/dataonly] [/samples:<count>] [/rdtsc]`.
  - Default period is 2 s. `/dataonly` shows "data only, without graphics".
  - `/rdtsc` prints CSV: RdtscStart, RdtscEnd, FileTime, RoundtripDelay, NtpOffset (seconds).
  - Stripchart uses "an ephemeral UDP source port"; NTP itself is UDP 123.
  - w32tm requires local Administrators.
  - Standalone defaults: NtpServer time.windows.com,0x1; MaxAllowedPhaseOffset 1 s; Max Pos/Neg PhaseCorrection 54,000 s. — [D-official] [Windows Time tools & settings](https://learn.microsoft.com/en-us/windows-server/networking/windows-time-service/windows-time-service-tools-and-settings) (2025-09-18)
- An `error: 0x800705B4` line appears when the target doesn't answer NTP (timeout). — [snippet] ServerFault 61135, ITRS FAQ

### Inferences
- **Expected output (general knowledge; verify).** "Tracking <host> [ip:123].", "Collecting 3 samples.", then a localized "The current time is ..." line, then lines like `HH:mm:ss, +00.0123456s` or `HH:mm:ss, error: 0x800705B4`.
- **Parsing.** Use `,\s*([+-]\d+[.,]\d+)s` and accept either decimal separator. Judge success by the parsed sample count, not the exit code. Prefer `/rdtsc` CSV.
- **Fallback.** If UDP 123 is blocked, compare the HTTP Date header from P1.8 against UtcNow (1-second resolution).

### Gaps
- Exact output, exit code and decimal separator on non-en-US locales. Test on G16, normal and with outbound UDP 123 blocked.

---

## P1.11 Result object

### Inferences
Carry these fields:
- **Per volume:** DeviceID, DriveLetter, VolumeType, ConversionStatus, EncryptionPercentage, ProtectionStatus, EncryptionMethod, ReturnValue, internal/external.
- **Pending reboot:** a flag for each signal, plus an informational PFRO flag.
- **Power:** ACLineStatus, BatteryFlag, BatteryStatus, battery saver.
- **Edition:** SKU, EditionID, DisplayVersion, Build.UBR.
- **Classification:** raw ChassisTypes array, battery presence.
- **winget:** path and how it was resolved, user identities.
- **Connectivity:** DNS ms, HTTP ms, content match.
- **Clock:** offset samples and the method used.

### Gaps
- None.

---

## Verdicts on [K]/[U] facts

| # | Plan fact | Verdict | Correct value / exact on-machine test | Evidence |
|---|---|---|---|---|
| 1 | Win32_EncryptableVolume conversion/protection status works on Home (P1.4, S01) | **STILL UNVERIFIED** (namespace, enums and admin requirement CONFIRMED) | Elevated on G16 Home: `Get-CimInstance -Namespace root/cimv2/Security/MicrosoftVolumeEncryption -ClassName Win32_EncryptableVolume \| % { Invoke-CimMethod -InputObject $_ -MethodName GetConversionStatus }`. Expect ReturnValue 0 and agreement with manage-bde. Repeat on Pro. | [D-official] srcs 1-3 |
| 2 | Block on "not Fully Decrypted" incl. suspended/decrypting (7.3) | **CONFIRMED** | ConversionStatus != 0. Also block on locked (0x80310000 / Protection 2). Never decide on ProtectionStatus. | srcs 2-4 |
| 3 | manage-bde -status works on Home (S01 [D]) | **STILL UNVERIFIED** | Run on G16 Home. Parse volume letters only. | none read |
| 4 | 7.3 Settings wording | **CORRECTED** | Home: Settings > Privacy & security > Device encryption > Off. Pro: Control Panel "Manage BitLocker" > Turn off BitLocker. Win10 path UNVERIFIED. Show progress from EncryptionPercentage. | srcs 4-6 |
| 5 | Pending reboot keys = CBS RebootPending, WU RebootRequired, PFRO (info) | **CORRECTED** (incomplete) | Add CBS PackagesPending, ComputerName mismatch, Netlogon JoinDomain/AvoidSpnSet. Keep PFRO and UpdateExeVolatile informational. Run the A1.4 VM test. | srcs 8-11 |
| 6 | Portable ChassisTypes {8,9,10,11,12,14,18,21,30,31,32} | **CORRECTED** | {8,9,10,11,14,30,31,32}. 12/18/21 are dock/expansion/peripheral; 13/35/36 are desktops. | src 12 |
| 7 | "OR battery present" | **CORRECTED** (qualify) | A UPS can appear as a battery. Use the battery only when the chassis is not a desktop type. | src 13 |
| 8 | On AC via Win32_Battery BatteryStatus (S01 [K]) | **CORRECTED** | 2 = AC and 1 = discharging (confirmed), but other values are ambiguous. Primary: GetSystemPowerStatus ACLineStatus == 1. | srcs 13-14 |
| 9 | HTTPS GET to the connectivity-test URL (P1.8) | **CORRECTED** | HTTP `http://www.msftconnecttest.com/connecttest.txt`, body "Microsoft Connect Test", plus DNS dns.msftncsi.com. HTTPS untested. | srcs 15-16 |
| 10 | `w32tm /stripchart /computer:time.windows.com /samples:3 /dataonly` [K] | **CONFIRMED** syntax; output **STILL UNVERIFIED** | Run on G16, also with UDP 123 blocked. Consider /rdtsc. | src 17 |
| 11 | C: >= 20 GB | **CONFIRMED** (conservative) | MS: 6-11 GB+ feature, 2-3 GB+ quality, examples up to 20 GB+. | src 18 |
| 12 | winget via Get-AppxPackage InstallLocation | **STILL UNVERIFIED** (unsupported workaround) | Prefer the LOCALAPPDATA alias. Test `& "<InstallLocation>\winget.exe" --version` elevated. | src 22 + snippets |
| 13 | Edition from EditionID | **CORRECTED** (prefer numeric) | OperatingSystemSKU (101/100 Home, 48 Pro, 161 ProWS, 4 Ent, 121 Edu, 188 IoT). Not Caption/ProductName. | srcs 19-21 |
| 14 | Internal disks by SERIAL | **CORRECTED** (qualify) | NVMe SerialNumber = EUI/NGUID. Also store AdapterSerialNumber and UniqueId, trimmed. | src 23 |

---

## Numbered source list

| # | URL | Publisher | Type | Date | Establishes |
|---|---|---|---|---|---|
| 1 | https://learn.microsoft.com/en-us/windows/win32/secprov/win32-encryptablevolume | Microsoft | official | upd 2024-01-03 | Namespace, admin, enums |
| 2 | https://learn.microsoft.com/en-us/windows/win32/secprov/getconversionstatus-win32-encryptablevolume | Microsoft | official | upd 2021-01-07 | ConversionStatus 0-5, % caveat, locked code |
| 3 | https://learn.microsoft.com/en-us/windows/win32/secprov/getprotectionstatus-win32-encryptablevolume | Microsoft | official | upd 2021-08-19 | ProtectionStatus, clear key |
| 4 | https://learn.microsoft.com/en-us/windows/security/operating-system-security/data-protection/bitlocker/ | Microsoft | official | 2026-11-03 | Device encryption clear key, 24H2 changes, Settings behaviour |
| 5 | https://support.microsoft.com/en-us/windows/device-encryption-in-windows-cf7e2b6f-3e70-4882-9532-18633605b7df | Microsoft | official | n/d | Home vs Pro, Settings path |
| 6 | https://www.asus.com/support/faq/1047461/ | ASUS | vendor | 2026-03-20 | Win11 turn-off steps |
| 7 | https://learn.microsoft.com/en-us/answers/questions/1368356/get-bitlocker-used-space-only-encrypted-value-from | MS Q&A | community | 2023-2024 | Used-space-only text only |
| 8 | https://github.com/bcwilhite/PendingReboot | GitHub | community | v0.9.0.6 | Checks, PFRO false positives |
| 9 | https://www.powershellgallery.com/packages/PendingReboot/0.9.0.6/Content/pendingreboot.psm1 | PSGallery | community | v0.9.0.6 | Exact keys and logic |
| 10 | https://microsoft.github.io/CSS-Exchange/Diagnostics/HealthChecker/RebootPending/ | Microsoft | official | n/d | Indicator list, keys linger |
| 11 | https://learn.microsoft.com/en-us/archive/blogs/hansr/how-to-detect-if-a-reboot-is-needed-after-installing-a-patch | Microsoft archive | official | 2006 | RebootRequired volatile, UpdateExeVolatile |
| 12 | https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-systemenclosure | Microsoft | official | upd 2023-11-09 | ChassisTypes enum |
| 13 | https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-battery | Microsoft | official | upd 2023-11-09 | BatteryStatus, UPS remark |
| 14 | https://learn.microsoft.com/en-us/windows/win32/api/winbase/ns-winbase-system_power_status | Microsoft | official | upd 2024-02-22 | ACLineStatus, BatteryFlag |
| 15 | https://learn.microsoft.com/en-us/troubleshoot/windows-client/networking/internet-explorer-edge-open-connect-corporate-public-network | Microsoft | official | 2026-02-12 | NCSI probe sequence |
| 16 | https://learn.microsoft.com/en-us/windows/privacy/manage-connections-from-windows-operating-system-components-to-microsoft-services | Microsoft | official | 2026-02-12 | NCSI HTTP URL; time settings |
| 17 | https://learn.microsoft.com/en-us/windows-server/networking/windows-time-service/windows-time-service-tools-and-settings | Microsoft | official | 2025-09-18 | stripchart syntax, ports |
| 18 | https://support.microsoft.com/en-us/windows/free-up-drive-space-in-windows-429b12ba-f514-be0b-4924-ca6d16fa1d65 | Microsoft | official | n/d | Update free-space needs |
| 19 | https://learn.microsoft.com/en-us/windows/win32/api/sysinfoapi/nf-sysinfoapi-getproductinfo | Microsoft | official | 2026-10-27 | SKU numbers |
| 20 | https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-operatingsystem | Microsoft | official | 2018 | Caption localizable |
| 21 | https://techcommunity.microsoft.com/discussions/windows11/windows-11-registry-still-reports-windows-10-as-os-name/2812649/replies/2815051 | TechCommunity | community | 2021-2026 | ProductName says Win10 |
| 22 | https://techcommunity.microsoft.com/discussions/windows-management/winget-works-from-limited-user-but-not-from-administrative-user/3285076 | TechCommunity | community | 2022-04-13 | winget missing when elevated |
| 23 | https://www.dell.com/support/kbdoc/en-in/000218659/windows-server-el-n& | Dell | vendor | 2026-05-19 | NVMe SerialNumber vs AdapterSerialNumber |

Snippet-only leads (not opened): BDD 2007 IsLaptop blog; MS Q&A 2235768 (chassis 35/36); PDQ; Exchange Analyzer cc164360; Veeam p=485853; MS Q&A 1305372; winget-cli issues 1793/3049/4378; Splashtop/JumpCloud; ServerFault 61135; TechCommunity 4441883; DMTF DSP0134 PDFs.
