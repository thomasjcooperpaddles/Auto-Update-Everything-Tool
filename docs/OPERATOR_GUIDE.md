# AutoUpdate Tool - Operator Guide (P17.5)

Version 1.0.0-rc1, 2026-11-26. For the person running the tool from the USB
stick. Everything here is checked against the code in `src\`.

---

## 1. What it does, in one minute

The tool runs from a USB stick on one Windows 10/11 PC at a time:

1. **Checks** the machine first, without changing anything:
   - BitLocker, a pending restart, battery and charger, free space, internet.
   - Disk health, event logs, devices, services, crash dumps.
   - System files and the component store.
   - Start-up entries, signatures, Defender, Norton, and the privacy settings.
2. **Plans** fixes and updates. In **Audit** mode it stops here and reports.
3. In **Auto** mode it then:
   - Makes a restore point and a snapshot.
   - Removes Norton if it is present.
   - Applies the planned fixes, privacy settings and DNS.
   - Installs app, Windows and driver updates.
   - Verifies everything, then cleans up only if nothing new went wrong.

It never touches BIOS or firmware, never makes installed updates permanent,
never empties the Recycle Bin or Downloads, never defragments an SSD, and
never force-closes a running app.

---

## 2. Running it

1. Plug in the stick. Open it in File Explorer.
2. Run one of these from a Command Prompt or PowerShell window opened on the stick:

   ```powershell
   .\Start-AutoUpdate.cmd -Audit
   ```
   ```powershell
   .\Start-AutoUpdate.cmd -Auto
   ```

   With neither switch the tool runs **Audit**. Both switches together are refused.
3. Approve the **UAC prompt** (Windows asks for administrator rights). If you
   click **No**, nothing runs and the tool exits with code 2.
4. Wait. An audit takes about 5 minutes on a fast laptop. Most of that is
   the DISM and SFC scans, the signature check and the Windows Update search.
5. At the end, the window shows the summary and the **Decision Queue**
   (section 5), then waits: **press Enter** to close it.

Always start with `-Audit` on a machine you have not seen before. Read the
summary, then decide whether to run `-Auto`.

### Before an Auto run

- **Laptop:** plug in the charger. On battery, every change step is refused.
- **Pending restart:** restart first. The tool refuses changes while Windows is waiting for one.
- **BitLocker / Device Encryption on an internal drive:** the whole run is
  refused. Decrypt first (Settings > Privacy & security > Device encryption).
  An encrypted *external* drive is only reported.
- Close what you are working in. The tool defers updating a running app;
  it never closes it for you.

### When it asks for a restart

The window says **Restart required**. Use **Start > Power > Restart**, not
Shut down: Fast Startup means Shut down does not finish updates. Sign in
again **with the stick plugged in**. The run continues on its own from
where it stopped. It resumes up to 3 times, then gives up and says so.

---

## 3. Exit codes

| Code | Meaning | What to do |
|---|---|---|
| 0 | Completed, no restart needed | Read the summary. |
| 1 | Completed, restart required | Restart (not Shut down). |
| 2 | Refused at a gate | The summary says which: UAC declined, not on a USB stick, BitLocker on, pending restart, laptop on battery, another copy already running. Fix that and run again. |
| 3 | Aborted | No restore point could be made, the repair kill switch tripped, the health gate failed (disk trouble: report-only run), or a change step crashed. Read the summary before doing anything else. |
| 4 | Internal error | A bug in the tool. Keep the run folder and report it. |
| 5 | Audit run completed | Read the summary. |

A run where some *checks* failed still finishes. Failed checks are listed
in `summary.json` under `check_failures` and `stage_failures`. A failed
safety check always fails safe: changes are refused, the run becomes
report-only, or cleanup is skipped.

---

## 4. Reading the results

Every run makes a folder on the stick: `logs\<COMPUTER>_<yyyyMMdd-HHmmss>\`.

| File | What it is |
|---|---|
| `summary.json` | The short version: mode, exit code, counts by stage, measurements before/after, verify verdict, cleanup gate, failed checks/stages. **Read this first.** |
| `events.jsonl` | Every step, one JSON line each: stage, what was checked or changed, before/after values, how to revert, how long it took. Failures carry the full error detail. |
| `console.txt` | A copy of what the window showed. |
| `artifacts\` | Raw output of every program the tool ran (DISM, sfc, winget, powercfg, manage-bde...). |
| `snapshot\` | Auto only: what the machine looked like before any change (section 6). |

Useful `kind` values in `events.jsonl`:
- `found`: something seen.
- `touched`: something changed. It has `before`, `after` and `revert`.
- `skipped`: not done, with the reason.
- `failed`: a change that did not work.
- `error`: a check that could not run. The rest still ran.
- `decision`: your answer to a queue item.

Machine state that carries between runs lives in `state\machines\<key>\`,
where the key is usually `SN-<BIOS serial>`. It holds the disk-health
history, the privacy settings applied before (to spot settings a feature
update turned back on), and unanswered decisions.

---

## 5. The Decision Queue

Some findings need a person to decide, for example a Windows system file
that is not validly signed. They are shown at the end of the run:

- **Enter** picks the default.
- Type the **number** or the **option name** to pick another option.
- Type **skip** to decide later. The item is shown again next run.

Unanswered items are kept in `state\machines\<key>\queue.json`.

### Standing decisions (`config\decisions.json`)

| Key | Set to | Effect |
|---|---|---|
| `D-02` | `"opendns_on_laptops"` | Laptops get OpenDNS too. Default: desktops only; laptops are report-only. |
| `D-04` | `"location_unchanged"` | Location services are left alone. Default: location off. Desktops: the location service is off. Laptops: only apps are blocked from location, so automatic time zone and Find My Device keep working. |

`null` means unanswered: the default applies.

---

## 6. Undoing things

Every change in an Auto run is undoable:

1. **System Restore point** (made first; nothing else changes without it).
   Undo everything: Start > type "restore point" > System Restore > pick
   the point the tool made (its sequence number is in the S04 "restore
   point" event in `events.jsonl`).
2. **Snapshot** in `logs\<run>\snapshot\`:

   | File | Undo with |
   |---|---|
   | `reg_N.reg` | Every registry key the run was about to change, exported before the change. Double-click to import it back. |
   | `reg_absent_before.json` | Keys that did not exist before. Delete them to undo. |
   | `dns_before.json` | DNS servers per adapter (the tool reverts these itself if OpenDNS fails to verify). |
   | `services_before.json`, `power_before.json`, `firewall_rules_before.json` | Service start types, power plan, firewall rules. |
   | `apps_before.json` | `winget export` of the installed apps and versions. |
   | `manifest.json` | SHA-256 of every snapshot file, so you can tell they were not altered. |

3. **Per change:** each `touched` event in `events.jsonl` has a `revert`
   field saying exactly how to undo that one change.
4. **Drivers:** a driver update that leaves a device with a problem is
   rolled back by the tool. Any other driver can be rolled back in Device
   Manager > device > Driver > Roll Back Driver.
5. **Windows.old** is kept unless the cleanup gate passes: no new
   problems, no failed update, no feature update this run, healthy disks.
   While it exists, Settings > System > Recovery > Go back still works.

---

## 7. Things to know (from testing)

- **UAC set to "never notify" / silent elevation**: the tool logs a warning.
  It still runs, because no prompt appears.
- **Signed in as a standard user, elevated with another admin's password**:
  the per-user privacy settings land in the *admin's* profile. Avoid this
  for now; it is a known open item.
- **Recall** settings take effect after the next restart.
- **OpenDNS replacing Cloudflare/Google/Quad9** turns off encrypted DNS.
  The event says so.
- **Dell consumer laptops** (e.g. G16): Dell Command Update reports "model
  not supported". The tool falls back to Windows Update for drivers.
- **Insider builds** may report missing programs for old Windows tasks.
  They are labelled harmless.
- **Patch My PC** runs only from a hash-verified copy in `tools\PatchMyPC`,
  with the arguments in `config\settings.json` (`patchmypc.args`, default
  `/silent`). Its result is judged by installed versions before vs after.
- **No internet after a DNS flush:** the tool resets Winsock (needs a
  restart) only on machines with no static IP, VPN or virtual adapter;
  otherwise it only reports. It never runs `netsh int ip reset`.
- **Blue screens:** with `cdb` on the stick, the crashing driver's devices
  get their Windows Update drivers first.
- Findings are **reported, not fixed**, for anything security-related:
  unsigned programs, odd start-up entries, Defender exclusions, hosts file,
  proxies, extra administrators. Some are legitimate (work or custom setups).

---

## 8. Release build (for whoever prepares the stick)

1. Format the stick **exFAT** without choosing an allocation size:
   `format X: /FS:exFAT /Q` (never `/A`).
2. Build onto the empty stick from the dev copy:
   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File <dev>\src\build\Build-Release.ps1 -Target X:\ -Version 1.0.0
   ```
   It refuses a non-empty target and never formats anything. Dev, tests,
   build and docs folders are left out, so dev mode cannot be switched on
   from a release stick.
3. `RELEASE.json` on the stick lists every file with its SHA-256.
4. Optional tools go in `tools\<name>\` with a `SOURCE.json`. Until a tool is
   there, its step is skipped and logged:
   - Dell Command Update, HP Image Assistant, Lenovo Thin Installer.
   - Patch My PC portable, cdb, sigcheck.

## 9. First runs on real PCs (2026-12-08)

- Copy the release folder (e.g. `release_candidates\1.0.0-rc5`) to the stick
  as `<stick>:\AutoUpdateTool`; run `Start-AutoUpdate.cmd -Audit` from the
  stick first, read `summary.json`, then `-Auto`. The release has no `dev\`
  folder, so it only runs from a USB stick (checked: a SanDisk exFAT stick is
  accepted, internal NVMe drives are refused).
- VPN running: a network DNS that only the VPN blocks is reported, not
  changed (the tool changes an adapter's DNS only when Windows cannot
  resolve names at all).
- Drivers: Dell, HP and Lenovo business models get the maker's own driver
  pack (no vendor app installed; hash + maker signature checked; only drivers
  for hardware in the PC; never firmware). ASUS, Acer and consumer models the
  catalogs do not list get Windows Update drivers; the summary says which.
  Turn the packs off with `oem.driver_packs = false` in `config\settings.json`.
- A driver pack can be 1-3 GB: the first Dell / HP / Lenovo business run
  needs time and C: space (the tool skips the pack below pack size x 3 + 5 GB).
