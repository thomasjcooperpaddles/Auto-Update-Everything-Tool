# AutoUpdate Tool - Project Index

Location: `D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\`
Status 2026-12-01: **Alpha built: every stage S00-S15 in code (P0-P16), 331/331 unit tests pass. The write paths run in the test VM (D-07: `AUT-Win11-Test`, broken-PC batches 1-4 and the baseline-apps batch); fixes F1-F31 are made, F29-F31 and the restart-detection fix are not yet proven in a VM cycle. Current state and next steps: `docs/PROGRESS.md` (top). Not run on a real PC or a USB stick yet.**
Rules: `D:\AI\TechSupportCHAT\MASTER_INSTRUCTIONS_v5.txt` governs how work is done.

## Documents (authority order: higher wins on conflict)

| File | What it is |
|---|---|
| `01_SCOPE_CHART.md` | WHAT the tool does: boundaries, all 37 feature decisions, stage specs, behaviour specs, logging, layout |
| `02_ROADMAP.md` | WHEN/HOW MUCH: phases P0-P17, tasks, acceptance tests, open decisions |
| `03_BUILD_PROCESS.md` | HOW Claude builds it: session start, task loop, phase gate, coding/testing standards |
| `04_OUT_OF_SCOPE_HomeNetworkServices.md` | The separate project for NAS-based features (H-1 to H-4) |
| `FEATURE_CANDIDATES.md` | Decision record with the operator's verbatim answers |
| `docs\RESEARCH_2026-11-25.md` | Research report, all phases P0-P17: corrections, confirmed facts, unverified items with exact tests, sources (official + community). Read the current phase's section before starting it |
| `docs\research_2026-11-25\` | The 18 per-phase research notes behind the report |
| `_superseded\` | Earlier drafts (v0.2) and the pre-research v1.0 of 00/01/02, kept for history. Not authoritative |

All project documents live in this folder. Nothing for this project is kept on C:.

## One-paragraph summary

A USB-only PowerShell 5.1 tool for the operator's personal Windows 10/11
machines. It refuses to run without the stick, elevation, and BitLocker off.
It diagnoses read-only (health, logs, blue screens, integrity, signatures,
persistence, tampering) and takes a verified restore point plus a full
snapshot. Then it removes Norton, applies quick performance fixes, updates
Defender and scans, and runs guarded advanced repairs. It applies maximum
privacy and the OpenDNS rule, updates apps (winget -> Patch My PC -> Store),
Windows and drivers, and reconciles firewall rules. Finally it verifies,
cleans up only once verified, and logs everything it found, touched and fixed.
No AI model in v1.

## Open decisions (operator)

| ID | Question | Default until answered |
|---|---|---|
| D-01 | Your manual routine on a machine today (feeds basic performance + rules) | scope S06 list only |
| D-02 | OpenDNS on laptops: a static DNS persists, overriding Pi-hole at home and breaking captive portals. Research: keep report-only; or make OpenDNS the Pi-hole's upstream | desktops apply; laptops report only |
| D-03 | Does an encrypted EXTERNAL drive block the run? **ANSWERED 2026-11-26 [OP]: no, report only** | no |
| D-04 | Privacy boundary: location services; Defender sample submission. Research: laptops can block app location but keep the system service (VM test) | location off; sample submission unchanged |
| D-05 | Windows feature upgrades. Research: exclusion is safe; 26H2 package KB5121794 now offered to 24H2 and 25H2 | excluded |
| D-06 | Patch My PC v5 install (+ .NET 8) on each machine. Research: an official portable v5 exists; one VM test decides | decide after the P4.1 spike |
| D-07 | Disposable test machine / VM for write testing. Research ranking: VirtualBox on the G16 first (see roadmap) | none yet: blocks every write-stage test |
| D-08 | `git init` this folder (local only). **ANSWERED 2026-11-26 [OP]: no git** | not created |

## Risks raised once (operator decision stands)

- **BitLocker refusal (#17):** turning encryption off removes theft protection
  (relevant to the roaming G16). Full decryption can take hours. Win11 Home
  often turns Device Encryption on automatically, so the tool will refuse on
  many machines until the operator decrypts them.
- **Firewall "open if new" (#7):** case C creates an outbound allow for a
  brand-new app that a firewall manager had blocked. Inbound is never opened.
- **Norton (#35):** no documented silent removal; it needs at least one
  interactive step (two, plus possibly two restarts, when Norton Family is
  installed, since Family asks for the parent account password) and always
  needs a restart. Norton Password Manager data lives in the Norton account.
  [corrected 2026-11-25 by research]
- **Maximum privacy (#36):** Home/Pro can't go below "Required" diagnostic
  data. Feature updates can reset settings, so every run re-checks.

## Phase status

| Phase | Status |
|---|---|
| P0 Foundation | built; self-elevation PASS; A0.3 + stick tests pending |
| P1 Preflight | built; elevated acceptance runs pending |
| P2-P16 | built 2026-11-26 (all stages S00-S15); unit suite 331/331 (2026-12-01); write paths exercised in the test VM since 2026-11-27 (see `docs/PROGRESS.md`) |
| P17 | VM integration cycles running (harness in `src\dev\vm\`); release build and stick acceptance tests not started |

Morning test plan (historical, 2026-11-26): `docs/MORNING_TESTS_2026-11-26.md`.

Alpha scope [OP 2026-11-26]: P0 + P1 now (read-only, testable on the G16);
P2-P3 after a test VM exists. USB-stick acceptance tests (A0.1-A0.4) wait until
the operator has a spare stick; until then all runs use dev mode.
