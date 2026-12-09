# P6 - Resume after reboot, Operator Decision Queue, Finalize (#30, R2)

Research date: 2026-11-25. Web research only; nothing was run on any machine.
Scope read first: `02_ROADMAP.md` P6 (P6.1-P6.5) and `01_SCOPE_CHART.md` S00, S15, B6.
Labels: [D-official] = Microsoft Learn / Microsoft devblogs / Microsoft spec; [D-community] = GitHub source, blogs, security write-ups.
All PowerShell here is Windows PowerShell 5.1 (the ScheduledTasks module is a CDXML module that ships in Windows and works in 5.1). Nothing cited is PS7-only, except where flagged (PowerShell Workflow is 5.1-only, the reverse case).

## P6.1 - resume.json state (run ID, next stage, results, reboot reasons, resume count)

### Takeaway
Community resume tools put the "where am I" logic in the script, and they protect against loops poorly or not at all. Boxstarter reruns the whole script after each reboot and its reboot code has no counter. So `resume.json` must keep the counter itself, increment it BEFORE work starts, and record the boot it expects, so the tool can tell a real reboot from a plain logon.

### Cited Findings
- Boxstarter's `Invoke-Reboot` arranges the resume by writing `boxstarter-post-restart.bat` into the user's Startup folder. The bat re-imports the module and runs `Invoke-Boxstarter -RebootOk`. The only "count" in the file is `RebootCount 1` for the BitLocker suspension. It has no reboot counter or loop guard. [D-community] — [Boxstarter Invoke-Reboot.ps1](https://github.com/chocolatey/boxstarter/blob/master/Boxstarter.Bootstrapper/Invoke-Reboot.ps1)
- Boxstarter's documented model is "no checkpointing; rerun the whole script, so steps must be idempotent" (search-summary level; the doc page itself returned 404 when fetched, so this is weaker evidence). [D-community] — [Boxstarter Invoke-Reboot.ps1](https://github.com/chocolatey/boxstarter/blob/master/Boxstarter.Bootstrapper/Invoke-Reboot.ps1) (the code shows the "re-invoke the saved script" design)
- Microsoft's own PowerShell resume-at-logon sample (Workflow jobs) does not save stage state in a file. It relies on the Workflow job store, and jobs resume only if the store path matches (same user, elevation and interactive mode). [D-official] — [PowerShell Team blog, 2013-12-23](https://devblogs.microsoft.com/powershell/automatically-resuming-windows-powershell-workflow-jobs-at-logon/)

### Inferences
- Recommended `resume.json` fields beyond the plan's list: `schemaVersion`, `runId`, `machineSerial` (BIOS), `nextStage`, `resumeCount` (incremented and saved BEFORE the resumed stage starts, so a crash inside the stage still counts), `maxResumes` = 3, `armedAtUtc`, `bootTimeAtArm` (Win32_OperatingSystem.LastBootUpTime when the task was armed), `rebootReasons[]` (the pending-reboot keys that were set), `stickVolumeSerial`, `stickMarkerId`, `taskName`, `programDataHashes` (SHA256 of resume.ps1), and `status` (running / awaiting-reboot / complete / gave-up).
- Write it atomically (write `resume.json.tmp`, then Move-Item -Force) so a power loss cannot leave half a file. On parse failure: give up safely (unregister the task, write the summary) rather than loop.
- Use the "awaiting-reboot" state together with the pending-reboot check (P1's CBS/WU keys) to decide whether a logon is a genuine post-reboot resume (see P6.5 Fast Startup).

### Gaps
- No primary source describes MDT/ConfigMgr state handling in a citable way in this pass. Their task-sequence variables and reboot-count patterns were not fetched.
- PSWindowsUpdate's `Invoke-WUJob` task pattern (a task named "PSWindowsUpdate", cleared with `Clear-WUJob`) came up only in search snippets, never read in full, so it is not cited as fact.

## P6.2 - Resume launcher: logon task, highest privileges, find stick by volume serial

### Takeaway
Use `-AtLogOn -User <operator>` + principal `-UserId <operator> -LogonType Interactive -RunLevel Highest`, registered from the already elevated tool. An admin account then gets a full (elevated) token with no UAC prompt, and the console appears in the user's session. The default settings MUST be overridden: by default the task does not start on battery, stops when the machine goes on battery, and is killed after 3 days. The cmdlet has no logon `-Delay`. Use `-RandomDelay`, or set the trigger's `Delay` property, AND make `resume.ps1` poll for the stick.

### Cited Findings: task registration
- `New-ScheduledTaskTrigger` Logon set: `[-RandomDelay <TimeSpan>] [-AtLogOn] [-User <String>]`. `-User` = "the identifier of the user for a trigger that starts a task when a user logs on". The doc's example without `-User` is described as starting "when a user logs on". The cmdlet has NO `-Delay` parameter. (ms.date 2016-12-20, updated 2025-05-14, Server 2025 moniker; the same CDXML module is on client Windows.) [D-official] — [New-ScheduledTaskTrigger](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasktrigger)
- The COM/XML LogonTrigger has a `Delay` property: "the amount of time between when the user logs on and when the task is started", in ISO 8601 form, e.g. `PT5M`. [D-official] — [LogonTrigger.Delay](https://learn.microsoft.com/en-us/windows/win32/taskschd/logontrigger-delay)
- Microsoft's own resume sample uses `New-ScheduledTaskTrigger -AtLogOn -RandomDelay 00:00:55`, `-RunLevel Highest`, and `Unregister-ScheduledTask -Confirm:$false` before re-registering. [D-official] — [PowerShell Team blog, 2013-12-23](https://devblogs.microsoft.com/powershell/automatically-resuming-windows-powershell-workflow-jobs-at-logon/)
- `New-ScheduledTaskPrincipal`: `-UserId` is mandatory in the User set. LogonType values: None, Password, S4U, Interactive, Group, ServiceAccount, InteractiveOrPassword. RunLevel: "Highest. Tasks run by using the highest privileges. Limited. ... (LUA)". [D-official] — [New-ScheduledTaskPrincipal](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtaskprincipal)
- "By default, a task runs with low level privileges when UAC is turned on ... If a task's actions must have elevated privileges to run, then you must set the RunLevel property to TASK_RUNLEVEL_HIGHEST." "From a low privilege process, you cannot register a task with the RunLevel property equal to TASK_RUNLEVEL_HIGHEST." Password/S4U logon types need the "Logon as Batch" right. An INTERACTIVE_TOKEN task registered without credentials gets the credentials of the caller of Connect. [D-official] — [Security Contexts for Tasks (updated 2025-05-12)](https://learn.microsoft.com/en-us/windows/win32/taskschd/security-contexts-for-running-tasks)
- RunLevel "will also be ignored if User Account Control (UAC) is turned off", and is ignored for Builtin\Administrator, LocalSystem and LocalService. [D-official] — [Principal.RunLevel](https://learn.microsoft.com/en-us/windows/win32/taskschd/principal-runlevel)
- Community: a "Run with highest privileges" task launches its program elevated with no UAC prompt. This is widely used, and also documented as a UAC-bypass technique (2017). The page implies non-admins can create such tasks, which contradicts the Microsoft doc above. A reader comment reports a permissions failure. Trust the Microsoft doc: the elevation comes from the token of the account the task runs as. [D-community] — [pentestlab.blog, 2017-05-03](https://pentestlab.blog/2017/05/03/uac-bypass-task-scheduler/)

### Cited Findings: settings defaults that would break the resume
- `New-ScheduledTaskSettingsSet` exposes `-AllowStartIfOnBatteries` and `-DontStopIfGoingOnBatteries` as opt-in switches, so without them the task does not start on battery and stops on battery. "Without the ExecutionTimeLimit setting defined, the time limit set to it's default of three days". MultipleInstances = Parallel / Queue / IgnoreNew. Priority default 7 ("7 and 8 are used for background tasks. Priority levels 4, 5, and 6 are used for interactive tasks"). [D-official] — [New-ScheduledTaskSettingsSet](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasksettingsset)
- `DisallowStartIfOnBatteries`: "The default is True." [D-official] — [TaskSettings.DisallowStartIfOnBatteries](https://learn.microsoft.com/en-us/windows/win32/taskschd/tasksettings-disallowstartifonbatteries)

### Cited Findings: finding the stick by volume serial
- `Win32_Volume.SerialNumber` is `uint32`, "Serial number of the volume. Example: A8C3D032". It also has `DriveLetter` (NULL if there is no letter), `DriveType` (2 = Removable, 3 = Local), `FileSystem`, `Label`, `DeviceID`. The archived page's requirements table says "Minimum supported client: None supported" (Server 2003+, Vds.mof). [D-official] — [Win32_Volume (archived, 2015-08-31)](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/legacy/aa394515(v=vs.85))
- exFAT `VolumeSerialNumber` (boot sector offset 100, 4 bytes): "shall contain a unique serial number ... Implementations should generate the serial number by combining the date and time of formatting ... implementation-specific. All possible values for this field are valid." It is covered by the boot checksum. [D-official] — [exFAT file system specification](https://learn.microsoft.com/en-us/windows/win32/fileio/exfat-specification)

### Inferences
- Reference registration (PS 5.1, run inside the elevated tool):
  ```powershell
  $op   = '<DOMAIN-or-PC>\<user>'   # the interactive operator, see pitfall below
  $act  = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
          -Argument '-NoProfile -ExecutionPolicy Bypass -File "C:\ProgramData\AutoUpdateTool\resume.ps1"'
  $trg  = New-ScheduledTaskTrigger -AtLogOn -User $op
  $trg.Delay = 'PT30S'               # [U] test: property set on the CIM trigger object
  $prn  = New-ScheduledTaskPrincipal -UserId $op -LogonType Interactive -RunLevel Highest
  $set  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
          -ExecutionTimeLimit (New-TimeSpan -Hours 12) -MultipleInstances IgnoreNew -Priority 5
  Register-ScheduledTask -TaskName 'AutoUpdateTool-Resume' -Action $act -Trigger $trg -Principal $prn -Settings $set -Force
  ```
  Do NOT pass `-NonInteractive` (the decision menu needs prompts). Give the full path to powershell.exe and quote the `-File` path.
- Pitfall: the operator identity. If the operator is a standard user who elevates with an admin's credentials, the elevated process's `$env:USERNAME` is the ADMIN, not the person at the desk. The trigger would then wait for the wrong user's logon, and `RunLevel Highest` for a standard user gives no admin token. Take the interactive user from `(Get-CimInstance Win32_ComputerSystem).UserName` and refuse to arm the resume when that account is not a local admin [U].
- With `LogonType Interactive`, the task runs in the operator's own session, so a console window is visible there (unlike Password/S4U "run whether logged on or not", where it is not visible). This is supported by the Workflow sample's "interactive session required" caveat and community reports, but Microsoft does not state it in one sentence. Treat it as [U] until tested.
- The tool's resume is a single long run. The 3-day default limit would rarely bite, but an explicit limit (12 h) is safer. Keep the existing `Global\AutoUpdateTool` mutex as the real single-instance guard. `IgnoreNew` only covers task-started copies.
- Stick search in `resume.ps1`: poll every 5 s for up to about 3 minutes. Match `'{0:X8}' -f $vol.SerialNumber` against `resume.json.stickVolumeSerial`, AND confirm a marker file (for example `<root>\AutoUpdateTool\stick.id` holding a GUID written at first run). The serial is generated at format time and changes whenever the stick is reformatted. All values are valid, so a collision with another stick is improbable but possible, and the marker removes the doubt. If not found: show "Insert the AutoUpdateTool stick", keep polling, and on timeout log it and exit without counting a resume.
- `Win32_Volume` "None supported" on client is an archived-doc artifact. The class is routinely queried on Win10/11, but this is not confirmed here. Fallback: `Get-CimInstance Win32_LogicalDisk` (`VolumeSerialNumber` string) or `cmd /c vol X:`. Use `Get-CimInstance`, which exists in 5.1. `Get-WmiObject` also works in 5.1 but is PS7-absent; irrelevant here.
- Local USB volumes are system-wide, so they are visible to the elevated task. The "drives not visible in an elevated task" problem in forums concerns MAPPED NETWORK drives, not USB volumes (search-snippet level only).

### Gaps
- Whether setting `$trg.Delay = 'PT30S'` on the CIM object is persisted by Register-ScheduledTask was not confirmed from a fetched page. Test: register, then `(Get-ScheduledTask AutoUpdateTool-Resume).Triggers[0].Delay` should equal `PT30S`.
- Reports of Win11 24H2/25H2 logon tasks being delayed or not firing appear only as Microsoft Q&A titles in search results. Not read, not cited.
- Behaviour of the `-User` format for a Microsoft-account-backed local profile (for example `PC\tjc` vs an email address) was not verified. Test: register with `(Get-CimInstance Win32_ComputerSystem).UserName`, log off/on, check Task Scheduler history (event 100/200 in Microsoft-Windows-TaskScheduler/Operational).

## P6.3 - Finalize (S15): restore settings, remove task + ProgramData folder, summary

### Takeaway
Stale artifacts come from cleanup that is skipped on the reboot path or aborted by an exception. Boxstarter's cleanup has exactly those failure modes. So S15 must clean up in `try/finally`, and `resume.ps1` must also remove an orphaned task by itself.

### Cited Findings
- `Cleanup-Boxstarter` removes the Startup bat and the saved script ONLY when not rebooting (`if(!$Boxstarter.IsRebooting)`). It restores autologon values from a backup file, has no try/catch (so an exception stops the remaining steps, for example the autologon restore), and some removals are silent (`-ErrorAction SilentlyContinue`). It removes its scheduled task only in remote sessions. [D-community] — [Boxstarter Cleanup-Boxstarter.ps1](https://github.com/chocolatey/boxstarter/blob/master/Boxstarter.Bootstrapper/Cleanup-Boxstarter.ps1)
- Boxstarter also disables UAC before a reboot and re-enables it only if a flag file exists. This is a security-weakening pattern this tool must NOT copy. [D-community] — [Boxstarter Cleanup-Boxstarter.ps1](https://github.com/chocolatey/boxstarter/blob/master/Boxstarter.Bootstrapper/Cleanup-Boxstarter.ps1)
- Removal pattern: `Unregister-ScheduledTask -TaskName <name> -Confirm:$false`. [D-official] — [PowerShell Team blog](https://devblogs.microsoft.com/powershell/automatically-resuming-windows-powershell-workflow-jobs-at-logon/)

### Inferences
- S15 order: (1) restore run-only settings (each in its own try/catch, each logged); (2) `Unregister-ScheduledTask -TaskName AutoUpdateTool-Resume -Confirm:$false -ErrorAction SilentlyContinue`, then VERIFY with `Get-ScheduledTask -TaskName ... -ErrorAction SilentlyContinue` returning $null; (3) `Remove-Item C:\ProgramData\AutoUpdateTool -Recurse -Force`, then verify; (4) set resume.json `status=complete`; (5) summary.
- Orphan guard in `resume.ps1` (runs before anything else): if the stick's resume.json for this machine is missing, has `status` complete or gave-up, has `runId` different from the ProgramData copy, or `resumeCount >= 3`, then unregister itself, delete the ProgramData folder, log, and exit. That turns a forgotten task into at most one harmless run.
- Give-up path (3 resumes): same cleanup plus `summary.json` with `status=gave-up` and exit code 1 or a documented code.

### Gaps
- Whether a task can unregister itself and delete its own script folder while that script is running (the file is locked by the PowerShell host?) was not verified. Test: in resume.ps1 call Unregister + Remove-Item on its own folder, then check both are gone. Fallback: `cmd /c ping -n 3 127.0.0.1 >nul & rd /s /q "C:\ProgramData\AutoUpdateTool"` spawned detached.

## P6.4 - Operator Decision Queue (numbered console menu; persisted queue.json)

### Takeaway
`$Host.UI.PromptForChoice` works in Windows PowerShell 5.1 and returns the chosen index, but it is awkward for long lists. A `Read-Host` numbered menu with a validation loop is simpler. Both need an interactive console, which the Interactive-logon task provides. They must never be used under `-NonInteractive` or in a non-interactive (S4U/Password) task.

### Cited Findings
- `PromptForChoice(string caption, string message, Collection<ChoiceDescription> choices, int defaultChoice)` returns "The index of the choices element that corresponds to the option selected". defaultChoice: "-1 means 'no default'. Must be a valid index." Listed for package Microsoft.PowerShell.5.1.ReferenceAssemblies (so it applies to 5.1). [D-official] — [PSHostUserInterface.PromptForChoice](https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.host.pshostuserinterface.promptforchoice)
- Interactive logon type tasks get the user's interactive token. Password/S4U tasks run with batch logon (Logon as Batch right). [D-official] — [Security Contexts for Tasks](https://learn.microsoft.com/en-us/windows/win32/taskschd/security-contexts-for-running-tasks)

### Inferences
- Menu: print items `[1]..[n]` with question, options, default and evidence path. `Read-Host 'Choice (number, Enter = skip)'`, then parse with `[int]::TryParse` in a loop. "Skip" leaves the item unanswered, persisted in `queue.json` (with `firstShownRunId` and `timesShown`). Log each answer as `kind=decision`.
- Never auto-apply an item's `default` without the operator. If the console is not interactive (`[Environment]::UserInteractive` is false, or `[Console]::IsInputRedirected`), skip the menu and persist all items.
- Under ARSO (P6.5), the resumed run may start while the session is LOCKED. The menu simply waits until the operator unlocks; no timeout is needed, but log the time the menu was shown and the time it was answered.
- PowerShell 5.1 with `-NonInteractive` makes prompts fail. This is known behaviour, not confirmed from a page fetched here [U]. The task action must not pass `-NonInteractive`.

### Gaps
- No source fetched on PromptForChoice/Read-Host behaviour inside a scheduled-task console specifically. Test: arm the task, log off/on, confirm the menu accepts input and Ctrl+C behaviour is logged.

## P6.5 - Never reboot; message wording; Fast Startup; ARSO

### Takeaway
The message must say "RESTART" (Start > Power > Restart), not "shut down": with Fast Startup (on by default where hibernation is supported), a shutdown is hibernation and some updates do not finish. And because a logon after a Fast Startup boot STILL fires the logon trigger, `resume.ps1` must re-check that pending reboot state has cleared before continuing. ARSO can sign the operator in automatically after a restart and lock the screen, which fires the logon task with nobody watching.

### Cited Findings
- "Windows updates might not be installed ... after you shut down your computer. This behavior occurs when the Fast Startup feature is enabled. This behavior doesn't occur when you restart your computer." "Fast Startup is enabled by default if your computer is capable of hibernation." "In order to make sure pending updates are completed, you have to choose Restart from the Power menu." Applies to Windows 10 all editions; page ms.date 2026-02-12. [D-official] — [Updates may not install with Fast Startup](https://learn.microsoft.com/en-us/troubleshoot/windows-client/deployment/updates-not-install-with-fast-startup)
- ARSO: "After the final Windows Update reboot, the user will automatically be logged in via the Autologon mechanism ... Additionally, the device is locked." The scope table: Windows Update = Yes; `shutdown -g -t 0` = Yes; "User-initiated reboots: Managed devices - No / Unmanaged devices - Yes". Policy text: on non-domain/non-Entra devices "it applies to both Windows Update restarts and user-initiated restarts and shutdowns". "It only occurs if the last interactive user didn't sign out before the restart or shutdown". The policy is "enabled by default" if not configured, but also "In Windows 10, ARSO is ... opted out for Client SKUs". Mode default: "Enabled if BitLocker is on and not suspended", while also "For unmanaged devices, device encryption is used but not required". Supported from Windows 10 1903. Registry: `HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System` `DisableAutomaticRestartSignOn` (1 = disable), `AutomaticRestartSignOnConfig`. Events: LSA/Operational 320/321/322. (ms.date 2025-05-12.) [D-official] — [Winlogon automatic restart sign-on (ARSO)](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/component-updates/winlogon-automatic-restart-sign-on--arso-)
- The ARSO page contradicts itself on client defaults ("enabled by default" vs Windows 10 "opted out for Client SKUs") and on the encryption requirement for unmanaged devices. Recorded as a conflict, not resolved. [D-official] — same page.

### Inferences
- Suggested message (replaces P6.5 text): "Reboot required: <reasons>. Use Start > Power > RESTART (not Shut down). Leave the AutoUpdateTool stick plugged in. After you sign in, the run continues automatically." Optional extra line: "If Windows signs you in automatically and locks the screen, unlock it to see the run."
- Fast Startup trap: after "Shut down" + power on, the operator logs on and the logon task fires, but the pending operations have not completed. `resume.ps1` / S00 must (a) compare `LastBootUpTime` against `bootTimeAtArm`, and (b) re-run the P1 pending-reboot check. If pending state is unchanged, print "Windows was shut down, not restarted: choose Restart", leave the task armed, and do NOT increment `resumeCount` (or count it separately, capped). Otherwise the 3-resume limit can be burned by shutdowns.
- ARSO trap: with ARSO active on these unmanaged home machines, the operator's restart produces an automatic sign-in and lock. The logon trigger fires, and the tool resumes behind the lock screen, including write stages, with nobody watching. This is acceptable for an unattended continue (the operator chose to restart), but the Decision Queue waits, and write stages proceed. If the operator must be present, `resume.ps1` can wait for an unlock first [U]. The S01 BitLocker-OFF rule means the default ARSO mode ("only if BitLocker is on") MAY prevent ARSO on these machines. This is unresolved, given the page's conflict.
- Unexpected trigger sources: any logon of the operator (sign-out/sign-in, Fast Startup boot, ARSO sign-in, fast user switching back) fires `-AtLogOn`. The orphan guard and real-reboot check above make these harmless.
- Win10 vs Win11: the Fast Startup article lists Windows 10 only; Fast Startup is the same feature on Windows 11 (inference). ARSO policy exists from Win10 1903, and the consumer toggle "Use my sign-in info to automatically finish setting up after an update" lives in Settings > Accounts > Sign-in options on both (search-snippet level; the support.microsoft.com page fetched returned unrelated Dynamic Lock content, so it is not cited).

### Gaps
- Whether `LastBootUpTime` changes after a Fast Startup (hybrid) boot was not sourced. Test on the G16: Shut down (Fast Startup on), boot, read `(Get-CimInstance Win32_OperatingSystem).LastBootUpTime`, compare with the time before.
- Actual ARSO behaviour on a BitLocker-off, local/MSA-account Win11 25H2 and Win10 22H2 machine. Test: run a pending-reboot scenario, Start > Restart, check whether the desktop session starts locked and whether LSA/Operational event 320 is logged.
- Community reports (elevenforum, r/sysadmin) on ARSO reopening apps could not be read (HTTP 403).

## Cross-cutting: security of C:\ProgramData\AutoUpdateTool (elevated script at logon)

### Takeaway
ProgramData lets standard users create subfolders and files, and CREATOR OWNER gets full control of whatever a user creates. An admin-created folder still inherits "Users: write (container-inherit)", so users can ADD files there. A folder a user pre-created (squatting) is fully user-controlled. Harden explicitly: verify the owner, replace the inherited ACL, and hash-check `resume.ps1` before the task runs it.

### Cited Findings
- Default C:\ProgramData DACL (Windows 7 listing): SYSTEM Full (CI/OI); Administrators Full (CI/OI); CREATOR OWNER Full (CI/OI, inherit-only); Users Read & Execute (CI/OI); Users Write (container inherit only). Owner: Administrators. (2012.) [D-community] — [Helge Klein, Windows 7 default file system permissions](https://helgeklein.com/blog/windows-7-default-file-system-permissions-listing)
- "%programdata% is writeable by default even by a low-privileged user." (2020; Windows 8.1+ context.) [D-community] — [ZDI, CVE-2020-16939 write-up, 2020-10-27](https://www.zerodayinitiative.com/blog/2020/10/27/cve-2020-16939-windows-group-policy-dacl-overwrite-privilege-escalation)
- Task Scheduler: "Members of the Users group ... can only read, update, delete, and run the tasks that they have created". Administrators/SYSTEM can manage any task, so a standard user cannot edit the admin-registered task itself. [D-official] — [Security Contexts for Tasks](https://learn.microsoft.com/en-us/windows/win32/taskschd/security-contexts-for-running-tasks)

### Inferences
- Hardening steps when arming (all PS 5.1 or icacls):
  1. If `C:\ProgramData\AutoUpdateTool` exists and its owner is not BUILTIN\Administrators or SYSTEM, log a warning, delete it, and recreate it.
  2. `icacls "C:\ProgramData\AutoUpdateTool" /inheritance:r /grant:r "*S-1-5-18:(OI)(CI)F" "*S-1-5-32-544:(OI)(CI)F" "*S-1-5-32-545:(OI)(CI)RX"` (SIDs, so it is locale-independent; removes Users-Write and CREATOR OWNER). Verify with `Get-Acl`.
  3. Copy `resume.ps1`, store its SHA256 in resume.json on the stick. Before launching the stick's `Start-AutoUpdate.cmd`, resume.ps1 can also verify the stick script hashes against the run's SOURCE/hash records.
  4. resume.ps1 must not dot-source or load anything else from ProgramData, and must not use relative paths.
- Residual risk accepted: anyone holding the stick can alter the tool. This is personal use, the stick is physically controlled.
- Windows 10/11 defaults are assumed to match the Win7 listing (the ZDI 2020 statement supports "still writable"). [U] Test: `icacls C:\ProgramData` on Win10 22H2 and Win11 25H2.

### Gaps
- No current (Win10/11) Microsoft page listing the ProgramData default DACL was found. BeyondTrust's task-hardening article appeared in search but was not read.

## Verdicts on [K]/[U] facts and questionable assumptions; source list

### Verdicts table
| # | Plan fact / assumption | Verdict | Evidence / exact test |
|---|---|---|---|
| V1 | P6.2 [K] "trigger at logon of the operator user" | **CONFIRMED with a caveat**: `New-ScheduledTaskTrigger -AtLogOn -User <id>` exists; without `-User` it fires for any user's logon | [D-official] [Trigger](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasktrigger). Caveat: the "operator" must be the interactive user, not the over-the-shoulder admin identity. Test: arm, log off/on, TaskScheduler/Operational event 100 shows the user |
| V2 | P6.2 [K] "run with highest privileges" | **CONFIRMED** for an admin account with UAC on: `-RunLevel Highest` gives the elevated token, no prompt; must be registered from an elevated process; ignored if UAC is off | [D-official] [Security Contexts](https://learn.microsoft.com/en-us/windows/win32/taskschd/security-contexts-for-running-tasks), [RunLevel](https://learn.microsoft.com/en-us/windows/win32/taskschd/principal-runlevel); [D-community] [pentestlab](https://pentestlab.blog/2017/05/03/uac-bypass-task-scheduler/). Not elevated if the operator is a standard user: refuse to arm in that case |
| V3 | Implicit: the task works on a laptop | **CORRECTED**: defaults block start on battery and stop on battery; ExecutionTimeLimit defaults to 3 days | [D-official] [SettingsSet](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasksettingsset), [DisallowStartIfOnBatteries](https://learn.microsoft.com/en-us/windows/win32/taskschd/tasksettings-disallowstartifonbatteries). Must pass `-AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit` |
| V4 | Implicit: a logon delay can be set via the cmdlet | **CORRECTED**: no `-Delay` on the cmdlet; only `-RandomDelay`; COM/XML `Delay` (PT30S) exists | [D-official] [Trigger](https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasktrigger), [LogonTrigger.Delay](https://learn.microsoft.com/en-us/windows/win32/taskschd/logontrigger-delay). Setting `$trg.Delay` is STILL UNVERIFIED: test by reading the trigger back after registering |
| V5 | Visible interactive console window | **STILL UNVERIFIED** (strongly expected with LogonType Interactive) | Test: arm, log on, confirm a powershell window on the desktop and `(Get-Process -Id $PID).SessionId` = the user's session |
| V6 | "finds the stick by VOLUME SERIAL" | **CONFIRMED as workable, with a caveat**: `Win32_Volume.SerialNumber` is a uint32 volume serial; exFAT serial is set at format time from date/time, changes on reformat, uniqueness not guaranteed | [D-official] [Win32_Volume](https://learn.microsoft.com/en-us/previous-versions/windows/desktop/legacy/aa394515(v=vs.85)), [exFAT spec](https://learn.microsoft.com/en-us/windows/win32/fileio/exfat-specification). Add a marker-file GUID check. Test: Get-CimInstance Win32_Volume on Win10 22H2 + Win11 25H2 returns the stick's serial (the doc says "client: None supported") |
| V7 | P6.5 wording "Reboot now" | **CORRECTED**: must say "Restart" (not Shut down); Fast Startup shutdown = hibernation, updates may not complete | [D-official] [Fast Startup KB4011287](https://learn.microsoft.com/en-us/troubleshoot/windows-client/deployment/updates-not-install-with-fast-startup) |
| V8 | "the run continues after you log in" (implies the operator logs in) | **CORRECTED / partly UNVERIFIED**: ARSO may sign in automatically and lock after user-initiated restarts on unmanaged devices, so the run may start behind the lock screen; the default-mode conditions conflict on the doc page | [D-official] [ARSO](https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/component-updates/winlogon-automatic-restart-sign-on--arso-). Test: restart with a pending reboot, check for a locked session and LSA event 320 |
| V9 | "gives up after 3 resumes" counts reboots | **CORRECTED (design)**: logon ≠ reboot (Fast Startup, sign-out/in, ARSO); count only verified post-reboot resumes, increment before work | Inference from V7/V8; Boxstarter has no loop guard [D-community] [Invoke-Reboot.ps1](https://github.com/chocolatey/boxstarter/blob/master/Boxstarter.Bootstrapper/Invoke-Reboot.ps1) |
| V10 | P6.3 "remove the task + ProgramData folder when complete" | **CONFIRMED, plus hardening**: Unregister-ScheduledTask -Confirm:$false; add verify-after-remove + orphan self-removal; Boxstarter's skipped/aborted cleanup is the failure mode to avoid | [D-official] [PS blog](https://devblogs.microsoft.com/powershell/automatically-resuming-windows-powershell-workflow-jobs-at-logon/); [D-community] [Cleanup-Boxstarter.ps1](https://github.com/chocolatey/boxstarter/blob/master/Boxstarter.Bootstrapper/Cleanup-Boxstarter.ps1). Self-delete while running is STILL UNVERIFIED (test in P6.3 Gaps) |
| V11 | Script in C:\ProgramData is safe to run elevated | **CORRECTED**: ProgramData is user-writable (Users Write CI, CREATOR OWNER Full); needs an explicit ACL, an owner check and a hash check | [D-community] [Helge Klein](https://helgeklein.com/blog/windows-7-default-file-system-permissions-listing), [ZDI](https://www.zerodayinitiative.com/blog/2020/10/27/cve-2020-16939-windows-group-policy-dacl-overwrite-privilege-escalation). Test: `icacls C:\ProgramData` on Win10/11 |
| V12 | P6.4 numbered console menu works from the task | **STILL UNVERIFIED** (PromptForChoice API confirmed for 5.1; needs an interactive console; no `-NonInteractive`) | [D-official] [PromptForChoice](https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.host.pshostuserinterface.promptforchoice). Test: resumed run, answer a menu item, confirm `kind=decision` logged |

### Pitfalls and known bugs (summary)
1. Battery defaults (DisallowStartIfOnBatteries = True; stop on battery) silently skip the resume on laptops.
2. 3-day ExecutionTimeLimit default kills long runs.
3. The logon trigger fires on ANY logon, including after a Fast Startup "shutdown" when pending operations have not completed.
4. ARSO auto sign-in + lock: the run starts unattended and behind the lock screen.
5. Over-the-shoulder elevation: `$env:USERNAME` is the admin, not the operator.
6. UAC off: RunLevel ignored (the token is the user's full token anyway if admin).
7. Stale task / infinite loops: Boxstarter has no counter, and its cleanup is skipped on reboot or on exceptions. Use counter-before-work, orphan guard, verify-after-unregister.
8. Don't copy Boxstarter's UAC disable or autologon-with-password approach (B6/security).
9. ProgramData squatting / user-writable subfolders.
10. exFAT serial changes on reformat; use the marker file too.
11. `-NonInteractive` or a non-Interactive logon type breaks the Decision Queue prompts.

### Numbered source list
| # | URL | Publisher | Type | Date | Establishes |
|---|---|---|---|---|---|
| 1 | https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasksettingsset | Microsoft Learn | official | ms.date 2016-12-20, upd. 2025-05-14 | battery switches opt-in; ExecutionTimeLimit default 3 days; MultipleInstances; Priority |
| 2 | https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtaskprincipal | Microsoft Learn | official | 2016-12-20 / 2025-05-14 | UserId, LogonType values, RunLevel Highest/Limited |
| 3 | https://learn.microsoft.com/en-us/powershell/module/scheduledtasks/new-scheduledtasktrigger | Microsoft Learn | official | 2016-12-20 / 2025-05-14 | -AtLogOn -User; -RandomDelay; no -Delay |
| 4 | https://learn.microsoft.com/en-us/windows/win32/taskschd/tasksettings-disallowstartifonbatteries | Microsoft Learn | official | 2018-05-31 | default True |
| 5 | https://learn.microsoft.com/en-us/windows/win32/taskschd/logontrigger-delay | Microsoft Learn | official | 2018-05-31 | logon Delay, ISO 8601 |
| 6 | https://learn.microsoft.com/en-us/windows/win32/taskschd/principal-runlevel | Microsoft Learn | official | 2018-05-31 | HIGHEST; ignored if UAC off |
| 7 | https://learn.microsoft.com/en-us/windows/win32/taskschd/security-contexts-for-running-tasks | Microsoft Learn | official | upd. 2025-05-12 | elevated registration needed; LUA default; task ACLs |
| 8 | https://learn.microsoft.com/en-us/windows-server/identity/ad-ds/manage/component-updates/winlogon-automatic-restart-sign-on--arso- | Microsoft Learn | official | 2025-05-12 | ARSO scope (user-initiated restarts on unmanaged), auto sign-in + lock, policies, events; internal conflicts |
| 9 | https://learn.microsoft.com/en-us/troubleshoot/windows-client/deployment/updates-not-install-with-fast-startup | Microsoft Learn (KB4011287) | official | 2026-02-12 | Shut down + Fast Startup may not complete updates; use Restart |
| 10 | https://learn.microsoft.com/en-us/previous-versions/windows/desktop/legacy/aa394515(v=vs.85) | Microsoft Learn (archived) | official | 2015-08-31 | Win32_Volume.SerialNumber uint32; DriveLetter; "client: None supported" note |
| 11 | https://learn.microsoft.com/en-us/windows/win32/fileio/exfat-specification | Microsoft | official | n/d | exFAT VolumeSerialNumber generated from format date/time |
| 12 | https://learn.microsoft.com/en-us/dotnet/api/system.management.automation.host.pshostuserinterface.promptforchoice | Microsoft Learn | official | upd. 2026-05-05 | PromptForChoice signature; -1 = no default; 5.1 reference assemblies |
| 13 | https://devblogs.microsoft.com/powershell/automatically-resuming-windows-powershell-workflow-jobs-at-logon/ | Microsoft PowerShell Team blog | official | 2013-12-23 | Microsoft resume-at-logon pattern: AtLogOn + RandomDelay + Highest; Unregister -Confirm:$false |
| 14 | https://github.com/chocolatey/boxstarter/blob/master/Boxstarter.Bootstrapper/Invoke-Reboot.ps1 | Chocolatey/Boxstarter (GitHub) | community | current master (read 2026-11-25) | Startup-folder bat resume; no loop guard; BitLocker suspend |
| 15 | https://github.com/chocolatey/boxstarter/blob/master/Boxstarter.Bootstrapper/Cleanup-Boxstarter.ps1 | Chocolatey/Boxstarter (GitHub) | community | current master (read 2026-11-25) | cleanup skipped on reboot path, no try/catch, UAC toggling, autologon restore |
| 16 | https://helgeklein.com/blog/windows-7-default-file-system-permissions-listing | Helge Klein | community | 2012-08/09 | ProgramData default DACL (Users Write CI; CREATOR OWNER Full) |
| 17 | https://www.zerodayinitiative.com/blog/2020/10/27/cve-2020-16939-windows-group-policy-dacl-overwrite-privilege-escalation | Trend Micro ZDI | community | 2020-10-27 | %ProgramData% writable by low-privileged users |
| 18 | https://pentestlab.blog/2017/05/03/uac-bypass-task-scheduler/ | pentestlab.blog | community | 2017-05-03 | highest-privilege task runs elevated with no UAC prompt (and its non-admin claim conflicts with source 7) |

Fetch failures (not cited): boxstarter.org/rebootresume (404); learn.microsoft.com win32-volume new path (404); support.microsoft.com ARSO consumer page (returned unrelated content); elevenforum, digitalcitizen (403); winaero (connection reset); superuser (blocked).
