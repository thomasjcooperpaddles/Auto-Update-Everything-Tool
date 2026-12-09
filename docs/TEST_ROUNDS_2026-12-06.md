# Test rounds: a new fault set every round (2026-12-06)

Operator: "each test vm tests NEW things each new round please; use your
research you did at the beginning of this conversation to determine what gets
tested in priority order of most common to least common faults."

## How the order was set

The research (docs\RESEARCH_2026-11-25.md and research_2026-11-25\p00-p17)
says HOW each problem shows and is fixed, with Microsoft sources. It does NOT
count how often each problem happens: no source in it gives frequencies. So
the order below is my ranking of how often each fault class turns up on home
PCs brought in for repair, limited to faults the research covers (the phase is
named). It is a judgment, not a measured statistic; change the order in the
plan files if you rank them differently.

## Broken machines (AUT-Win11-Test), plan D:\VMs\results\AUT-Win11-Test\test-plan.json

| Order | Round | Faults (dev\vm\broken\break.ps1 variant) | Research | What the tool should do |
|---|---|---|---|---|
| (now) | c3 retest | variant 3 again: proves F43 (restore point waits for WU CPU) | p02, p14 | restore point made, time then DNS, DISM finishes |
| 1 | r6-wu-stuck | 6: WU database corrupt, old download cache, restart flag that never clears | p14 (WU errors, component reset), p06 (restarts) | WU component reset; restart at most as configured, then report the stuck flag |
| 2 | r8-disk-full | 8: C: at 12 GB free (minimum 20) | p01 (free space), p10 (cleanup) | report low space, skip WU software with the reason, no crash |
| 3 | r7-wu-policy | 7: dead WSUS server policy, automatic updates off, updates paused | p14 | name the cause; not a silent "no updates" (NOT handled today: expected gap) |
| 4 | r5-clock-15h | 5: clock 2 days off, time sync off, network DNS dead (Secure Time Seeding off so the offset stays) | p12 (w32time), p13 (DNS) | time first with the wider correction limit, then DNS |
| 5 | r9-optimizer | 9: Spooler, Windows Audio, Search, SysMain disabled; page file off | p10, p12 | report what stops working; no out-of-memory failure (partly a gap) |
| 6 | r10-security | 10: Defender real-time off, SmartScreen off, UAC off | p09, p11 | report; Defender back on; winget failures named (UAC off breaks packaged apps) |
| 7 | r11-crashes | 11: blue screen + 2 power cuts (host) | p07 (health gate), p08 (BSOD) | report rules; the health gate must not stop the run |
| 8 | r12-device | 12: HD Audio function driver disabled (host adds an HD Audio controller) | p15 | device listed with its code; rescan/driver or report, never worse |
| pass 2+ | reg-1..4 | variants 1-4 again with the latest code | | regression |

## Normal machine (AUT-Win11-Test2), plan D:\VMs\results\AUT-Win11-Test2\test-plan.json

Every round: clean Windows + the cached apps at OLDER versions (apps-1), then
one extra situation. Checked each time: baseline apps installed and verified,
older apps upgraded to the latest by winget, failures explained (p03, p04).

| Order | Round | Situation (break.ps1 scenario) | Research | What the tool should do |
|---|---|---|---|---|
| (now) | r0 | plain older apps (built by the first loop) | p03 | install + upgrade all |
| 1 | r21-running-apps | 21: three older apps start at logon and run during the update | p03 (P3.7 running apps) | defer to the end of S10, skip + report if still open (B11: never closes an app); no hung installer |
| 2 | r23-pin-store-off | 23: one app pinned in winget; Store automatic updates off by policy | p03 (pins), p04 (Store scan returns 0 when auto-update is off) | pinned app left alone and reported as pinned; Store step not a silent success |
| 3 | r22-winget-source | 22: winget's main source removed | p03 | source reset or a clear report; installs then work |
| pass 2+ | r-apps-older | plain older apps again | | regression |

## Running it

`dev\vm\Invoke-AutPlanLoop.ps1 -Vm <vm>` reads the plan before every round,
runs the first round not done in this pass (state: test-plan-state.json),
and starts the next pass when all are done. New rounds can be appended to a
plan while it runs. Stop: D:\VMs\results\<vm>\STOP-QUEUE.

## Pass 2 breakage variants (added 2026-12-07)

Operator 2026-12-07: "First prove that every aspect of the tool as outlined in
the scope works; then start breaking things". The scope-proof rounds come
first (docs\SCOPE_PROOF_2026-12-07.md, incl. the new g1 start-gates round);
then these, in this order (break.ps1 variants 13-18):

| Round | Fault | What the tool should do |
|---|---|---|
| r14-defender-defs | Defender definitions wiped (MpCmdRun -RemoveDefinitions -All) | S07 update chain restores them; quick scan runs |
| r16-disk-junk | 10 GB of 45-day-old temp / dump files | S06 / S14 cleanup frees it; space before/after |
| r13-winget-missing | App Installer removed for the user | named in S01 tooling; baseline / winget report it; no crash |
| r17-store-service-off | Store Install Service disabled | Store step names the cause; never a silent success |
| r15-startup-junk | 12 Run entries + 4 tasks to missing programs | persistence audit lists them (report only) |
| r18-wmi-off | Winmgmt disabled | CIM checks fail fast; no hang; clear report |
