# Similar tools: what to borrow (2026-12-04)

Operator: "are there any tools out there similar to the tool we are building
(github or otherwise) you can borrow code and lessons from to help improve
this tool?"

Scope check: every candidate below was compared with `01_SCOPE_CHART.md` and
`FEATURE_CANDIDATES.md`. Items the operator already answered "n" (bloat removal
#35 except Norton, cache rebuilds #22, offline scan #12, HTML report #32) are
not proposed again.

## The tools

| Tool | What it is | Licence | Closest to |
|---|---|---|---|
| Tron (bmrf/tron, r/TronScript) | Batch "fix this PC" script in stages 0-8: prep, temp clean, de-bloat, disinfect, repair, patch, optimize, wrap-up | MIT (bundled third-party tools have their own) | The whole tool: staged repair of broken PCs |
| WinUtil (ChrisTitusTech/winutil) | PowerShell GUI: installs, tweaks, "Fixes" (system corruption scan, network reset, NTP, WU reset, winget reinstall) | MIT | S08 repairs, S09 |
| Winget-AutoUpdate, WAU (Romanitho) | winget updates as SYSTEM, allow/block lists (GPO), "mods" hook scripts | MIT | S10 winget, pins.json |
| Intune Remediations collections (aaronparker/remediations, JayRHa/intune-remediation-scripts) | detect script (exit 1 = issue) + remediate script pairs; aaronparker's has Pester tests in CI | per repo (check each) | rules\ detect/fix/verify model |
| Reset Windows Update Tool (ManuelGil; now wureset-tools) | WU component reset | MS-PL (C++ tool), MIT (script) | P12.3 WU reset |
| privacy.sexy (undergroundwires) | privacy script generator, a revert script per setting | AGPL-3.0 | config\privacy.json |

## Lessons that confirm what we already do

- **Time first.** Tron syncs the clock in Stage 0 (prep), before any cleanup
  or repair, with an ordered server list ("2.pool.ntp.org, time.windows.com,
  time.nist.gov"). This matches tonight's operator order (time, then DNS).
  WinUtil's NTP fix does the same `w32tm /config /manualpeerlist ...
  /syncfromflags:MANUAL` + restart + `/resync` as our F41.
- **Restore point + registry backup before changes** (Tron: restore point and
  ERUNT): we already have S04 (restore point, reg export, driver/firewall/DNS
  exports).
- **Dry run** (Tron `-d`): our `-Audit` mode.
- **WU reset: follow Microsoft, not the community.** WinUtil's reset also runs
  regsvr32 re-registration, a winsock reset and a WinHTTP proxy reset. The
  research (P12.3) says to leave those out, and our reset follows Microsoft's
  3-service procedure. No change.
- **detect -> remediate pairs with tests in CI** (Intune collections): this is
  our rule model plus tests\. aaronparker's Pester-per-script layout is a good
  pattern for adding a test with every new rule.

## Candidates to ADD (operator decision; each is a new rule, within #27)

1. **WMI repository check/repair** (Tron Stage 0: "WMI check/repair"). The tool
   depends on CIM everywhere; a broken WMI repository breaks S01-S03 on a
   really broken PC. Read-only detect: `winmgmt /verifyrepository`. Fix
   (Microsoft-documented): `winmgmt /salvagerepository`. Layer: os_integrity,
   before services. Needs its own research note (Microsoft docs, exit codes)
   and a broken-VM variant.
2. **Online disk check** (WinUtil runs `chkdsk /scan /perf` before SFC/DISM):
   `chkdsk C: /scan` is online and read-only; errors -> report (storage tier is
   report-only, guardrail 8) and schedule nothing without the operator. Feeds
   the S02 health gate.
3. **BITS job cleanup in the WU reset** (WinUtil deletes BITS jobs): the
   qmgr*.dat delete we already do covers it. Probably nothing to add; confirm
   in the research note.

## What NOT to borrow

- privacy.sexy code: AGPL-3.0 would apply to the whole tool. Use its per-setting
  documentation as a reference only.
- Tron's disinfect / de-bloat / CCleaner / event-log clearing: out of scope
  (#35, #22) or destroys evidence S03 needs.
- WinUtil `netsh int ip reset` as a routine fix: wipes static IP settings (our
  research P12.6); we keep winsock reset as a gated escalation only.
- pool.ntp.org as a time server: a DNS name (no fixed IP), so it does not help
  when DNS is broken; NIST IPs + time.windows.com stay.

## Using code from them

MIT (Tron, WinUtil, WAU): code may be copied with the copyright + licence
notice kept (put it in the borrowing file's header and in a THIRD_PARTY.md).
MS-PL: allowed, but the MS-PL text must ship with that part. AGPL: no.
Nothing has been copied so far; the lessons above are ideas, not code.

## Sources

- https://github.com/bmrf/tron (README: stages, NTP order, `-d` dry run, MIT)
- https://winutil.christitus.com/code-reference/features/fixes/ (dism, network, update, winget, ntppool pages)
- https://github.com/ChrisTitusTech/winutil (MIT)
- https://github.com/Romanitho/Winget-AutoUpdate (README: block list, mods; MIT)
- https://github.com/aaronparker/remediations ; https://jannikreinhard.com/2023/03/10/endpoint-analytics-remediation-script-community-repository/
- https://learn.microsoft.com/en-us/mem/analytics/remediations (detect exit 1 = issue)
- https://github.com/ManuelGil/Reset-Windows-Update-Tool/wiki (MS-PL) ; https://github.com/wureset-tools
- https://github.com/undergroundwires/privacy.sexy (AGPL-3.0 since 0.12.5)
