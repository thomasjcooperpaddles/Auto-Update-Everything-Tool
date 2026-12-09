# P11 - Norton removal + Microsoft Defender update/scan (features #35 exception, #15; stages S05, S07)

Research date: 2026-11-25. Web research only. Nothing on this machine was queried or changed, and nothing was downloaded. Plan sections read: 02_ROADMAP.md P11; 01_SCOPE_CHART.md S03 steps 12-13, S05, S07, 7.2.
Labels: [D-official] = vendor documentation (Norton/Gen Digital or Microsoft). [D-community] = forum, gist or third-party database. "(snippet)" = seen only in a search-result summary, page not opened. Treat those as leads, not facts.
PowerShell: every cmdlet below is in the in-box Defender CDXML module or CIM, and works on Windows PowerShell 5.1. None of the examples cited is PS7-only.

---

## P11.1 - config\norton-signatures.json (DisplayName / Publisher / services / SecurityCenter2 names)

### Takeaway
Norton's own pages give only the user-facing names "Norton 360", "Norton Family" and "Norton Private Browser". The registry strings found are from community uninstall databases and are old, signed "Symantec Corporation". No source gave current Gen Digital-era Publisher strings, service names or the WSC displayName, so the JSON must be finished from the P11.2 VM spike, as the plan already says.

### Cited Findings
- Programs-and-Features names used by Norton's own uninstall steps: **"Norton 360"** [D-official, last modified 10/16/2026] — [Norton: Uninstall your Norton device security product on Windows](https://support.norton.com/sp/en/au/norton-download-install/current/solutions/v15972972); **"Norton Family"** [D-official, 05/15/2025] — [Norton: Uninstall Norton Family](https://support.norton.com/sp/en/us/home/current/solutions/kb20080416133836EN).
- The Norton 360 Remover "does not remove Norton Private Browser, which has its own removal instructions", so Private Browser needs its own signature and its own removal path [D-official] — [Norton v15972972](https://support.norton.com/sp/en/au/norton-download-install/current/solutions/v15972972).
- Legacy Norton 360 v6.0.0.117 (page dated 2015-07-12): DisplayName "Norton 360"; Publisher **"Symantec Corporation"**; UninstallString `C:\Program Files\NortonInstaller\{0C55C096-0F1D-4F28-AAA2-85EF591126E7}\N360\3EAA38BF\6.0.0.117\InstStub.exe /X /ARP`; install folder `C:\Program Files\Norton 360`; executables include ccsvchst.exe, navw32.exe, wscstub.exe and symerr.exe. No services were listed [D-community] — [Advanced Uninstaller: Norton 360 6.0.0.117](https://advanceduninstaller.com/Norton-360-292be81f3937ae097bf195ac78b6030e-application.htm).
- The same `NortonInstaller\{0C55C096-0F1D-4F28-AAA2-85EF591126E7}\...\InstStub.exe /X /ARP` pattern appears in other versions, including an **`NGC\562C4DD5\22.22.6.10\`** variant (NGC folder instead of N360) and a `N360\A5E82D02\5.0.2.1\` variant [D-community, snippet] — [Advanced Uninstaller search results, e.g.](https://advanceduninstaller.com/Norton-360-f93ed4b5d19728712a6fc0aca96f5bf3-application.htm).
- An older Symantec-era Norton 360 form: `"C:\Program Files\Common Files\Symantec Shared\SymSetup\{2D617065-1C52-4240-B5BC-C0AE12157777}_1_0_0_184\Temp{2D617065-...}.exe" /X`, publisher "Symantec Corp" [D-community, undated] — [BleepingComputer uninstall DB: Norton 360](https://www.bleepingcomputer.com/uninstall/3282/Norton-360/).
- The Norton brand is owned by Gen Digital Inc. Norton 360 replaced "Norton Security" in 2019, so older machines may still carry "Norton Security" names [D-community, snippet] — [Wikipedia: Norton (software)](https://www.wikipedia.org/wiki/Norton_(software)).
- A Norton community thread describes nllToolsSvc.exe as a Gen Digital background service used by Norton 360 and Norton Utilities [D-community, snippet] — [Norton Community: nllToolsSvc.exe](https://community.norton.com/t/nlltoolssvc-exe-hogging-my-ram/525787).

### Inferences
- The installer GUID folder `{0C55C096-0F1D-4F28-AAA2-85EF591126E7}` under `NortonInstaller` appears in every InstStub example found (v5.0, v6.0, v22.22). An UninstallString regex `\\NortonInstaller\\\{0C55C096-0F1D-4F28-AAA2-85EF591126E7\}\\` is therefore a strong secondary signature. Confirm it on the VM.
- Gen Digital also publishes Avast, AVG and Avira, and scope 7.2 excludes them. A Publisher match on "Gen Digital" alone would catch them. Require **DisplayName `^Norton`** AND Publisher in (`Gen Digital*`, `NortonLifeLock*`, `Symantec*`), or the InstStub GUID path.
- "Symantec" alone also matches Symantec Endpoint Protection (an enterprise product, now Broadcom). Add an explicit exclude such as `DisplayName -notmatch 'Endpoint Protection'`, since the scope says consumer Norton only.
- Suggested JSON fields: `displayNamePatterns` (`^Norton( |$)`, `^Norton 360`, `^Norton AntiVirus`, `^Norton Family`, `^Norton Utilities`, `^Norton (Secure )?VPN`, `^Norton Password Manager`, `^Norton Private Browser`, `^Norton AntiTrack`, `^Norton Driver Updater`, `^Norton Genie`, `^Norton Safe Web`, `^Norton Security`, `^Norton Internet Security`); `publisherPatterns`; `uninstallPathPatterns` (NortonInstaller GUID, `Symantec Shared\SymSetup`); `serviceNamePatterns` (filled from the VM); `wscDisplayNamePatterns` (`^Norton`). Only "Norton 360", "Norton Family" and "Norton Private Browser" are source-backed. The other product names are the planned product list, not verified registry strings.

### Gaps
- No source gave the current (2025-2026) Publisher string: "Gen Digital Inc." versus "NortonLifeLock Inc." versus something else. VM test: `Get-ItemProperty HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*, HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\* | ? DisplayName -like 'Norton*' | select DisplayName,Publisher,UninstallString,QuietUninstallString,DisplayVersion,SystemComponent`.
- No source listed Norton Windows service names. A search for "NortonSecurity" and "nsWscSvc" returned nothing reliable. VM test: `Get-CimInstance Win32_Service | ? { $_.PathName -match 'Norton|Gen Digital|NortonLifeLock' }` plus `Get-CimInstance Win32_SystemDriver` with the same filter.
- No source gave the SecurityCenter2 AntiVirusProduct `displayName` Norton registers. VM test: `Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct | select displayName,productState,pathToSignedProductExe,pathToSignedReportingExe`.
- Not verified per product: whether Norton AntiVirus Plus, Utilities Ultimate, VPN, Password Manager, Genie, AntiTrack and Driver Updater each write their own ARP entry or are hidden under the Norton 360 entry (SystemComponent=1).

---

## P11.2 - Spike: uninstall strings and silent options

### Takeaway
No source, official or community, documents a silent switch for the Norton 360 Remover or for `InstStub.exe /X /ARP`. The only scripted-removal question found, on the Norton community in 2011, got no answer and mentions a random verification code the removal tool asks for. Silent removal stays [U] until the VM test.

### Cited Findings
- Norton 360 Remover page (last modified 10/27/2026): the steps are download (norton.com/nortonremover), run "Norton_360_remover", click **Remove**, then **Uninstall**, then **Restart Now**. Command-line or silent options are **not mentioned** [D-official] — [Norton: Download and run the Norton 360 Remover / Remove and Reinstall tool](https://support.norton.com/sp/en/us/uhd/all/solutions/v60392881).
- Norton Community, 25 May 2011: a user asked whether the Norton Removal Tool has a silent command-line switch and complained about its "random generated verification code". The thread has no reply and no Norton employee statement [D-community] — [Norton Community: Norton Removal Tool Command Line Switches](https://community.norton.com/t/norton-removal-tool-command-line-switches/292983).
- The registered UninstallString seen in the community databases is `InstStub.exe /X /ARP`. No QuietUninstallString is listed on those pages [D-community] — [Advanced Uninstaller](https://advanceduninstaller.com/Norton-360-292be81f3937ae097bf195ac78b6030e-application.htm).
- A Norton community post about Norton Internet Security shows `InstStub.exe /X`, and the poster says they still need the parameter for unattended mode. Unresolved [D-community, snippet] — [Norton Community: Remove NIS with SEPprep](https://community.norton.com/t/remove-norton-internet-security-with-sepprep-to-migrate-to-sep-11/284385).

### Inferences
- `/ARP` most likely tells InstStub it was launched from Add/Remove Programs, so the normal uninstall GUI is shown. Nothing found suggests it is a silent flag.
- If the current Remover still shows a verification code, the tool must not automate it. It is a bot-detection-style step, so the operator does it. That fits the existing "interactive fallback" Decision Queue design.

### Gaps / exact VM tests (Norton 360 trial on Win10 22H2 and Win11 24H2 VMs, snapshot first)
1. Record DisplayName, Publisher, UninstallString, QuietUninstallString (present or absent), DisplayVersion and SystemComponent for every Norton ARP entry, in both registry views.
2. Run `InstStub.exe /?` and `Norton_360_remover.exe /?`. Record any help output, then test candidate switches (`/S`, `/SILENT`, `/VERYSILENT`, `/quiet`, `/qn`, `/norestart`) one at a time, restoring the snapshot between tests. Record exit codes and whether a window or prompt appears.
3. Check whether the Remover still asks for a verification code or CAPTCHA.
4. Record services, drivers, scheduled tasks, the WSC displayName and productState before removal, after removal, and after reboot.
5. Check whether ARP entries for VPN, Password Manager and the rest are separate.

---

## P11.3 - Removal flow (scope 7.2), including Norton Family first

### Takeaway
"Norton Family first" is confirmed, with two corrections. The Norton Family uninstall needs the **parent account email and password**, so it is interactive and cannot be silent. Norton's order is also "uninstall Family, **restart**, then run the remover", so a Family machine can need two operator reboots and two interactive steps.

### Cited Findings
- Norton Family uninstall: appwiz.cpl, select "Norton Family", Uninstall/Remove (UAC), **enter the parent email address and password**, Next, then restart when finished [D-official, 05/15/2025] — [Norton kb20080416133836EN](https://support.norton.com/sp/en/us/home/current/solutions/kb20080416133836EN).
- Same page: uninstall Norton Family manually first and restart, then run the Remove and Reinstall tool [D-official] — [Norton kb20080416133836EN](https://support.norton.com/sp/en/us/home/current/solutions/kb20080416133836EN).
- Norton pages state that the Remove and Reinstall tool does not remove Norton Family, which must be uninstalled before running it. If the Family uninstall fails because files are missing, run the latest Family installer over it, then uninstall. Remove the device from the Family account afterwards [D-official, snippet across regional Norton pages] — [Norton kb20080416133836EN (UK)](https://support.norton.com/sp/en/uk/home/current/solutions/kb20080416133836EN).
- Standard Norton 360 uninstall: appwiz.cpl, "Norton 360", Uninstall, Yes, Next, then restart. If it fails, use the Norton 360 Remover [D-official, 10/16/2026] — [Norton v15972972](https://support.norton.com/sp/en/au/norton-download-install/current/solutions/v15972972).
- The Remover now offers "Reinstall" or "Remove". The page no longer shows an "Advanced Options > Remove Only" path, although older pages did. It also offers "Reboot to Safe Mode" if the tool reports errors [D-official, 10/27/2026] — [Norton v60392881](https://support.norton.com/sp/en/us/uhd/all/solutions/v60392881).
- "Uninstalling the application does not automatically cancel your subscription" [D-official] — [Norton v60392881](https://support.norton.com/sp/en/us/uhd/all/solutions/v60392881).

### Inferences
- Revised flow: (1) Family present: launch its UninstallString and queue "enter the Norton Family parent credentials". The tool never types them. (2) Operator reboot, then resume. (3) Main product: QuietUninstallString if one exists; otherwise a verified switch; otherwise launch the UninstallString GUI or the Remover and queue "complete Norton removal". (4) Operator reboot, then resume. (5) Norton Private Browser: separate ARP uninstall. (6) Verify.
- Add to the report: "Norton subscription is not cancelled by removal" and "remove this device from the Norton Family account".
- Safe Mode fallback: if the Remover fails, the operator can use its "Reboot to Safe Mode" option. The resume task must tolerate a Safe Mode boot, or the tool should detect Safe Mode and wait.

### Gaps
- Whether Norton Family has any unattended uninstall path at all (it presumably does not, because of the parent-password gate). Test on the VM.

---

## P11.4 - Reboot and resume (P6)

### Takeaway
A reboot is required after every documented Norton removal path, confirmed by three official Norton pages. The Remover's final button is "Restart Now", so the resume task and state must be written **before** the Remover or uninstaller is launched.

### Cited Findings
- Remover: both paths end with **Restart Now** [D-official] — [Norton v60392881](https://support.norton.com/sp/en/us/uhd/all/solutions/v60392881).
- appwiz uninstall: "exit all programs and restart the computer" [D-official] — [Norton v15972972](https://support.norton.com/sp/en/au/norton-download-install/current/solutions/v15972972).
- Norton Family: restart after the uninstall [D-official] — [Norton kb20080416133836EN](https://support.norton.com/sp/en/us/home/current/solutions/kb20080416133836EN).

### Inferences
- The operator may click Restart Now, which is outside the tool's control. Persist the stage cursor (S05 sub-step) and register the logon task first, then launch. On resume, re-run detection rather than trusting the stored state.

### Gaps
- Whether the Remover or InstStub reboot on their own, without a click, when run with any switch. Part of VM test 2.

---

## P11.5 - Post-removal verification and Defender re-activation

### Takeaway
On consumer Windows 10/11 that is not onboarded to Defender for Endpoint, Microsoft documents that Defender goes to **Disabled** while a third-party AV is primary and **re-enables automatically** when that AV is uninstalled. On Windows 11 with Smart App Control on or in evaluation, Defender goes to **Passive** instead of Disabled. The verification should rely on `Get-MpComputerStatus`, because community reports show SecurityCenter2 can keep stale entries for an uninstalled AV.

### Cited Findings
- Win10/Win11 not onboarded to Defender for Endpoint, with a non-Microsoft AV as primary: Defender is "Disabled mode (happens automatically)". On **Windows 11 with Smart App Control enabled**, Defender may go to **passive mode** instead (not the same as MDE passive mode) [D-official, ms.date 2026-08-21, updated 2026-11-17] — [Microsoft Learn: Defender Antivirus compatibility with other security products](https://learn.microsoft.com/en-us/defender-endpoint/microsoft-defender-antivirus-compatibility).
- Same page, scenario table: non-Microsoft AV + SAC Evaluation/On = Passive; non-Microsoft AV + not onboarded + SAC Off = Disabled; Defender primary + not onboarded + SAC On = "Hybrid mode" [D-official] — same URL.
- "In cases where Microsoft Defender Antivirus is disabled automatically, it can be re-enabled automatically if the non-Microsoft antivirus/antimalware product expires, is uninstalled, or otherwise stops providing real-time protection" [D-official] — same URL. No timing is given.
- `Get-MpComputerStatus | select AMRunningMode`: "You should see **Normal**, **Passive**, or **EDR Block Mode** if antivirus protection is enabled" [D-official] — same URL.
- If the Windows Security Center service (wscsvc) is disabled, Defender cannot detect third-party AV and stays Active. Do not disable or modify wscsvc, SecurityHealthService, WinDefend or MsMpEng [D-official] — same URL.
- Get-MpComputerStatus example output shows `AMRunningMode : Normal`, AMServiceEnabled, AntivirusEnabled and RealTimeProtectionEnabled [D-official, cmdlet doc ms.date 2016-12-20] — [Microsoft Learn: Get-MpComputerStatus](https://learn.microsoft.com/en-us/powershell/module/defender/get-mpcomputerstatus).
- Stale WSC entry: an F-Secure SAFE entry stayed in `root/SecurityCenter2 AntiVirusProduct` with productState 270336 ("enabled") five days after uninstall and several reboots. Defender showed 393472 (disabled, up to date) and ESET showed 266240. A 2022 reply reports the same with Kaspersky. No Microsoft answer, no fix [D-community, 2020-06-22 / 2022-09-07] — [Microsoft Tech Community: Product still listed as enabled in AntiVirusProduct class](https://techcommunity.microsoft.com/t5/windows-security/product-still-listed-as-enabled-in-antivirusproduct-class-even/m-p/1481135).
- productState decoding: a community helper tests "on" with mask **0x0000F000**, and 393472 (0x60100) returns False [D-community, 2020] — [GitHub gist: Test-IsProductStateOn.ps1](https://gist.github.com/MauRiEEZZZ/3adb7fe04a7cdbf7538a55720299b888).
- Known community value mappings: 262144 = up to date + disabled; 262160 = out of date + disabled; 266240 = up to date + enabled [D-community, snippet] — [Lansweeper community: Bitdefender showing AV disabled](https://community.lansweeper.com/t5/general-discussions/bitdefender-machine-showing-av-disabled/m-p/17052).
- The documented WSC_SECURITY_PRODUCT_STATE enum (ON=0, OFF=1, SNOOZED=2, EXPIRED=3) belongs to the IWscProduct COM API and does not decode the WMI productState integer directly [D-official, snippet] — [Microsoft Learn: WSC_SECURITY_PRODUCT_STATE](https://learn.microsoft.com/en-us/windows/win32/api/iwscapi/ne-iwscapi-wsc_security_product_state).
- When Defender does not come back (Bitdefender Free removed on Windows 10 home, 2022-02-23), the Defender service would not start and Windows Security showed no provider. The accepted fix deleted the policy keys (`HKLM\Software\Policies`, `HKCU\Software\Policies` and others), re-registered SecHealthUI with `Add-AppxPackage -Register ...Microsoft.Windows.SecHealthUI_cw5n1h2txyewy\AppXManifest.xml`, and as a fallback set `HKLM\SOFTWARE\Policies\Microsoft\Windows Defender\DisableAntiSpyware=0` [D-community] — [Microsoft Q&A: Cannot turn Microsoft Defender back on after uninstalling third-party antivirus](https://learn.microsoft.com/en-us/answers/questions/3834618/cannot-turn-microsoft-defender-back-on-after-unins).
- Microsoft Q&A answers suggest the Windows Security troubleshooter, checking for leftover AV or policies, and an in-place repair upgrade as a last resort when Norton removal leaves Defender broken [D-community, snippet] — [Microsoft Q&A: Defender not activating](https://learn.microsoft.com/en-us/answers/questions/5931988/microsoft-defender-not-activating-for-virus-protec).
- `MpCmdRun.exe -WdEnable` "Re-enables Microsoft Defender Antivirus on the device" [D-official, ms.date 2026-06-09] — [Microsoft Learn: MpCmdRun command line](https://learn.microsoft.com/en-us/defender-endpoint/command-line-arguments-microsoft-defender-antivirus).

### Inferences
- productState byte layout implied by the values above (inference, matches the gist mask and the community mappings): bits 12-15 (0x1000) = product on; 0x10 in the low byte = signatures out of date; the high byte (0x04 third-party, 0x06 Windows Defender) is a provider/type field. So Defender 397568 (0x61100) = on and up to date; 393472 (0x60100) = off and up to date. Treat this as STILL UNVERIFIED until the VM shows Defender's value before and after Norton removal.
- Pass criteria for A11.1: (a) no Norton ARP entries, services or drivers; (b) `Get-MpComputerStatus`: AMRunningMode = 'Normal' AND AMServiceEnabled AND AntivirusEnabled AND RealTimeProtectionEnabled; (c) WSC: a Defender entry with the on-bit set. A Norton entry still present in WSC is a **Warning, not a failure**, because stale entries are a known WSC behaviour.
- Timing: no documented delay. Poll `Get-MpComputerStatus` for up to about 5-10 minutes after resume before raising a Critical finding.
- Fixes for "Defender did not come back": the community fix (deleting all of `HKLM\Software\Policies`) is destructive and would wipe unrelated policies. It conflicts with the tool's guardrails, so the tool should **report** the Critical finding with diagnostics (policy values under `HKLM\SOFTWARE\Policies\Microsoft\Windows Defender`, WinDefend service state, leftover AV in WSC) and not change anything automatically. At most, offer `MpCmdRun -WdEnable` as a Decision Queue item.
- Windows 10 vs 11: Smart App Control exists only on Windows 11. A Win11 machine with SAC on shows Passive while Norton is installed, and a Win10 machine shows Disabled (AMRunningMode probably "Not running"). After removal, both should reach Normal.

### Gaps
- The full AMRunningMode value set: "SxS Passive Mode" and "Not running" are not in any official page I read. Microsoft documents only Normal, Passive and EDR Block Mode as enabled states. VM test: capture AMRunningMode with Norton installed (Win10; Win11 with SAC off and with SAC on) and after removal.
- How long automatic re-enable takes after the Norton uninstall and reboot is undocumented.
- Whether Norton leaves drivers or services behind after Remover use: no reliable 2025-2026 report found. VM test 4.

---

## P11.6 - Defender stage S07 (update signatures, quick scan, record detections)

### Takeaway
`Update-MpSignature`, then `Start-MpScan -ScanType QuickScan`, then `Get-MpThreatDetection` filtered on `InitialDetectionTime >= runStart` is the right PowerShell 5.1 sequence, with `MpCmdRun.exe -SignatureUpdate` and `-Scan -ScanType 1` as fallbacks. Two corrections: `AntivirusSignatureAge` counts whole days, so the "< 24 h" check must use `AntivirusSignatureLastUpdated`; and in passive mode, updates and scans do work but Defender does not remediate, so "skip if passive" holds only because the tool wants Defender's own actions.

### Cited Findings
- `Update-MpSignature -UpdateSource` accepts InternalDefinitionUpdateServer, MicrosoftUpdateServer, MMPC and FileShares. With no value, it uses SignatureFallbackOrder, or if none is set, Microsoft Update Server then MMPC. It supports -AsJob [D-official] — [Microsoft Learn: Update-MpSignature](https://learn.microsoft.com/en-us/powershell/module/defender/update-mpsignature).
- `Start-MpScan -ScanType` accepts FullScan, QuickScan and CustomScan, plus -ScanPath and -AsJob ("use this parameter to run commands that take a long time"). Blocking behaviour is not stated [D-official] — [Microsoft Learn: Start-MpScan](https://learn.microsoft.com/en-us/powershell/module/defender/start-mpscan).
- MSFT_MpComputerStatus: AntivirusSignatureAge = "signature age in **days**", **65535** if never updated. AntivirusSignatureLastUpdated = local time, **null** if never updated. QuickScanAge, QuickScanStartTime and QuickScanEndTime are available. LastQuickScanSource: 0 Unknown, 1 User, 2 System, 3 Real-time, 4 IOAV [D-official, archived, ms.date 2018-05-31] — [Microsoft Learn: MSFT_MpComputerStatus](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/defender/msft-mpcomputerstatus).
- MpCmdRun: must run elevated. Locations: `C:\ProgramData\Microsoft\Windows Defender\Platform\<version>` (always the latest) or `C:\Program Files\Windows Defender`. Options: `-SignatureUpdate [-MMPC | -UNC <path>]`; `-Scan -ScanType 1` = quick. Return code 0 = no malware or malware remediated; 2 = malware not remediated, user action required, or scan errors. `-ReturnHR` returns the HRESULT. Quick scan default timeout is 1 day (`-Timeout`, max 30). `-RemoveDefinitions -DynamicSignatures` and `-WdEnable` are also available. Error 0x800106BA = Defender service disabled [D-official, ms.date 2026-06-09] — [Microsoft Learn: MpCmdRun](https://learn.microsoft.com/en-us/defender-endpoint/command-line-arguments-microsoft-defender-antivirus).
- Get-MpThreatDetection returns "active and past" detections, one row per detection instance, with error codes 0x8050xxxx (for example 0x80508022 ERROR_MP_REBOOT_REQUIRED and 0x80508025 MANUAL_STEPS_REQUIRED). Related cmdlets: Get-MpThreat, Remove-MpThreat [D-official] — [Microsoft Learn: Get-MpThreatDetection](https://learn.microsoft.com/en-us/powershell/module/defender/get-mpthreatdetection).
- MSFT_MpThreatDetection fields: DetectionID, ThreatID, ProcessName, DomainUser, DetectionSourceTypeID (0 Unknown, 1 User, 2 System, 3 Real-time, 4 IOAV, 5 NRI, 7 ELAM, 8/9 Attestation), Resources[], **InitialDetectionTime**, LastThreatStatusChangeTime, RemediationTime, CurrentThreatExecutionStatusID (0-4), **ThreatStatusID** (0 Unknown, 1 Detected, 2 Cleaned, 3 Quarantined, 4 Removed, 5 Allowed, 6 Blocked, 102 QuarantineFailed, 103 RemoveFailed, 104 AllowFailed, 105 Abandoned, 107 BlockedFailed; the doc's "CleanFailed" value is garbled), ThreatStatusErrorCode, CleaningActionID, **ActionSuccess** (bool), **AdditionalActionsBitMask** (4 FullScanRequired, 8 RebootRequired, 16 ManualStepsRequired, 32768 OfflineScanRequired, and combinations) [D-official, archived] — [Microsoft Learn: MSFT_MpThreatDetection](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/defender/msft-mpthreatdetection).
- Passive mode: scans and security intelligence updates work, but "it doesn't remediate threats", and scheduled scans are ignored. Disabled: no scanning, no updates [D-official] — [Microsoft Learn: Defender compatibility](https://learn.microsoft.com/en-us/defender-endpoint/microsoft-defender-antivirus-compatibility).
- Tamper Protection does not stop viewing settings and keeps "Security intelligence updates occur" and real-time, cloud and behaviour monitoring on. Changes through management tools or Group Policy "might appear to succeed, but tamper protection blocks the changes". Registry edits to Defender settings are blocked and exclusions cannot be changed. Event ID 5013 marks a blocked change. Tamper Protection keeps protecting Defender in passive mode and does not affect how third-party AVs register with Windows Security [D-official, ms.date 2026-09-09] — [Microsoft Learn: Tamper protection overview](https://learn.microsoft.com/en-us/defender-endpoint/tamper-protection-overview).

### Inferences
- Signature freshness: use `((Get-Date) - (Get-MpComputerStatus).AntivirusSignatureLastUpdated).TotalHours -lt 24`, with a null check. `AntivirusSignatureAge -eq 0` only means "less than 1 day" at whole-day resolution, and 65535 means never updated.
- Update fallback chain: `Update-MpSignature` (default sources), then `Update-MpSignature -UpdateSource MMPC`, then `& "$latestPlatform\MpCmdRun.exe" -SignatureUpdate -MMPC`, picking the newest `Platform\*` folder. Re-read LastUpdated after each step.
- The scan is synchronous by default, inferred from the existence of -AsJob; not documented. For progress and timeout control in 5.1, use `Start-MpScan -ScanType QuickScan -AsJob`, then `Wait-Job -Timeout <n>`, then confirm with `QuickScanEndTime > runStart`. Alternatively, use MpCmdRun `-Scan -ScanType 1` for a meaningful exit code (0/2).
- Threat window: `Get-MpThreatDetection | ? { $_.InitialDetectionTime -ge $runStart }`. Log ThreatID, ThreatStatusID (decoded), ActionSuccess, AdditionalActionsBitMask (decoded) and Resources. Join to `Get-MpThreat -ThreatID` for ThreatName and severity (fields not verified, see Gaps). Bitmask 8 or 16 should create a Decision Queue item ("reboot / manual steps required by Defender"), which still adds no action of the tool's own.
- Tamper Protection does not affect S07 because S07 only reads, updates and scans. It matters only if any other stage tries `Set-MpPreference`; such writes can "appear to succeed", so read them back.

### Gaps
- Typical quick scan duration is not documented anywhere I read; only the 1-day timeout is. Measure on the VMs.
- Get-MpThreat field list (ThreatName, SeverityID, IsActive and others) was not fetched. Confirm on the VM or from the Get-MpThreat doc.

---

## Verdicts on [K]/[U]/[D] facts and other assumptions

| # | Plan statement | Verdict | Evidence |
|---|---|---|---|
| 1 | P11.2 / 7.2(3b) "[U] Norton uninstall strings and any silent switch" | **PARTLY CONFIRMED, STILL UNVERIFIED for the silent switch.** The pattern is `...\NortonInstaller\{0C55C096-0F1D-4F28-AAA2-85EF591126E7}\<N360 or NGC>\<hash>\<ver>\InstStub.exe /X /ARP` (older: `Symantec Shared\SymSetup\...Temp{GUID}.exe /X`). No silent switch is documented or reported anywhere. QuietUninstallString presence is unknown. VM tests 1-2. | [D-community] [Advanced Uninstaller](https://advanceduninstaller.com/Norton-360-292be81f3937ae097bf195ac78b6030e-application.htm), [BleepingComputer](https://www.bleepingcomputer.com/uninstall/3282/Norton-360/), [Norton Community 2011](https://community.norton.com/t/norton-removal-tool-command-line-switches/292983) |
| 2 | 7.2(3c) "No documented silent mode; only the GUI 'Remove Only' path is documented" | **CONFIRMED, wording CORRECTED.** The tool is now the "Norton 360 Remover" (norton.com/nortonremover) with a "Remove" button (not "Advanced Options > Remove Only"), then Uninstall, then Restart Now. No CLI is mentioned (page modified 10/27/2026). | [D-official] [Norton v60392881](https://support.norton.com/sp/en/us/uhd/all/solutions/v60392881) |
| 3 | 7.2(4) "Reboot is required [D]" | **CONFIRMED** for the Remover, the appwiz uninstall and Norton Family. | [D-official] [v60392881](https://support.norton.com/sp/en/us/uhd/all/solutions/v60392881), [v15972972](https://support.norton.com/sp/en/au/norton-download-install/current/solutions/v15972972), [kb20080416133836EN](https://support.norton.com/sp/en/us/home/current/solutions/kb20080416133836EN) |
| 4 | 7.2(2) "Norton Family present -> remove it FIRST [D]" | **CONFIRMED + CORRECTED.** Family uninstall needs the parent email and password (interactive), then a restart, before the remover runs. The remover does not remove Family. | [D-official] [kb20080416133836EN](https://support.norton.com/sp/en/us/home/current/solutions/kb20080416133836EN) |
| 5 | 7.2(3) "That is the one interactive step of a run" | **CORRECTED.** With Family present there are at least 2 interactive steps (Family credentials, then the Remover GUI) and possibly 2 reboots. A remover verification code (2011 report) would be a third. | [D-official] as #4; [D-community] [Norton Community 2011](https://community.norton.com/t/norton-removal-tool-command-line-switches/292983) |
| 6 | 7.2(5) "SecurityCenter2 shows Defender; AMRunningMode = Normal" after resume | **CONFIRMED as expected behaviour** (automatic re-enable on Win10/11). **Caveats:** WSC can keep a stale entry for the removed AV, so do not fail on that alone. Community cases exist where Defender did not come back. | [D-official] [MS compatibility](https://learn.microsoft.com/en-us/defender-endpoint/microsoft-defender-antivirus-compatibility); [D-community] [Tech Community stale WSC](https://techcommunity.microsoft.com/t5/windows-security/product-still-listed-as-enabled-in-antivirusproduct-class-even/m-p/1481135), [MS Q&A](https://learn.microsoft.com/en-us/answers/questions/3834618/cannot-turn-microsoft-defender-back-on-after-unins) |
| 7 | S07(1) "If Defender is passive or disabled because another AV is registered, skip" | **CONFIRMED**, with a nuance. Win10 with third-party AV = Disabled; Win11 with Smart App Control on or evaluating = Passive. In passive mode, updates and scans would run but Defender does not remediate, so skipping is consistent with "Defender's own action". | [D-official] [MS compatibility](https://learn.microsoft.com/en-us/defender-endpoint/microsoft-defender-antivirus-compatibility) |
| 8 | S07(2) "verify the signature age is now < 24 h" / A11.3 | **CORRECTED (implementation).** AntivirusSignatureAge is whole days (65535 = never). Compute hours from AntivirusSignatureLastUpdated (null = never). | [D-official] [MSFT_MpComputerStatus](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/defender/msft-mpcomputerstatus) |
| 9 | S07(3) "read Get-MpThreatDetection for this run window" | **CONFIRMED.** Filter on InitialDetectionTime; decode ThreatStatusID, ActionSuccess and AdditionalActionsBitMask. | [D-official] [Get-MpThreatDetection](https://learn.microsoft.com/en-us/powershell/module/defender/get-mpthreatdetection), [MSFT_MpThreatDetection](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/defender/msft-mpthreatdetection) |
| 10 | AMRunningMode values "SxS Passive Mode", "Not running" | **STILL UNVERIFIED.** Official pages list only Normal, Passive and EDR Block Mode. VM test: capture AMRunningMode with Norton on Win10, on Win11 with SAC off and on, and after removal. | [D-official] [MS compatibility](https://learn.microsoft.com/en-us/defender-endpoint/microsoft-defender-antivirus-compatibility) |
| 11 | 7.2(6) "Password Manager / cloud backup data is tied to the Norton account" | **CONFIRMED for Password Manager.** Norton describes "a secure cloud vault", end-to-end encrypted, synced across browsers and mobile (page modified 10/14/2026). The account (not subscription) link is official only via a search snippet. Cloud backup: **STILL UNVERIFIED** (no source read). | [D-official] [Norton v5203190](https://support.norton.com/sp/en/us/home/current/solutions/v5203190); [D-community, snippet] [Norton Community vault thread](https://community.norton.com/t/does-uninstall-reinstall-norton-affect-the-vault-data/218310) |
| 12 | P11.1 product list includes Norton Private Browser | **NEW FACT.** The Norton 360 Remover does not remove Private Browser; it needs its own uninstall. | [D-official] [Norton v15972972](https://support.norton.com/sp/en/au/norton-download-install/current/solutions/v15972972) |
| 13 | 7.2 "Other Gen Digital brands NOT included" | **CONFIRMED as a scope rule, with a pitfall.** Publisher "Gen Digital" alone would match Avast and AVG, so DisplayName `^Norton` is mandatory. Gen Digital ownership is from a snippet only. | [D-community, snippet] [Wikipedia: Norton](https://www.wikipedia.org/wiki/Norton_(software)) |
| 14 | 7.2(3c) launch the remover (implying the tool has it) | **STILL UNVERIFIED / design note.** The Remover is a download from norton.com/nortonremover. Whether it may be pre-staged on the stick, and whether it still asks for a verification code, are both untested. Never automate a code or CAPTCHA. | [D-official] [Norton v60392881](https://support.norton.com/sp/en/us/uhd/all/solutions/v60392881); [D-community] [Norton Community 2011](https://community.norton.com/t/norton-removal-tool-command-line-switches/292983) |
| 15 | MpCmdRun fallback location | **CONFIRMED.** Use the newest `%ProgramData%\Microsoft\Windows Defender\Platform\<ver>\MpCmdRun.exe`, else `%ProgramFiles%\Windows Defender`. Must run elevated. | [D-official] [MpCmdRun](https://learn.microsoft.com/en-us/defender-endpoint/command-line-arguments-microsoft-defender-antivirus) |
| 16 | Tamper Protection effect on S07 | **CONFIRMED no impact on read/update/scan.** Writes through Set-MpPreference, the registry or Group Policy can silently fail (Event 5013). | [D-official] [Tamper protection overview](https://learn.microsoft.com/en-us/defender-endpoint/tamper-protection-overview) |

### Pitfalls and known bugs (summary)
1. Stale `root\SecurityCenter2` AntiVirusProduct entries survive uninstall and reboots (F-Secure, Kaspersky reports) — [Tech Community](https://techcommunity.microsoft.com/t5/windows-security/product-still-listed-as-enabled-in-antivirusproduct-class-even/m-p/1481135).
2. Defender sometimes fails to return after third-party AV removal. Leftover policy keys under `HKLM\SOFTWARE\Policies\Microsoft\Windows Defender` (e.g. DisableAntiSpyware) and a broken SecHealthUI registration were implicated — [MS Q&A](https://learn.microsoft.com/en-us/answers/questions/3834618/cannot-turn-microsoft-defender-back-on-after-unins). The community fix deletes whole policy trees, which is too destructive for this tool. Report instead.
3. The Remover's "Restart Now" can reboot before the tool regains control. Register resume first — [Norton v60392881](https://support.norton.com/sp/en/us/uhd/all/solutions/v60392881).
4. The Norton Family uninstall needs parent credentials, which the tool must never handle — [Norton kb20080416133836EN](https://support.norton.com/sp/en/us/home/current/solutions/kb20080416133836EN).
5. Never stop or disable wscsvc, SecurityHealthService or WinDefend during removal. With wscsvc disabled, Defender cannot track third-party AV state — [MS compatibility](https://learn.microsoft.com/en-us/defender-endpoint/microsoft-defender-antivirus-compatibility).
6. AntivirusSignatureAge 65535 and null LastUpdated both mean "never updated" — [MSFT_MpComputerStatus](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/defender/msft-mpcomputerstatus).
7. On Win11, Smart App Control changes the Norton-present Defender state from Disabled to Passive. Do not treat Passive as an error while Norton is still installed — [MS compatibility](https://learn.microsoft.com/en-us/defender-endpoint/microsoft-defender-antivirus-compatibility).
8. Norton UninstallString paths are version-specific (hash and version folders, N360 versus NGC). Always read them live; never hardcode — [Advanced Uninstaller](https://advanceduninstaller.com/Norton-360-292be81f3937ae097bf195ac78b6030e-application.htm).

---

## Sources

| # | URL | Publisher | Type | Date | What it establishes |
|---|---|---|---|---|---|
| 1 | https://learn.microsoft.com/en-us/defender-endpoint/microsoft-defender-antivirus-compatibility | Microsoft | official | ms.date 2026-08-21, updated 2026-11-17 | Win10/11 Disabled vs Passive (SAC), automatic re-enable, AMRunningMode Normal/Passive/EDR Block Mode, wscsvc warning, passive-mode capabilities |
| 2 | https://learn.microsoft.com/en-us/powershell/module/defender/get-mpcomputerstatus | Microsoft | official | ms.date 2016-12-20, updated 2025-05-14 | Cmdlet syntax, example output fields |
| 3 | https://learn.microsoft.com/en-us/previous-versions/windows/desktop/defender/msft-mpcomputerstatus | Microsoft (archived) | official | 2018-05-31 | Field semantics: signature age in days, 65535, null LastUpdated, scan-source enum |
| 4 | https://learn.microsoft.com/en-us/powershell/module/defender/update-mpsignature | Microsoft | official | updated 2025-05-14 | -UpdateSource values, default fallback order |
| 5 | https://learn.microsoft.com/en-us/powershell/module/defender/start-mpscan | Microsoft | official | updated 2025-05-14 | ScanType values, -AsJob |
| 6 | https://learn.microsoft.com/en-us/powershell/module/defender/get-mpthreatdetection | Microsoft | official | ms.date 2018-09-19, updated 2025-05-14 | Active and past detections, error codes |
| 7 | https://learn.microsoft.com/en-us/previous-versions/windows/desktop/defender/msft-mpthreatdetection | Microsoft (archived) | official | 2018-05-31 | ThreatStatusID, ActionSuccess, AdditionalActionsBitMask, DetectionSourceTypeID enums |
| 8 | https://learn.microsoft.com/en-us/defender-endpoint/command-line-arguments-microsoft-defender-antivirus | Microsoft | official | ms.date 2026-06-09 | MpCmdRun location, -SignatureUpdate, -Scan return codes, timeout, -WdEnable |
| 9 | https://learn.microsoft.com/en-us/defender-endpoint/tamper-protection-overview | Microsoft | official | ms.date 2026-09-09 | What Tamper Protection locks; silent-fail of management changes; Event 5013 |
| 10 | https://support.norton.com/sp/en/us/uhd/all/solutions/v60392881 | Norton / Gen Digital | official | modified 10/27/2026 | Norton 360 Remover: Remove/Reinstall, Restart Now, Safe Mode option, no CLI mentioned |
| 11 | https://support.norton.com/sp/en/us/home/current/solutions/kb20080416133836EN | Norton / Gen Digital | official | modified 05/15/2025 | Norton Family uninstall needs parent credentials and a restart; uninstall it before the remover |
| 12 | https://support.norton.com/sp/en/au/norton-download-install/current/solutions/v15972972 | Norton / Gen Digital | official | modified 10/16/2026 | appwiz uninstall of "Norton 360" plus restart; the remover does not remove Private Browser |
| 13 | https://support.norton.com/sp/en/us/home/current/solutions/v5203190 | Norton / Gen Digital | official | modified 10/14/2026 | Password Manager is a secure cloud vault, end-to-end encrypted, synced via extensions and mobile |
| 14 | https://community.norton.com/t/norton-removal-tool-command-line-switches/292983 | Norton Community | community | 2011-05-25 | Silent switch asked for and never answered; verification code mentioned |
| 15 | https://techcommunity.microsoft.com/t5/windows-security/product-still-listed-as-enabled-in-antivirusproduct-class-even/m-p/1481135 | Microsoft Tech Community (user posts) | community | 2020-06-22 / 2022-09-07 | Stale WSC AntiVirusProduct entries; example productState values |
| 16 | https://gist.github.com/MauRiEEZZZ/3adb7fe04a7cdbf7538a55720299b888 | GitHub gist (MauRiEEZZZ) | community | 2020-04-13 | productState "on" mask 0xF000; 393472 = not on |
| 17 | https://learn.microsoft.com/en-us/answers/questions/3834618/cannot-turn-microsoft-defender-back-on-after-unins | Microsoft Q&A (community answer) | community | 2022-02-23 | Defender not returning after AV removal; policy-key and SecHealthUI fix |
| 18 | https://advanceduninstaller.com/Norton-360-292be81f3937ae097bf195ac78b6030e-application.htm | Advanced Uninstaller | community / third-party DB | 2015-07-12 | Norton 360 6.0 DisplayName, Publisher "Symantec Corporation", InstStub /X /ARP, install folder, executables |
| 19 | https://www.bleepingcomputer.com/uninstall/3282/Norton-360/ | BleepingComputer | community / third-party DB | undated | Older Symantec SymSetup Temp{GUID}.exe /X uninstall string |
| 20 | https://community.lansweeper.com/t5/general-discussions/bitdefender-machine-showing-av-disabled/m-p/17052 | Lansweeper Community | community (snippet only) | undated | productState mappings 262144, 262160, 266240 |
| 21 | https://learn.microsoft.com/en-us/answers/questions/5931988/microsoft-defender-not-activating-for-virus-protec | Microsoft Q&A | community (snippet only) | undated | Troubleshooter, leftover AV or policy, in-place repair as last resort |
| 22 | https://community.norton.com/t/does-uninstall-reinstall-norton-affect-the-vault-data/218310 | Norton Community | community (snippet only) | undated | Uninstalling Norton does not affect cloud vault data |
| 23 | https://www.wikipedia.org/wiki/Norton_(software) | Wikipedia | community (snippet only) | undated | Gen Digital owns Norton; Norton 360 replaced Norton Security in 2019 |

Pages read in full: 19 (rows 1-19). Rows 20-23 were seen only as search-result summaries. Official sources: 13. Community sources: 10.
