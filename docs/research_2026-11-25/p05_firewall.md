# P5 - Firewall reconcile after app updates (stage S11, feature #7)

Research date: 2026-11-25. Scope: Windows PowerShell 5.1 (NetSecurity module) on Win10 22H2 and Win11 24H2/25H2 x64. Web research only; nothing was run on any machine. Labels: [D-official] = Microsoft or vendor documentation; [D-community] = forums, Q&A, blogs. "(snippet)" means the claim comes only from a search-result excerpt because the page refused the fetch (HTTP 403). These are weaker and need re-checking.

---

## P5.1 Rule inventory (NetSecurity in PS 5.1)

### Takeaway
The data model supports a fast bulk inventory: one `-All` call for rules, one for application filters, then a join in memory. The path in each filter must be normalized (expand environment variables, compare case-insensitively) before keying. Read from ActiveStore so every enforced rule is seen. Write only to PersistentStore.

### Cited Findings
- [D-official] Program and Package are not properties of the rule object. They live in a separate `MSFT_NetApplicationFilter` CIM object. Microsoft says "The filter to rule relationship is always one-to-one and is managed automatically. Rule parameters associated with filters can only be queried using filter objects." -- [S1](https://learn.microsoft.com/en-us/powershell/module/netsecurity/get-netfirewallapplicationfilter)
- [D-official] `Get-NetFirewallApplicationFilter` has three parameter sets:
  - `-All` returns every application filter in a store.
  - `-Program`/`-Package` (ByQuery) return filters matching those values.
  - `-AssociatedNetFirewallRule` takes rules from the pipeline.

  Filters can be piped back into `Get-NetFirewallRule` to get their rules. -- [S1](https://learn.microsoft.com/en-us/powershell/module/netsecurity/get-netfirewallapplicationfilter)
- [D-official] `-Program` is documented as "the full path to an application file". Microsoft's own example sets `-Program %SystemRoot%\System32\messenger.exe`, so environment-variable paths are valid stored values. The parameter does not support wildcards. -- [S1](https://learn.microsoft.com/en-us/powershell/module/netsecurity/get-netfirewallapplicationfilter)
- [D-official] PolicyStore values:

  | Store | What it holds | Access |
  |---|---|---|
  | `PersistentStore` | Local static rules created manually or by installers. Default store. | Read-write |
  | `ActiveStore` | Sum of all stores: GPO RSOP plus the local stores and Windows service hardening (WSH) | Read |
  | `RSOP` | Sum of GPOs | Read-only |
  | `SystemDefaults` | Default state of shipped rules | Read-only |
  | `StaticServiceStore` | Shipped service restrictions | Read-only |
  | `ConfigurableServiceStore` | Third-party services; Store-app network-isolation rules | Read-write |
  | GPO stores (`localhost`, `domain\GPO`) | Group Policy rules | Per GPO |

  `Set-NetFirewallRule` "cannot be used to add an object to a policy store". -- [S1](https://learn.microsoft.com/en-us/powershell/module/netsecurity/get-netfirewallapplicationfilter), [S2](https://learn.microsoft.com/en-us/powershell/module/netsecurity/new-netfirewallrule)
- [D-community] The known slowness is mostly a first-call cost. On Server 2019, `(Get-NetFirewallRule).count` took 63.9 s on the first run in a new PowerShell window and 0.63 s on the second run in the same window. Answerers blamed one-time loading of the NetSecurity module and .NET. Q&A posted 2022-06-23. -- [S8](https://learn.microsoft.com/en-us/answers/questions/900598/powershell-command-runs-really-slow-on-first-run-t)
- [D-community] (snippet) Per-object calculated-property pipelines are slow; one report measured about 3 lines per second. Seen only in a Kiwix mirror of Stack Overflow question 68438128.

### Inferences
- Recommended pattern (not benchmarked by any source):
  ```powershell
  $r  = Get-NetFirewallRule -All -PolicyStore ActiveStore
  $af = Get-NetFirewallApplicationFilter -All -PolicyStore ActiveStore
  ```
  Build a hashtable of `$af` keyed by InstanceID and join it to the rules. Do the same for `Get-NetFirewallPortFilter -All`. This avoids one pipeline call per rule.
- Normalize the key with `[Environment]::ExpandEnvironmentVariables()` and `.ToLowerInvariant()`. Exclude `Any`/`System` and Package (Store app) rules from path matching.
- Run in 64-bit `powershell.exe`, because `%ProgramFiles%` expands differently in a 32-bit process.
- Use one PowerShell process for the whole run so the module load cost is paid once.
- A GPO-sourced block cannot be removed from PersistentStore. Report it instead of changing it.

### Gaps
- Not confirmed: that the application filter's InstanceID equals its rule's InstanceID. Test: `$x=Get-NetFirewallRule -All|select -f 1; ($x|Get-NetFirewallApplicationFilter).InstanceID -eq $x.InstanceID`.
- Not confirmed: whether Program reads back exactly as written (e.g. unexpanded `%ProgramFiles%`). Test: create a rule with `-Program '%ProgramFiles%\X\x.exe'` and read it back.
- No benchmark found for the `-All` join against the per-rule pipeline. Test: `Measure-Command` both on a machine with 500 or more rules.

---

## P5.2 Path mapping and apps with versioned install folders

### Takeaway
Install folders that change name on every update are a documented, recurring cause of firewall breakage (WebView2, Discord, Opera). Windows does not support wildcard program paths, so mapping each old path to its new path is the right approach.

### Cited Findings
- [D-official] Microsoft documents the WebView2 servicing path: "Microsoft Edge servicing updates the following versioned subfolders: `C:\Program Files (x86)\Microsoft\EdgeWebView\Application\<version>\`". Microsoft tells security tools to "Prefer publisher rules" and to trust msedgewebview2.exe by signature. Some Windows components load an OS-owned WebView2 copy from System32 whose version "might not match" the Evergreen runtime. ms.date 2026-02-26, updated 2026-09-11. -- [S6](https://learn.microsoft.com/en-us/deployedge/webview2-security-tools)
- [D-official] "The use of wildcard patterns, such as `C:\*\teams.exe` isn't supported in application rules. You can only create rules using the full path". The supported path-independent alternative is App Control AppID tags (`-PolicyAppId`). That requires deploying an App Control policy, which is out of scope. Updated 2026-10-08. -- [S3](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/rules)
- [D-community] GlassWire forum, post #16, 2025-08-15: WebView2 updates into a new versioned folder and GlassWire "silently blocks it", which breaks dependent apps. The same pattern is reported for Opera. Users asked for wildcard or publisher rules; no staff fix. -- [S9](https://forum.glasswire.com/t/keep-an-app-unblocked-in-the-firewall/13985/16)
- [D-community] Microsoft Q&A, 2024-05-13: msedgewebview2.exe blocked on a machine with Malwarebytes WFC installed. `Get-NetFirewallRule -PolicyStore ActiveStore` showed no blocking rule, and the thread is unresolved. Not every block shows up as a visible rule. -- [S7](https://learn.microsoft.com/en-us/answers/questions/1665727/msedgewebview2-exe-blocked-by-windows-firewall-cre)
- [D-community] (snippet) Discord support community threads 360038849831 and 19600528011799: each update creates a new `app-0.0.x` folder, rules must be recreated, duplicates pile up, and users rely on scripts. support.discord.com
- [D-community] (snippet) Microsoft Tech Community, 2021-02-14: "Every time MS Edge updates the firewall needs to ask permission". techcommunity.microsoft.com m-p/2133882

### Inferences
- Mapping rule: same leaf exe name, same parent of the version folder, and a version-like folder segment that differs. Take the before/after install locations from P3/P4 data.
- P_old often no longer exists after the update; treat that as normal.
- Do not map the System32 WebView2 copy as the new path.

### Gaps
- No primary page was read for Slack, Teams classic, Zoom, or Steam: STILL UNVERIFIED.
- No WebView2Feedback GitHub issue about firewall rules was found.

---

## P5.3 Cases A-D: precedence, defaults, prompts

### Takeaway
Block beats allow. Cases A and C must therefore disable or remove the offending block; adding an allow alone does nothing. Windows' first-run prompt creates inbound TCP+UDP rule pairs, including block pairs. Default outbound is allow, so an outbound block is almost always from a firewall manager or the user.

### Cited Findings
- [D-official] Precedence:
  1. "Explicitly defined allow rules take precedence over the default block setting".
  2. "Explicit block rules take precedence over any conflicting allow rules".
  3. More specific rules beat less specific ones, except against block rules.

  There is no admin-assigned rule ordering. Outbound rules follow the same rules. -- [S3](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/rules)
- [D-official] The first-run prompt:
  - An admin who answers No or cancels gets block rules: "Two rules are typically created, one each for TCP and UDP traffic".
  - A non-admin gets block rules whatever they choose.
  - The rules "must be deleted to generate the prompt again".
  - Allowing outbound by default is recommended.

  -- [S3](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/rules)
- [D-official] The authenticated bypass (`-OverrideBlockRules`) needs IPsec authentication (inbound requires RemoteUser/RemoteMachine), so it is not usable for a normal app allow. -- [S2](https://learn.microsoft.com/en-us/powershell/module/netsecurity/new-netfirewallrule)
- [D-official] `New-NetFirewallRule` facts:
  - Defaults: Direction Inbound, Action Allow, Profile Any, Protocol Any, PolicyStore PersistentStore.
  - `-DisplayName` is required and locale-dependent.
  - `-Name` "acts just like a file name ... only one rule with a given name may exist in a policy store at a time". Its default is random.
  - Rules with the same Name from merged stores overwrite one another.
  - `-Group` sets the source string for DisplayGroup; DisplayGroup cannot be set at creation.
  - Profile values: Any, Domain, Private, Public, NotApplicable.

  Updated 2025-05-14. -- [S2](https://learn.microsoft.com/en-us/powershell/module/netsecurity/new-netfirewallrule)
- [D-official] netsh exposes the default policy (`set firewallpolicy blockinbound/allowoutbound/blockoutbound`) and the `inboundusernotification` setting. -- [S4](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/netsh-advfirewall)
- [D-official] Microsoft recommends documenting rules with app details, ports, and "notes like creation date". -- [S3](https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/rules)

### Inferences
- **Case A:** mirror the ALLOW (same direction, profile, protocol, ports), AND disable the PersistentStore BLOCK on P_new with `Set-NetFirewallRule -Name X -Enabled False`. Disabling is reversible and keeps evidence.
- **Case B:** create the mirrored BLOCK. Any existing allow loses to it automatically; leave the allow and log it.
- **Case C:** an outbound allow is useless while an outbound block exists, so the outbound block must also be disabled. Prompt-created inbound blocks stay as they are.
- The 7.1 wording should say "disable the block" explicitly for A and C.
- Write the new Program in the same style as the old rule (e.g. with `%ProgramFiles%`).
- Give tool rules a deterministic `-Name` prefix (e.g. `AUT-...`), a `-Group` of `AutoUpdateTool`, and a `-Description` holding the date and source rule Name.
- Always address rules by `-Name`, never by DisplayName.
- Default profile settings can be read with `Get-NetFirewallProfile` (DefaultOutboundAction, NotifyOnListen). These property names were not read on a page in this session.

---

## Authorship (scope 7.1 [U])

### Takeaway
The rule object has no author field. `Owner` applies only to Store/AppContainer rules, and Group and Description are free text. However, the firewall operational event log records the modifying application and user when a rule is added, so authorship can be recovered while the log still holds the event.

### Cited Findings
- [D-official] `-Owner` is an SDDL SID: "All Windows Store applications ... create network isolation rules ... where the user that installed the application is the owner". Group and Description are free text. -- [S2](https://learn.microsoft.com/en-us/powershell/module/netsecurity/new-netfirewallrule)
- [D-community] Event 2004 in channel `Microsoft-Windows-Windows Firewall With Advanced Security/Firewall` records:
  - ModifyingUser (SID)
  - ModifyingApplication (full image path, e.g. netsh.exe)
  - RuleId, RuleName, Direction, Action (3 = allow, 2 = block), ApplicationPath

  On recent Win11 builds it is replaced by 2071. -- [S10](https://psmths.gitbook.io/windows-forensics/artifacts-by-type/event-log-artifacts/microsoft-windows-windows-firewall-with-advanced-security/evtx-2004-firewall)
- [D-community] (snippet) Sigma rules list 2004 (Win10), 2071 (Win11) and 2097 as rule-added IDs (detection.fyi `win_firewall_as_add_rule`). A Microsoft Q&A user says 2097 replaced 2004 on Win10 (learn.microsoft.com/en-us/answers/a/1499317). **Conflict:** the sources disagree on which ID applies to which OS.

### Inferences
- If ModifyingApplication is a WFC or GlassWire binary, the block was tool-set. If it is mmc.exe, netsh.exe, or powershell.exe, it was probably manual.
- The log has a finite size, so old events roll off. The fallback proxy is still "the old-path rule's state shows the operator's intent".
- (UNVERIFIED, from training knowledge) Windows prompt-created rules have Names starting `TCP Query User{...}` / `UDP Query User{...}`.

### Gaps
- Which event ID each OS build logs, and whether 2097 has the same fields. Test on each OS:
  ```powershell
  Get-WinEvent -LogName 'Microsoft-Windows-Windows Firewall With Advanced Security/Firewall' -MaxEvents 50 |
      ? Id -in 2004,2071,2097 | % ToXml
  ```
  Add a test rule first, then check which ID appears.
- The log's default size and retention were not found.

---

## P5.4 Third-party firewall manager detection

### Takeaway
Windows Firewall Control is actively maintained by Binisoft under the Malwarebytes brand: 6.41.0.0, released 2026-11-22. Its UI process is `wfcUI.exe`, renamed from `wfc.exe` in 6.9.4.0. A WFC service enforces profiles and Secure Rules, and Secure Rules disables rules added outside WFC. Rules our tool creates can therefore be undone. simplewall and TinyWall block at a lower layer (WFP) that Windows Firewall rules don't show.

### Cited Findings
- [D-official vendor] Binisoft changelog entries:

  | Version | Entry |
  |---|---|
  | 6.41.0.0 | Top entry, dated 2026-11-22 |
  | 6.9.4.0 | "The process wfc.exe was renamed to wfcUI.exe." |
  | 6.28.0.0 | "Revert profile is now enforced by the service" |
  | 6.19.0.0 | Secure Rules "disables an unauthorized rule added from outside of WFC" |
  | 6.37.0.0 | "Secure Rules may remain disabled in some circumstances even if it may appear as enabled" |
  | 6.9.8.0 | Uninstall fails to restore the previous Windows Firewall rules if Secure Rules is enabled |
  | 6.33.0.0 | Wildcards supported in notification exceptions (WFC-side only) |
  | 6.13.0.0 | A rule can be edited even when its path doesn't exist |
  | 6.9.0.0 | Notification modes exist only in the Medium Filtering profile |
  | 6.28 / 6.29 | Learning Mode was enabled automatically in 6.28 |

  -- [S5](https://www.binisoft.org/changelog.txt)
- [D-official vendor] The WFC User Guide PDF (54 pages, metadata 2026-11-22) has FAQ entries on Store apps with "a different path after an update" and on programs with "a different path on each run". The PDF text could not be extracted, so those entries were not read. -- [S11](https://binisoft.org/pdf/guides/Malwarebytes-WFC-User-Guide.pdf)
- [D-community] (snippet) Wilders Security posts 3051858 and 3192213:
  - The WFC developer says rules are path-based, so a changed path needs a new rule.
  - A user workaround is a folder notification exception, which makes WFC auto-create allow rules for new paths.
- [D-community] (snippet) A forum thread says enabling Secure Rules warns that "every rule that is not in an authorized group will be deleted".
- [D-community] (snippet) Malwarebytes help articles 38831089717275 and 38986975894555 describe a "Windows Firewall Control Rules tab", so WFC is also exposed inside Malwarebytes for Windows.
- [D-community] (snippet) TinyWall runs its own service, "independent from the built-in Windows firewall". simplewall "does not interact in any level with Windows Firewall" and has no service. Sources: ghacks, AlternativeTo, GitHub henrypp/simplewall.

### Inferences
Candidate entries for `firewall-managers.json`. Only `wfcUI.exe` is confirmed; everything else is UNVERIFIED:
- **WFC:** process `wfcUI.exe`; service likely `_wfcs` / `wfcs.exe`; uninstall registry DisplayName "Windows Firewall Control"
- **GlassWire:** service `GlassWire`
- **TinyWall:** service `TinyWall`
- **simplewall:** process `simplewall.exe`
- **Malwarebytes:** `MBAMService`

Match on several signals (uninstall registry, service, process) rather than one. Add a report warning that a WFP-level manager can block traffic that no Windows Firewall rule shows.

### Gaps
- WFC's service name and its rule naming and grouping are unconfirmed. Test on .209:
  ```powershell
  Get-Service | ? { $_.Name -match 'wfc' -or $_.DisplayName -match 'Firewall Control' }
  Get-NetFirewallRule | ? DisplayName -match webview | fl *
  ```

---

## P5.5 Logging and revert

### Takeaway
`netsh advfirewall import` loads a whole policy into the current store; there is no per-rule import. Re-importing `firewall_before.wfw` would also undo unrelated changes made since S04. Per-rule revert needs a JSON journal of each rule's full properties, used with Remove/Set/New. Keep the .wfw only as a full-policy fallback.

### Cited Findings
- [D-official] `export` "Exports the current firewall policy settings to a specified file". `import` "Imports firewall policy settings from a specified file into the current policy store". There is no per-rule import. `firewall delete` removes "all matching" rules. ms.date 2025-07-24. -- [S4](https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/netsh-advfirewall)
- [D-community] (snippet) pureinfotech, winaero, and majorgeeks say import overwrites the current settings. One comment says import fails when local group policy controls the firewall.
- [D-official] A rule's Name is unique per store, and a recreated rule must be made with `New-NetFirewallRule -PolicyStore`. -- [S1](https://learn.microsoft.com/en-us/powershell/module/netsecurity/get-netfirewallapplicationfilter), [S2](https://learn.microsoft.com/en-us/powershell/module/netsecurity/new-netfirewallrule)

### Inferences
- Journal each rule with `ConvertTo-Json -Depth 4` before changing it. Include the rule plus its Application, Port, Address, Service, InterfaceType and Security filters.
- To revert:
  - Created rules: `Remove-NetFirewallRule -Name`.
  - Disabled rules: `Set-NetFirewallRule -Enabled True`.
  - Deleted rules: `New-NetFirewallRule` with the captured properties and the original `-Name`.
- Never cross-import a .wfw between machines or OS versions.

### Gaps
- No Microsoft page states outright that import deletes rules missing from the file. VM test: export, add a dummy rule, import, and check whether the dummy rule is gone (expected: gone).

---

## Verdicts on [K]/[U] facts

| # | Fact / assumption | Verdict | Evidence | Exact test if open |
|---|---|---|---|---|
| V1 | P5.1 [K] inventory via Get-NetFirewallApplicationFilter / Get-NetFirewallRule, keyed by path | **CONFIRMED with caveats**: use `-All` and a join; normalize env vars and case; read ActiveStore; exclude Package and `Any` | S1, S2 [D-official]; S8 [D-community] | Join-key and stored-form tests (P5.1 Gaps) |
| V2 | "Windows does not record a rule's author" | **CORRECTED (partly)**: no field on the rule; the event log records ModifyingApplication and ModifyingUser (2004 / 2071 / 2097) | S2 [D-official]; S10 [D-community] | Event ID test per OS |
| V3 | [U] manual vs tool-set block can't be told apart | **STILL UNVERIFIED / partly solvable**: use the event log while events are retained; otherwise the old-path proxy | S10 | Create a block in WFC and one in wf.msc on a VM; compare ModifyingApplication |
| V4 | Revert = re-import of firewall_before.wfw for the rule set | **CORRECTED**: import is whole-policy; use a per-rule JSON journal | S4 [D-official]; netsh guides (snippet) | Export, dummy rule, import test |
| V5 | Case A: replace the block with an allow | **CONFIRMED, refined**: the block must be disabled, because block beats allow | S3 | - |
| V6 | Case C: outbound allow only | **CONFIRMED, refined**: the outbound block must also be disabled; prompt rules are inbound TCP/UDP pairs | S3 | - |
| V7 | Wildcard or folder program rules | **CORRECTED**: not supported; AppID tags are the only path-independent option | S3; S9 | - |
| V8 | WFC wrote the WebView2 block and may re-create it | **CONFIRMED plausible**: Secure Rules and the service enforce rules | S5; S7; Wilders (snippet) | Check ModifyingApplication on .209 |
| V9 | WFC detectable by service or process | **PARTLY CONFIRMED**: wfcUI.exe confirmed; service name UNVERIFIED | S5 | Get-Service test |
| V10 | WFC current in Nov 2026 | **CONFIRMED**: 6.41.0.0, 2026-11-22 | S5 | - |
| V11 | Versioned folders break rules | **CONFIRMED** for WebView2, Discord, Opera; Slack, Teams, Zoom and Steam UNVERIFIED | S6, S9; Discord (snippet) | - |
| V12 | Address rules by DisplayName | **CORRECTED**: use `-Name`, which is unique per store | S2 | - |
| V13 | Win10 vs Win11 | Cmdlets are the same; the rule-added event ID differs | S10; snippets | Event ID test |

PS7 flag: every pattern above is Windows PowerShell 5.1 NetSecurity. None is PS7-only.

## Pitfalls and known bugs
1. Block beats allow. An allow added without disabling the block silently does nothing [S3].
2. Prompt rules come in TCP+UDP pairs, and the prompt never reappears while they exist [S3].
3. Duplicate DisplayNames are legal and common [S2].
4. Program paths may be stored with environment variables [S1], and 32-bit PowerShell expands them differently.
5. The first NetSecurity call in a process can take tens of seconds [S8].
6. GPO-sourced rules cannot be changed in PersistentStore [S1].
7. WFC Secure Rules bugs: it can look enabled while off (fixed in 6.37), and uninstall restore fails while it is on (6.9.8.0). Learning Mode was auto-enabled in 6.28 [S5].
8. Some blocks leave no visible Windows Firewall rule [S7]. WFP-level managers behave this way.
9. A whole-policy import discards unrelated changes made since the export [S4].
10. The System32 WebView2 copy is not the Evergreen runtime [S6].

## Numbered source list

| # | URL | Publisher | Type | Date | Establishes |
|---|---|---|---|---|---|
| S1 | https://learn.microsoft.com/en-us/powershell/module/netsecurity/get-netfirewallapplicationfilter | Microsoft Learn | official | upd. 2025-05-14 | Filter model, `-All`, PolicyStore values, env-var Program |
| S2 | https://learn.microsoft.com/en-us/powershell/module/netsecurity/new-netfirewallrule | Microsoft Learn | official | upd. 2025-05-14 | Defaults, Name uniqueness, Group, Owner, OverrideBlockRules |
| S3 | https://learn.microsoft.com/en-us/windows/security/operating-system-security/network-security/windows-firewall/rules | Microsoft Learn | official | upd. 2026-10-08 | Precedence, prompt-created blocks, no wildcards, AppID tags |
| S4 | https://learn.microsoft.com/en-us/windows-server/administration/windows-commands/netsh-advfirewall | Microsoft Learn | official | upd. 2026-02-16 | export / import / reset, firewallpolicy |
| S5 | https://www.binisoft.org/changelog.txt | Binisoft | official vendor | 2026-11-22 | WFC status, wfcUI.exe, Secure Rules, Learning Mode |
| S6 | https://learn.microsoft.com/en-us/deployedge/webview2-security-tools | Microsoft Learn | official | upd. 2026-09-11 | WebView2 versioned path, publisher trust |
| S7 | https://learn.microsoft.com/en-us/answers/questions/1665727/msedgewebview2-exe-blocked-by-windows-firewall-cre | Microsoft Q&A | community | 2024-05-13 | WebView2 blocked with WFC installed; no visible rule |
| S8 | https://learn.microsoft.com/en-us/answers/questions/900598/powershell-command-runs-really-slow-on-first-run-t | Microsoft Q&A | community | 2022-06-23 | First-run slowness of Get-NetFirewallRule |
| S9 | https://forum.glasswire.com/t/keep-an-app-unblocked-in-the-firewall/13985/16 | GlassWire forum | community | 2025-08-15 | Versioned-folder updates silently blocked |
| S10 | https://psmths.gitbook.io/windows-forensics/artifacts-by-type/event-log-artifacts/microsoft-windows-windows-firewall-with-advanced-security/evtx-2004-firewall | psmths gitbook | community | undated | Event 2004 / 2071 fields, ModifyingApplication |
| S11 | https://binisoft.org/pdf/guides/Malwarebytes-WFC-User-Guide.pdf | Binisoft / Malwarebytes | official vendor | 2026-11-22 | FAQ on path changes exists (content not extracted) |

Snippet-only (pages refused fetch; weaker evidence):
- Discord community posts 360038849831 and 19600528011799
- Wilders posts 3051858 and 3192213
- help.malwarebytes.com articles 38831089717275 and 38986975894555
- detection.fyi Sigma `win_firewall_as_add_rule`
- learn.microsoft.com/en-us/answers/a/1499317
- pureinfotech, winaero, majorgeeks (netsh import)
- ghacks, AlternativeTo, GitHub henrypp/simplewall
- techcommunity m-p/2133882
