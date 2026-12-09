# Code review vs research - 2026-11-26

Scope: every module the tool runs, read line by line, then checked against:
- the takeaways and verdict tables of the research notes (`docs\research_2026-11-25\p00`-`p17`);
- the original scope session (see `SCOPE_COMPARISON_2026-11-26.md`).

Focus:
1. Bugs.
2. Research corrections the code does not follow.
3. Tools that would not do their job.
4. Missing log detail.

Result: **12 finding groups, all fixed**. 16 regression tests (`tests\Review.Tests.ps1`)
plus config tests. Suite **284 / 284 PASS**.

## Findings and fixes

| # | File | Finding | Kind | Fix |
|---|---|---|---|---|
| F1 | Exec.psm1 | A program that closed its output early got a fixed 30 s, not its timeout, then a throw. No event per external program; output lost when a caller gave no artifact folder | bug + logging | Wait the remaining timeout, then tree-kill. Every call logs an `EXEC` event (full command line, exit code + hex, duration, timeout/kill, stderr tail, output file). Output always saved to the run's artifacts |
| F2 | Rules.psm1 | `Add-AutFixHistory` rejected `pending_restart`, so the #21 winsock reset (built earlier today) would crash S08 after a successful reset | bug | Value allowed |
| F3 | Diagnose.psm1 | Dumps only from the minidump folder; P8 verdict 11 also needs the event-1001 path and `MEMORY.DMP`. CrashControl values read unguarded | research + bug | All three sources, minidumps first. Defensive reads. Dump source logged |
| F4 | Snapshot.psm1 | DNS revert with IPv4 DHCP + IPv6 static left IPv4 on OpenDNS. One failing export threw away the report of the others | bug + logging | Always reset, then re-apply static. Each export isolated, with its error text |
| F5 | Dns.psm1 | OpenDNS was never read back from the adapter (P13 rule: apply, then read back) | research | Read back. A mismatch reverts from the snapshot. Read-back logged |
| F6 | WindowsUpdate.psm1, S03, S10, S12 | P14.4 Microsoft Update opt-in was never called, so Office and other Microsoft products were never updated. Microsoft's sample is also not followed: no skip for updates that can ask for input, no solo install of exclusive updates, no rerun on `0x8024200D`. Download result not logged | research | S10 opts in (logged with its revert). Searches use MU when registered. Input-requesting updates skipped. Exclusive updates in their own batch. One rerun. Per-update download result + HRESULT |
| F7 | Winget.psm1 | Module failure swallowed. `-like` threw on app names containing `[`/`]`. No `--log`/`--verbose-logs` (P3 research) | bug + logging | Fallback reason logged. Prefix compare. Per-package verbose winget log |
| F8 | Repair.psm1, S08 | **WU reset that failed half-way left BITS/WU/cryptsvc stopped and the folders renamed (WU broken by its own fix).** A throwing fixer crashed S08 (no revert, kill switch bypassed). `RebootReasons.Add` on `$null` | bug (serious) | `finally` restarts the services. Failure returns revert data. S08 catches fixer, verifier and revert errors (counted, reverted, full detail). List created first |
| F9 | S06, S09, S10, S14, S12 | One section's throw (e.g. the power API) aborted every later write stage, so updates never ran. **S12 splatted `Module` and also passed `-Module`, which throws "bound multiple times" on first run.** | rule + bug | Independent sections isolated (each source, each adapter, each winget package, each defrag volume). Splats fixed. A static test bans the pattern |
| F10 | Cleanup.psm1 | DISM output parsed in the local language | reliability | `/English` on the calls whose text is parsed |
| F11 | Resume.psm1, resume.ps1 | P6 verdict V11 asks for "ACL, owner check, hash check". A file planted earlier in the folder kept its user-writable ACL. resume.ps1 failures were not logged | security + logging | Folder recreated fresh, owner verified, SHA-256 of the copy compared with the stick. resume.ps1 logs every outcome and error |
| F12 | Config, settings.json | `patchmypc` not validated. No `defender_scan`/`winget` timeouts (fell back to 20 min) | config | Validation; explicit timeouts |

## Verified on the G16 after the fixes

Elevated audit run 5 (`logs\DESKTOP-62SE062_20261126-114042`):
- Exit 5; 0 errors, 0 failed checks, 0 failed stages.
- 7 `EXEC` events (every external program with its command line, exit code and duration).
- 16 artifact files.

**It also caught a mistake in fix F6:**
- Windows Update flags 6 of the G16's 7 driver updates `CanRequestUserInput`, yet drivers install silently through WUA.
- Skipping them would have disabled every driver update (#18, #19, P15.5).
- The skip now applies to software updates only.
- A live re-search shows 6 drivers included and the firmware update excluded (B8), as before the fix.

## Checked and matching the research (no change needed)

- **Winget:** exit-code table (40 codes, names identical to research P3); flags; no `--force`; "exit 0 is not proof" verify.
- **Privacy (P13):** AllowTelemetry=1 on Home/Pro; DO=1; sample submission read-only; Copilot app opt-in only; any private server = local DNS (safer reading of verdict 13); 100.64/10 not private.
- **OEM (P15):** corrected Dell codes (1 = reboot, 3000 = service); drivers only (B8); Dell re-scan cycles; revert = delete new package + scan (pnputil will not roll back by re-adding).
- **Repair (P12):** WU reset = bits/wuauserv/cryptsvc only, winsock/ACL/regsvr32 steps omitted; hardware-ID-only driver match; Driver Store keep rules; `w32tm /resync` without `/force`.
- **Snapshot (P2):** restore point verified by description + age + sequence above the pre-run max; frequency value deleted, not reset to 1440.
- **Firewall (P5):** ActiveStore read / PersistentStore write; block disabled, never deleted; inbound never newly allowed.
- **Defender/Norton (P11):** Normal-mode gate; hours-based signature age; update chain; Family first, interactive, tool never types credentials.
- **Resume (P6):** operator-only logon trigger; battery and 3-day defaults overridden; only a real restart counts.
- **Cleanup (P16):** no base reset; profile removed in `finally`; defrag internal HDD only, analysis first.
- **Winbindex (P9):** URL/format, SHA-256-only lookup, cache.
- **Diagnose (P8):** Code 45 excluded, 22 informational; decimal Kernel-Power code; boot time "unavailable".

## Still not proven (needs the VM, D-07)

Every write path above has only been run in Audit mode, where it refuses. The
review fixes to them are covered by static wiring tests and unit tests of
their pure parts. The behaviour on a real change is VM work: A2-A16, P17.3.
