# R04 - S03 security audits take 20-35 min every run (recurring item 11)

Researched 2026-12-06, by hand. Weights: [D-official] > [D-blog] >
[D-community]. [P] = project data. [I] = my inference.

## The problem in one line

S03 = 24-36 min per VM run [P]. Where it goes (PROGRESS.md): the full
integrity scan (DISM /ScanHealth then sfc /verifyonly, in a background job)
1972-2029 s; signature audit 317 s (46-100 s on the host PC, ~7 min in the VM
next to DISM); reliability 31 s; persistence 24 s; DNS 37 s (R03). When the
last full scan is reused, S03 took 5 min instead of 24 [P line 1000].

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [Repair a Windows Image](https://learn.microsoft.com/en-us/windows-hardware/manufacture/desktop/repair-a-windows-image) | D-official | /ScanHealth "will take several minutes"; /CheckHealth only reports whether corruption was already detected (healthy / repairable / non-repairable). |
| 2 | [sfc (Windows commands)](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/sfc) | D-official | /verifyonly scans ALL protected files; /verifyfile checks one file. No partial / incremental mode. |
| 3 | [System File Checker (WFP)](https://learn.microsoft.com/en-ie/Windows/Win32/wfp/system-file-checker) | D-official | SFC is the Windows Resource Protection scan; it compares protected files with the component store. |
| 4 | [Get-AuthenticodeSignature](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.security/get-authenticodesignature) | D-official | When a file is both embedded- and catalog-signed, the catalog signature is used: catalog lookup happens for every Windows file. |
| 5 | [Scripting Guy: Reporting on digitally signed files](https://devblogs.microsoft.com/scripting/?p=86114) | D-blog | Pipeline Get-ChildItem / Get-AuthenticodeSignature is the documented way; no speed options. |
| 6 | [Velociraptor: Verifying executables on Windows](https://docs.velociraptor.app/blog/2021/2021-06-09-verifying-executables-on-windows-1b3518122d3c/) | D-community (vendor) | Catalog verification = hash lookup across the CatRoot catalogs; the expensive part of the check. |
| 7 | [SANS ISC: Digging into Authenticode](https://isc.sans.edu/diary/23731) | D-community | Large-scale signature sweeps are slow; catalog-signed OS files dominate. |
| 8 | [osquery: slow authenticode query](https://chat.osquery.io/t/561785/ua2216wrj-u6efft5fg-regarding-the-slow-authenticode-query-ti) | D-community | Other tools see the same cost. |
| 9 | [Eleven Forum: ScanHealth vs CheckHealth](https://www.elevenforum.com/t/dism-command-to-check-for-corruption-difference-between-scanhealth-and-checkhealth.25111/) | D-community | CheckHealth < 10 s (reads the "corrupt" flag); ScanHealth 13 min on that PC, hashes every component; ScanHealth records its result so a later CheckHealth sees it. |
| 10 | [iTechtics: SFC and DISM tested (2026)](https://www.itechtics.com/sfc-scannow-dism-2026-refresh/) | D-community | Windows 11 on SSD: ScanHealth 3.3-3.8 min, sfc /verifyonly 3.0-3.3 min, RestoreHealth 11-19 min. |
| 11 | [allthings.how DISM guide](https://allthings.how/?p=12648) | D-community | ScanHealth usually 10-30 min depending on the machine. |
| 12 | [Eleven Forum: SFC takes a very long time](https://www.elevenforum.com/t/system-file-checker-sfc-takes-a-very-long-time-to-complete.5612/post-109373) | D-community | 26 min on a slow case; stalls at a few percentages are normal. |
| 13 | [Q&A: first sfc slow after the Feb 2021 update](https://learn.microsoft.com/en-us/answers/questions/266232/windows-10-2021-february-update-now-1st-sfc-scanno) | D-community | The first scan after an update is slower (new components to hash). |
| 14 | Project research p17 (docs\research_2026-11-25) | R | VM timings are not representative of real hardware for disk-bound work. |

## What this means for us

1. **The 33-min scan is a VM number.** The same two scans take ~7 min on a
   real SSD PC (10), 13-30 min on slower ones (9, 11, 12). Our VM runs them on
   a virtual disk on the host SSD while the other S03 checks, WU and Defender
   run (14). The field cost is the first run on each PC; later runs reuse the
   record (CheckHealth + last full scan, already built [P]).
2. **Every VM cycle pays the full scan** because each cycle starts from a
   snapshot with no scan record [P] - a harness effect, not a tool effect. [I]
3. **No faster mode exists in Windows:** sfc has no incremental mode (2),
   CheckHealth only reads a flag (1, 9), ScanHealth hashes everything.
4. **The signature audit's cost is the catalog lookup** per Windows file (4, 6,
   7). Windows system files are already covered by sfc (3) [I]; checking them
   again by signature doubles the work.

## Options (operator decides; none built)

| Option | Effect | Scope |
|---|---|---|
| A. Accept the field time; measure S03 on a real PC once (first and second run) | real numbers instead of VM numbers | no code |
| B. Harness: seed the integrity record in the snapshot for rounds that do not test integrity | VM cycles ~25 min shorter | dev only |
| C. Signature audit: skip files Windows marks as OS binaries (IsOSBinary) under System32 / WinSxS, which sfc covers | fewer catalog lookups | report scope change for #9 |
| D. Signature audit: cache verdicts by path + size + last-write time between runs | second runs near zero | small code |

## Sources (count: 14)
Listed in the table above.
