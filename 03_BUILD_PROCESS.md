# 03 - Build Process Guide

AutoUpdate Tool | Version 1.0 | 2026-11-25

This is the procedure Claude follows for every session and every change in
this project. It applies `MASTER_INSTRUCTIONS_v5.txt` to this codebase. Where
this guide and the master instructions disagree, the master instructions win,
and this file gets corrected.

---

## 1. Session start (every session)

1. Read `00_README.md` (status, current phase, open decisions).
2. Read the CURRENT phase section of `02_ROADMAP.md` and the scope sections it
   references in `01_SCOPE_CHART.md`. Not the whole set unless needed.
3. Read `docs\PROGRESS.md` (created in P0): last completed task, failures
   carried forward, what is next.
4. Restate in 3-5 lines: phase, last done, next task, blockers.
5. Confirm with the operator before acting (master 1.4).
6. Say which operating mode each step uses (master 1.1-1.3):
   - **Local direct**: Claude runs commands on the G16 dev box. UNELEVATED only;
     Claude cannot elevate.
   - **Operator-elevated local**: Claude writes a script file; the operator runs
     it elevated on the G16 and Claude reads its log file.
   - **SSH direct**: .153 (`microdell`, key `id_ed25519_win150`, the session is
     elevated [I .153 handoff 2026-10-04]). READ-ONLY audit runs only. Its role
     is undocumented and it runs KeePass, so writes need explicit operator
     approval per run.
   - **Paste mode**: Precision 7560 (off-LAN), and anything the operator runs by
     hand. PowerShell single-line rule (master 3) applies to anything pasted
     into a console.
   - **VM**: the disposable test machine (D-07) for all write-phase testing.

## 2. The task loop (every task, e.g. P3.8)

```
 1 RESTATE   Reread the task text + linked scope section from the FILE (master 4 spec
             restatement rule). Quote paths/flags/codes from the file, never memory.
 2 VERIFY    For every [K] or [U] fact the task depends on: verify it first.
             Order: Microsoft/vendor docs -> the tool's own --help / Get-Help on the
             test machine -> a read-only probe. Record the outcome in the doc with [V]/[D]
             and a date. If it contradicts the plan: stop and tell the operator.
 3 DESIGN    State the function signatures, inputs, outputs, log events, failure modes
             in 5-15 lines in chat before writing code, if the task is non-trivial.
 4 WRITE     Code into files under src\ (never pasted into a console; master 9.1, 9.11).
 5 PARSE     build\Test-Parse.ps1 on the changed files. Must be clean (master 9.10).
 6 JSON      build\Test-Json.ps1 if any JSON changed (master 9.12).
 7 UNIT      Run tests\ for the module (captured outputs as fixtures; no live writes).
 8 AUDIT RUN Run the stage in -Audit on G16 (and .153 for read stages). Read the WHOLE
             events.jsonl and artifacts before concluding (master 9.3).
 9 AUTO RUN  Write stages only: on the VM, never on a real machine first.
10 VERIFY    Prove the effect with a read-back (master 10.5): "exit 0" is not proof.
11 RECORD    Update PROGRESS.md: done, evidence (log path), failures + why (master 13.6).
             Update any doc fact that turned out wrong in the same session (master 10.6).
12 REPORT    To the operator: what was done, what the evidence shows, what is next.
```

One task at a time. No task starts while the previous one has a failing step.

## 3. Phase gate (end of every phase)

A phase is DONE only when ALL hold:
- [ ] every task in the phase is complete in PROGRESS.md with its evidence path;
- [ ] every acceptance test (A<phase>.n) passed, each with its log path recorded;
- [ ] Test-Parse and Test-Json are clean over the whole tree;
- [ ] every [K]/[U] fact the phase used is now [V] or [D], or explicitly accepted as a risk by the operator;
- [ ] the docs match the code (scope/roadmap updated where the build changed the design);
- [ ] audit runs on the real test machines produced no unexplained findings;
- [ ] the operator has reviewed the summary and signed off;
- [ ] commit (if git was approved, D-08), on the operator's word, message `P<n>: <title>`.

Write behaviour moves from `-Audit` to `-Auto` for a stage ONLY at its phase
gate, and only for that stage.

## 4. Coding standard (Windows PowerShell 5.1)

Target runtime: **Windows PowerShell 5.1** (`powershell.exe`), present on every
Win10/11. Not PowerShell 7.

### 4.1 Language rules
- No PowerShell 7 syntax: no `??`, `?.`, ternary `? :`, `&&`/`||` pipeline chains, `-Parallel`, `ConvertFrom-Json -AsHashtable` (master: PS notes).
- No invented pseudo-methods (`:NewLine`, `:Escape`, `:NewGuid`, `:Round`, `:IsNullOrWhiteSpace`, `:ToInt32`): use real .NET calls, e.g. `[guid]::NewGuid()`, `[math]::Round()`, `[string]::IsNullOrWhiteSpace()` (master 9.9).
- `Set-StrictMode -Version 2.0` at the top of every module; `$ErrorActionPreference = 'Stop'` inside functions, with explicit try/catch around every external effect.
- Never `2>$null`, `-ErrorAction SilentlyContinue` or `| Out-Null` on a diagnostic. Errors are logged, not hidden (master 9.2). `SilentlyContinue` is allowed only on presence tests whose result is checked on the next line, with a comment saying so.
- Never truncate output before parsing (master 9.3). Display truncation only in the console summary.
- External tools always go through `Invoke-AutTool` (argument arrays, full capture, exit-code map). No `Invoke-Expression`. No string-built command lines.
- Exit codes are interpreted per tool convention (master 9.6): robocopy 0-7, MSI 3010/1641, winget HRESULTs, DCU table, WUA ResultCode.
- Wait loops never match themselves (master 9.7): match processes by `Id`/`Path`, not `pgrep -f`-style command-line substrings.
- Return shapes are checked: functions return one documented object type; callers test the type/properties (master 9.5).
- Text encoding: write files with `[IO.File]::WriteAllText($p, $s, (New-Object Text.UTF8Encoding $false))`. Do not use `Set-Content`/`Out-File` defaults in 5.1 (ANSI / BOM differences).
- Locale independence: no parsing of localized text when an API, WMI class, SID or exit code exists (e.g. Administrators by SID S-1-5-32-544). Where text parsing is unavoidable (sfc, manage-bde), it is a cross-check only and the rule says so.
- Paths: always quoted, `Join-Path`, `-LiteralPath` for user/system paths (brackets in names).
- Registry: `Get-ItemProperty -LiteralPath` plus explicit existence checks; record whether a value existed before writing it.
- Secrets: never read, print or log secret values (master 6.10). The BitLocker recovery-key check was dropped with #17, and the tool never touches keys.

### 4.2 Structure rules
- One module per concern (scope section 11). Stage modules orchestrate; feature modules do the work.
- Every write function takes `-Context` (run state + logger + mode) and refuses to write when `Context.Mode -eq 'Audit'`. That check lives in ONE place (`Assert-AutWriteAllowed`).
- Every write function returns `{ Changed, Before, After, Revert }`, and the caller logs it.
- Every rule fixer has a matching verifier and reverter.
- Comments: each function starts with a comment block saying what it does, why, what it touches, and how it is undone. Comments are for learning (master 3).
- Configuration and rule tables are JSON data. Code never embeds machine-specific values.
- No placeholders in anything runnable (master 3).

### 4.3 Third-party components
- Each carried binary sits in `tools\<name>\` with `SOURCE.json`: download URL (official vendor page only), version, SHA-256, licence, date fetched, who approved it.
- Downloading any tool: ask the operator first, giving filename, source and size (download rule). The operator approves each one.
- PowerShell Gallery modules (Microsoft.WinGet.Client, PSWindowsUpdate, Pester 5): carried on the stick and imported by path, never `Install-Module` on the target machine. Each needs operator approval (master 6.8).
- Planned carried tools: Sysinternals sigcheck, cdb (Debugging Tools for Windows), Dell Command Update installer, Lenovo Thin Installer, HP Image Assistant, Patch My PC Home Updater, possibly Microsoft.WinGet.Client. All personal-use; licences recorded.

## 5. Testing protocol

### 5.1 Test levels
| Level | Where | What |
|---|---|---|
| Parse | dev box | every file, every change |
| Unit | dev box | pure functions with fixtures (captured real outputs saved in `tests\fixtures\`) |
| Audit | G16, .153, .209, Precision | read-only stages on real machines |
| Auto | VM only | write stages, until the phase gate |
| Drill | VM | power loss, stick pull, network drop, reboot/resume |
| Real auto | one real machine at a time, operator's choice, .209 last | P17 only |

### 5.2 Rules
- Fixtures come from REAL output captured on the test machines. Never from imagined output.
- Every acceptance test result is recorded in PROGRESS.md: date, machine, mode, run folder path, pass/fail, notes.
- A failed test is not re-run until the cause is stated (diagnose before fixing; master 4).
- Three failed attempts at the same problem -> STOP, tell the operator diagnosis is not converging, offer the best theory with its risk (master 4).
- A single run is not a baseline (master 10.4): performance claims need repeat runs, and the summary labels single measurements as such.
- Before any VM write test, take a VM snapshot so the test can be re-run from a clean state.

### 5.3 Safety during testing
- Never reboot any machine from the command line (master 6.1). The tool itself never reboots (B6).
- No write test on .209 or the G16 before P17 (high-value / priority machines, master 6.4/6.5).
- .153 audit only, unless the operator approves a write for a specific run.
- Firewall, DNS and network write tests run on the VM only. On a real machine they are a lockout risk (master 6.3).
- Destructive operations (driver deletions, cleanup) are dry-run counted first and the count is shown before the first real run (master 6.9).

## 6. Documentation upkeep

| File | Updated when |
|---|---|
| `00_README.md` | phase changes, decisions answered, status changes |
| `01_SCOPE_CHART.md` | any behaviour change; operator scope decisions |
| `02_ROADMAP.md` | tasks added/split; [K]/[U] -> [V]/[D] |
| `03_BUILD_PROCESS.md` | process lessons |
| `docs\PROGRESS.md` | every task |
| `docs\DECISIONS.md` | every operator decision, verbatim quote + date |
| `docs\LESSONS.md` | what failed and why (carried forward, master 13.6) |
| machine handoff JSONs | when a probe shows a machine's documented state is wrong (master 10.6) |

Newer wins. When a doc is corrected, it says what was wrong and when.

## 7. Change control

- A new feature idea -> it goes to a `Candidates` list in `00_README.md` with Y/N pending. It is not built until the operator says Y.
- Anything on the Home Network list (04) stays out, even if it would be convenient.
- The operator changing a decision -> recorded in DECISIONS.md and propagated to the scope chart in the same session.
- Risks are raised ONCE, clearly. If the operator reaffirms, build it as decided and stop re-litigating (master 11).

## 8. Reporting format to the operator (per task / per session)

1. What was done (one or two lines).
2. Evidence: the command/function run and the key output lines, or the log path.
3. State now; what's not verified.
4. Next step.

Unrelated problems found on a test machine are flagged immediately in plain
text and never silently fixed (master 5).

## 9. Definition of Done for 1.0

- Every Y feature in the scope chart is implemented, tested, and documented.
- Every N feature is absent (no dead code paths for it).
- The release stick runs end to end on a Home VM, a Pro VM, and the
  operator-chosen real machines, with zero unexplained log entries.
- `OPERATOR_GUIDE.md` exists and was followed successfully by the operator
  without Claude's help.
- The project handoff JSON is written (master 13).
