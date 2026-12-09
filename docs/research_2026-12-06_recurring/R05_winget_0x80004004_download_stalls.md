# R05 - winget installs aborted (0x80004004) / downloads that stall (recurring item 8)

Researched 2026-12-06, by hand. Weights: [D-official] > [D-blog] >
[D-community]. [P] = project data. [I] = my inference.

## The problem in one line

2026-12-02 capps: K-Lite machine scope -> 0x80004004 (retry without --scope
worked). 2026-12-04 c2: PowerToys download stalled at 285 / 308 MB for 20 min,
then the any-scope retry installed it. The tool has no "no progress" limit for
a winget download (operator question open).

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [winget settings command](https://learn.microsoft.com/en-us/windows/package-manager/winget/settings) | D-official | `network.downloader`: `do` (Delivery Optimization, the default, may be set by Group Policy) or `wininet`. `network.doProgressTimeoutInSeconds` = "seconds to wait without progress before fallback" (no default stated on Learn). |
| 2 | [winget-cli doc/Settings.md](https://github.com/microsoft/winget-cli/blob/master/doc/Settings.md) and [mirror](https://www.mintlify.com/microsoft/winget-cli/configuration/settings) | D-official (repo) | Same settings; doProgressTimeoutInSeconds default 60, range 1-600; settings.json is per user (LocalState of the App Installer package). |
| 3 | [winget-cli #4648 "Delivery Optimization service download timeout"](https://github.com/microsoft/winget-cli/issues/4648) | D-community (Microsoft repo, maintainers answer) | Large downloads freeze with the DO downloader and never recover (Ctrl+C needed); `winget download` freezes the same way. Switching to `wininet` fixed it; a later proxy bug (#4695) broke the WinINet path until fixed. Microsoft: downloads come from the publisher's URL. |
| 4 | [Troubleshoot Delivery Optimization](https://learn.microsoft.com/en-in/windows/deployment/do/delivery-optimization-troubleshoot) | D-official | `Get-DeliveryOptimizationStatus` = live snapshot of every DO job (BytesFromHttp, BytesFromPeers, status); the way to see whether a DO job is moving. |
| 5 | [Monitor Delivery Optimization](https://learn.microsoft.com/windows/deployment/do/waas-delivery-optimization-monitor) | D-official | Same job fields; per-file progress readable without the app. |
| 6 | [Delivery Optimization FAQ](https://learn.microsoft.com/windows/deployment/do/waas-delivery-optimization-faq) | D-official | DO falls back to the CDN / HTTP when a cache is unavailable; DO is used by WU, Store and other Microsoft clients. |
| 7 | [Collecting DO logs the easy way (Windows IT Pro blog)](https://techcommunity.microsoft.com/blog/windows-itpro-blog/collecting-delivery-optimization-logs-the-easy-way/4547884) | D-blog | Support bundle: DO logs, service state, performance snapshot. |
| 8 | [winget troubleshooting](https://learn.microsoft.com/en-us/windows/package-manager/winget/troubleshooting) | D-official | Logs under DiagOutputDir; `--verbose-logs` for details; repair via the Microsoft.WinGet.Client module. |
| 9 | [FileWave: troubleshooting errors with WinGet](https://kb.filewave.com/books/microsoft-windows-package-manager-winget/page/troubleshooting-errors-with-winget) | D-official (vendor) | 0x8A150008 = download failed (publisher URL), 0x8A150011 = hash mismatch; a winget code is 0x8A15xxxx - 0x80004004 is NOT a winget code. |
| 10 | [UpdateHub #1641: Unknown error (0x80004004)](https://www.github.com/NexovaDev/UpdateHub/issues/1641) | D-community | 0x80004004 while installing through winget 1.7 in another front end. |
| 11 | [allthings.how: winget 0x80d03002 fix](https://allthings.how/winget-0x80d03002-error-on-windows-11-fix/) | D-community | DO-path failures; fix = `"downloader": "wininet"`. |
| 12 | [Patch My PC: DO troubleshooting journey](https://patchmypc.com/blog/delivery-optimization-autopilot-troubleshooting-journey/) | D-community (vendor) | Stuck DO job showed BytesFromHttp = 0: the DO job status shows a stall directly. |
| 13 | [Intune: stuck at downloading, file size 0 (Q&A)](https://learn.microsoft.com/en-us/answers/a/1375181) | D-community | DO-based app downloads stall with no error; restarting DoSvc / falling back to HTTP clears it. |
| 14 | [winget-cli #4703 stuck at installing dependencies](https://github.com/microsoft/winget-cli/issues/4703) | D-community | winget has open "stuck" bugs with no internal timeout (title from the issue list; thread not read). |

## What this means for us

1. **The stall is a known winget/DO behaviour** (3, 11-13): a large download
   on the DO path can freeze and never return. winget's own guard is the
   DO no-progress fallback (1, 2); #3 shows it does not always save the run.
2. **0x80004004 is E_ABORT, not a winget code** (9). It came from the
   installer / download being aborted; the tool's retry without --scope is
   the right recovery and worked both times [P].
3. **The tool can see progress without guessing:** the DO job list (4, 5) gives
   bytes per job; the winget temp download file grows on the WinINet path [I].
   Either is a real "no progress for N minutes" signal, the same idea as the
   DISM activity test (R01).
4. **wininet is a supported, documented setting** (1) but per user and it
   changes the customer's winget settings file - a change outside the run.

## Options (operator decides; none built)

| Option | Effect | Scope |
|---|---|---|
| A. No-progress limit for winget: kill + retry once when neither the DO job bytes nor the download file grew for 10 min | no more 20-min stalls; retry is already built | code; B11 untouched (only the tool's own winget) |
| B. Run winget with a run-only settings file that sets `downloader: wininet` for the retry only | retry avoids the DO path | changes a user file during the run; must be restored (S15) |
| C. Leave as is (the retry already recovers) | 20 min lost per stall | none |

## Sources (count: 15 distinct pages)
Listed in the table above.
