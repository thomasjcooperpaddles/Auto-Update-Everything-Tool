# P8 - Diagnose core, rule engine, guardrails, blue-screen analysis (#18 #27, stage S03)

Research date 2026-11-25. Target: Windows PowerShell 5.1, elevated, Win10 22H2 + Win11 24H2/25H2 x64. Labels: [D-official] = Microsoft or vendor documentation, [D-community] = forum, blog, third-party tool or academic source. Source numbers [n] refer to the list at the end. Two usage-limit interruptions cut the research short, and some planned fetches failed: the KarDo PDF could not be parsed, the Tom's Hardware thread returned 403, and an Atmosera blog post returned 404. Those sources are not cited.

## Task-by-task findings (P8.1-P8.11)

### Takeaway
All P8 data sources are available on client Windows and can be read from PS 5.1. Corrections to the plan:
- Use the Cfg.h / Device Manager code table, not the stale WMI enum text.
- Filter out Code 45 (and decide what to do with Code 22).
- Get-PnpDevice returns non-present devices by default.
- Kernel-Power 41 BugcheckCode is in decimal.
- Diagnostics-Performance event 100 is not reliably logged on every boot.
- `!analyze` has a native XML output (`-xml -xmf`) that is safer to parse than text.
- Zabbix ships a ready-made exclusion list of services that are Auto but may legitimately be stopped.

### Cited Findings

**P8.1 Event log collector**
- Kernel-Power 41 (System, Critical) EventData has these fields: BugcheckCode, BugcheckParameter1-4, SleepInProgress, PowerButtonTimestamp and BootAppStatus. BugcheckCode is **decimal**, so 159 = 0x9F. If all values are 0, the cause is a power loss, a hard hang, or a dump-initialisation failure (check for volmgr event 46). A non-zero PowerButtonTimestamp means the power button was held down. The page also covers 1074, 6006 and 6008. [D-official] [11]

**P8.2 Reliability collector**
- Win32_ReliabilityRecords is in root\cimv2 and is served by provider ReliabilityMetricsProvider (RacWmiProv.dll). Properties: ComputerName, EventIdentifier, InsertionStrings[], Logfile, Message, ProductName, RecordNumber, SourceName, TimeGenerated (UTC), user. Methods: GetRecordCount(). [D-official] [5]
- The GPO "Configure Reliability WMI Providers" is enabled by default on client and disabled on server. Disabling it clears the data within one hour. [D-official] [5]
- Win32_ReliabilityStabilityMetrics: SystemStabilityIndex (real64, 1-10), Start/EndMeasurementDate, RelID, TimeGenerated. The same GPO condition applies. [D-official] [6]
- RacTask (Task Scheduler \Microsoft\Windows\RAC\RacTask, a hidden task) provides the Reliability Monitor data. If its trigger is disabled the monitor is empty. That was by design on Server 2012 R2; the article says it does not occur on Vista/7 clients. The fix is to enable the trigger and set HKLM\SOFTWARE\Microsoft\Reliability Analysis\WMI\WMIEnable=1. [D-official] [7]
- When RacTask is disabled, querying the classes gives "Provider load failure". Enabling the task fixed this immediately. The post gives no timing data. [D-community/MS blog 2010] [8]
- PS 5.1: use `Get-CimInstance Win32_ReliabilityRecords -Filter "TimeGenerated >= '<DMTF>'"` inside a job with a timeout. The official examples use the PS 5.1-safe Get-WmiObject. [5]

**P8.3 Device Manager collector**
- The official problem-code list (Cfg.h, CM_PROB_*) contains codes 1, 3, 9, 10, 12, 14, 16, 18, 19, 21, 22, 24, 28, 29, 31-57. [D-official] [1]
  - 10 FAILED_START
  - 22 DISABLED
  - 28 FAILED_INSTALL (no driver)
  - 31 FAILED_ADD
  - 43 FAILED_POST_START
  - 45 PHANTOM
  - 52 UNSIGNED_DRIVER
- Code 43: "Windows has stopped this device because it has reported problems." The recommended fix is to uninstall and reinstall the device. Cause: the driver reported PNP_DEVICE_FAILED. [D-official] [2]
- Code 45 means the device is "not connected". Recommended resolution is "None", and the code should only show when DEVMGR_SHOW_NONPRESENT_DEVICES is set. This makes 45 benign. [D-official] [3]
- Code 22 means disabled by the user. Classify it as benign/informational, by inference from the name in [1].
- The Win32_PnPEntity ConfigManagerErrorCode enum is documented only for 0-31, and with outdated wording: 19 = "Failure using the VxD loader", whereas Cfg.h Code 19 = CM_PROB_REGISTRY. Use table [1] for meanings. Other properties: HardwareID[], CompatibleID[], Present (Win10+), Service, PNPDeviceID. [D-official] [4]
- Get-PnpDevice returns devices "whether they are present or not" by default. Use -PresentOnly; -Status takes OK/ERROR/DEGRADED/UNKNOWN. Its output is Win32_PnPEntity CIM instances. [D-official] [9]

**P8.4 WU history**
- QueryHistory(startIndex, count) returns entries in **descending** chronological order. It returns WU_E_INVALIDINDEX if start < 0 or count <= 0, so do not call it with count 0 when GetTotalHistoryCount returns 0. [D-official] [12]
- IUpdateHistoryEntry properties: Operation, ResultCode, HResult, UnmappedResultCode, Date, Title, Description, UpdateIdentity, ServerSelection, ServiceID, ClientApplicationID, SupportUrl, UninstallationNotes, UninstallationSteps. [D-official] [13]
- ResultCode (OperationResultCode) values: 0 NotStarted, 1 InProgress, 2 Succeeded, 3 SucceededWithErrors, 4 Failed, 5 Aborted. [D-official] [14]
- HResult families (from the official list) [D-official] [15]:

  | Prefix | Family |
  |---|---|
  | 0x80240xxx | general WU_E_ |
  | 0x80241xxx | MSI |
  | 0x80242xxx | Update Handler, incl. 0x80242017 NEW_SERVICING_STACK_REQUIRED |
  | 0x80243xxx | UI |
  | 0x80244xxx | Protocol Talker / HTTP, incl. 0x8024402C name not resolved = DNS/proxy |
  | 0x80245xxx | Redirector |
  | 0x80246xxx | Download Manager / BITS |
  | 0x80247xxx and 0x8024Fxxx | Reporter |
  | 0x80248xxx | DataStore |
  | 0x80249xxx | Inventory |
  | 0x8024Axxx | AU |
  | 0x8024Cxxx | Driver |
  | 0x8024Dxxx | WUA setup |
  | 0x8024Exxx | Expression evaluator |

  Two named codes outside these families: 0x80070422 = WU service not running, and 0x80070020 = file in use (AV/backup). Success codes are 0x0024000x.
- HResult comes through PS as a signed Int32. Format it with `'0x{0:X8}' -f $h`. This is an inference; test it.

**P8.5 Services and ignore list**
- Win32_Service.StartMode is one of Boot/System/Auto/Manual/Disabled. There is **no** "delayed" StartMode value. Delayed start is a separate boolean, DelayedAutoStart, added in Win10/WS2016. Win32_Service has no trigger property. ExitCode 1066 means "see ServiceSpecificExitCode". [D-official] [16]
- Trigger-start services (Win7+) may stop themselves when idle, and triggers are also evaluated at boot. Query them with `sc qtriggerinfo <name>` or QueryServiceConfig2(SERVICE_CONFIG_TRIGGER_INFO). [D-official] [17]
  - The registry location of the config, ...\Services\<name>\TriggerInfo, is a community convention and STILL UNVERIFIED by a source read here.
- Zabbix official Windows template (v8.2-0): the {$SERVICE.NAME.NOT_MATCHES} default excludes 28 patterns. Discovery only covers start types "automatic" and "automatic delayed". The trigger fires only after 3 non-running samples AND uptime > {$SERVICE.STARTUP.GRACE} (10m). [D-community/vendor] [18][19]
- Zabbix ZBXNEXT-7023 (2021, fixed 2022) gives the reasons for the exclusions:
  - WbioSrvc, CDPSvc, ShellHWDetection and tiledatamodelsvc run only while a user is signed in.
  - BITS runs at intervals.
  - TrustedInstaller runs only during installs.
  - TabletInputService matters only on tablets.
  [D-community] [20]
- SNClient/Naemon check_service has no default exclude list. Its defaults are warning = not running and delayed, critical = not running and auto. [D-community] [21]
- **Starter `config\service-ignore.json` candidates**
  - Zabbix default [18]: RemoteRegistry, MMCSS, gupdate, SysmonLog, clr_optimization_v.+, sppsvc, gpsvc, "Pml Driver HPZ12", "Net Driver HPZ12", MapsBroker, IntelAudioService, "Intel(R) TPM Provisioning Service", dbupdate, DoSvc, CDPUserSvc_.+, WpnUserService_.+, OneSyncSvc_.+, WbioSrvc, BITS, tiledatamodelsvc, GISvc, ShellHWDetection, TrustedInstaller, TabletInputService, CDPSvc, wuauserv, edgeupdate, cbdhsvc_.+
  - Rule-based additions: any service with trigger info. Any DelayedAutoStart=true service checked within 10 min of boot (grace period).
  - Caution: wuauserv, BITS and DoSvc are on the Zabbix list but are also P8.9 "core service" rule targets. Do not ignore them blindly. Instead, report them only if they fail to start or their ExitCode != 0.

**P8.6-P8.9 Rule engine and guardrails (design references)**
- Intune Remediations contract:
  - The detection script must `exit 1` to mean "issue found". Any other exit code, including empty output, means no issue, and the remediation script runs only on exit 1.
  - Output is limited to 2,048 characters.
  - No reboot commands in scripts.
  - Scripts rerun every 24 h. Recommendation: return stable detection results (no timestamps).
  [D-official, ms.date 2026-11-04] [22]
- DSC: Test returns InDesiredState, and the best practice is to call Set only when Test is false. This is the model for detect -> fix -> verify (Test again). [D-official] [23]
- Ansible check mode: no changes are made, modules that support it report what would change, and unsupported modules report nothing. Per-task `check_mode` override and `ansible_check_mode` var. This is the model for `-Audit` dry-run, where each Fix Plan entry says "would run / why not". [D-community/vendor] [24]
- PeerPressure (MSR, OSDI 2004) is a statistical comparison against 87 sample machines. It pinpointed the root cause in 12 of 20 real cases and narrowed candidates by about 1000x in the rest. Diagnosis is fallible, which supports report-only tiers and the "list and ask" approach. [D-community/academic] [25]
- Ocasta (Huang & Lie, arXiv 2017):
  - Between 14.9% and 34.7% of configuration errors need several settings fixed together, so related settings must be rolled back as a cluster.
  - It verifies fixes by trial plus human confirmation, and admits it "cannot guarantee" a fix introduces no hidden errors.
  These findings support guardrails 2 (touches/overlap), 5 (verify-or-revert, with a before-state that covers all touched settings) and 8 (report-only).
  [D-community/academic] [26]

**P8.10 BSOD analysis**
- Obtaining the tools:
  - Debugging Tools for Windows comes with the WDK, the Windows SDK, or as a standalone install: run the SDK installer and select **only** "Debugging Tools for Windows". [D-official, 2025-11-03] [27]
  - The new WinDbg app (winget Microsoft.WinDbg / Store, Win10 1607+, x64/ARM64, auto-updates) is the packaged GUI and is not ideal for a stick. [D-official] [28]
  - Default install path given in [30]: C:\Program Files\Debugging Tools for Windows. Modern SDKs use Windows Kits\10\Debuggers\x64; that path is from training knowledge, not verified here.
- cdb options:
  - `-z <dump>` (quote paths with spaces) opens a dump, and several -z options are allowed.
  - `-c "cmd1;cmd2"` runs initial commands.
  - `-y <sympath>` sets the symbol path; `-i <imagepath>` the image path.
  - `-logo <file>` overwrites a log, `-logou` writes a Unicode log.
  - `-lines` loads source lines (not needed).
  - `-n` gives noisy symbol output.
  - `-sins` ignores _NT_SYMBOL_PATH.
  - `-netsyms:{yes|no}`.
  - `-kqm` quiet; `-nosqm` turns off telemetry; `-noshell` blocks .shell.
  - Only -remote/-server/-g/-G are case-sensitive.
  [D-official] [29]
- Symbol path:
  - `srv*E:\Symbols*https://msdl.microsoft.com/download/symbols` downloads from the symbol server and caches in E:\Symbols.
  - `cache*E:\Symbols;srv*https://...` is an equivalent form.
  - `.symfix E:\Symbols` sets the default server with that cache.
  - The debugger matches symbols by timestamp. Lazy loading is the default.
  - Keep manually-placed symbols separate from the server cache.
  [D-official, 2025-11-04] [10]
- Microsoft's own sample: `kd -y srv*C:\Symbols*https://msdl.microsoft.com/download/symbols -i ... -z C:\Windows\Minidump\x.dmp`. A minidump also needs the binaries to be found (via -i or the symbol server). Small dumps are kept as a history in %SystemRoot%\Minidump with date-encoded names. Dumpchk validates a dump without symbols. [D-official, 2026-02-12] [30]
- `!analyze` syntax: `!analyze [-v[0..99]] [-f|-hang]`, `!analyze -show Code [params]`, and **`!analyze -v -xml -xmf <file>`**, which gives structured XML; `-xmi` adds module info. [D-official] [31]
- Output fields are printed as `NAME:  value`: BUGCHECK_STR, DEFAULT_BUCKET_ID, PROCESS_NAME, SYMBOL_NAME, MODULE_NAME, IMAGE_NAME, DEBUG_FLR_IMAGE_TIMESTAMP, BUCKET_ID, FOLLOWUP_NAME, STACK_TEXT and BUGCHECKING_DRIVER. If control passed to an invalid address, MODULE/IMAGE refer to the **caller**. With no internet, the SolutionDb lookup fails (80004005) but the analysis continues. [D-official] [32]
  - Suggested regex: `^(BUGCHECK_CODE|BUGCHECK_STR|MODULE_NAME|IMAGE_NAME|FAILURE_BUCKET_ID|BUCKET_ID|PROCESS_NAME|SYMBOL_NAME):\s+(.+)$`.
  - BUGCHECK_CODE and FAILURE_BUCKET_ID appear in current debugger output but were not in the (older) official sample. Verify them on a real dump.
- Dump types and registry: CrashControl CrashDumpEnabled values are 0 none, 1 complete, 2 kernel, 3 small, 7 automatic, and 1 + FilterPages=1 = active. Other values: MinidumpDir default %SystemRoot%\Minidump, DumpFile %SystemRoot%\Memory.dmp, Overwrite, LogEvent, AutoReboot. A minidump needs a pagefile of at least 2 MB on the boot volume. [D-official, 2026-02-12] [33]
- Automatic memory dump (Win8+): same contents as a kernel dump, written to %SystemRoot%\Memory.dmp, with pagefile auto-growth recorded in CrashControl\LastCrashTime. The page does **not** say whether a minidump is also written. [D-official] [34]
- WER event 1001 message format: "The computer has rebooted from a bugcheck. The bugcheck was: 0x00000154 (p1, p2, p3, p4). A dump was saved in: C:\Windows\Minidump\120423-4406-01.dmp. Report Id: <guid>." This is from a real Win11 example. Note the Win10/11 minidump name format MMDDYY-NNNN-01.dmp. [D-community, MS Q&A 2023-12] [35]
  - Parse pattern: `bugcheck was: (0x[0-9A-Fa-f]+) \(([^)]*)\).*?saved in: (.+?\.dmp)`
- NotMyFault (published 2026-08-12) needs admin rights. CLI: `notmyfaultc.exe crash <0x01..0x08>`, where 0x01 is a high-IRQL fault. Use it on a VM to create test dumps. [D-official] [36]

**P8.11 Boot-time measurement**
- Diagnostics-Performance/Operational event 100 fields: BootTime, MainPathBootTime, BootPostBootTime (BootTime = MainPath + PostBoot) and BootIsDegradation. Events 101-110 name the culprit (app, driver, service and so on). [D-community, 2016] [37]
- After Win10 20H2, users reported that event 100 was no longer logged. A Microsoft forum moderator reproduced it, and no fix was given. [D-community, MS Q&A 2021-02] [38]
- Read the fields by XML name (`([xml]$e.ToXml()).Event.EventData.Data`), not by position. This is an inference.

### Inferences
- Bugcheck evidence should come from three independent sources: event 1001 (hex code and dump path), Kernel-Power 41 (decimal code), and cdb. When offline, fall back to events 1001 and 41. Run `!analyze -show <code>` locally to get the code name.
- Run cdb with a hard timeout (for example 180-300 s per dump). Use `-logou` and `-xml -xmf` for parsing, `-nosqm -noshell`, and `-y` with an srv* cache on the stick. The first run on a machine downloads ntoskrnl and driver PDBs (tens of MB). Later runs on the same build hit the cache. This is not measured.
- If the output contains "WRONG symbols" or "Probably caused by: ntoskrnl.wrong.symbols.exe", mark the result unreliable. (Common community pattern; no page on this was read.)
- Boot time: use event 100 when it is present and less than 30 days old. Otherwise label it "unavailable". An alternative to evaluate is Win32_OperatingSystem LastBootUpTime, which gives a timestamp, not a duration.

### Gaps
- No source measured how fast Win32_ReliabilityRecords is. The "can be slow" claim is unverified.
- The licensing terms for carrying cdb on a personal stick were not read. The Windows SDK license was not fetched.
- The exact minimal file set for a portable x64 cdb was not found in any source read. Typical candidates are cdb.exe, dbgeng.dll, dbghelp.dll, dbgmodel.dll, symsrv.dll, srcsrv.dll, winext\ext.dll and winxp\*.dll; this list is unverified.
- No source read gives cdb runtime per minidump.
- Whether event 100 is logged on Win11 24H2/25H2 is not established.
- Kernel-dump configs also writing a minidump: not confirmed.
- KarDo/Strider not read.

## Verdicts on [K]/[U] facts

| # | Plan fact | Verdict | Evidence / exact test |
|---|---|---|---|
| 1 | cdb.exe from Debugging Tools for Windows, Windows SDK, personal use [K] | CONFIRMED (source); licensing STILL UNVERIFIED | Source confirmed by [27] [D-official]. Test: read the Windows SDK license text that ships with the installer before copying files to the stick. |
| 2 | `cdb -z <dump> -c "!analyze -v; q"` with a symbol cache on the stick [K, verify P8] | CONFIRMED, with additions | Options from [29], symbol path syntax `srv*<stick>\Symbols*https://msdl.microsoft.com/download/symbols` from [10], kd sample from [30] [D-official]. Add `-y`, `-logou <file>`, `-nosqm`, `-noshell`, and prefer `!analyze -v -xml -xmf <file>` [31]. Test: crash a VM with NotMyFault 0x01 [36], run on the stick online then offline, and compare the parsed fields. |
| 3 | Parse BUGCHECK_CODE, MODULE_NAME, IMAGE_NAME, FAILURE_BUCKET_ID | PARTLY CONFIRMED | MODULE_NAME, IMAGE_NAME and BUCKET_ID are documented [32]. BUGCHECK_CODE and FAILURE_BUCKET_ID are STILL UNVERIFIED in docs. Test: grep the output of a current-version cdb run. Fall back to BUGCHECK_STR / BUCKET_ID. |
| 4 | No internet -> bugcheck code from event 1001 only | CONFIRMED and refined | 1001 has the hex code, parameters and dump path [35]. Event 41 has a decimal code [11]. `!analyze -show` works without symbols for the name. |
| 5 | Win32_ReliabilityRecords [K; can be slow] | Availability CONFIRMED; slowness STILL UNVERIFIED | Client GPO is on by default [5][6]. Data depends on RacTask [7][8]. Test: `Measure-Command { Get-CimInstance Win32_ReliabilityRecords -Filter "TimeGenerated >= '<30d DMTF>'" }` on G16, .153 and .209, and catch "Provider load failure" or 0 rows. |
| 6 | Win32_PnPEntity where ConfigManagerErrorCode != 0 | CORRECTED | Exclude 45 [3] and treat 22 as informational. Use the [1] meanings, not the WMI enum text [4]. If using Get-PnpDevice, add -PresentOnly [9]. |
| 7 | WUA QueryHistory with ResultCode + HResult | CONFIRMED | [12][13][14]. Guard count > 0. Families from [15]. |
| 8 | [U] service ignore list | CORRECTED (starter list available) | Zabbix 28-pattern default [18] plus a trigger-start check [17] plus DelayedAutoStart grace [16][19]. Test: run the audit on the 3 machines and diff the result against the list. |
| 9 | Diagnostics-Performance event 100 boot time [K] | CORRECTED to "unreliable" | Fields confirmed [37]. Reported missing since 20H2 [38]. Test: `Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Diagnostics-Performance/Operational';Id=100} -MaxEvents 5` on each machine, and record whether events exist and their dates. |
| 10 | Kernel-Power 41, EventLog 6008 [K] | CONFIRMED | [11]. Code is decimal, all-zero cases need care. |
| 11 | Minidumps in C:\Windows\Minidump | CONFIRMED, with a caveat | The default is MinidumpDir [33][30], but read the actual path from the CrashControl key and from event 1001. A dump may be Memory.dmp (automatic) [34]. |

## Sources
1. https://learn.microsoft.com/en-us/windows-hardware/drivers/install/device-manager-error-messages | Microsoft | official | updated 2025-07-18 | full problem-code list
2. https://learn.microsoft.com/en-us/windows-hardware/drivers/install/cm-prob-failed-post-start | Microsoft | official | 2025-03 | Code 43 message and fix
3. https://learn.microsoft.com/en-us/windows-hardware/drivers/install/cm-prob-phantom | Microsoft | official | 2025-03 | Code 45 benign
4. https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-pnpentity | Microsoft | official | 2023-11 | properties; stale enum text
5. https://learn.microsoft.com/en-us/previous-versions/windows/desktop/racwmiprov/win32-reliabilityrecords | Microsoft | official (archived) | 2018/2021 | class fields, GPO
6. https://learn.microsoft.com/en-us/previous-versions/windows/desktop/racwmiprov/win32-reliabilitystabilitymetrics | Microsoft | official (archived) | 2018 | stability index
7. https://learn.microsoft.com/en-us/troubleshoot/windows-server/performance/reliability-monitor-shows-no-information | Microsoft | official (archived) | 2026-02-12 | RacTask dependency
8. https://devblogs.microsoft.com/scripting/weekend-scripter-troubleshooting-the-wmi-reliability-provider-for-windows-powershell/ | MS Scripting Guy blog | community-ish | 2010-10-30 | Provider load failure / RacTask
9. https://learn.microsoft.com/en-us/powershell/module/pnpdevice/get-pnpdevice | Microsoft | official | 2025-05 | non-present devices returned by default
10. https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/symbol-path | Microsoft | official | 2025-11-04 | srv*/cache* syntax
11. https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/event-id-41-restart | Microsoft | official | 2026-02-12 | event 41 fields, decimal code
12. https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nf-wuapi-iupdatesearcher-queryhistory | Microsoft | official | 2024-02 | ordering, invalid index
13. https://learn.microsoft.com/en-us/windows/win32/api/wuapi/nn-wuapi-iupdatehistoryentry | Microsoft | official | 2024-02 | history fields
14. https://learn.microsoft.com/en-us/windows/win32/api/wuapi/ne-wuapi-operationresultcode | Microsoft | official | 2024-02 | ResultCode values
15. https://learn.microsoft.com/en-us/windows/deployment/update/windows-update-error-reference | Microsoft | official | 2025-10-02 | HResult families
16. https://learn.microsoft.com/en-us/windows/win32/cimwin32prov/win32-service | Microsoft | official | 2023-11 | StartMode, DelayedAutoStart
17. https://learn.microsoft.com/en-us/windows/win32/services/service-trigger-events | Microsoft | official | 2025-04 | trigger start, sc qtriggerinfo
18. https://raw.githubusercontent.com/zabbix/zabbix/master/templates/os/windows_agent/template_os_windows_agent.yaml | Zabbix | community/vendor | v8.2-0 | 28-pattern exclusion list
19. https://raw.githubusercontent.com/zabbix/zabbix/master/templates/os/windows_agent/README.md | Zabbix | community/vendor | 8.2 | startup macros, 10-min grace
20. https://support.zabbix.com/browse/ZBXNEXT-7023 | Zabbix tracker | community | 2021-2022 | reasons services are legitimately stopped
21. https://omd.consol.de/docs/snclient/checks/commands/check_service_windows/ | ConSol SNClient | community | 2026 | delayed=warn, auto=crit
22. https://learn.microsoft.com/en-us/intune/device-management/tools/deploy-remediations | Microsoft | official | 2026-11-04 | exit-code contract
23. https://learn.microsoft.com/en-us/powershell/dsc/concepts/resources | Microsoft | official | 2022-08 | Test-before-Set
24. https://docs.ansible.com/ansible/latest/playbook_guide/playbooks_checkmode.html | Ansible/Red Hat | community/vendor | current | check/diff mode
25. https://www.usenix.org/conference/osdi-04/automatic-misconfiguration-troubleshooting-peerpressure | USENIX/MSR | academic | 2004 | diagnosis accuracy 12/20
26. https://ar5iv.labs.arxiv.org/html/1711.04030 | Univ. Toronto (Ocasta) | academic | 2017 | cluster rollback, verification limits
27. https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/debugger-download-tools | Microsoft | official | 2025-11-03 | SDK standalone feature
28. https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/ | Microsoft | official | 2025-04-04 | WinDbg app install
29. https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/cdb-command-line-options | Microsoft | official | 2023-11 | cdb switches
30. https://learn.microsoft.com/en-us/troubleshoot/windows-client/performance/read-small-memory-dump-file | Microsoft | official | 2026-02-12 | kd -y/-i/-z sample, Minidump folder
31. https://learn.microsoft.com/en-us/windows-hardware/drivers/debuggercmds/-analyze | Microsoft | official | 2022-12/2024-04 | -xml/-xmf/-show
32. https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/using-the--analyze-extension | Microsoft | official | 2025-03 | output field names and format
33. https://learn.microsoft.com/en-us/troubleshoot/windows-server/performance/memory-dump-file-options | Microsoft | official | 2026-06 | CrashControl values
34. https://learn.microsoft.com/en-us/windows-hardware/drivers/debugger/automatic-memory-dump | Microsoft | official | 2025-07 | automatic dump behaviour
35. https://learn.microsoft.com/en-us/answers/questions/4074933/windows-11-event-id-1001-bugcheck | MS Q&A | community | 2023-12 | 1001 message format, Win11 dump name
36. https://learn.microsoft.com/en-us/sysinternals/downloads/notmyfault | Microsoft Sysinternals | official | 2026-08-12 | test crashes
37. https://eventlogxp.com/blog/windows-boot-performance-diagnostics-1/ | EventLog Expert blog | community | 2016-04-25 | event 100 fields
38. https://learn.microsoft.com/en-us/answers/questions/277066/event-viewer-event-id-100-(diagnostic-performance) | MS Q&A | community | 2021-02 | event 100 missing after 20H2
