# R10 - Older-apps build installs nothing (shared folders, JSON arrays, VISO) (recurring item 9)

Researched 2026-12-06, by hand. Weights: [D-official] Oracle / Microsoft docs >
[D-blog] > [D-community]. [P] = project data. [I] = my inference.

## The problem in one line

The winget-upgrade test bed (older app versions) never got built on any night:
2026-12-01/02 builds ended "skipped=1" unnoticed; 2026-12-06 the plan was read
as one element (PS 5.1 ConvertFrom-Json) plus a parameter clash (monitor
fixes), then `\\VBoxSvr\...` "cannot find the path" in the guest although
VBoxSF runs and is first in the provider order (Guest Additions 7.0.2, guest
build 26300) -> VISO DVD instead. The first VISO build was 73 min in when the
D: fault hit. Not proven.

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [VirtualBox 7.0 change log](https://docs.oracle.com/en/virtualization/virtualbox/7.0/relnotes/ChangeLog.html) | D-official | Later 7.0.x releases fixed "Windows 11 24H2 guest BSOD in rare conditions" and "Windows host: system DLL size checking which failed with Windows 11 24H2 and recent Insider Preview builds (bug #22162)". Neither is in 7.0.2. No Windows-guest shared-folder fix is listed. |
| 2 | [VirtualBox 7.1 change log](https://docs.oracle.com/en/virtualization/virtualbox/7.1/relnotes/ChangeLog.html) | D-official | Windows Guest Additions: driver installation re-implemented (host and guests), Authenticode trust error fixed (#22300), alternative Shared Folder driver for Windows 2000-7 only. No 24H2+/Insider shared-folder entry. |
| 3 | [VirtualBox 7.2 change log](https://docs.oracle.com/en/virtualization/virtualbox/7.2/relnotes/ChangeLog.html) | D-official | Global shared folders, shared folders for Windows/Arm guests; no x64 Windows guest shared-folder fix listed. |
| 4 | [VirtualBox 7.2 user guide: Guest Additions](https://docs.oracle.com/en/virtualization/virtualbox/7.2/user/guestadditions.html) | D-official | Keep the Guest Additions at the host's VirtualBox version; shared folders appear as \\VBoxSvr\<name> through the VBoxSF redirector. |
| 5 | [VirtualBox VISO file format (6.0 admin guide)](https://docs.oracle.com/en/virtualization/virtualbox/6.0/admin/viso.html) and [manual mirror](https://documentation.help/VirtualBox/ch09s35.html) | D-official | A VISO is an ISO 9660 / Joliet / UDF image built in memory from host files; the file must start with an `--iprt-iso-maker-file-marker` option; UTF-8 without BOM. Joliet names are limited (our 64-char short paths) [P]. |
| 6 | [VBoxManage storageattach](https://docs.oracle.com/en/virtualization/virtualbox/6.0/user/vboxmanage-storageattach.html) and [7.2 man page source](https://sources.debian.org/src/virtualbox/7.2.2-dfsg-2/doc/manual/en_US/man_VBoxManage-storageattach.xml) | D-official | Attach / eject a DVD image on a running VM (`--medium emptydrive --forceunmount`). |
| 7 | [Virtual Storage (7.1 manual)](https://docs.oracle.com/en/virtualization/virtualbox/7.1/user/storage.html) | D-official | DVD images are read on demand from the host file: every guest read of the VISO is a host disk read [I: 13.6 GB of reads during the build]. |
| 8 | [Neowin: VirtualBox gets a Windows 11 24H2 fix](https://www.neowin.net/news/virtualbox-gets-windows-11-24h2-fix-many-tpm-improvements-linux-612-support-and-more/) and [24H2 BSOD fix](https://www.neowin.net/news/virtualbox-fixes-windows-11-24h2-bsod-improves-windows-driver-installs-nvme-and-more/) | D-community | 24H2 support arrived in 7.0.x / 7.1 maintenance releases, together with reworked Windows driver installation. |
| 9 | [ConvertFrom-Json](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/convertfrom-json) | D-official | PowerShell 7 enumerates a JSON array by default (-NoEnumerate to keep it whole); Windows PowerShell 5.1 sends the whole array as ONE pipeline object. |
| 10 | [Why Invoke-RestMethod and ConvertFrom-Json don't work in the pipeline (blog)](https://get-powershellblog.blogspot.com/2018/06/why-invoke-restmethod-and-convertfrom.html) | D-community | Same 5.1 behaviour explained; wrap in `()` or assign to a variable to enumerate. |
| 11 | [PowerShell #3424 / Stack Overflow: pipeline on converted JSON](https://kiwix.lema.org/stackoverflow.com_en_all_2023-11/questions/69008776/why-does-the-pipeline-not-work-on-converted-json-objects) | D-community | `ConvertFrom-Json ... | Where-Object` sees one object in 5.1 - the exact "plan read as 1 element" bug. |
| 12 | [Q&A: Windows 11 24H2 "network path not found" 0x80070035](https://learn.microsoft.com/en-us/answers/questions/957194/windows-11-smb-client-cannot-connect-to-smb-share) | D-community | 24H2 blocks insecure guest SMB logons and requires signing - SMB only; VBoxSF is not SMB [I], so these fixes do not apply. |
| 13 | [Eleven Forum: sharing files with a VirtualBox Windows 11 VM](https://www.elevenforum.com/t/sharing-files-across-vm-virtual-box-windows-11.23274/post-425629) | D-community | Users fall back to other paths (network, ISO) when shared folders fail. |
| 14 | [TheWindowsClub: VirtualBox shared folder permission denied in Windows 11](https://www.thewindowsclub.com/virtualbox-shared-folder-permission-denied-in-windows-11) | D-community | Reinstall Guest Additions matching the host; check auto-mount. |
| 15 | [openSUSE bug comment](https://lists.opensuse.org/archives/list/bugs@lists.opensuse.org/message/2HQXVMVWH4FESLQM7DSN64PQ3VCKIKFH/attachment/2/attachment.html) | D-community | A guest feature started working only after newer matching (7.0.4) Guest Additions + extension pack. |
| 16 | Project research D-07 (docs\RESEARCH_2026-11-25.md) | R | Recommended VirtualBox 7.2.x (pinned) for the test VM; 7.0.2 is used because the upgrade was not approved. |

## What this means for us

1. **No vendor fix to point at.** None of the 7.0 / 7.1 / 7.2 change logs lists a
   shared-folder fix for x64 Windows guests on new builds (1-3). But 7.0.2
   predates Windows 24H2 by about two years, and later releases fixed several
   24H2 / Insider problems on both host and guest, plus reworked Windows driver
   installation (1, 2, 8). [I] An upgrade is likely, not certain, to fix
   VBoxSF; the operator deferred it ("later").
2. **The VISO route is the vendor's own documented feature** (5, 6) and does
   not depend on Guest Additions - the right workaround while 7.0.2 stays.
   Its cost: every guest read is a host disk read (7); 13.6 GB of reads was part
   of the load that hit the SN770 firmware bug [P] (fixed by the firmware
   update; one VM at a time now).
3. **The JSON bug is documented 5.1 behaviour** (9-11), already fixed with a
   regression test [P]. Any other `ConvertFrom-Json ... |` in dev\vm has the
   same trap. [I]
4. **"skipped=1 unnoticed" was the real repeat**: the build reported success
   with nothing installed. The monitor added flatten / install-count checks
   [P]; a build that installs fewer than N apps must fail loudly.

## Options (operator decides; none built)

| Option | Effect | Scope |
|---|---|---|
| A. Keep the VISO build; run r21 first tonight as planned | proves the route | dev only |
| B. Upgrade VirtualBox to 7.2.x + matching Guest Additions (deferred by the operator) | shared folders likely back; fixes other 24H2/Insider issues | needs approval (install) |
| C. Split the 13.6 GB VISO into smaller batches (fewer apps per build) | less host disk load per build | dev only |
| D. Search dev\vm for other `ConvertFrom-Json ... |` pipes and add them to the regression test | closes the bug class | **DONE 2026-12-06**: found break.ps1:215 (scenario 23, round r23) - `ConvertFrom-Json | Where-Object` gave ALL apps as the "first older app" (proven in PS 5.1.26100: Object[] with every id); fixed with `ForEach-Object { $_ }`; new regression test scans every .ps1/.psm1; tests 355/355, Parse + Static PASS |

## Sources (count: 19 distinct pages)
Listed in the table above.
