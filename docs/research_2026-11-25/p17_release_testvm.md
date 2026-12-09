# P17 (Integration, failure drills, release stick, operator guide) + D-07 (disposable test VM)

Research date: 2026-11-25. Web research only; nothing on any machine was queried or changed. Labels: [D-official] = vendor/Microsoft page read; [D-community] = forum/blog/press page read; "(snippet)" = seen only as a search-result summary, page not opened, so treat as weaker.

Plan context (read from `D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\02_ROADMAP.md` lines 351-373 and `01_SCOPE_CHART.md` section 11):
- P17.1 end-to-end audit runs (G16, .153, .209, Precision). P17.2 end-to-end auto runs: VM (Home), VM (Pro), then real machines one at a time, .209 LAST. P17.3 failure drills: power loss mid-stage (VM), stick pulled mid-run, internet drop mid-update. P17.4 release build to the stick (exFAT, "default sector size") + `RELEASE.json`. P17.5 `docs\OPERATOR_GUIDE.md` (run, summary, queue, undo: restore point, snapshot items). P17.6 handoff JSON (TechSupportCHAT master 13 format).
- D-07: "Disposable test machine/VM for the write phases (VirtualBox on the G16 is a third-party install; Hyper-V on .209 is a system change on a priority machine)". Default: none, "write phases can't be tested safely without one". Blocks P2 onward (auto).
- Stick layout: root exFAT, "never set a sector size"; `dev\`, `tests\`, `build\` never on a release stick; `tools\<tool>\SOURCE.json` has url, version, sha256, licence, date.

---

## D-07 Q1: Which hypervisors can run on the hosts (G16 = Windows 11 Home; .209 = Windows 11 Pro priority desktop)?

### Takeaway
Hyper-V and Windows Sandbox are officially impossible on Windows 11 Home, so on the G16 the only options are third-party type-2 hypervisors: VirtualBox 7.2.x (GPLv3 base, free) or VMware Workstation Pro 25H2 (free for personal and commercial use since Nov 2024, download needs a Broadcom account). Both slow down badly when the host's Windows hypervisor is running (VBS / Memory Integrity), and Windows 11 24H2 turns VBS on by default. Hyper-V on .209 works but cannot pass a USB stick through as a USB device.

### Cited Findings
**Hyper-V (official)**
- Hyper-V requirements: Windows 10 or 11 Pro or Enterprise, 64-bit CPU with SLAT, VM Monitor Mode Extension, at least 4 GB RAM. "The Hyper-V role **can't** be installed on Windows 10 Home or Windows 11 Home." It is enabled with `Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V -All` and needs a restart. If VMware Workstation or VirtualBox are used while the Hyper-V hypervisor runs, "the virtual machines might not start or might run unreliably". Page ms.date 2025-05-23, updated 2026-02-16. [D-official] — [Microsoft Learn: Install Hyper-V](https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/quick-start/enable-hyper-v) (redirects to windows-server/.../install-hyper-v)
- Hyper-V on Windows 10/11 has two checkpoint types. **Standard** captures the VM's disk and memory state. **Production** (the default) uses VSS inside the guest and does not capture memory; after it is applied the VM is off. PowerShell: `Set-VM -CheckpointType Standard|Production|ProductionOnly`, `Checkpoint-VM`, `Get-VMCheckpoint`, `Restore-VMCheckpoint -Name ... -VMName ... -Confirm:$false`. Checkpoints are stored as .avhdx files, which should never be deleted by hand. ms.date 2024-07-31, updated 2025-09-22. [D-official] — [Microsoft Learn: Using checkpoints](https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/user-guide/checkpoints)
- "Hyper-V doesn't include built-in support for USB passthrough." Microsoft's workarounds are Enhanced Session Mode or RDP device redirection (Local Resources > More > Other supported PnP devices). ms.date 2026-02-12. [D-official] — [Microsoft Learn: USB device doesn't appear in a Hyper-V VM](https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/usb-device-hyper-v-virtual-machine)
- Community sources disagree on whether a USB flash drive can be given to a Hyper-V VM as an offline pass-through disk. Woshub and Adam the Automator say removable drives cannot be set offline for pass-through; a 2018 Redmond Magazine article shows it working. (snippet) [D-community] — [Woshub](https://woshub.com/how-to-connect-a-usb-drive-directly-to-a-hyper-v-vm/), [Redmond Magazine](https://redmondmag.com/Articles/2018/05/17/USB-Passthrough-in-HyperV.aspx)

**Windows Sandbox (official)**
- Editions: Pro, Enterprise, Pro Education/SE, Education. "Windows Sandbox is currently not supported on Windows Home edition." Closing it deletes all software, files and state, and every launch is a fresh instance. Since Windows 11 22H2, data survives restarts started inside the sandbox. Only one instance can run at a time. Networking is on by default and can be turned off in a .wsb file. ms.date 2026-03-29, updated 2026-10-08. [D-official] — [Microsoft Learn: Windows Sandbox](https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-overview)

**Oracle VirtualBox (official + community)**
- The Downloads page (read 2026-11-25) lists **VirtualBox 7.2.22** with a matching Extension Pack 7.2.22. The Extension Pack is under the PUEL, version 12, dated 22 July 2024; the base packages are GPLv3. [D-official] — [virtualbox.org Downloads](https://www.virtualbox.org/wiki/Downloads)
- Licensing FAQ: base is GPLv3, Extension Pack is PUEL. Personal use means one host computer, noncommercial; commercial use needs a paid Oracle licence. Updated 2024-09-12, applies to 7.1 and later. [D-official] — [VirtualBox Licensing FAQ](https://www.virtualbox.org/wiki/Licensing_FAQ)
- According to the current manual, the Extension Pack adds VRDP, host webcam passthrough, the Intel PXE boot ROM, AES disk-image encryption and cloud integration. **USB is not on that list.** The base product includes "a virtual USB controller". [D-official] — [VirtualBox manual: Introduction](https://www.virtualbox.org/manual/topics/Introduction.html)
- The VM settings offer USB controllers OHCI (1.1), EHCI (2.0) and xHCI ("all USB speeds up to USB 3.0"); xHCI is recommended. A TPM version can be selected on the Motherboard tab, EFI is set with `VBoxManage modifyvm "VM" --firmware efi`, and Secure Boot is a separate option. [D-official] — [VirtualBox manual: Basic concepts](https://www.virtualbox.org/manual/topics/BasicConcepts.html)
- Windows 11 (64-bit) has "Premier support" as a guest on x86_64 hosts. The manual also warns: "Do not run other hypervisors together with Oracle VirtualBox", because this can crash the host. [D-official] — [VirtualBox manual: Introduction](https://www.virtualbox.org/manual/topics/Introduction.html)
- The **green turtle** icon means "Snail execution mode" in the VBox log. Causes: Hyper-V, VBS, Core Isolation (Memory integrity, Kernel-mode Hardware-enforced Stack Protection, Firmware protection / Secure Launch) and Device Guard. Effect: "significantly reduces performance", very slow boot, CPU stalls, crashes. The fix is to disable Hyper-V/VBS, after backing up the BitLocker recovery key first. The page is undated (copyright 2012-2026). [D-community] — [Kicksecure wiki: VirtualBox Green Turtle Issue](https://www.kicksecure.com/wiki/VirtualBox/Green_Turtle_Issue)
- Known bug, Whonix forum, June 2026: under **VirtualBox 7.2.10** on a Windows 11 host with VBS/HVCI active (log shows `NEM:` lines, so it runs via the Windows Hypervisor Platform), Linux VMs hang at a black screen. One user reported that 7.2.10 caused a host **BSOD**; 7.2.8 worked. A Windows 11 guest booted normally on the same host. [D-community] — [Whonix forum thread 23292](https://forums.whonix.org/t/whonix-vms-gateway-workstation-hang-at-black-screen-during-boot-under-virtualbox-7-2-10-on-windows-11-with-active-vbs-hvci-nem-mode/23292)
- 7.2 line history: 7.2.0 Aug 2025; 7.2.2 (Sep 2025) fixed TPM issues; 7.2.8 fixed Secure Boot bugs. (snippet) [D-community] — [Neowin 7.2.2](https://www.neowin.net/news/virtualbox-722-fixes-tpm-windows-on-arm-issues-and-more/), [heise 7.2.8](https://heise.de/-11269538)

**VMware Workstation Pro (official + community)**
- Broadcom KB 368667: on **11 Nov 2024** Broadcom announced that Workstation Pro and Fusion Pro are free for Commercial, Educational and Personal users, from Workstation Pro 17.5.2 onward. Download goes through the Broadcom Support Portal: a Basic User account plus a Trade Compliance webform with an accurate address and country, otherwise "Account verification is pending" can block it. No licence key is needed; pick the free option at install. [D-official] — [Broadcom KB 368667](https://knowledge.broadcom.com/external/article/368667/vmware-fusion-system-requirements.html)
- Workstation/Fusion **25H2** (14 Oct 2025) moved to calendar versioning, added USB 3.2 support, and added Hyper-V/WHP detection so the UI shows when a VM runs in Hyper-V/WHP mode. It also introduced dictTool, a CLI to edit .vmx files. [D-official] — [VMware blog, 25H2](https://blogs.vmware.com/cloud-foundation/2025/10/14/vmware-workstation-fusion-25h2-embracing-calendar-versioning-and-new-features/)
- Broadcom KB 417896: after a Windows 11 **24H2** host upgrade, Workstation 17.x VMs slow down because "Windows 11 24H2 enables VBS by default", so Workstation runs nested. The fix is either Workstation 25H2 (for the detection) or turning off Memory Integrity, Hyper-V, Virtual Machine Platform, Windows Hypervisor Platform, Sandbox and WSL, then `bcdedit /set hypervisorlaunchtype off` and a reboot. [D-official] — [Broadcom KB 417896](https://knowledge.broadcom.com/external/article/417896/after-the-host-os-upgrade-to-version-win.html)
- Workstation USB pitfall: a Broadcom community post reports that after the 25H2 upgrade, connecting a USB flash drive to a Win11 guest mostly failed, worked around by setting the guest's USB compatibility to 2.0 instead of 3.2. 25H2 Update 1 lists a fix for USB pass-through devices on Windows hosts that were not listed, disconnected intermittently or failed to connect. 25H2u1 notes also say nested virtualization is unsupported when the host has Hyper-V enabled. In 2026 guides the branding is "26H1". (snippet) [D-community] — [Broadcom community thread](https://community.broadcom.com/vmware-cloud-foundation/question/after-25h2-upgrade-connect-removable-usbs-intermittent-errors-usbarblib-received-message-size1701667190-exceeds-maxmium-size4096), [Neowin 25H2u1](https://www.neowin.net/amp/vmware-workstation-pro-25h2u1/), [heise 25H2](https://heise.de/-10778091)

### Inferences
- The D-07 premise is accurate: on the G16 (Home) any VM means a third-party install. Hyper-V is not "a choice we're avoiding", it is officially impossible there.
- Windows Sandbox is **unsuitable**. It is absent on Home, has no snapshots, discards everything on close, and runs the host's own build and edition, so there is no Home guest and no Win10 guest. Power-loss drills cannot be done meaningfully. At most it is an audit-stage smoke test on .209.
- Hyper-V on .209 cannot exercise the tool's `BusType=USB` stick checks or the "stick pulled mid-run" drill. Enhanced Session/RDP redirection exposes the stick as a redirected drive, not a USB disk, and an offline pass-through disk would appear on the VM's virtual SCSI bus. So Hyper-V fails a stated D-07 requirement (USB passthrough).
- Whichever type-2 hypervisor is chosen on the G16, the host's VBS/Memory Integrity state decides whether it runs fast (native VT-x) or slow (NEM / WHP). Turning Memory Integrity off is a host *security* change on the dev box, so the operator must decide on it separately from installing the hypervisor.
- Pin the VirtualBox version you validate. Given the 7.2.10 regression, record the exact version in the test log and avoid auto-upgrading mid-phase.

### Gaps
- QEMU on a Windows host (WHPX accelerator, USB passthrough, TPM via swtpm) was not researched in this phase for lack of budget; it is listed as unranked.
- Gaming or performance impact of enabling Hyper-V on .209 (5800X3D): no source read. Microsoft's VBS gaming guidance was not fetched.
- Official VirtualBox 7.2 changelog (docs.oracle.com) was only seen in a listing. The 7.2.10 to 7.2.22 changes are unverified, including whether the BSOD regression is fixed.
- Whether VirtualBox needs the Extension Pack for EHCI/xHCI in 7.2.x is not stated explicitly. The Extension Pack feature list omits USB, which implies it is not needed. Exact test: on a fresh install with no Extension Pack, Settings > USB > select xHCI, attach the stick, and in the guest run `Get-PhysicalDisk | ft FriendlyName,BusType,MediaType`.

---

## D-07 Q2: Guest OS media, licensing, OOBE local account, Windows 10 ESU

### Takeaway
Microsoft's official ISO page now serves **Windows 11 26H2**, and the Evaluation Center offers Enterprise 26H2 (90 days) plus LTSC 2024. The free "Windows 11 development environment" VMs are gone: the URL now redirects to a generic tools page. Creating a local account in OOBE has been progressively blocked through 2025-2026, so build test VMs with an unattended answer file. Windows 10 consumer ESU runs to 12 Oct 2027 but needs a Microsoft account.

### Cited Findings
- The Windows 11 download page (read 2026-11-25) shows "Windows 11 2026 Update l Version 26H2". It offers the Installation Assistant, the Media Creation Tool and a multi-edition ISO for "bootable media or a virtual machine" that "uses your product key to unlock the correct edition". The page does not name Home or Pro. [D-official] — [Microsoft: Download Windows 11](https://www.microsoft.com/en-us/software-download/windows11)
- Evaluation Center (read 2026-11-25): Windows 11 Enterprise 26H2 (x64/Arm64) and Enterprise LTSC 2024. It requires registration, gives a 90-day evaluation and needs no product key. If activation fails or the evaluation expires, the desktop goes black, a not-genuine notice appears and the PC shuts down every hour. The page also says sign-in with a Microsoft account is required. [D-official] — [Microsoft Evaluation Center: Windows 11 Enterprise](https://www.microsoft.com/en-us/evalcenter/evaluate-windows-11-enterprise)
- The developer VM URL (developer.microsoft.com/.../virtual-machines/) now 301-redirects to "Windows developer tools" (ms.date 2026-06-05), which lists WinGet, WSL, PowerToys and similar tools, and **no VMs**. [D-official] — [Microsoft Learn: Windows developer tools](https://learn.microsoft.com/windows/dev-environment/)
- History: the dev VMs were pulled "temporarily" in Oct 2024 for "ongoing technical issues", and all of them expired on 23 Oct 2024. (snippet) [D-community] — [Neowin](https://www.neowin.net/news/microsofts-official-windows-11-virtual-machines-are-no-longer-available/)
- OOBE local accounts: `bypassnro.cmd` was removed in a March 2025 Dev build, and Insider build 26220.6772 (6 Oct 2025) began "removing local-only paths in the out-of-the-box experience". Article dated 2025-10-07. [D-community] — [Digital Trends](https://www.digitaltrends.com/computing/windows-11-now-blocks-local-setup-but-a-newborn-trick-still-opens-the-door/)
- Microsoft Tech Community thread for 25H2 (Oct 2025 - Mar 2026):
  - The accepted answer says `oobe\bypassnro` "is no longer working".
  - Suggested routes are Audit Mode (Ctrl+Shift+F3) and `autounattend.xml` with a local account in the oobeSystem pass (the password is stored in cleartext).
  - "Domain join instead" via Sign-in options worked only when "Set up for work or school" was chosen, and **only on Pro, not Home** (posts of Feb-Mar 2026).
  - `ms-cxh:localonly` is not mentioned.

  [D-community] — [Tech Community: bypassnro not working on 25H2](https://techcommunity.microsoft.com/discussions/windows11/why-oobebypassnro-not-working-for-windows-11-25h2/4465864)
- Windows 10 consumer ESU: enrollment is open "any time until the program ends on October 12, 2027". It covers Windows 10 22H2 Home, Pro, Pro Education and Workstations. Requirements: the latest update, KB5126256, and sign-in with an administrator **Microsoft account** (not a child account); the device must not be domain-joined or MDM-enrolled. [D-official] — [Microsoft: Windows 10 Consumer ESU](https://www.microsoft.com/en-us/windows/extended-security-updates)
- The WinRE page notes that Windows 10 support ended 14 Oct 2025. [D-official] — [Microsoft Support: Windows recovery environment](https://support.microsoft.com/windows/windows-recovery-environment-0eb14733-6301-41cb-8d26-06a12b42770b)

### Inferences
- The **Enterprise evaluation is the wrong edition** for the "VM (Home)" and "VM (Pro)" runs. Scope features that differ by edition (Sandbox, Hyper-V, BitLocker, gpedit) would test differently. Use the consumer multi-edition ISO and pick Home or Pro at setup.
- The current ISO is 26H2 while the target fleet is 24H2/25H2 (and Win10 22H2). A VM built from today's ISO is a **newer build than the real machines**. Either keep the VM on the tested build or add 26H2 to the supported matrix (operator decision). This also bears on D-05, since feature upgrades are excluded.
- A Win10 22H2 VM without ESU receives no security updates, so the P14 Windows Update stage will show nothing to install there. That is a different code path from the real Win10 machines if they are enrolled. Enrolling the VM ties an ESU licence to a Microsoft account.
- For repeatable VM builds, use `autounattend.xml` with a local test account (keep the file in `dev\`, never on the release stick). It is the only local-account method that does not depend on OOBE UI tricks Microsoft keeps removing.

### Gaps
- Whether an unactivated Home or Pro install is permitted for testing, and what it restricts (personalization lock, watermark, time limit): no source read in this phase. STILL UNVERIFIED. Exact check: the Microsoft licence terms for the ISO and the behaviour of an unactivated VM after 30 days.
- Whether `start ms-cxh:localonly` still works on GA 25H2/26H2 media in Nov 2026 is unverified. Exact test: in a VM booted from the current ISO, press Shift+F10 at the network screen and run it.
- Whether the 26H2 multi-edition ISO still contains both Home and Pro is not named on the page. Check the index list with `dism /Get-WimInfo /WimFile:D:\sources\install.wim` on the mounted ISO.

---

## D-07 Q3: Do restore points (VSS) work inside guests? What BusType/MediaType do guests report?

### Takeaway
Hyper-V's default "production checkpoint" relies on VSS running inside Windows guests, which is strong official evidence that VSS, and so Checkpoint-Computer, works in a Hyper-V guest. No source read confirms it for VirtualBox or VMware. BusType values inside guests are documented only fragmentarily: VMware virtual disks show as SAS/HDD, VirtualBox depends on the configured controller, and passed-through USB is unconfirmed.

### Cited Findings
- Production checkpoints "use Volume Shadow Copy Service ... to create a data-consistent backup of the virtual machine", and they are the default. [D-official] — [Microsoft Learn: Using checkpoints](https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/user-guide/checkpoints)
- System Protection / System Restore uses VSS to keep shadow copies on the same local volume. System Protection is off by default on Windows 10/11, and `Checkpoint-Computer` creates a restore point. (snippet) [D-community/official mix] — [Woshub: System restore points](https://woshub.com/system-restore-points-windows/), [Microsoft Learn: Restore points](https://learn.microsoft.com/en-us/windows/win32/sr/restore-points)
- `MSFT_PhysicalDisk.BusType` values include SAS, SATA, USB and "File-Backed Virtual". (snippet) [D-official] — [Microsoft Learn: MSFT_PhysicalDisk](https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-physicaldisk)
- Broadcom KB 414966 shows `Get-PhysicalDisk` in a VMware guest returning **BusType SAS** and MediaType **HDD** for a virtual disk; VMware presents virtual disks as HDD by default. (snippet) [D-official] — [Broadcom KB 414966](https://knowledge.broadcom.com/external/article/414966/vsan-disks-are-ssd-disks-showing-as-hdd.html)
- VirtualBox emulates SATA (AHCI), LSI Logic SAS, USB mass storage and other controllers; the controller type chosen decides what the guest sees. (snippet; 6.0 manual) [D-official] — [Oracle VirtualBox 6.0 manual: Hard disk controllers](https://docs.oracle.com/en/virtualization/virtualbox/6.0/user/harddiskcontrollers.html)

### Inferences
- The tool's S-stage disk classifier (internal vs external, HDD defrag "Unspecified skipped") will see virtual disks as SATA/SAS and often MediaType HDD or Unspecified. **VM results for defrag and SSD/HDD rules are not representative of real hardware.** A16.4 ("external USB HDD not defragged") can be tested in VirtualBox/VMware only via USB passthrough of a real USB HDD.
- In VirtualBox/VMware, USB passthrough hands the guest a real USB mass-storage device behind a virtual xHCI controller, so BusType=USB is *expected*, but this is not confirmed by any source read.

### Gaps / exact tests (STILL UNVERIFIED)
- Restore points in a VirtualBox/VMware guest. In an elevated PS 5.1 session in the guest:
  1. `Enable-ComputerRestore -Drive 'C:\'`
  2. `Checkpoint-Computer -Description 'P17 test' -RestorePointType MODIFY_SETTINGS`
  3. `Get-ComputerRestorePoint` and `vssadmin list shadows`
  4. Make a registry change, run `rstrui.exe` to restore, and confirm the change is reverted.
  5. Repeat after a VM snapshot restore, to check whether restore points taken after the snapshot disappear (expected, since they live on the virtual disk).
- BusType in each guest: `Get-PhysicalDisk | ft FriendlyName,BusType,MediaType,Size` and `Get-Disk | ft Number,BusType,IsBoot,IsSystem`, with (a) the system vdisk, (b) the stick passed through over xHCI, (c) the stick over EHCI. Record the results as fixtures for the P1 tests.

---

## P17.3 Failure drills: how to simulate power loss, stick pull, network drop

### Takeaway
VirtualBox gives scriptable, documented controls for all three drills from the host (`controlvm poweroff`, `usbdetach`, `setlinkstateN off`) plus snapshot take/restore, so it can script the whole drill loop. Hyper-V offers checkpoints but no USB device to pull.

### Cited Findings
- `VBoxManage controlvm <vm> poweroff` has "the same effect on a VM as pulling the power cable on a physical computer". `reset` is a cold reset; `acpipowerbutton` asks the guest for an orderly shutdown. [D-official] — [VirtualBox manual: VBoxManage](https://www.virtualbox.org/manual/topics/vboxmanage.html)
- Network drop: `VBoxManage controlvm <vm> setlinkstateN on|off`, where N is the NIC number. [D-official] — same
- Stick pull: `VBoxManage controlvm <vm> usbattach|usbdetach <uuid|address>`. Discover the stick with `VBoxManage list usbhost` and make it persistent with `VBoxManage usbfilter add ... --target=<vm>`. [D-official] — same
- Snapshots: `VBoxManage snapshot <vm> take <name> [--live]`, `snapshot <vm> restore <name>`, `snapshot <vm> restorecurrent`. Headless start: `VBoxManage startvm <vm> --type=headless`. [D-official] — same
- Hyper-V: `Checkpoint-VM`, `Restore-VMCheckpoint`. Use **Standard** checkpoints if the memory state must be captured. [D-official] — [Microsoft Learn: Using checkpoints](https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/user-guide/checkpoints)

### Inferences (drill loop to put in the test plan)
1. Snapshot `clean-<build>-<edition>` once after setup.
2. Before each write test, take snapshot `pre-<phase>-<test>`.
3. Start the run and wait for the log marker of the target stage, for example by watching `logs\` on the stick from the host after detaching, or with a timer.
4. Inject the fault: `poweroff`, `usbdetach`, or `setlinkstate1 off`.
5. Restore power, the stick or the link, and verify the resume.json and State behaviour matches spec.
6. Collect the logs.
7. `snapshot restore pre-...`.

- Power-loss drills on a VM can corrupt the guest. That is the point, and the snapshot makes it disposable. Never run a power-loss drill with the **release stick** attached unless corrupting the stick's exFAT is part of the test. exFAT has no journal, so a pull mid-write can damage the stick's `state\` folder; test this deliberately with a scratch stick.
- `usbdetach` simulates a clean logical removal, not an electrical yank. A physical pull (with the VM attached) should also be done once on a scratch stick.

### Gaps
- VMware Workstation equivalents (vmrun `stop hard`, NIC disconnect, USB disconnect) and Hyper-V equivalents (`Stop-VM -TurnOff`, `Disconnect-VMNetworkAdapter`) were not read in official docs this phase. Verify before scripting.

---

## P17.4 Release stick: exFAT defaults, format command, manifest

### Takeaway
The plan's "default sector size" is a misnomer. Windows `format` sets the **allocation unit (cluster) size** with `/A`; omit `/A` and it is chosen from the volume size. Sector size is a device property, which is the knob mkfs.exfat exposes, per the owner's exFAT memory note. Microsoft's published exFAT default table (Win7-era KB) is 4 KB up to 256 MB, 32 KB from 256 MB to 32 GB, and 128 KB from 32 GB to 256 TB.

### Cited Findings
- `format volume [/FS:file-system] [/V:label] [/Q] ... [/A:size]`, with /FS taking FAT, FAT32, NTFS, exFAT, ReFS or UDF. For `/A`: "If you don't specify unit size, it's chosen based on volume size. Default settings are recommended for general use." exFAT valid sizes run from 512 bytes to 32M (the page's list starts with "12", a typo for 512). Exit codes: 0 ok, 1 bad parameters, 4 fatal, 5 user answered N. `/X` forces a dismount, `/Y` suppresses prompts. ms.date 2023-09-28, updated 2025-10-22. [D-official] — [Microsoft Learn: format](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/format)
- exFAT default cluster sizes (KB 140365, "Default cluster size for NTFS, FAT, and exFAT", applies-to Windows 7/2008 R2/Vista/2003/XP): 7 MB-256 MB = 4 KB; 256 MB-32 GB = 32 KB; 32 GB-256 TB = 128 KB; over 256 TB not supported. [D-official via archive mirror] — [mskb.pkisolutions.com KB 140365](https://mskb.pkisolutions.com/kb/140365). The live support.microsoft.com URL returned 404.
- The same values are reproduced by EaseUS ("256MB-32GB: 32KB", "32GB-256TB: 128KB"). Tenorshare suggests 64 KB for 32-64 GB, which conflicts with Microsoft's table. (snippet) [D-community] — [EaseUS exFAT allocation unit size](https://easeus.com/computer-instruction/exfat-allocation-unit-size.html), [Tenorshare](https://4ddig.tenorshare.com/windows-fix/allocation-unit-size-guide.html)

### Inferences
- Release procedure: `format X: /FS:exFAT /Q /V:AUTOUPDATE` with **no /A**. This matches the roadmap's intent and the "never set a sector/allocation size" rule.
- Do the format manually with operator confirmation, never inside the build script: `format` destroys data and the stick is also the state store (`state\machines\...`). Back up `state\` before re-formatting a stick that has been used on machines.
- `RELEASE.json`: list every shipped file with relative path, size and SHA-256 (`Get-FileHash -Algorithm SHA256`), plus version, build date and source commit. Make the build fail if `dev\`, `tests\` or `build\` appear on the target, per scope section 11. Verify on a second machine with the same hashing.

### Gaps / exact tests
- Current (Windows 10/11) default exFAT table: the official live page was not retrieved, and the archived table is Win7-era. STILL UNVERIFIED for Win11 25H2/26H2. Exact test: after `format X: /FS:exFAT /Q`, run `Get-Volume -DriveLetter X | fl FileSystem,AllocationUnitSize,Size` and `fsutil fsinfo sectorinfo X:`, then mount on Win10, Win11, Linux and macOS and confirm read/write. This checks the cross-OS rule, along with the earlier finding that Windows rejects a mismatched BytesPerSectorShift.
- `Get-FileHash` official documentation was not fetched this phase; cite it in the P17.4 implementation.

---

## P17.5 Operator guide: recovery content from Microsoft

### Takeaway
Microsoft documents several ways into WinRE. It distinguishes the new "point-in-time restore" from System Restore and flags the BitLocker recovery key as a prerequisite. The operator guide should copy that order of escalation.

### Cited Findings
- Ways to reach WinRE:
  - automatically after failed boots, or forced by interrupting startup twice with the power button (Automatic Repair appears on the third start);
  - Settings > System > Recovery > Advanced startup > Restart now;
  - Shift + Power > Restart;
  - an OEM recovery key;
  - booting a USB recovery drive or repair disc;
  - booting Media Creation Tool media > Repair my PC.

  [D-official] — [Microsoft Support: Windows recovery environment](https://support.microsoft.com/windows/windows-recovery-environment-0eb14733-6301-41cb-8d26-06a12b42770b)
- WinRE tools:
  - **Point-in-time restore** rolls back apps, settings *and personal files* to a recent automatic restore point.
  - **System Restore** rolls back system files and settings but not personal files, on Windows 10 and 11. Use it if point-in-time restore is unavailable or you need to go back more than three days.
  - **Uninstall Updates** removes recent updates.
  - On encrypted devices some tools need the **BitLocker recovery key**.

  [D-official] — same

### Inferences: recommended OPERATOR_GUIDE.md contents
1. Before you start: BitLocker recovery key location for each machine, a Windows install/recovery USB to hand, the tool version and RELEASE.json hash check.
2. How to run: Start-AutoUpdate.cmd, audit vs auto, what the console shows, and where logs go (`logs\`, `state\machines\<serial>\`).
3. Reading the summary: FIXED/UNCHANGED/NEW/REGRESSED meanings, gate reasons.
4. Answering the queue: each queue item type and its safe default.
5. Undo ladder, in order:
   1. Tool snapshot items (scope `Snapshot`)
   2. Uninstall the specific update
   3. System Restore to the tool's named restore point (rstrui inside Windows)
   4. If Windows won't boot: WinRE > Troubleshoot > Advanced options > System Restore, or Uninstall Updates. Point-in-time restore is not recommended, because it also rolls back personal files.
   5. Startup Repair
   6. Reinstall
6. Failure-drill outcomes: what a resumed run looks like after a power loss or stick pull.
7. Known limitations: VM vs real hardware differences found in P17.2.

### Gaps
- The Microsoft step-by-step "System Restore" support article was not opened (the WinRE page only links it). Fetch it when writing P17.5.
- No community runbook-practice source was read for this phase; P17.5 structure is inference.

---

## P17.1 / P17.2 / P17.6

### Takeaway
These are mostly execution tasks. Research bears on them only through D-07 (what P17.2 can run on) and the build-mismatch pitfall.

### Cited Findings
- The current official media is 26H2 ([Microsoft: Download Windows 11](https://www.microsoft.com/en-us/software-download/windows11)), while the plan's real machines are 24H2/25H2 and Win10 22H2. Win10 machines receive security updates only if ESU-enrolled ([Microsoft: Windows 10 Consumer ESU](https://www.microsoft.com/en-us/windows/extended-security-updates)). [D-official]

### Inferences
- P17.2 matrix suggestion. In VirtualBox/VMware on the G16, build:
  - Win11 Home, Win11 Pro and Win10 22H2 (Home or Pro), at the builds closest to the fleet;
  - with each VM's Memory Integrity and VBS state recorded, since the tool itself may audit Memory Integrity.

  Then run real machines one at a time, .209 last, per the roadmap.
- P17.6: record in the handoff JSON the hypervisor and version used, guest builds, snapshot names and drill results, and the "VM-not-representative" items: disk BusType/MediaType, OEM driver modules (Dell/Lenovo/HP do not apply in a VM), firmware/BIOS updates, and GPU drivers. Carry these forward as known untested-on-VM items.

### Gaps
- No external research needed for P17.6 (internal TechSupportCHAT master 13 format).

---

## D-07 ranked comparison (the operator decides)

| Rank | Option | Host | Pros | Cons | Risks |
|---|---|---|---|---|---|
| 1 | **Oracle VirtualBox 7.2.x** (GPLv3 base; Extension Pack PUEL optional, apparently not needed for USB) | G16 (Home) | Only fully scriptable drill set documented (poweroff = pulled cable, usbdetach, setlinkstate, snapshot take/restore) [VBoxManage]; xHCI USB passthrough means BusType=USB tests are possible; EFI + Secure Boot + TPM; Home **and** Pro **and** Win10 guests; no account needed to download | Third-party install on the dev box (drivers and services); slow "snail"/NEM mode if VBS/Memory Integrity is on [Kicksecure]; Win11 24H2 enables VBS by default [Broadcom KB 417896] | Version regressions (7.2.10 hang/BSOD report under VBS [Whonix]), so pin a validated version; "do not run other hypervisors together" [manual]; turning off Memory Integrity to regain speed is a host security change, a separate operator decision; back up the BitLocker key before VBS changes [Kicksecure] |
| 2 | **VMware Workstation Pro 25H2 / 26H1** (free for all uses since 11 Nov 2024) | G16 (Home) | Mature snapshots; USB 3.2; vTPM/Secure Boot; Hyper-V/WHP mode detection shows when it runs slow [VMware blog] | Download needs a Broadcom portal account plus a trade-compliance form [KB 368667]; same VBS slowdown [KB 417896]; drill CLI not verified this phase | USB flash-drive passthrough regression in 25H2 (fixed in 25H2u1 per notes, snippet); vendor licensing has changed twice since 2024 |
| 3 | **Hyper-V** (built in) | .209 (Pro) only | No third-party software; Standard/Production checkpoints with PowerShell [MS Learn]; production checkpoint shows VSS works in guests | **No USB passthrough** [MS Learn], so BusType=USB checks and the stick-pull drill cannot be tested; a system change on the **priority** machine; the hypervisor then runs under everything, and VirtualBox/VMware there "might not start or might run unreliably" [MS Learn] | Gaming/perf impact on the 5800X3D not researched; disabling it later needs bcdedit/feature removal; must stay off the G16 because Home cannot have it |
| 4 | **QEMU (WHPX)** | either | Free, scriptable | Not researched this phase | Unknown; listed for completeness only |
| 5 | **Spare physical machine** (disposable) | n/a | Real hardware: real BusType, OEM modules, firmware, real power pull | Needs a machine to wipe; no instant snapshots (image backup instead) | Not researched; option for the final real-hardware stage |
| x | **Windows Sandbox** | .209 only | Instant, built in | Not on Home; no snapshots; discarded on close; host build and edition only [MS Learn] | Rejected for write testing |
| x | **Microsoft Windows 11 dev-environment VMs** | n/a | (were ready-made) | Discontinued: URL now redirects to a tools page with no VMs [MS Learn] | Rejected |

Recommendation from the evidence, not a decision: rank 1 meets every stated D-07 requirement (Home + Pro guests, snapshots, USB passthrough, power-loss, network-drop and stick-pull drills) without touching .209. Its main cost is the VBS/Memory Integrity performance question on the G16, which needs its own operator decision.

---

## Verdicts

| # | Assumption (from P17 / D-07) | Verdict | Evidence / exact test |
|---|---|---|---|
| V1 | "VirtualBox on the G16 is a third-party install" | **CONFIRMED** | Hyper-V and Sandbox are officially unavailable on Home, so any VM on the G16 is third-party. VirtualBox base is GPLv3 and free; USB is not an Extension Pack feature. [D-official] [Install Hyper-V](https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/quick-start/enable-hyper-v), [Sandbox](https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-overview), [VBox Introduction](https://www.virtualbox.org/manual/topics/Introduction.html), [Licensing FAQ](https://www.virtualbox.org/wiki/Licensing_FAQ) |
| V2 | "Hyper-V on .209 is a system change on a priority machine" | **CONFIRMED**, with a correction | It is an optional Windows feature that needs a restart and affects other hypervisors [D-official]. **Correction:** Hyper-V also cannot pass a USB stick through ([MS Learn USB](https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/usb-device-hyper-v-virtual-machine)), so even if accepted it fails the USB-passthrough requirement. |
| V3 | Hyper-V unavailable on Windows 11 Home (official) | **CONFIRMED** | "can't be installed on Windows 10 Home or Windows 11 Home" [D-official] [Install Hyper-V](https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/quick-start/enable-hyper-v) |
| V4 | Windows Sandbox suitable for write testing | **CORRECTED (unsuitable)** | Not on Home, disposable, no snapshots; restart persistence since 22H2 (not 24H2) [D-official] [Sandbox](https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-overview) |
| V5 | VirtualBox USB 2/3 passthrough needs the Extension Pack | **CORRECTED (likely not needed), exact test pending** | Current manual's Extension Pack list omits USB; EHCI/xHCI are offered in settings [D-official] [Introduction](https://www.virtualbox.org/manual/topics/Introduction.html), [Basic concepts](https://www.virtualbox.org/manual/topics/BasicConcepts.html). Test: fresh 7.2.x without the Extension Pack, select xHCI, attach the stick. |
| V6 | VMware Workstation Pro free for personal use in 2026 | **CONFIRMED, wider than assumed** | Free for commercial, educational and personal use since 11 Nov 2024 (>=17.5.2); Broadcom account required [D-official] [KB 368667](https://knowledge.broadcom.com/external/article/368667/vmware-fusion-system-requirements.html); current 25H2 [VMware blog](https://blogs.vmware.com/cloud-foundation/2025/10/14/vmware-workstation-fusion-25h2-embracing-calendar-versioning-and-new-features/); 26H1 per 2026 guides (snippet) |
| V7 | VBS/Memory Integrity on the host forces slow NEM mode | **CONFIRMED** | [D-community] [Kicksecure](https://www.kicksecure.com/wiki/VirtualBox/Green_Turtle_Issue), [Whonix](https://forums.whonix.org/t/whonix-vms-gateway-workstation-hang-at-black-screen-during-boot-under-virtualbox-7-2-10-on-windows-11-with-active-vbs-hvci-nem-mode/23292); [D-official] for VMware, 24H2 enables VBS by default [KB 417896](https://knowledge.broadcom.com/external/article/417896/after-the-host-os-upgrade-to-version-win.html). Test on the G16: `(Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard).VirtualizationBasedSecurityStatus` (read-only; operator to run) and check the VBox.log for "NEM". |
| V8 | P17.4 "exFAT, default sector size" | **CORRECTED (wording)** | Windows format sets the allocation unit (/A); omitting it picks the default by volume size [D-official] [format](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/format). Defaults: 32 KB (256 MB-32 GB), 128 KB (32 GB-256 TB) per the Win7-era KB [mirror](https://mskb.pkisolutions.com/kb/140365). Rename the task to "default allocation unit size (no /A)". Current-Windows table STILL UNVERIFIED: test with `Get-Volume X: \| fl AllocationUnitSize` after `format X: /FS:exFAT /Q`. |
| V9 | Restore points (Checkpoint-Computer) work in a VM | **STILL UNVERIFIED** (strong official evidence for Hyper-V guests only) | Hyper-V production checkpoints use VSS in the guest [D-official] [checkpoints](https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/user-guide/checkpoints). No source read for VirtualBox/VMware. Test: Enable-ComputerRestore, then Checkpoint-Computer, Get-ComputerRestorePoint, rstrui restore (see Q3). |
| V10 | Guest BusType for virtual disks / passed-through stick | **STILL UNVERIFIED** | VMware vdisk = SAS/HDD (snippet, [KB 414966](https://knowledge.broadcom.com/external/article/414966/vsan-disks-are-ssd-disks-showing-as-hdd.html)); VirtualBox depends on the controller. Test with `Get-PhysicalDisk` in each guest. |
| V11 | Microsoft Win11 dev-environment VMs usable | **CORRECTED (gone)** | URL redirects to a tools page with no VMs [D-official] [MS Learn dev environment](https://learn.microsoft.com/windows/dev-environment/) |
| V12 | `oobe\bypassnro` available for local test accounts | **CORRECTED (removed)** | [D-community] [Digital Trends](https://www.digitaltrends.com/computing/windows-11-now-blocks-local-setup-but-a-newborn-trick-still-opens-the-door/), [Tech Community](https://techcommunity.microsoft.com/discussions/windows11/why-oobebypassnro-not-working-for-windows-11-25h2/4465864); use autounattend.xml (community-suggested, untested here) |
| V13 | Windows 10 ESU ended Oct 2026 | **CORRECTED** | Consumer ESU runs to 12 Oct 2027; needs a Microsoft account [D-official] [ESU page](https://www.microsoft.com/en-us/windows/extended-security-updates) |

### Pitfalls and known bugs (collected)
- VirtualBox 7.2.10: VM black-screen hangs and one reported host BSOD under VBS/NEM (June 2026); 7.2.8 worked. [Whonix](https://forums.whonix.org/t/whonix-vms-gateway-workstation-hang-at-black-screen-during-boot-under-virtualbox-7-2-10-on-windows-11-with-active-vbs-hvci-nem-mode/23292)
- Win11 24H2 hosts enable VBS by default, so third-party hypervisors silently run nested and slower. [KB 417896](https://knowledge.broadcom.com/external/article/417896/after-the-host-os-upgrade-to-version-win.html)
- Disabling Hyper-V/VBS can break automatic BitLocker unlock, so back up the recovery key first. [Kicksecure](https://www.kicksecure.com/wiki/VirtualBox/Green_Turtle_Issue)
- VMware 25H2: USB flash drive passthrough failures to Win11 guests (set USB compatibility to 2.0, or use 25H2u1); NAT networking problems during Windows 11 install, where Broadcom suggests bridged mode. (snippet) [heise](https://heise.de/-10778091), [Broadcom community](https://community.broadcom.com/vmware-cloud-foundation/question/after-25h2-upgrade-connect-removable-usbs-intermittent-errors-usbarblib-received-message-size1701667190-exceeds-maxmium-size4096)
- Running two hypervisors' VMs at once can crash the host. [VBox manual](https://www.virtualbox.org/manual/topics/Introduction.html)
- Hyper-V Production checkpoints restore the VM powered off, without memory state; use Standard checkpoints if you need mid-run state. [MS Learn](https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/user-guide/checkpoints)
- Enterprise evaluation shuts down hourly after expiry and is a different edition from the fleet. [Eval Center](https://www.microsoft.com/en-us/evalcenter/evaluate-windows-11-enterprise)
- Official ISO is 26H2, newer than the 24H2/25H2 fleet. [Download page](https://www.microsoft.com/en-us/software-download/windows11)
- The `format` doc exFAT /A list contains a "12" typo (meaning 512). [format](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/format)

---

## Source list
1. https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/quick-start/enable-hyper-v — Microsoft — official — 2025-05-23 (upd. 2026-02-16) — Hyper-V editions (not Home), requirements, coexistence warning.
2. https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/user-guide/checkpoints — Microsoft — official — 2024-07-31 (upd. 2025-09-22) — Standard vs Production (VSS) checkpoints, PowerShell cmdlets.
3. https://learn.microsoft.com/en-us/troubleshoot/windows-server/virtualization/usb-device-hyper-v-virtual-machine — Microsoft — official — 2026-02-12 — Hyper-V has no native USB passthrough; Enhanced Session/RDP redirection.
4. https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-overview — Microsoft — official — 2026-03-29 (upd. 2026-10-08) — Sandbox editions, not Home, disposable, restart persistence since 22H2.
5. https://www.virtualbox.org/wiki/Licensing_FAQ — Oracle — official — 2024-09-12 — GPLv3 base, PUEL Extension Pack, personal-use definition.
6. https://www.virtualbox.org/wiki/Downloads — Oracle — official — read 2026-11-25 — current 7.2.22, PUEL v12.
7. https://www.virtualbox.org/manual/topics/Introduction.html — Oracle — official — current manual — Extension Pack feature list (no USB), Win11 guest Premier support, do not mix hypervisors.
8. https://www.virtualbox.org/manual/topics/BasicConcepts.html — Oracle — official — current manual — OHCI/EHCI/xHCI, TPM, EFI, Secure Boot settings.
9. https://www.virtualbox.org/manual/topics/vboxmanage.html — Oracle — official — current manual — controlvm poweroff/reset/setlinkstate/usbattach/usbdetach, snapshot, startvm headless.
10. https://knowledge.broadcom.com/external/article/368667/vmware-fusion-system-requirements.html — Broadcom — official — announcement 2024-11-11 — Workstation Pro free for all uses (>=17.5.2), portal download steps.
11. https://knowledge.broadcom.com/external/article/417896/after-the-host-os-upgrade-to-version-win.html — Broadcom — official — undated — Win11 24H2 enables VBS by default; Workstation slowdown and fix.
12. https://blogs.vmware.com/cloud-foundation/2025/10/14/vmware-workstation-fusion-25h2-embracing-calendar-versioning-and-new-features/ — Broadcom/VMware — official — 2025-10-14 — 25H2: calendar versions, USB 3.2, Hyper-V/WHP detection, dictTool.
13. https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/format — Microsoft — official — 2023-09-28 (upd. 2025-10-22) — format /FS:exFAT, /A default by volume size, exit codes.
14. https://mskb.pkisolutions.com/kb/140365 — archive mirror of Microsoft KB 140365 — official content, unofficial host — Win7-era — exFAT default cluster table.
15. https://support.microsoft.com/windows/windows-recovery-environment-0eb14733-6301-41cb-8d26-06a12b42770b — Microsoft — official — undated (mentions the Oct 2025 Win10 EOS) — WinRE entry methods, point-in-time restore vs System Restore, BitLocker key.
16. https://www.microsoft.com/en-us/evalcenter/evaluate-windows-11-enterprise — Microsoft — official — read 2026-11-25 — Enterprise 26H2 / LTSC 2024 eval, 90 days, expiry behaviour.
17. https://www.microsoft.com/en-us/software-download/windows11 — Microsoft — official — read 2026-11-25 — current media 26H2; ISO for VMs; product key selects the edition.
18. https://learn.microsoft.com/windows/dev-environment/ — Microsoft — official — 2026-06-05 — target of the old dev-VM URL; no VMs offered.
19. https://www.microsoft.com/en-us/windows/extended-security-updates — Microsoft — official — read 2026-11-25 — consumer ESU to 2027-10-12, requirements.
20. https://www.kicksecure.com/wiki/VirtualBox/Green_Turtle_Issue — Kicksecure — community — undated (2012-2026) — turtle/snail mode causes, fixes, BitLocker caveat.
21. https://forums.whonix.org/t/whonix-vms-gateway-workstation-hang-at-black-screen-during-boot-under-virtualbox-7-2-10-on-windows-11-with-active-vbs-hvci-nem-mode/23292 — Whonix forum — community — June 2026 — VBox 7.2.10 NEM hang/BSOD; 7.2.8 works.
22. https://www.digitaltrends.com/computing/windows-11-now-blocks-local-setup-but-a-newborn-trick-still-opens-the-door/ — Digital Trends — community/press — 2025-10-07 — bypassnro removed; local-only OOBE paths removed in 26220.6772.
23. https://techcommunity.microsoft.com/discussions/windows11/why-oobebypassnro-not-working-for-windows-11-25h2/4465864 — Microsoft Tech Community — community — Oct 2025 - Mar 2026 — bypassnro dead on 25H2; audit mode, autounattend; "Domain join instead" Pro only.
24. (snippet-only, weaker) https://knowledge.broadcom.com/external/article/414966/vsan-disks-are-ssd-disks-showing-as-hdd.html (VMware guest BusType SAS/HDD); https://learn.microsoft.com/en-us/windows-hardware/drivers/storage/msft-physicaldisk (BusType enum); https://docs.oracle.com/en/virtualization/virtualbox/6.0/user/harddiskcontrollers.html (VBox controllers); https://woshub.com/how-to-connect-a-usb-drive-directly-to-a-hyper-v-vm/ and https://redmondmag.com/Articles/2018/05/17/USB-Passthrough-in-HyperV.aspx (conflicting claims about Hyper-V USB pass-through disks); https://easeus.com/computer-instruction/exfat-allocation-unit-size.html and https://4ddig.tenorshare.com/windows-fix/allocation-unit-size-guide.html (exFAT defaults, conflicting); https://www.neowin.net/news/microsofts-official-windows-11-virtual-machines-are-no-longer-available/ (dev VMs pulled Oct 2024); https://heise.de/-10778091 and https://www.neowin.net/amp/vmware-workstation-pro-25h2u1/ and the Broadcom community USB thread (VMware 25H2 USB/NAT issues); https://www.neowin.net/news/virtualbox-722-fixes-tpm-windows-on-arm-issues-and-more/ and https://heise.de/-11269538 (VBox 7.2.x fixes); https://woshub.com/system-restore-points-windows/ (System Protection off by default; Checkpoint-Computer).
