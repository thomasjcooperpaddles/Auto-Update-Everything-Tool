# P15 OEM driver updates (DCU, Lenovo Thin Installer, HPIA, WU drivers)

Research date 2026-11-25. Web research only. The only local processing was text extraction from the HPIA user guide PDF that WebFetch had already saved; nothing on the machine was queried or changed. Labels: [D-official] means vendor documentation, [D-community] means a forum, GitHub or user post.

## P15.1 Router and P15.2 Dell Command | Update

### Takeaway
DCU 5.7.2 (Intel/AMD, released Sept 2026) is the current version. Dell positions it for "commercial client computers". The official CLI exit-code table contradicts the plan: **1 = reboot required, 2 = unknown application error, 5 = reboot pending, 3000 = Dell Client Management Service not running, 3004 = service self-updating.** `-updateType` has no `utility` value. Dell documents that reaching the latest versions "takes more than one update cycle", which explains exit 0 with updates still pending.

### Cited Findings
- Versions: DCU 5.7.2 for Intel/AMD (Sept 2026) and 5.7.1 for ARM (Aug 2026). The KB was last modified 01 Oct 2026. It describes DCU as "a standalone application for commercial client computers". It has two variants, Classic and UWP ("Universal Windows Application"), told apart by their Programs and Features names. 5.7.2 "requires the prior installation of a .NET Desktop Runtime 10.0 version 10.0.8 or later" [D-official]. [Dell KB 000177325](https://dell.com/support/kbdoc/en-bi/000177325/dell-command-update)
- The User's Guide TOC lists "What's new" pages up to 5.7.2. DCU supports Intel and ARM from 5.1 [D-official]. [DCU 5.x UG silent install](https://www.dell.com/support/manuals/en-ca/command-update/dcu_ug/silent-install?guid=guid-72c8f511-c7a5-4729-bf86-f92837841289&lang=en-us)
- Silent install, documented on the UWP install page, run from an admin prompt: `Dell-Command-Update-Application-for-Windows_xxxxx_WIN_y.y.y_A00.EXE /s`. Optional log: `/s /l=C:\log path\log.txt` [D-official]. Same URL as above.
- CLI syntax is `/<command> -option=value`. Commands: /help, /version, /configure, /customnotification, /scan, /applyUpdates, /driverInstall, /generateEncryptedPassword. Options given to /scan, /applyUpdates or /driverInstall apply to that run only; /configure options persist [D-official]. [DCU 5.x RG CLI commands](https://www.dell.com/support/manuals/en-ca/command-update/dcu_rg/dell-command-update-cli-commands?guid=guid-92619086-5f7c-4a05-bce2-0d560c15e8ed&lang=en-us)
  - `-report=<file.xml>` (/scan). Example: `dcu-cli.exe /scan -report=C:\Temp\UpdatesReport.xml`
  - `-updateType=` accepts **bios, firmware, driver, application, others**. There is no `utility` value.
  - `-updateSeverity=` accepts security, critical, recommended, optional.
  - `-updateDeviceCategory=` accepts audio, video, network, storage, input, chipset, others.
  - None of these filters apply to Dell docking-solution updates.
  - `-reboot=enable|disable` (/applyUpdates, /driverInstall); `-outputLog=<file.log>`; `-silent`; `-forceupdate=enable|disable` (overrides the pause during conference calls).
  - `-autoSuspendBitLocker=enable|disable` (/configure, /applyUpdates). When disabled, BIOS updates are skipped.
  - Others: `-catalogLocation`, `-allowXML`, `-maxretry` (1-3), `-scheduleManual`, `-lockSettings`, `-advancedDriverRestore`, `-downloadLocation`, `-defaultSourceLocation`.
  - **`-userConsent` does not appear on the 5.x CLI page.** The page also does not state the dcu-cli.exe install path.
- Dependencies: intradependent updates "may require multiple scans and updates". Reaching the latest versions "takes more than one update cycle", and these cycles are "initiated by the user". Staged BIOS example: A01 -> A03 -> A05. Firmware that needs a minimum BIOS version means BIOS is updated first [D-official]. [DCU UG Dependency installation](https://www.dell.com/support/manuals/en-ca/command-update/dcu_ug/dependency-installation?guid=guid-d720e65d-b687-46b4-81db-d1b30e42d6ff&lang=en-us)
- Unsupported systems:
  - Exit code 7 means "system model is not supported by the catalog", and 3 means "not Dell" (exit-code table below).
  - Dell KB: "System is not supported by the available catalog(s)" can also be a false message when a custom catalog is used. The fix is `dcu-cli /configure -allowXML=enable` [D-official]. [Dell KB 000223721](https://www.dell.com/support/kbdoc/en-us/000223721/dell-command-update-command-line-driver-scan-error)
- Consumer Dell: support for Dell Update and Alienware Update ended Dec 31, 2024, and Dell recommends SupportAssist. Dell Update targeted Inspiron, Vostro and XPS [D-official]. [Dell KB 000149088](https://www.dell.com/support/kbdoc/en-us/000149088/dell-update)
- Community, G15 5520 (May 2025): the model's support page listed Dell Update 5.5.0 but not DCU 5.x. A community member said this, not Dell staff. The installer errors were about OS build 14393 and fatal error 1603 [D-community]. [Dell Community thread](https://www.dell.com/community/en/conversations/supportassist-for-pcs/unable-to-install-or-run-any-dell-applications-application-is-not-supported-error/682b61abbe6ebc581ca934b7)
- Community, G15 5510: DCU for Windows Universal 5.x was "not recommended" for the model [D-community]. [Dell Community](https://www.dell.com/community/en/conversations/productivity-software/support-assist-and-dcu-cant-find-updates-the-website-shows-them-but-i-cant-get-them-done/66f892090e63da0054967e43)
- Community reports on exit codes [D-community], from older DCU versions (taken from search snippets):
  - A /scan found 25 updates, then /applyUpdates returned 500.
  - A failed catalog (CatalogIndexPC.cab) download produced 500 rather than a download error.
  - Exit 2 appeared when DCU ran as SYSTEM or during OOBE. The workaround is setting the OOBEInProgress registry value to 0.
  - DCU 3.1 ignored `-updateType` and still tried BIOS plus a reboot.
  - Sources: [Dell Community dcu-cli not applying](https://www.dell.com/community/en/conversations/omci-openmanage-client-instrumentation/dell-command-dcu-cli-not-applying/647f9309f4ccf8a8de5020f0); [DCU 3.1 UpdateType bug](https://www.dell.com/community/en/conversations/productivity-software/dell-command-update-31-updatetype-bug/647f84f4f4ccf8a8de3d9a8f)

### DCU 5.x CLI exit codes (official table, paraphrased)
Source: [DCU 5.x RG, CLI error codes](https://www.dell.com/support/manuals/en-us/command-update/dcu_rg/command-line-interface-error-codes?guid=guid-fbb96b06-4603-423a-baec-cbf5963d8948&lang=en-us) [D-official]

| Code | Meaning |
|---|---|
| 0 | Success |
| 1 | Reboot required to finish the operation |
| 2 | Unknown application error |
| 3 | System manufacturer is not Dell |
| 4 | CLI not run with administrator rights |
| 5 | Reboot pending from a previous operation |
| 6 | Another UI/CLI instance is running |
| 7 | System model not supported by the catalog |
| 8 | No update filters specified |
| 100-113 | Input validation: 100 no parameters, 101 no command, 102 invalid command, 103 duplicate commands, 104 bad command syntax, 105 bad option syntax, 106 invalid options, 107 invalid option value, 108 missing mandatory option, 109 mutually exclusive options, 110 multiple commands, 111 duplicate options, 112 invalid catalog path, 113 value too long |
| 500 | /scan: no updates found for the system or filters |
| 501 | /scan: error determining available updates |
| 502 | /scan: scan cancelled |
| 503 | /scan: download failed |
| 1000 | /applyUpdates: error retrieving the result |
| 1001 | /applyUpdates: cancelled |
| 1002 | /applyUpdates: download failed |
| 1505 / 1506 | /configure: settings export / import error |
| 2000-2007 | /driverInstall (Advanced Driver Restore): 2000 result error, 2001 failed, 2002 more than one CAB, 2003 invalid CAB path, 2004 cancelled, 2005 download failed, 2006 ADR disabled, 2007 not supported (FIPS) |
| 2500-2502 | Encrypted password generation, key, or method errors |
| 3000 | Dell Client Management Service not running |
| 3001 | Service not installed |
| 3002 | Service disabled |
| 3003 | Service busy |
| 3004 | Service performing a self-update |
| 3005 | Service installing pending updates |

Codes 9-15 do not exist in the 5.x table.

### Inferences
- The 8 updates still pending on the Precision after exit 0 fit Dell's documented multi-cycle behaviour (intradependent ordering, "more than one update cycle"). Filtering is another likely cause: a BIOS update is skipped when `-autoSuspendBitLocker=disable` is set, and `-updateType=driver` excludes everything else.
- The tool should handle the loop as follows:
  1. Treat 1 and 5 as "reboot then resume".
  2. After each apply, re-scan with `-report`. Loop until the scan returns 500 or the pending list stops shrinking.
  3. Treat 3000-3005 as "wait and retry".
  4. Treat 3 and 7 as "unsupported, fall back to WU drivers".
- To exclude BIOS/firmware, use `-updateType=driver` (optionally adding `application`). Do not pass `utility`; it is an invalid value and will likely return 107.
- The installer carried on the stick will also need .NET Desktop Runtime 10 (from 5.7.2 on).
- The G16 7630 is a consumer G-series model. DCU is likely to return 7, or to be refused at install. That is an inference, not tested.

### Gaps
- No official per-model DCU supported-platform list was found. The dl.dell.com PDFs returned HTTP 403.
- The dcu-cli.exe path is not stated in the 5.x pages I read. The usual path is `C:\Program Files\Dell\CommandUpdate\dcu-cli.exe`, but that is [K], not verified.
- The silent-install switch for the Classic edition is not shown separately.

## P15.3 Lenovo Thin Installer

### Takeaway
The plan's unknown is resolved. The official CLI and return codes are transcribed below. For drivers only, use `-packagetypes 2`. Thin Installer has no explicit return code for successful installs.

### Cited Findings
- Thin Installer needs admin rights and no installation. It runs from its own folder and can use USB media; it creates no registry keys or services [D-official]. [Lenovo SUS DG ch1](https://docs.lenovocdrt.com/guides/sus/su_dg/su_dg_ch1/)
- The official example is `ThinInstaller.exe /CM -search R -action INSTALL -includerebootpackages 3 -noreboot -noicon -repository <path> -exporttowmi` [D-official]. [Lenovo SUS DG ch5 Command Line Reference](https://docs.lenovocdrt.com/guides/sus/su_dg/su_dg_ch5/) ((c)2026, no revision date). Parameters:
  - `/CM`: required.
  - `-search C|R|A`: critical, recommended plus critical, or all.
  - `-action DOWNLOAD|LIST|INSTALL|SCAN|INSTALLDEFERRED`.
  - `-includerebootpackages`: 0 no reboot (the default), 1 package forces a reboot, 3 requires a reboot (Thin Installer initiates it), 4 forced shutdown, 5 delayed forced reboot (firmware).
  - `-packagetypes`: **1 application, 2 driver, 3 BIOS, 4 firmware** (0 reserved). It intersects with the reboot filter.
  - `-noreboot`: affects type 3 only.
  - Other options: `-noicon`, `-nocancel`, `-nocontinueafterreboot`, `-debug`, `-showprogress`, `-scheduler`, `-repository`, `-exporttowmi`, `-log <path>`, `-ignorexmlsignature` (1.04.02.0017+).
- System Update (tvsu.exe) takes the same /CM syntax, plus `-nolicense` and `-rebootprompt` [D-official]. Same URL as above.
- Lenovo.Client.Update (LCU) is Lenovo's own PowerShell module. Compared with LSUClient it adds signature verification. Example: `Get-LnvUpdatesRepo -PackageTypes '1,2' -RebootTypes '0,3'` [D-official]. [Lenovo LCU vs LSU](https://docs.lenovocdrt.com/guides/lcu/comparison/)
- LSUClient (jantari): version 1.8.2, `PowerShellVersion = '5.0'`, so it works on PS 5.1 [D-community]. [LSUClient.psd1](https://raw.githubusercontent.com/jantari/LSUClient/master/LSUClient.psd1)
  - Supports Windows 10/11 only.
  - The README says it covers business and consumer lines, IdeaPad included. It recommends filtering on `$_.Installer.Unattended`.
  - Downloads go to `$env:TEMP\LSUPackages` and are never cleaned up. It needs download.lenovo.com.
  - Source: [LSUClient GitHub](https://github.com/jantari/LSUClient)

### Thin Installer return codes (official)

| Action | Code | Meaning |
|---|---|---|
| INSTALL | 3010 | Reboot required (type 3 installed with -noreboot) |
| SCAN | 10000 | No applicable updates |
| SCAN | 10001 | Applicable updates found |
| DOWNLOAD | 20000 | All downloaded |
| DOWNLOAD | 20001 | Some failed |
| DOWNLOAD | 20002 | None downloaded |
| DOWNLOAD | 20003 | Nothing applicable |

Older System Update 3.14 guides say any error returns 1 and otherwise 0 (mirror sites; search snippet only).

### Inferences
- Suggested driver-only command: `ThinInstaller.exe /CM -search A -action INSTALL -packagetypes 2 -includerebootpackages 0,3 -noreboot -noicon -log <path>`. This excludes types 1, 4 and 5, which avoids forced reboots and firmware. A run with `-action SCAN` before and after gives pending counts.
- None of the owner's machines is a Lenovo, so this path is low priority.

### Gaps
- The supported product lines are not named in the CDRT docs ("Lenovo PC products"). Whether IdeaPad/Legion are served by Thin Installer's default repository is STILL UNVERIFIED.
- The current Thin Installer version is not stated. A search result mentioned 1.04.02.00024 (unverified).

## P15.4 HP Image Assistant

### Takeaway
The forum syntax matches the official guide. The return codes below are transcribed from the HPIA User Guide, Ninth Edition (July 2025). The current HPIA version is 5.3.7 (09/08/2026). **4096 = platform not supported.**

### Cited Findings
- HPIA 5.3.7 was released 09/08/2026 (sp174326) and supports Windows 10/11. 5.3.0 added Windows 11 24H2. 4104 was added in 5.1.11. A 5.2.0 /BIOSPwdFile bug was fixed in 5.2.1 [D-official]. [HPIA release notes](https://ftp.ext.hp.com/pub/caps-softpaq/cmit/HPIA.html)
- User Guide, Ninth Edition, July 2025 [D-official]. [HPIA User Guide PDF](https://ftp.ext.hp.com/pub/caps-softpaq/cmit/whitepapers/HPIAUserGuide.pdf)
  - Text was extracted from the CID-encoded PDF. A font-map collision rendered some glyphs wrongly (6 as "B", 7 as "C"); I corrected them by reading the numeric sequences.
  - HPIA targets "HP business computers" and requires .NET Framework 4.8.
  - `/Category:` accepts **All, BIOS, Drivers, Software, Firmware, Accessories**. All is the default and excludes Accessories.
  - The guide also documents /Debug, /LogFolder, /ReportFolder, /Selection (All is the default), /Action, /Silent, /SoftpaqDownloadFolder, /IgnoreGenericOsError, /BIOSPwdFile and /BIOSPwdEnv.
- Community [D-community]:
  - An HPIA 5.3.1 user reported it "always returns 257" when they expected 3010.
  - A forum answer recommends checking the analysis JSON/XML for RebootRequired instead of the exit code.
  - Sources: [HP Community 257](https://h30434.www3.hp.com/t5/Desktop-Software-and-How-To-Questions/HP-Image-Assistant-5-3-1-Always-returns-257-even-when/m-p/9330286); [HP Community incorrect return code](https://h30434.www3.hp.com/t5/Desktop-Software-and-How-To-Questions/HPImageAssist-returning-incorrect-return-code/td-p/9190501)

### HPIA command-line return codes (User Guide Table 7-1)

| Code | Meaning |
|---|---|
| 0 | No error |
| 1-5 | /VerifySoftPaq: verification not found / exception / invalid company / authenticode failed / chain failed |
| 6 | Configuration file corrupted |
| 256 | Analysis returned no recommendations |
| 257 | No recommendations selected for the analysis |
| 3010 | Installs succeeded, at least one needs a reboot |
| 3011 | SoftPaq not auto-installable, skipped |
| 3020 | One or more SoftPaq installs failed |
| 4096 | Platform not supported |
| 4097 | Parameters invalid |
| 4098 | No internet connection |
| 4099 | Invalid SoftPaq number in the SPList file |
| 4100 | My Products List empty |
| 4101 | Parameter no longer supported |
| 4102 | TLS 1.2+ required |
| 4103 | Request to remote server incomplete |
| 4104 | No supported OS for the platform, so a generic reference file was used (/IgnoreGenericOsError returns 3010/3020 instead) |
| 8192 | Operation failed |
| 8193 | Image capture failed |
| 8194 | Output folder not created |
| 8195 | Download folder not created |
| 8196 | Supported-platforms list download failed |
| 8197 | KB download failed |
| 8198 | Extract folder not created |
| 8199 | SoftPaq download failed |
| 8200 | SoftPaq extraction failed |
| 12288 / 12289 | Target file failed to open / invalid |
| 16384 / 16385 | Reference file failed to open / invalid |
| 16386 | Reference file not supported on Windows 10 |
| 16387 | Reference file does not match the system ID or OS |
| 16388 | Error processing the reference file |
| 16389 | Reference file not found |
| 20480 | OS migration not possible (architecture) |
| 32768 | Internal "keep running" code |
| 512-517 | HPUP.exe Software Wrapper / VerifySoftPaq errors (Table 7-2) |

### Inferences
- Suggested command: `HPImageAssistant.exe /Operation:Analyze /Action:Install /Category:Drivers /Selection:All /Silent /ReportFolder:<p> /SoftpaqDownloadFolder:<p>`. Add /Noninteractive and /IgnoreGenericOsError.
- Code 256 means nothing to do. 4096 means fall back to WU drivers. Re-analyze after the install.
- No HP machine is in the fleet.

### Gaps
- The supported-platform list is served online only. I found no doc text stating that consumer Pavilion/OMEN/Envy are explicitly refused. The guide only says "HP business computers".
- HP CMSL was not researched (out of budget).

## P15.5-P15.7 Windows Update drivers, BSOD linkage, rollback

### Takeaway
No sources were read in this session for WUA driver/firmware classification, the ExcludeWUDriversInQualityUpdate policy, driver ranking, or pnputil rollback. Everything in this section is [K] and must be verified.

### Cited Findings
- None. Out of budget.

### Inferences
- [K] WUA `Type='Driver'` updates expose `DriverClass`. Firmware and UEFI capsule updates normally show DriverClass "Firmware".
- [K] To be safe, the tool should exclude by DriverClass and also by title matching "BIOS|Firmware|UEFI".
- [K] Device Manager rollback has no CLI.
- [K] Driver ranking follows signature, then hardware-ID match, then date/version. That means `pnputil /add-driver <inf> /install` of an older package may not win. The reliable path is to run `pnputil /delete-driver oemNN.inf /uninstall /force` on the new package, then `pnputil /scan-devices`.

### Gaps
- All P15.5/P15.7 facts are STILL UNVERIFIED. They need learn.microsoft.com sources (pnputil command syntax, "How Windows ranks drivers", the WUA IUpdate2/IWindowsDriverUpdate DriverClass property, the ExcludeWUDriversInQualityUpdate policy CSP) in a follow-up pass.

## Verdicts on [K]/[U] facts

| Plan fact | Verdict | Evidence / exact test |
|---|---|---|
| [U] DCU support for consumer Dell (G16) | STILL UNVERIFIED (likely unsupported) | DCU is "for commercial client computers" [D-official KB 000177325]. G15 support pages list Dell Update, not DCU [D-community]. Test: on the G16 run the silent install, then `dcu-cli /scan -report=...`. Exit 7 or 3, or an install refusal, means unsupported, so route to WU drivers. |
| DCU silent install `/s` | CONFIRMED | `/s`, optional `/l=<log>` [D-official UG silent install]. .NET Desktop Runtime 10.0.8+ is needed for 5.7.2. |
| DCU `/scan -report`, `/applyUpdates -updateType=driver -reboot=disable -outputLog` | CONFIRMED | [D-official RG CLI commands]. Note: there is no `utility` value and no `-userConsent` in 5.x docs. |
| DCU exit codes 0, 2 reboot, 500 no updates, 3000 DCU self-updating | CORRECTED | 0 success; **1 = reboot required**; **2 = unknown application error**; 5 = reboot pending; 500 = no updates (CONFIRMED); **3000 = service not running**; **3004 = self-update** [D-official RG error codes] |
| ALWAYS re-scan after apply | CONFIRMED (supported by docs) | "more than one update cycle" [D-official UG dependency installation] |
| [U] Lenovo Thin Installer CLI | CONFIRMED / resolved | Full syntax and codes above [D-official CDRT ch5]. `-packagetypes 2` gives drivers only. |
| Thin Installer portable | CONFIRMED | "does not require installation" [D-official ch1] |
| [D-forum] HPIA CLI | CONFIRMED against the user guide | Categories All/BIOS/Drivers/Software/Firmware/Accessories; return codes per the User Guide 9th ed. July 2025 [D-official] |
| HPIA 4096 unsupported platform | CONFIRMED | User Guide Table 7-1 |
| Exclude WU driver class Firmware [K] | STILL UNVERIFIED | Test: WUA search `IsInstalled=0 and Type='Driver'` on the Precision, then log DriverClass and Title for each update; confirm BIOS capsules show "Firmware". |
| pnputil rollback to the exported driver | STILL UNVERIFIED | Test on a non-critical device: export, update, then `pnputil /delete-driver <new oemNN.inf> /uninstall`, `pnputil /add-driver <exported inf> /install`, `pnputil /scan-devices`, and confirm the version in Win32_PnPSignedDriver. |

## Source list
1. https://www.dell.com/support/manuals/en-us/command-update/dcu_rg/command-line-interface-error-codes?guid=guid-fbb96b06-4603-423a-baec-cbf5963d8948&lang=en-us | Dell | official | (c)2026, 5.x RG | full DCU exit-code table
2. https://www.dell.com/support/manuals/en-ca/command-update/dcu_rg/dell-command-update-cli-commands?guid=guid-92619086-5f7c-4a05-bce2-0d560c15e8ed&lang=en-us | Dell | official | (c)2026 | CLI commands, options and values
3. https://www.dell.com/support/manuals/en-ca/command-update/dcu_ug/silent-install?guid=guid-72c8f511-c7a5-4729-bf86-f92837841289&lang=en-us | Dell | official | UG up to 5.7.2 | /s and /l= switches
4. https://www.dell.com/support/manuals/en-ca/command-update/dcu_ug/dependency-installation?guid=guid-d720e65d-b687-46b4-81db-d1b30e42d6ff&lang=en-us | Dell | official | 5.x | multi-cycle updates
5. https://dell.com/support/kbdoc/en-bi/000177325/dell-command-update | Dell | official | modified 01 Oct 2026 | DCU 5.7.2, commercial audience, .NET 10 requirement
6. https://www.dell.com/support/kbdoc/en-us/000149088/dell-update | Dell | official | | end of support for Dell Update/Alienware Update, SupportAssist recommended
7. https://www.dell.com/support/kbdoc/en-us/000223721/dell-command-update-command-line-driver-scan-error | Dell | official | | "not supported by catalog" message and the -allowXML fix
8. https://www.dell.com/community/en/conversations/supportassist-for-pcs/unable-to-install-or-run-any-dell-applications-application-is-not-supported-error/682b61abbe6ebc581ca934b7 | Dell Community | community | May 2025 | G15 lists Dell Update, not DCU
9. https://www.dell.com/community/en/conversations/omci-openmanage-client-instrumentation/dell-command-dcu-cli-not-applying/647f9309f4ccf8a8de5020f0 | Dell Community | community | older DCU | exit 500 and exit 2 reports (search snippet)
10. https://docs.lenovocdrt.com/guides/sus/su_dg/su_dg_ch5/ | Lenovo CDRT | official | (c)2026 | Thin Installer CLI and return codes
11. https://docs.lenovocdrt.com/guides/sus/su_dg/su_dg_ch1/ | Lenovo CDRT | official | | portable, no install
12. https://docs.lenovocdrt.com/guides/lcu/comparison/ | Lenovo CDRT | official | | LCU vs LSU
13. https://github.com/jantari/LSUClient and https://raw.githubusercontent.com/jantari/LSUClient/master/LSUClient.psd1 | jantari | community | v1.8.2 | PS 5.0+, consumer lines, limitations
14. https://ftp.ext.hp.com/pub/caps-softpaq/cmit/HPIA.html | HP | official | 5.3.7, 09/08/2026 | versions, 4104 and newer codes
15. https://ftp.ext.hp.com/pub/caps-softpaq/cmit/whitepapers/HPIAUserGuide.pdf | HP | official | 9th ed. July 2025 | categories, full return-code table
16. https://h30434.www3.hp.com/t5/Desktop-Software-and-How-To-Questions/HP-Image-Assistant-5-3-1-Always-returns-257-even-when/m-p/9330286 | HP Community | community | | 257 instead of 3010 pitfall

## P15.5 / P15.7 addendum (Windows Update drivers, rollback) - added 2026-11-25

### Takeaway
pnputil syntax, the "lowest rank wins, then newest date, then highest version" rule, and the ExcludeWUDriversInQualityUpdate policy are confirmed from Microsoft docs. Microsoft's docs say pnputil "will not force" a lower-ranked driver onto a device, so `/add-driver /install` of an older exported package normally will NOT roll back. No official source was found for how firmware is classified in WUA (DriverClass "Firmware").

### Cited Findings
- pnputil syntax [D-official] — [MS Learn PnPUtil syntax](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax) (ms.date 2024-01-08, updated 2025-11-12):
  - `PNPUTIL /add-driver <inf | *.inf> [/subdirs] [/install] [/reboot]` (Win10 1607+).
  - Note on /add-driver: "If the driver is not the highest ranked driver on the system, PnPUtil will not force it onto the device." To check rank, run `pnputil /enum-devices /instanceid <id> /drivers`.
  - `/delete-driver <oem#.inf> [/uninstall] [/force] [/reboot]` (1607+).
  - `/export-driver <oem#.inf | *> <dir>` (1607+).
  - `/scan-devices [/instanceid <id>] [/async]` (Win10 2004+).
  - `/enum-devices ... /problem [<code>] /drivers` (`/drivers` needs 2004+).
  - `/enum-drivers [/class <name>]` (`/class` needs Win11 21H2+, so it is not available on Win10 22H2).
- Driver ranking [D-official]:
  - Windows picks the package with the lowest rank value.
  - Signature affects rank: Windows-signed packages beat Authenticode-signed ones unless AllSigningEqual applies.
  - Equal rank: the most recent INF DriverVer date wins. Equal date: the highest version wins.
  - Sources: [How Windows ranks driver packages](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/how-windows-ranks-driver-packages); [Overview of the driver selection process](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/overview-of-the-driver-selection-process) (both from search snippets).
- ExcludeWUDriversInQualityUpdate [D-official] — [Policy CSP Update](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-update):
  - Applies to Win10 1607+. Values: 0 (default) allow drivers, 1 exclude drivers.
  - Group Policy setting "Do not include drivers with Windows Updates", under Windows Components > Windows Update > Manage updates offered from Windows Update.
  - Registry: `HKLM\Software\Policies\Microsoft\Windows\WindowsUpdate\ExcludeWUDriversInQualityUpdate`.
  - Pitfall: if this policy is set to 1 on a machine, it may suppress the WU-driver stage. I have not verified whether it also affects a WUA COM search; read it in S03 and report it.
- Dell KB [D-official]: Dell points Pro users to the same Group Policy setting to stop driver AND BIOS updates from WU. This implies BIOS/firmware arrive through WU as driver-class updates. [Dell KB 000194492](https://dell.com/support/kbdoc/en-us/000194492/how-to-stop-windows-updates-from-downloading-and-installing)
- Community [D-community]:
  - The tobor88 Update-Drivers.ps1 script searches with `IsInstalled=0 and Type='Driver'`. It declares a `-SkipFirmware` switch but never uses it, so it does not actually filter firmware. Don't copy it as an example. [GitHub tobor88](https://www.github.com/tobor88/PowerShell/blob/master/Update-Drivers.ps1)
  - PSWindowsUpdate filters on Software/Driver types, and an MS Tech Community thread notes there are only these two types. [MS Tech Community](https://techcommunity.microsoft.com/t5/windows-powershell/windows-update-category-ids-vs-types/m-p/3573800) (search snippet)

### Inferences
- Revert procedure for P15.7:
  1. Before the update, record the device's current oem#.inf (S04 export).
  2. After a regression, run `pnputil /delete-driver <new oem#.inf> /uninstall`. Add `/force` only if needed.
  3. Re-stage the exported package if it is gone: `pnputil /add-driver <exported>.inf /install`.
  4. Run `pnputil /scan-devices`.
  5. Verify the installed version in Win32_PnPSignedDriver.
  6. If a WU-supplied newer driver could come back, note in the report that WU may re-offer it.
- Firmware exclusion should use defense in depth on each IUpdate (IWindowsDriverUpdate): skip if DriverClass is "Firmware", OR the Title matches `BIOS|Firmware|UEFI|ME Firmware`, OR the hardware ID starts with `UEFI\`.

### Gaps
- The official WUA IWindowsDriverUpdate.DriverClass value for capsules was not read (the page wasn't fetched). Firmware being "Firmware" stays [K].
- No community thread about failed pnputil rollbacks was found within the brief budget.

### Verdicts (P15.5/P15.7)

| Fact | Verdict | Evidence / test |
|---|---|---|
| Exclude driver class Firmware [K] | STILL UNVERIFIED | No MS doc read. Dell KB implies BIOS comes through the WU driver channel. Test: WUA search `IsInstalled=0 and Type='Driver'` on the Precision 7560, then log DriverClass, Title and DriverHardwareID. |
| ExcludeWUDriversInQualityUpdate policy | CONFIRMED | Policy CSP Update [D-official] |
| pnputil `/add-driver <inf> /install` rolls back | CORRECTED | It will not install over a higher-ranked (newer-dated) driver [D-official]. You must delete the new package first (`/delete-driver /uninstall`), then `/scan-devices`. |
| Driver ranking by date/version | CONFIRMED | Rank first (signature/ID), then date, then version [D-official] |
| Device Manager rollback has no CLI | STILL UNVERIFIED | No source states it either way. pnputil has no rollback verb in its syntax page [D-official]. |

Additional sources:
17. https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax | Microsoft | official | updated 2025-11-12 | pnputil syntax, rank note
18. https://learn.microsoft.com/en-us/windows-hardware/drivers/install/how-windows-ranks-driver-packages | Microsoft | official | | ranking (snippet)
19. https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-update | Microsoft | official | | ExcludeWUDriversInQualityUpdate
20. https://dell.com/support/kbdoc/en-us/000194492/how-to-stop-windows-updates-from-downloading-and-installing | Dell | official | | WU delivers drivers and BIOS; GP setting
21. https://www.github.com/tobor88/PowerShell/blob/master/Update-Drivers.ps1 | tobor88 | community | | WUA Type='Driver' criteria; firmware switch not implemented
