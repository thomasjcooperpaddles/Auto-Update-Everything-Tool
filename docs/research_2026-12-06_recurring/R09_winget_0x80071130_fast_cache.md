# R09 - winget "Fast Cache" error 0x80071130 (recurring item 7)

Researched 2026-12-06, by hand. Weights: [D-official] > [D-blog] >
[D-community]. [P] = project data. [I] = my inference.

## The problem in one line

2026-11-30: `winget export` after the run failed with 0x80071130 "Fast Cache
data not found" while the Store was updating App Installer [P, F28 note].
2026-12-04 c2: `winget list` returned it once right after a good Java install,
so the check called Java missing (F44 added the uninstall-entry fallback).

## The code

`certutil -error 0x80071130` / `net helpmsg 4400` on this PC:
**ERROR_APP_DATA_NOT_FOUND (Win32 4400) "Fast Cache data not found."** It is
not a winget code (winget's own codes are 0x8A15xxxx). Its neighbours 4401-4405
are the same "Fast Cache" family (corrupt, limit exceeded, ...).

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | Windows message table on this PC (`certutil -error`, `net helpmsg`) | D-official | 4400 = ERROR_APP_DATA_NOT_FOUND, "Fast Cache data not found". |
| 2 | [0x00001132 (4402)](https://windows-hexerror.linestarve.com/0x00001132), [0x00001133 (4403)](https://windows-hexerror.linestarve.com/0x00001133) | D-community | APP_DATA_CORRUPT "Fast Cache data corrupt", APP_DATA_LIMIT_EXCEEDED: the code family is an internal Windows app-data cache, not the network. |
| 3 | [Inside MSIX: Package Status (2026)](https://devblogs.microsoft.com/insidemsix/package-status/) | D-blog (MSIX architect) | A package being installed / updated / repaired reports **Servicing / DeploymentInProgress**; Windows checks status before using a package and blocks it while not OK; `Get-AppxPackage` shows it in `Status`. winget is itself the MSIX package Microsoft.DesktopAppInstaller. |
| 4 | [Troubleshooting packaging, deployment and query of Windows apps](https://learn.microsoft.com/windows/win32/appxpkg/troubleshooting) | D-official | Package query / deployment error codes (0x80073CFE repository corrupt, 0x80073D02 resources in use); logs under AppXDeployment-Server. |
| 5 | [KB 4341045 (same topic)](https://support.microsoft.com/en-us/kb/4341045) | D-official | Same guidance in the support KB. |
| 6 | [Modern inbox Store apps troubleshooting guidance](https://learn.microsoft.com/en-us/troubleshoot/windows-client/shell-experience/modern-inbox-store-apps-troubleshooting-guidance) | D-official | Store / AppX operations run in the background (AppReadiness, StateRepository); queries during them can fail transiently. |
| 7 | [winget troubleshooting](https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting) | D-official | Use `--verbose-logs`; logs in DiagOutputDir show the failing call. |
| 8 | [Q&A: Appx error often transient - wait for background registrations, reboot, retry](https://learn.microsoft.com/en-us/answers/a/12323660) | D-community | Same advice for AppX errors during background servicing. |
| 9 | [winget-cli #5253](https://github.com/microsoft/winget-cli/issues/5253) | D-community | winget's cached source index can go missing / unreadable (0x8A15000F) - a different code, same "local cache" area. |
| 10 | [Q&A: winget source reset --force / update](https://learn.microsoft.com/de-de/answers/a/12670239) | D-community | Recovery for a broken local source cache. |
| 11 | [Q&A: winget clean](https://learn.microsoft.com/en-us/answers/questions/3975750/winget-app-installation-fails-because-of-missing-i) | D-community | Clearing winget's cached files fixes missing-data errors. |
| 12 | [Tech Community: winget sources cancelled after a repair install](https://techcommunity.microsoft.com/discussions/windows11/winget-sources-cancelled-system-wide-after-repair-install/4563434) | D-community | Local winget state broke while the CDN was fine: client-side causes are real. |
| 13 | [winhelponline: Get-AppxPackage "database disk image is malformed"](https://www.winhelponline.com/blog/get-appxpackage-database-disk-image-malformed/) | D-community | The AppX StateRepository database can break package queries; rebuild procedure. |
| 14 | [windows-dev-docs #4313: winget hangs scanning ARP](https://github.com/MicrosoftDocs/windows-dev-docs/issues/4313) | D-community | `winget list` enumerates ARP Machine / User scopes plus MSIX packages: many sources can fail. |
| 15 | [winget-cli #5249: ARP ids in winget list](https://github.com/microsoft/winget-cli/issues/5249) | D-community | List matching is not exact; a package can show as ARP\... instead of its id. |

## What this means for us

1. **Both hits came while the Store was servicing packages** [P]: 2026-11-30
   it was updating App Installer itself (winget's own package); in c2 the S10
   Store queue was active (DesktopAppInstaller among the pending items). A
   package in DeploymentInProgress is blocked from use (3). [I] The most likely
   cause: winget ran while its own package, or the app-data store it reads,
   was being updated.
2. **It is transient, not corruption** (8; both runs: the next call worked
   [P]). F28 (export fallback) and F44 (uninstall-entry fallback) handle the
   two places it hit; any other winget call can hit it too.
3. **The tool can see the condition before calling winget**:
   `Get-AppxPackage Microsoft.DesktopAppInstaller` Status != Ok (3).

## Options (operator decides; none built)

| Option | Effect | Scope |
|---|---|---|
| A. Before each winget phase: wait (bounded) while App Installer's package Status is not Ok | avoids the window | code only |
| B. On 0x80071130 from any winget call: wait 30 s, retry once | covers every call, not only export / list | code only |
| C. Let the Store update App Installer first (it is already in the S10 Store step), then start the winget phase | removes the overlap by order | stage order inside S10 |

## Sources (count: 16 distinct pages)
Listed in the table above.
