# Auto-Update-Everything-Tool

A Windows 10/11 maintenance tool that runs from a USB stick: it checks a PC,
makes a verified restore point, then repairs and updates what is already on
the system (Windows Update, winget apps, Store apps, drivers straight from the
PC maker, Defender, time and DNS, cleanup), logging every change with a way to
undo it. Windows PowerShell 5.1, no installs beyond a small baseline app list.

- Start here: `00_README.md`, scope: `01_SCOPE_CHART.md`, roadmap: `02_ROADMAP.md`.
- How to run it: `docs/OPERATOR_GUIDE.md` (`Start-AutoUpdate.cmd -Audit`, then `-Auto`).
- Build a stick: `src/build/Build-Release.ps1 -Target <empty folder> -Version <v>`.
- Checks before any release: `src/build/Test-Parse.ps1`, `Test-Json.ps1`,
  `Test-Static.ps1`, `Test-Smoke.ps1`, `src/tests/Run-Tests.ps1`.
- `src/dev/` is the test harness (VirtualBox VMs); it is not shipped.
- Latest status: `docs/PROGRESS.md`.
