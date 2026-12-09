# Build vs. original scope - 2026-11-26

Source compared against: the Claude Code session **"Computer auto-updater
project scope"** on this PC (2026-11-25, transcript `60fb0ef3-...jsonl`).
It holds:
- the operator's original requirements (messages 1, 3 and 4);
- the 37-item feature list and the operator's Y/N answers (message 5).

Every item was checked against the code in `src\`, not against the docs.

Status key:
- **BUILT**: in the code and exercised.
- **BUILT (write)**: in the code, tested only for its Audit refusal; the real run waits for the VM (D-07).
- **GAP FIXED TODAY**: was missing from the code; built today.
- **AGREED CHANGE**: the plan changed the request and the operator accepted the plan.

---

## 1. Original requirements (messages 1, 3, 4)

| Requirement (operator's words, shortened) | Where | Status |
|---|---|---|
| Probe hardware, configuration, drivers, software | S01 identity/disks/encryption, S02 health, S03 events/devices/services/WU history/persistence | BUILT (audit ran on the G16 4 times) |
| Find updates for all of them and apply silently, like `-y` | S10: winget `--silent`, Patch My PC, Store scan, Windows Update, OEM driver tools, WU drivers | BUILT (write) |
| No AI model in the middle | Rule engine (`rules\core-v1.json`), fixed fixer list | BUILT |
| Read the error log, decide the basic fix from known common faults | S03 rule matching -> Fix Plan; S08 fix -> verify -> revert | BUILT (plan built on the G16: 1 auto fix); fixes are write |
| Thumb drive, plug in, it runs | USB-only guard, `Start-AutoUpdate.cmd`, self-elevation, resume after restart | BUILT (USB refusal tested; stick test needs a stick) |
| Independent of Windows Update / Dell / IBM tools, but can pull their installers and drivers | Uses WUA, DCU, HPIA, Thin Installer, all run by this tool | AGREED CHANGE: the plan drives these tools rather than replacing them |
| winget first (built in) | winget is the first S10 source | BUILT (write) |
| Patch My PC autonomously | S10 `Invoke-AutPatchMyPcSection` | GAP FIXED TODAY (see 3) |
| Windows Update automated | `Install-AutUpdates` (WUA COM) | BUILT (write) |
| Diagnostics automated | S02/S03 | BUILT |
| Configure performance, fix log errors before updating | S06 (perf) and S08 (repair) both run before S10 | BUILT (write) |
| Quick cleanup (disk cleanup, defrag) before anything else | Temp cleanup + SSD TRIM early (S06); Disk Cleanup + defrag at the END (S14), after verify | AGREED CHANGE (scope v0.2: updates can create the errors that need Windows.old) |
| Health checks + diagnosis before any repair | S02 -> S03 -> S08 order; health gate makes the run report-only | BUILT |
| Basic performance repairs before advanced repairs | S06 before S08 | BUILT (write) |
| No Disk Cleanup while errors may need Windows.old | S12 verify -> S13 gate -> S14 | BUILT (gate parsers tested on real DISM output) |
| Steam-like integrity check of Windows files | DISM CheckHealth/ScanHealth, `sfc /verifyonly`, signature audit, Winbindex | BUILT (ran on the G16: component store "Repairable") |
| Ignore this machine's state as a design input | Hand-off `do_not` list | Followed |

## 2. The 37 features

| # | Item | Answer | Where | Status |
|---|---|---|---|---|
| 1 | Export the app list before every run | Y | S04 `apps_before.json` (`winget export`) | BUILT (write) |
| 2 | Pin list | Y | `config\pins.json`, `Get-AutWingetPlan` | BUILT |
| 3 | Open app -> update at the end, never force-close | Y | S10 deferred list, retried at the end, skipped if still running | BUILT (write) |
| 4 | Patch My PC `/s` as second source | Y | S10 + `StoreApps.psm1` | **GAP FIXED TODAY** |
| 5 | Store apps through winget | Y | MDM `UpdateScanMethod` (winget msstore is unreliable for Store apps, research P4.4) | BUILT (write); method changed by research |
| 6 | NAS installer cache | N | out of scope (home-network project) | correctly absent |
| 7 | Firewall: open if new, keep blocked if blocked | Y | S11 cases A-D | BUILT (write); Patch My PC changes now feed it too |
| 8 | Read-only DISM + SFC | Y | S03 | BUILT, ran |
| 9 | Signature audit | Y | S03 | BUILT, ran (fixed 6 misreadings today) |
| 10 | NAS hash baseline | N | - | correctly absent |
| 11 | Winbindex, grain of salt, ask the user | Y | S03 + Decision Queue | BUILT (live fetch 3c still needs an OK) |
| 12 | Offline integrity scan | N | - | correctly absent |
| 13 | Persistence audit | Y | S03 | BUILT, ran (84 items) |
| 14 | Tamper audit, report only | Y | S03 | BUILT, ran |
| 15 | Defender update + quick scan before repairs | Y | S07 (before S08) | BUILT (write) |
| 16 | Secure Boot certificates | N | - | correctly absent |
| 17 | Refuse when BitLocker is on | Y | S01 gate | BUILT, ran (G16 decrypted: passed) |
| 18 | Blue-screen analysis linked to a driver update | Y | S03 dump analysis + `Resolve-AutBugcheckDriver`; S10 prioritises | **GAP FIXED TODAY** (analysis existed; the driver/device link and S10 priority did not) |
| 19 | Fix Code 28/10/43 devices with a WU driver | Y | rules `dev-*` -> `device_rescan_wu_driver` | BUILT (write) |
| 20 | Remove old driver packages | Y | S08 Driver Store (dry-run count first) | BUILT (write) |
| 21 | Network repairs: DNS flush, time resync, network reset | Y | rules `net-*`; OpenDNS rule in S09 | flush + resync BUILT (write); **network reset GAP FIXED TODAY** |
| 22 | Rebuild Search/icon/Store caches | N | - | correctly absent |
| 23 | RAM below rated speed | Y | S02 | BUILT, ran |
| 24 | Battery health | Y | S02 | BUILT, ran (44.8 % wear) |
| 25 | Disk health trend | Y | S02 + stick history | BUILT, ran |
| 26 | Win10 end-of-support | N | - | correctly absent |
| 27 | Repair guardrails | Y | S03 Fix Plan + S08 (preconditions, overlap, bottom-up, verify/revert, kill switch) | BUILT (unit-tested); live = write |
| 28 | Restore point first; lift the 24 h limit for the run | Y | S04 (B7 gate) + run-only `RestoreFrequency`, restored in S15 | BUILT (write) |
| 29 | Detailed logs of everything touched, found, fixed | Y | `events.jsonl`; full error detail added today | BUILT, ran |
| 30 | Resume after reboot | Y | S15 resume task + `resume.ps1` | BUILT (write) |
| 31 | NAS run history | N | - | correctly absent (stick-local state only) |
| 32 | HTML report | N | - | correctly absent |
| 33 | Self-integrity + code signing | N | `RELEASE.json` is an audit list only, not a runtime check | correctly absent |
| 34 | Self-update from the NAS | N | - | correctly absent |
| 35 | Bloatware list N, BUT Norton auto-removed after diagnosis | N/Y | S05 after S03 | BUILT (write; needs a VM with Norton) |
| 36 | Maximum privacy | Y | S09 + `config\privacy.json` (44 settings) | BUILT (write); plan ran on the G16 |
| 37 | Remote over SSH N; USB must be present | N/Y | S00 USB-only guard | BUILT, tested |

## 3. Gaps found and fixed today

1. **#18 crash -> driver link.** Scope 4 and P8.10 say the dump's faulting image is
   "mapped to the owning driver package and device". P15.6 says S10 updates for it
   are prioritised. The code parsed `IMAGE_NAME` and stopped there.
   - Now `Resolve-AutBugcheckDriver` maps image -> kernel driver service -> devices with their hardware ids.
   - S03 logs the link and carries it over a restart.
   - S10 puts matching WU drivers first. When no newer driver is offered, it says so.
   - Tests: 5, including a live read that resolves `ACPI.sys`.
2. **#4 Patch My PC.** S10 only logged "skipped" even when the tool was carried.
   - Now a hash-verified portable copy runs with `settings.json` `patchmypc.args`.
   - The default is `/silent`: Patch My PC's own v5 task uses it, per vendor-staff logs. The v4-era FAQ says `/s`.
   - Success is judged by uninstall-registry versions before and after, not by the exit code.
   - Changed apps feed the #7 firewall reconcile.
   - Tests: 3.
3. **#21 network reset.** The `winsock_reset` fixer was in the schema but had no code and no rule used it.
   - Now S08 runs `netsh winsock reset` last, and only when the no-internet rule's DNS flush did not restore the connection.
   - It is report-only when a static IPv4, VPN or virtual adapter exists. On the G16 it would only report: ProtonVPN, Tailscale and VirtualBox adapters are present.
   - It needs a restart; S12 verifies after the resume.
   - `netsh int ip reset` is never run: it wipes static IP settings.
   - Tests: 3.

## 4. What is still not proven (not a gap in the code; needs the VM or the operator)

- **Write paths:** every write path has only been run in Audit mode, where it refuses. The real runs are A2-A16 on the VM (D-07).
- **Patch My PC's v5 switch:** `/silent` is documented only by vendor-staff forum logs. The first VM run confirms it. If it is wrong, change `config\settings.json`.
- **Crash analysis needs cdb on the stick.** Without it, the #18 link can't be made: event 1001 has no driver name.
- **A0.3 live:** declining the UAC prompt needs a machine with default UAC.

Result: 27 of the 37 items have a Y part: 25 answered Y, plus #35 (Norton
removal) and #37 (USB must be present). 24 of those were fully in the code
before today. 3 had a missing piece (#4, #18, #21), now built. The 10 N items
are correctly absent.
