# R02 - S04 restore point hangs / times out while Windows servicing is busy (recurring item 2)

Researched 2026-12-06, by hand. Weights: [D-official] Microsoft / vendor docs >
[D-blog] > [D-community]. [P] = project run data. [I] = my inference.

## The problem in one line

Checkpoint-Computer (or the wait before it) loses to Windows' own servicing:
2026-11-29 re-tests #1/#2 (query hung, create did not return in 15 min),
2026-12-04 c3 (retry hung 900 s), 2026-12-06 r6 (wait 20 + 15 min, timed out
twice) -> the run aborts under B7 every time.

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [Restore points (Win32 SR)](https://learn.microsoft.com/en-us/windows/win32/sr/restore-points) | D-official | System Restore creates a restore point by itself before every Windows Update install, automatic or manual. So a busy WU is, by design, also a System Restore client. |
| 2 | [SRSetRestorePointW](https://learn.microsoft.com/en-us/windows/win32/api/srrestoreptapi/nf-srrestoreptapi-srsetrestorepointw) | D-official | Creating a point "takes a full snapshot of the registry and other system databases". Default: skipped (returns success with the OLD sequence number) if any point exists from the last 24 h; SystemRestorePointCreationFrequency = 0 turns the skip off, N = N minutes. |
| 3 | [Nested calls to SRSetRestorePoint](https://learn.microsoft.com/en-us/windows/win32/sr/nested-calls-to-srsetrestorepoint) | D-official | A nested BEGIN does not create a new point; every BEGIN_NESTED needs its END or "the application cannot create new restore points". |
| 4 | [Checkpoint-Computer (PS 5.1)](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.management/checkpoint-computer?view=powershell-5.1) | D-official | Uses SystemRestore.CreateRestorePoint with BEGIN_SYSTEM_CHANGE; since Windows 8 at most one per 24 h unless the frequency value is changed; client OS only. |
| 5 | [CreateRestorePoint method (SystemRestore WMI)](https://learn.microsoft.com/en-us/windows/win32/sr/createrestorepoint-systemrestore) | D-official | S_OK on success, else a WinError.h COM code. No timeout parameter: the caller must bound it (we do, F19). |
| 6 | [MS-FSRVP 2.2.4 Error Codes](https://msdn.microsoft.com/en-us/library/b45c794e-9362-42b7-80c6-7dae3382acf0) and [State Transitions in Shadow Copy Providers](https://msdn.microsoft.com/en-us/library/aa384620(v=vs.85).aspx) | D-official | Only ONE shadow copy set can be in creation at a time (StartSnapshotSet..DoSnapshotSet); a second requester gets VSS_E_SNAPSHOT_SET_IN_PROGRESS 0x80042316 and should wait and retry. |
| 7 | [Event ID 12289 - VSS operations](https://learn.microsoft.com/en-us/previous-versions/windows/it-pro/windows-server-2008-R2-and-2008/ee264206(v=ws.10)) | D-official | Generic VSS error event; the inner code says which part failed. |
| 8 | [System Restore points are disabled (troubleshoot)](https://learn.microsoft.com/en-us/troubleshoot/windows-client/deployment/system-restore-points-disabled) and [KB 3209726](https://support.microsoft.com/en-us/kb/3209726) | D-official | Updates / upgrades can switch protection off; the tool must re-check it each run (it does: p02). |
| 9 | [Veeam KB1784](https://www.veeam.com/kb1784), [Macrium KB](https://kbx.macrium.com/macrium-reflect-x/vss-error-vss-e-snapshot-set-in-progress), [BackupAssist BA917](https://www.backupassist.com/support/en/knowledgebase/BA917-Volume-Shadow-Copy-Error-0x80042316-snapshot-set-in-progress.html), [NetApp](https://docs.netapp.com/us-en/snapmanager-hyper-v/reference-backup-fail-with-the-error-shadow-copy-creation-is-already-in-progress.html) | D-official (vendor) | 0x80042316 in practice = another VSS job is running; Macrium/BackupAssist name "Windows Updates are currently running" as a cause; fix = wait, retry. |
| 10 | [Dell: Reset Volume Shadow Copy Service](https://www.dell.com/support/kbdoc/en-us/000216324/reset-virtual-shadow-copy-service) | D-official (vendor) | Restarting VSS or Windows often clears a stuck VSS state temporarily. |
| 11 | [Win11 VSS snapshot fails with volsnap semaphore timeout (Q&A, 2026)](https://learn.microsoft.com/en-us/answers/questions/5784764/win11-vss-snapshot-creation-fails-with-volsnap-sem) | D-community | 25H2: System Restore "hangs indefinitely"; volsnap event + 0x80070079; disk load named as a cause. |
| 12 | [Cannot enable System Restore - VSS problem (Q&A)](https://learn.microsoft.com/en-us/answers/questions/2193665/cannot-enable-system-restore-possible-vss-problem) | D-community | First check = `vssadmin list writers` (all Stable); fixes: re-register VSS, last resort a WU "Reinstall now". |
| 13 | [TheWindowsClub: Windows Modules Installer restore point](https://www.thewindowsclub.com/windows-modules-installer-system-restore-point-fails) | D-community | TiWorker makes the "Windows Modules Installer" restore point before installing updates - the same name our 2026-11-29 runs saw. |
| 14 | [Eleven Forum: restore point creation frequency](https://www.elevenforum.com/t/change-system-restore-point-creation-frequency-in-windows-11.3613/post-71152) | D-community | Default skip = 1440 min; 0 = no restriction for every caller, not only ours. |
| 15 | [Q&A: auto restore point before updates](https://learn.microsoft.com/en-us/answers/questions/4068760/auto-create-restore-point-automatically-just-befor) | D-community | Users confirm WU makes its own points before updates; some report updates purge older points. |

## What this means for us

1. **It is a documented lock, not a bug.** VSS lets one snapshot set be created
   at a time (6, 9); WU asks System Restore for its own point before installing
   (1, 13). A busy WU therefore blocks or delays ours by design. Waiting longer
   has failed three times [P]; the sources also say only "wait and retry".
2. **Our frequency = 0 makes it worse during the run.** [I] The value is
   machine-wide (2, 14): while it is 0, every WU install in the run may make its
   own full snapshot (no 24-h skip), each one taking the VSS lock again. We set
   it for our point and put it back at the END of the run (Snapshot.psm1
   Restore-AutRestoreFrequency via the run-only settings).
3. **A Windows restore point made after the tool started and before its first
   change already protects the pre-tool state.** [I] Source 1: WU makes one
   just before it installs. If S04 finds such a point (created after the run
   started, verified listed), it covers the same state ours would. B7 says "a
   restore point before the first change" - it does not say whose.
4. **We cannot tell which lock we hit.** On a timeout the tool records no VSS
   evidence. Sources 7, 11, 12 point to `vssadmin list writers`, System Restore
   event 8193 and VSS 12289 / volsnap events as the way to tell.

## Options (operator decides; none built)

| Option | Effect | Scope |
|---|---|---|
| A. Accept a restore point made by Windows after the run started (and before the tool's first change) as the B7 point | r6-type aborts end without waiting | needs an operator ruling on B7 wording |
| B. Put SystemRestorePointCreationFrequency back right after our point is verified, not at run end | WU no longer makes extra points during S10 | inside B7, code only |
| C. On timeout save `vssadmin list writers`, SR 8193 / VSS 12289 / volsnap events to the artifacts | tells "VSS busy" from "VSS broken" | read only |
| D. Pause WU before the restore point (open proposal) | removes the competition | B7 conflict (a change before the point) |

## Sources (count: 20 distinct pages)
Listed in the table above.
