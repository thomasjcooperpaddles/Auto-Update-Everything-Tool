# R06 - "Copilot" appears as a new program during S10 and is logged as failed (recurring item 12)

Researched 2026-12-06, by hand. Weights: [D-official] > [D-blog] >
[D-community] (press articles count as community). [P] = project data.
[I] = my inference.

## The problem in one line

Every run since 2026-12-04: S10 Baseline event kind=failed, target "Copilot",
"new program appeared during the update stage although the tool installs only
the baseline list". The same runs' Store timeline [P] shows
`Microsoft.Copilot_8wekyb3d8bbwe Pending 0%` / `ReadyToDownload` in the Store's
own update queue next to Calculator, Camera, Weather etc. So the package comes
from Windows' Store queue, not from winget or the tool's list.

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [FAQ: deploying the Microsoft 365 Copilot app](https://learn.microsoft.com/microsoft-365/copilot/faq-deploy-microsoft-365-copilot-app) | D-official | The Microsoft 365 Copilot app auto-installs on Windows devices with commercial Microsoft 365 desktop apps (Current / Monthly Enterprise channel); not in the EEA; admins opt out in the M365 Apps admin center. A second, different "Copilot". |
| 2 | [Message center MC1152323 (history)](https://mc.merill.net/message/MC1152323) | D-official (mirror of Microsoft's notice) | Auto-install started Oct 2025, paused Dec 2025 / Mar 2026, set to resume June 2026 unless the admin opted out. |
| 3 | [Windows IT Pro blog: removing default Store packages](https://techcommunity.microsoft.com/blog/windows-itpro-blog/-/4463835) | D-blog | Policy "Remove default Microsoft Store packages from the system" (Enterprise / Education 25H2) - preinstalled Store apps are a managed list of their own. |
| 4 | [The Register: KB5053598 removed the Copilot app](https://www.theregister.com/2025/03/17/copilot_windows_update/) and [Windows Central: fix returns devices to the original state](https://www.windowscentral.com/software-apps/windows-11/microsoft-just-fixed-this-windows-11-bug-but-i-bet-you-wish-it-hadnt) | D-community (press quoting Microsoft's release-health note) | Microsoft called the Copilot app's removal by an update a bug and put the app back: Windows treats the Copilot app as part of the default app set it maintains. |
| 5 | [Windows Latest: RemoveMicrosoftCopilotApp policy](https://www.windowslatest.com/2026/05/24/windows-11-now-lets-you-remove-microsoft-copilot-app-with-group-policy) | D-community | Group Policy / CSP RemoveMicrosoftCopilotApp (Windows AI): one-time uninstall on Pro / Enterprise / Education only, if not launched for 28 days and not user-installed. |
| 6 | [Tom's Hardware: admins can uninstall Copilot](https://www.tomshardware.com/software/windows/admins-finally-get-the-power-to-uninstall-microsoft-copilot-on-windows-11-pro-enterprise-and-edu-versions-devices-must-meet-specific-conditions-to-allow-the-removal-of-the-ai-app) | D-community | First in Insider build 26220.7535; no Home edition support. |
| 7 | [Petri: new policy to remove Copilot](https://petri.com/windows-11-admins-remove-copilot-policy/) | D-community | Same conditions; users can reinstall it. |
| 8 | [Neowin: the removal policy is "kind of bad"](https://www.neowin.net/editorials/microsofts-group-policy-to-remove-copilot-in-windows-11-is-kind-of-bad/) | D-community | Reports updates have put the app back. |
| 9 | [Eleven Forum: uninstall or reinstall the Copilot app](https://www.elevenforum.com/t/uninstall-or-reinstall-copilot-app-in-windows-11.26200/) | D-community | Package id Microsoft.Copilot_8wekyb3d8bbwe; removable with `winget uninstall Microsoft.Copilot_8wekyb3d8bbwe`; reinstall from the Store. |
| 10 | [Microsoft Q&A: Copilot app removed / reinstall](https://learn.microsoft.com/en-us/answers/a/12441685) | D-community | Store app; can be downloaded again from the Store at any time. |
| 11 | [BleepingComputer: Microsoft stops force-installing the M365 Copilot app](https://www.bleepingcomputer.com/news/microsoft/microsoft-stops-force-installing-the-microsoft-365-copilot-app/amp/) and [PCWorld: force install again after a pause](https://pcworld.com/article/3160796/microsoft-is-force-installing-m365-copilot-again-after-a-brief-pause.html) | D-community | The M365 Copilot rollout has started and stopped more than once: "new Copilot" can appear on any run. |
| 12 | [Tom's Hardware: force-install, no opt-out for personal users](https://www.tomshardware.com/software/microsoft-office/microsoft-will-force-install-the-copilot-ai-app-for-users-with-desktop-versions-of-365-apps-like-word-and-excel-coming-october-with-no-way-to-opt-out-for-personal-users) | D-community | Home users with Microsoft 365 desktop apps get it with no opt-out. |
| 13 | [NinjaOne: uninstall or reinstall the Copilot app](https://www.ninjaone.com/blog/how-to-uninstall-or-reinstall-the-copilot-app/) | D-community (vendor) | Two packages exist: Microsoft Copilot (Store) and Microsoft 365 Copilot. |

## What this means for us

1. **Windows delivers it; the tool cannot prevent it and should not.** The
   Microsoft Copilot app is a default Store app Windows maintains (3, 4, 9),
   and the Microsoft 365 Copilot app is pushed to PCs with Microsoft 365
   desktop apps (1, 2, 11, 12). B14 (update only, report new programs, never
   remove) is right; the only fault is the word "failed".
2. **The Home edition has no supported way to stop it** (5, 6, 12). The tool
   already sets TurnOffWindowsCopilot (the legacy sidebar) and keeps
   copilot.app opt-in [P]: correct per the sources.
3. **The Store queue already tells us the source.** [P] The S10 Store timeline
   lists Microsoft.Copilot as a queued Store item before it appears. [I] A new
   program whose package was in the Store's own queue, or that matches a
   known Windows-delivered name (Microsoft Copilot, Microsoft 365 Copilot), is
   "delivered by Windows", not an unexplained install.

## Options (operator decides; none built)

| Option | Effect | Scope |
|---|---|---|
| A. New programs that came from the Store queue / Windows (Copilot, M365 Copilot) are reported as kind "info" with the source named, not "failed" | the run result stops showing a false failure | B14 wording kept (still reported, not removed) |
| B. Leave as is | a "failed" line on every run | none |
| C. Remove it with winget | against B14 and the operator's 2026-11-27 rule | not recommended |

## Sources (count: 16 distinct pages)
Listed in the table above.
