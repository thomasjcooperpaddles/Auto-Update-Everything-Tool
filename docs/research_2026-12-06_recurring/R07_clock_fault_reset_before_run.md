# R07 - The clock-offset test fault disappears before the tool runs (recurring item 3)

Researched 2026-12-06, by hand. Weights: [D-official] Microsoft / Oracle docs
> [D-blog] > [D-community]. [P] = project data. [I] = my inference.

## The problem in one line

Test harness (variants 3 and 5): the host sets the guest BIOS clock hours or
days off, but the offset was gone before the tool ran - first VirtualBox
Guest Additions time sync, then (c5, 2026-12-04) Windows itself: Kernel-General
event 1 showed W32Time stepping the clock after boot with UtilizeSslTimeData = 1
(Secure Time Seeding). Fixes: GetHostTimeDisabled on the snapshot, and break.ps1
variant 5 sets UtilizeSslTimeData = 0. Unproven (r5 is in tonight's plan).

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [VirtualBox manual: Fine tuning timers and time synchronization](https://docs.oracle.com/en/virtualization/virtualbox/6.0/admin/fine-tune-timers.html) | D-official (Oracle) | Guest Additions time sync parameters are set per VM as guest properties or on the VBoxService command line; any time sync must be off when the guest clock rate is changed. |
| 2 | [VirtualBox 7.2 manual source: disabling time sync](https://sources.debian.org/src/virtualbox/7.2.2-dfsg-2/doc/manual/en_US/dita/topics/disabletimesync.dita) | D-official (Oracle text) | `VBoxManage setextradata <vm> "VBoxInternal/Devices/VMMDev/0/Config/GetHostTimeDisabled" 1` stops the guest service from reading the host clock. |
| 3 | [VBoxService(8)](https://dyn.manpages.debian.org/unstable/virtualbox-guest-utils/VBoxService.8) | D-official (packaged vendor doc) | Sync every 10 s; drift over `--timesync-set-threshold` (default **20 min**) is SET in one step, not slewed; `--timesync-set-on-restore` sets time after a snapshot restore. So every offset over 20 min is wiped within seconds while sync is on. |
| 4 | [Secure Time Seeding - improving time keeping in Windows (W32Time team blog)](https://learn.microsoft.com/en-us/archive/blogs/w32time/secure-time-seeding-improving-time-keeping-in-windows) | D-blog | STS takes ServerUnixTime and stapled OCSP validity from outgoing TLS handshakes to detect and correct LARGE clock errors (built for devices whose clock reset). On by default since Windows 10 1511. |
| 5 | [STS recommendations for Windows Server](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/sts-recommendations-for-windows-server) | D-official | STS is heuristic, enabled on all clients since 1511; off = `UtilizeSslTimeData` = 0 under W32Time\Config **plus a restart**; stays off across upgrades; also a Group Policy (Windows Time Service, Global Configuration). |
| 6 | [Computer clock resets to a previous date and time (KB 3160312)](https://learn.microsoft.com/en-us/troubleshoot/windows-server/active-directory/client-clock-reverts-to-previous-time) | D-official | STS stores its time data in the registry and can set the clock from STALE data at boot; Kernel-General event 1 records the change and "overrides changes made by an administrator" - exactly what c5 showed. |
| 7 | [Windows Time service tools and settings](https://learn.microsoft.com/en-us/windows-server/networking/windows-time-service/windows-time-service-tools-and-settings) | D-official | MaxPos/MaxNegPhaseCorrection: stand-alone default 54000 s (15 h) - the limit variant 5 is built to exceed. |
| 8 | [Time Synchronization in Hyper-V (Virtual PC Guy)](https://learn.microsoft.com/de-at/archive/blogs/virtual_pc_guy/time-synchronization-in-hyper-v) | D-blog | Hypervisor time integration resets guest clocks at start / restore by design; tests of a wrong guest clock must switch it off. |
| 9 | [Disable time sync under Windows Virtual PC](https://learn.microsoft.com/zh-cn/archive/blogs/ramazancan/how-to-disable-time-synchronization-under-windows-virtual-pc) | D-blog | Same lesson for Microsoft's own VM product. |
| 10 | [AskDS: STS on DCs, a note from the field](https://techcommunity.microsoft.com/blog/askds/secure-time-seeding-on-dcs-a-note-from-the-field/4238810) | D-blog | Field cases of STS moving clocks (title and listing only; not read in full). |
| 11 | [Kaspersky: wrong system time and insecure STS](https://kaspersky.com/blog/windows-system-time-sudden-changes/48956) | D-community | Unexpected large jumps caused by STS; advice to switch it off (stated as unofficial). |
| 12 | [Q&A: will disabling STS help with time jumping](https://learn.microsoft.com/en-us/answers/questions/2085125/will-disabling-sts-help-with-my-pcs-time-occasiona) | D-community | Users with random clock jumps traced to STS. |
| 13 | [Tech Community: STS / W32Time large time correction issue (2026)](https://techcommunity.microsoft.com/discussions/windowsinsiderprogram/secure-time-seeding--w32time-large-time-correction-issue/4546731) | D-community | Very large offsets: NTP reply received but not applied even with Max*PhaseCorrection = 0xFFFFFFFF; STS involvement unclear. |
| 14 | [TheWindowsClub: Secure Time Seeding](https://thewindowsclub.com/secure-time-seeding-windows-10) and [WindowsLoop: enable / disable STS](https://windowsloop.com/enable-disable-secure-time-seeding-windows/) | D-community | Same registry value and GPO; reboot needed. |
| 15 | [Gist: disable VirtualBox time sync](https://gist.github.com/chrpinedo/b072e54559141e440ede) | D-community | GetHostTimeDisabled 1 / 0, restart the VM after changing it. |

## What this means for us

1. **Both resets are documented behaviour**: VBoxService sets any drift over
   20 min (3); STS corrects large errors at boot from TLS or stored data
   (4, 5, 6). The two harness fixes are the documented switches (2, 5).
2. **The STS switch needs a restart to take effect** (5, 14). break.ps1 sets
   it, then the snapshot is shut down and booted for the test, so the restart
   happens [P] - but only if the host's BIOS offset is applied on THAT boot.
3. **Proof is cheap:** Kernel-General event 1 lists every clock change and the
   process that made it (6). S01 / the harness can read it to show whether the
   offset survived boot, instead of inferring it from the tool's result.
4. **For the tool on real PCs** [I]: STS is on on every customer PC (5). A
   customer clock far off may be "fixed" by STS during the run, or moved
   back to a stale time after a restart (6). The time-first step should accept
   that the offset can change between S01 and S04 and re-measure (it does
   measure again before the fix [P]).

## Options (operator decides; none built)

| Option | Effect | Scope |
|---|---|---|
| A. Harness: after boot of variants 3 / 5, record Kernel-General 1 events and the offset before the tool starts; mark the round INVALID if the fault is gone | no more silent "tool fixed nothing" rounds | dev only |
| B. Tool: report Kernel-General 1 clock changes made during the run (who moved the clock) | explains time faults on real PCs | report only |
| C. Run r5 as planned (the current fixes) | proves or disproves both fixes | none |

## Sources (count: 17 distinct pages)
Listed in the table above.
