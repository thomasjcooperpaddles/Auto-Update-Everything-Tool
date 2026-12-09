# Research: WMI repository check and repair (2026-12-04)

Operator: "Yes, research WMI" (candidate 1 in `docs\SIMILAR_TOOLS_2026-12-04.md`;
Tron checks and repairs WMI in its first stage). Research only: nothing is
built yet. Labels as in the scope chart: [D-official] Microsoft docs,
[D-blog] Microsoft support-team blogs (archived), [D-community].

## Why it matters for THIS tool

The tool reads almost everything through WMI/CIM: 122 call sites in 32
modules. These are the ones that come BEFORE any repair could run:

| Stage | WMI use | If WMI is broken |
|---|---|---|
| S00 | USB check (`Get-Partition | Get-Disk`), machine key (`Win32_BIOS`, `Win32_ComputerSystemProduct`) | refuses "not on USB" or no machine key |
| S01 | identity (`Win32_ComputerSystem/BIOS/OperatingSystem`), BitLocker (`Win32_EncryptableVolume`), disks | BitLocker state unknown -> write stages refused |
| S04 | restore point (`Checkpoint-Computer` / `SystemRestore` class) | no restore point -> exit 3, no writes |

So on a PC with a really broken WMI repository the tool stops before it can
repair anything, the WMI repair included. Today it reports this only as
scattered errors from those checks, not as one cause.

## Facts (sources at the end)

1. `winmgmt /verifyrepository [path]` "Performs a consistency check on the WMI
   repository". If the repository is not consistent, WMI returns
   ERROR_INTERNAL_DB_CORRUPTION (1358 = HRESULT 0x8007054E) [D-official]. The
   blog quotes the console text "repository is not consistent" [D-blog]. That
   text is localized, so the tool must decide by the code, not the text.
2. `winmgmt /salvagerepository`: "Performs a consistency check ..., and if an
   inconsistency is detected, rebuilds the repository. The content of the
   inconsistent repository is merged into the rebuilt repository, if it can be
   read." [D-official]
3. `winmgmt /resetrepository`: "reset to the initial state when the operating
   system is first installed. MOF files that contain the #pragma autorecover
   preprocessor statement are restored" [D-official]. Classes from programs
   whose MOFs are not on the autorecover list are lost: "some 3rd party
   products not working until their setup is re-run" [D-blog]. A reader
   reports Hyper-V broke after a rebuild [D-blog comment].
4. `winmgmt /backup <file>` and `/restore <file> <mode>` exist [D-official]:
   a repository backup is the natural before-state for a repair.
5. Microsoft's order [D-blog]: verify -> salvage -> verify again -> only if
   still inconsistent, reset. Before a reset, check that
   `HKLM\SOFTWARE\Microsoft\WBEM\CIMOM` value `Autorecover Mofs` is not empty.
   Reset fails with 0x8007041B -> `net stop winmgmt /y`, then reset again.
6. Do NOT [D-official, D-blog]: delete the repository folder as a first step
   ("can cause damage to the system or to installed applications"); run the
   community "mofcomp every *.mof" loop ("Under almost no circumstance ...":
   uninstall MOFs delete classes, order matters); rebuild just because
   objects.data is 600-900 MB.
7. Symptoms of real corruption [D-blog]: connecting to root\cimv2 or
   root\default fails with 0x80041002 (WBEM_E_NOT_FOUND) or 0x80041010
   (WBEM_E_INVALID_CLASS); `Get-CimClass` 0x8007054E; wbemtest hangs. Application
   log, source Microsoft-Windows-WMI, IDs 28, 65, 5600, 5601, 5614 in the last
   week. 5600 = 0x15E0 = WBEM_MC_REPOSITORY_INCONSISTENT and 5601 = 0x15E1 =
   REPOSITORY_FAILED_TO_START (message codes on the WMI event messages page
   [D-official]; the ID match is my reading of the codes). 65/66 = Windows' own
   AutoRestore from a VSS copy [D-blog], so Windows sometimes repairs it itself.
8. A frequent cause: antivirus scanning of `%windir%\System32\wbem` [D-blog].
   Report only; the tool does not add AV exclusions (that weakens Defender).

## Proposed rule (for the operator to approve)

`wmi-repository-inconsistent`, layer os_integrity, tier auto.

- **Detect (read only, S00, before anything else uses WMI):**
  `winmgmt /verifyrepository`, decided by exit code (0 = consistent;
  1358 / 0x8007054E = inconsistent; exact codes to confirm in the VM).
  Plus a cheap canary: `Get-CimInstance Win32_OperatingSystem` with a 20 s
  limit. Record WMI events 5600/5601/28 from the last 7 days as evidence.
- **Fix (needs an exception, see below):**
  1. `winmgmt /backup <run>\snapshot\wmi_before.rep` (the before-state);
  2. `winmgmt /salvagerepository`;
  3. verify again.
  Never `/resetrepository` automatically: it can break third-party programs
  and has no undo except the backup. If salvage does not make it consistent,
  report "WMI still inconsistent: /resetrepository or a repair install is the
  next step (third-party programs may need reinstalling)" and stop the run's
  write stages, since the restore point cannot be made.
- **Verify:** `/verifyrepository` exit 0 AND the canary answers.
- **Revert:** `winmgmt /restore <backup> 1` (mode: confirm in the VM).
- **Never:** delete the repository folder, mass mofcomp, re-register DLLs,
  add AV exclusions.

**The exception the operator must decide:** the scope rule is "nothing
changes until a verified restore point exists" (B7). But a broken WMI is
exactly what stops the restore point being made. Two options:

- (a) Report only. On a PC with broken WMI the tool stops and says why, with
  the exact commands. This is the safest option and keeps B7 as it is.
- (b) Allow ONE repair before S04: the salvage, with the repository backup
  (`winmgmt /backup`) as its undo, only after `/verifyrepository` says
  inconsistent. This is the same kind of documented exception the scope already
  makes for the WU reset before DISM. Then S04 makes the restore point as
  usual.

My recommendation is (b). The salvage only merges what can be read, it has a
documented backup/restore, and without it the tool cannot help the PCs that
need it most.

## Still unverified (exact tests, all in the VM)

| Question | Test |
|---|---|
| Exit codes of /verifyrepository (consistent / not), /salvagerepository, /backup, /restore; elevation needed? | Run each in the clean test VM elevated (AUT-Runner) and unelevated; record `$LASTEXITCODE` + text |
| How to make an inconsistent repository on purpose (for a broken variant) without making the VM unbootable | VM only: stop winmgmt, damage `%windir%\System32\wbem\Repository\INDEX.BTR` (copy first), start; check whether Windows' AutoRestore (events 65/66) heals it by itself |
| Salvage duration on a normal repository | time it in the VM |
| Does salvage need winmgmt stopped / dependent services (iphlpsvc, etc.) restarted? | watch `sc query` before/after |

## Sources

- winmgmt reference [D-official]: https://learn.microsoft.com/en-us/windows/win32/wmisdk/winmgmt
- WMI event messages [D-official]: https://learn.microsoft.com/en-us/windows/win32/wmisdk/wmi-event-messages
- WMI: Repository Corruption, or Not? [D-blog, 2014]: https://learn.microsoft.com/en-us/archive/blogs/supportingwindows/wmi-repository-corruption-or-not (also https://techcommunity.microsoft.com/blog/askperf/wmi-repository-corruption-or-not/375484)
- WMI: Rebuilding the WMI Repository [D-blog, marked no longer valid, points to the page above]: https://techcommunity.microsoft.com/blog/askperf/wmi-rebuilding-the-wmi-repository/373846
- Resetting WMI repository - dos and don'ts [D-blog, 2018]: https://learn.microsoft.com/en-us/archive/blogs/fieldcoding/resetting-wmi-repository-dos-and-donts
- Are you *sure* you need to rebuild the WMI Repository? [D-blog]: https://docs.microsoft.com/en-us/archive/blogs/gladiatormsft/are-you-sure-you-need-to-rebuild-the-wmi-repository
- Stop hurting yourself with mofcomp loops [D-blog]: https://docs.microsoft.com/en-us/archive/blogs/yongrhee/wmi-stop-hurting-yourself-by-using-for-f-s-in-dir-s-b-mof-mfl-do-mofcomp-s
- Tron (MIT) stage 0 "WMI check/repair" [D-community]: https://github.com/bmrf/tron
