# R11 - winget fails when offline (0x8A15004B) (recurring item 6)

Researched 2026-12-06, by hand. Weights: [D-official] > [D-blog] >
[D-community]. [P] = project data. [I] = my inference.

## The problem in one line

2026-11-28: S04 aborted every write stage because `winget export` failed
offline (dead DNS); 2026-11-29: the S10 winget section ran offline and failed
(F16). Fixes: export failure no longer aborts S04 (the uninstall-registry list
is saved instead), S10 winget skips when offline. Not seen again: FIXED.

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [winget returnCodes.md](https://github.com/microsoft/winget-cli/blob/master/doc/windows/package-manager/winget/returnCodes.md) | D-official (Microsoft repo) | 0x8A15004B = APPINSTALLER_CLI_ERROR_FAILED_TO_OPEN_ALL_SOURCES "Failed to open one or more sources"; 0x8A150045 = SOURCE_OPEN_FAILED; 0x8A15000F = SOURCE_DATA_MISSING. (The old learn.microsoft.com returnCodes URL now returns 404.) |
| 2 | [winget Settings.md](https://github.com/microsoft/winget-cli/blob/master/doc/Settings.md) | D-official (repo) | `source.autoUpdateIntervalInMinutes` (default 5; 0 = never): a source is refreshed from the network when it is USED and older than the interval. |
| 3 | [winget source command](https://learn.microsoft.com/en-us/windows/package-manager/winget/source) | D-official | Default sources `winget` (CDN index) and `msstore` (live Store service); `source update` / `reset` need the network. |
| 4 | [winget export](https://learn.microsoft.com/en-us/windows/package-manager/winget/export) | D-official | Export matches installed apps against the sources (`--source` limits it to one source); it therefore opens the sources. |
| 5 | [winget troubleshooting](https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting) | D-official | `--logs` / `--verbose-logs` show which source failed. |
| 6 | [FileWave: WinGet return codes](https://kb.filewave.com/books/microsoft-windows-package-manager-winget/page/troubleshooting-errors-with-winget) | D-official (vendor) | Same code table; 0x8A15004B = one or more sources could not be opened. |
| 7 | [winget-cli #4385 "Failed in attempting to update the source: winget"](https://www.github.com/microsoft/winget-cli/issues/4385) | D-community | Source update failures without network / as a non-admin. |
| 8 | [Eleven Forum: failed in attempting to update the source](https://www.elevenforum.com/t/failed-in-attempting-to-update-the-source-winget.10288/post-218418) | D-community | Only a working route to the CDN (VPN in that case) fixed it. |
| 9 | [Tech Community: updating source winget cancelled](https://techcommunity.microsoft.com/discussions/windows-management/updating-source-winget-cancelled/3684186/replies/3684351) | D-community | Source refresh is cancelled when the CDN cannot be reached; commands then fail. |
| 10 | [Tech Community: winget sources cancelled after a repair install](https://techcommunity.microsoft.com/discussions/windows11/winget-sources-cancelled-system-wide-after-repair-install/4563434) | D-community | Same symptom with a broken local network stack. |
| 11 | [Q&A: winget source reset --force, then update](https://learn.microsoft.com/de-de/answers/a/12670239) | D-community | Reset clears the local index - it does not help offline. |
| 12 | [winget-cli #3068](https://github.com/microsoft/winget-cli/issues/3068) and [#2114](https://github.com/microsoft/winget-cli/issues/2114) | D-community | Source-open errors on list / upgrade when sources are unreachable (titles from the issue list). |
| 13 | [Gist: "Problem: winget"](https://gist.github.com/t-mat/84e8d15dca3f5af2ce9bd728a642b2fe) | D-community | Collected winget source failures and their codes. |

## What this means for us

1. **The code means "a source could not be opened"** (1, 6): with no network the
   `msstore` source (a live service) and a stale `winget` index cannot open
   (2, 3, 9). Any winget command that opens sources can fail offline, not just
   export (4).
2. **The two fixes match the sources**: do not depend on winget for the
   before-state (the registry list is the same information [P]); skip winget
   work when offline. Both have held since 2026-11-29 [P].
3. [I] Other offline-time winget calls (e.g. a post-install `winget list` check)
   would hit the same code; F44's uninstall-entry fallback already covers the
   list check.

## Options

None needed. Keep as FIXED; if it recurs, add `--source winget` to read-only
winget calls so a dead `msstore` alone cannot fail them [I, untested].

## Sources (count: 15 distinct pages)
Listed in the table above.
