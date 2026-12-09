# Scope proof in the VM (started 2026-12-07)

Operator 2026-12-07: "keep testing different aspects of the tool, fixing them,
and moving forward, until i tell you to stop. First prove that every aspect of
the tool as outlined in the scope works; then start breaking things and making
sure the tool can adapt to various issues to get them back to normal."

Evidence = events.jsonl of every VM run so far (D:\VMs\results\AUT-Win11-*),
counted per feature on 2026-12-07 01:40. "Proven" = the stage ran in -Auto in
the VM and logged the result; "partly" = ran, but the case that matters never
came up; "no" = never ran in the VM.

## Features (01_SCOPE_CHART section 3)

| # | Feature | VM proof so far | Round that proves it |
|---|---|---|---|
| 1 | app list export before / after | proven (21 runs) | every cycle |
| 2 | pins | **no** | r23-pin-store-off |
| 3 | running-app deferral | partly (2 skips, no deferral to the end seen) | r21-running-apps |
| 4 | Patch My PC | **no**: not on the stick (D-06, operator) | blocked on D-06 |
| 5 | Store apps | proven (41) | every cycle; r23 (Store off by policy) |
| 7 | firewall reconcile | proven (12 fixed: profiles); rules of an updated app partly | r21 / reg-apps-older |
| 8, 9, 13, 14 | integrity, signatures, persistence, tamper audits | proven (S03 every run) | every cycle |
| 11 | Winbindex lookup | **no** event ever | fx-3-dism (tampered calc.exe) - check; else a new variant |
| 15 | Defender update + quick scan | proven; scan outcome fixed tonight (R08) | r5, every cycle |
| 17 | BitLocker refusal | **no** refusal run (only "passed") | g1 gate G6 |
| 18 | blue-screen analysis | partly (no crash ever planted) | r11-crashes |
| 19 | Device Manager fixer | **no** | r12-device |
| 20 | Driver Store cleanup | partly (found, never removed a package) | r12 / later variant with old drivers |
| 21 | network repair / DNS | proven (S04 fixed, S09) | r5 (dead DNS) |
| 23, 24, 25 | RAM / battery / disk trend reports | proven (report only) | every cycle |
| 27 | repair guardrails | proven (S08 fixed / failed with revert) | every broken round |
| 28 | restore point | proven (and r6 abort exit 3) | every cycle; R02 fixes tonight |
| 29 | logging / measurements | proven | every cycle |
| 30 | resume after reboot | proven (14 resumes) | every cycle with a restart |
| 35 | Norton removal | **no** (skipped: no Norton in the VM) | needs a Norton installer (download: operator approval) |
| 36 | privacy | proven (444 touched, S12 read-back) | every cycle |
| 37 | USB must be present | **no** real stick run: every run used -DevMode from C:\ | g1 gates G1 + G5 (virtual USB stick, no dev mode) |
| 38 | baseline apps | proven (62 fixed) | every cycle |

## Exit codes (scope 10.4)

| Code | Proof |
|---|---|
| 0 / 1 | proven (cycles, resume legs) |
| 2 refused | **no** VM proof | g1: not on USB, not elevated, restart pending, BitLocker |
| 3 aborted | proven (c3, r6: restore point) | r11 (health gate) |
| 4 internal error | unit tests only (Guard tests) | - |
| 5 audit | proven (every audit leg) | g1 G5 from the stick |

## Order of the proof rounds (test-plan.json)

1. r5-clock-15h, fx-3-dism, r21-running-apps (tonight: the research fixes)
2. g1 start gates (new harness: dev\vm\gates\Invoke-AutGateTests.ps1)
3. r23-pin-store-off, r22-winget-source, r12-device, r11-crashes
4. then the breaking rounds: r9, r10, r7, and new variants (see TEST_ROUNDS)

Results per round go in D:\VMs\results\AUT-Win11-Test\live\findings.md
(CYCLE SUMMARY) and the table above is updated.
