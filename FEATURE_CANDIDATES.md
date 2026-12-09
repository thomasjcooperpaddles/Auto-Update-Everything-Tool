# Feature Candidates - Decision Record

Offered 2026-11-25. Answered by the operator 2026-11-25 (answers quoted
verbatim). The resulting behaviour is specified in `01_SCOPE_CHART.md` section 3.

| # | Feature | Decision | Operator answer (verbatim) |
|---|---|---|---|
| 1 | App list export before every run | Y | "y" |
| 2 | Pin list | Y | "y" |
| 3 | Running-app deferral | Y | "y" |
| 4 | Patch My PC Home Updater as 2nd source | Y | "y" |
| 5 | Microsoft Store apps | Y | "y" |
| 6 | Installer cache on NAS | N -> Home Network project H-1 | "n for now. scope creep - lets build that on the home network seperate from this tool. extract that as a scope clause for a different project and outside the scope of this particular project." |
| 7 | Firewall reconcile | Y | "y, find and open unless the firewall has manually been set to block- open if new, blocked if already blocked." |
| 8 | DISM + sfc verify-only | Y | "y" |
| 9 | Signature audit | Y | "y" |
| 10 | Personal baseline on NAS | N -> H-2 | "n - append to 6, outside scope for another dedicated project." |
| 11 | Winbindex lookup | Y | "y, grain of salt on results. list and ask for user interaction." |
| 12 | Offline WinPE scan | N | "n" |
| 13 | Persistence audit | Y | "y" |
| 14 | Tamper-settings audit | Y (report only) | "y - grain of salt; do nothing, sometimes work software or custom configuration is user made." |
| 15 | Defender update + quick scan | Y | "y" |
| 16 | Secure Boot certificate status | N | "n" |
| 17 | BitLocker | Y (refuse to run) | "y - refuse to run if bitlocker is enabled. demand bitlocker be turned off." |
| 18 | Blue-screen analysis | Y | "y" |
| 19 | Device Manager fixer | Y | "y" |
| 20 | Driver Store cleanup | Y | "y" |
| 21 | Network repair + DNS | Y (extended) | "y, set DNS to openDNS if not assigned to local network DNS already." |
| 22 | Cache rebuilds | N | "n" |
| 23 | RAM speed | Y | "y" |
| 24 | Battery health | Y | "y" |
| 25 | Disk health trend | Y | "y" |
| 26 | Win10 end-of-support status | N | "n" |
| 27 | Repair guardrails | Y | "y" |
| 28 | Restore point | Y (extended) | "y, make restore point before any changes are made." |
| 29 | Before/after measurement + logs | Y (extended) | "y, and keep detailed logs of everything touched, found, and fixed." |
| 30 | Resume after reboot | Y | "y" |
| 31 | Machine history on NAS | N -> H-3 | "n, append to 6." |
| 32 | HTML report | N | "n" |
| 33 | Tool self-integrity | N | "n" |
| 34 | Self-update from NAS | N -> H-4 | "n, append to 6." |
| 35 | Bloatware removal | N, Norton exception | "n, some machines require bloatware. this is for manual user deletion. HOWEVER, any norton products will get auto removed after the diagnosis." |
| 36 | Privacy / telemetry | Y (maximum) | "y, maximum privacy enabled." |
| 37 | Remote run over SSH | N (USB required) | "n, make it so usb must be present to run." |
