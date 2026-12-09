# P13 Configure: maximum privacy (#36) + OpenDNS rule (#21), stage S09: research notes

Researched 2026-11-25, web only. Raw findings per batch come first, then the synthesis sections (P13.2-P13.6, the privacy.json table, verdicts, sources). "Pro NO" = Microsoft documents that the policy does not take effect on Pro (so not on Home either). Home is never listed in the Policy CSP tables. All cmdlets named here are inbox DnsClient/NetAdapter cmdlets in PS 5.1; the DoH cmdlets are Win11 only. No example is PS7-only.

## P13.1 Diagnostic data and privacy.json candidates

### Takeaway
Microsoft states "Diagnostic data off" (AllowTelemetry=0) is only available on Server, Enterprise and Education. The privacy-guide page lists Pro but not Home in its "Applies to". Many CloudContent policies (DisableWindowsConsumerFeatures, DisableSoftLanding, DisableWindowsSpotlightFeatures, DisableCloudOptimizedContent) are marked "Pro: no" in the Policy CSP, so they are Enterprise/Education only.

### Cited Findings (raw, batch 1)
- Four levels: Diagnostic data off (Security) = 0, Required (Basic) = 1, Enhanced = 2 (Win10 1809 and earlier / Server 2016-2019 only; "not available on Windows 11"), Optional (Full) = 3. Quote: "Diagnostic data off ... is only available on Windows Server, Windows Enterprise, and Windows Education editions." Required is the default from Win10 1903. If both the Computer and User policies are set, "the more restrictive policy is used." Page ms.date 2025-09-11, updated 2025-11-07. Applies-to list: Win10/11 Enterprise, Education, Professional; Server 2016+ (Home not listed). — [D-official] [Configure Windows diagnostic data in your organization](https://learn.microsoft.com/en-us/windows/privacy/configure-windows-diagnostic-data-in-your-organization)
- LimitDumpCollection (WER sends only kernel minidumps and user triage dumps) and LimitDiagnosticLogCollection (no diagnostic logs sent): the page says "The last two policies are only available on Windows 11 and Windows Server 2022." GP path: Computer Config > Admin Templates > Windows Components > Data Collection and Preview Builds. — same source
- Do not block settings-win.data.microsoft.com (OneSettings): Microsoft uses it "to remotely configure diagnostics-related settings" and says it "doesn't upload Windows diagnostic data". — same source
- Win10 1803+: the user can still pick a more restrictive level in Settings unless the "Configure diagnostic data opt-in settings user interface" policy is set. — same source
- Manage-connections page (ms.date 2026-02-12). Applies to: Win11 Enterprise, Win10 Enterprise 1607+, Server 2016/2019. Registry values:
  - Advertising ID: HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AdvertisingInfo Enabled=0; HKLM\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo DisabledByGroupPolicy=1 (DWORD)
  - Activity history: HKLM\Software\Policies\Microsoft\Windows\System EnableActivityFeed=0, PublishUserActivities=0, UploadUserActivities=0
  - Search: HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search AllowCortana=0, AllowSearchToUseLocation=0, DisableWebSearch=1, ConnectedSearchUseWeb=0
  - Find My Device: HKLM\SOFTWARE\Policies\Microsoft\FindMyDevice AllowFindMyDevice=0
  - Location: HKLM\Software\Policies\Microsoft\Windows\LocationAndSensors DisableLocation=1; HKLM\Software\Policies\Microsoft\Windows\AppPrivacy LetAppsAccessLocation=2 (Force Deny)
  - Consumer experiences: HKLM\SOFTWARE\Policies\Microsoft\Windows\CloudContent DisableWindowsConsumerFeatures=1; HKCU\SOFTWARE\Policies\Microsoft\Windows\CloudContent DisableTailoredExperiencesWithDiagnosticData=1
  - Spotlight: HKCU\SOFTWARE\Policies\Microsoft\Windows\CloudContent DisableWindowsSpotlightFeatures=1, DisableCloudOptimizedContent=1 ("must be done within 15 minutes after Windows ... is installed")
  - Speech: HKCU\Software\Microsoft\Speech_OneCore\Settings\OnlineSpeechPrivacy HasAccepted=0
  - Inking/typing: HKCU\Software\Microsoft\InputPersonalization RestrictImplicitInkCollection=1, RestrictImplicitTextCollection=1
  - Feedback: HKLM\Software\Policies\Microsoft\Windows\DataCollection DoNotShowFeedbackNotifications=1; AllowTelemetry=0 ("Security level, Enterprise only"); when it is set by policy, the UI doesn't show the Security level
  - Services Configuration (OneSettings): HKLM\Software\Policies\Microsoft\Windows\DataCollection DisableOneSettingsDownloads=1. Warning: "apps using this service may stop working."
  - Defender: SpyNetReporting=0 (MAPS off) under HKLM\Software\Policies\Microsoft\Windows Defender\Spynet; SubmitSamplesConsent=2 = Never Send; Tamper Protection must be off before these policy keys apply (1903+)
  - Delivery Optimization: HKLM\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization DODownloadMode=99 (Simple) stops peer and DO cloud traffic. Quote: "By default, PCs running Windows 10 or Windows 11 will only use Delivery Optimization to get and receive updates for PCs and apps on your local network."
  - Start recommendations: HKCU\...\Explorer\Advanced Start_TrackDocs=0
  - Breakage the page names: the MSA service (wlidsvc) disabled stops feature-update offers; disabling Teredo breaks some Xbox features and DO peering; forcing background apps to Deny can break Search; disabling Store apps also stops automatic app updates; the RTLFB breaks "Get Help" / "Give us Feedback". Microsoft "doesn't recommend" disabling WU, root cert update or Defender.
  - RTLFB warnings: Reset this PC removes the settings; "egress traffic can also occur during Windows updates or upgrades"; upgrading to an Insider build sets diagnostics to Optional.
  — [D-official] [Manage connections from Windows OS components to Microsoft services](https://learn.microsoft.com/en-us/windows/privacy/manage-connections-from-windows-operating-system-components-to-microsoft-services)
- Policy CSP Experience (ms.date 2026-10-14) edition matrix:
  - AllowWindowsConsumerFeatures (DisableWindowsConsumerFeatures, HKLM CloudContent): Pro NO; Ent/Edu/IoT Ent yes; Win10 1607+
  - AllowWindowsTips (DisableSoftLanding, HKLM CloudContent): Pro NO
  - AllowWindowsSpotlight (DisableWindowsSpotlightFeatures, User): Pro NO
  - DisableCloudOptimizedContent (Device): Pro NO, Win11 21H2+
  - DisableConsumerAccountStateContent: Pro NO, Win11 21H2+
  - ConfigureWindowsSpotlightOnLockScreen: Pro NO ("only available for Enterprise SKUs")
  - AllowSpotlightCollection, AllowWindowsSpotlightOnSettings, ...OnActionCenter, ...WindowsWelcomeExperience: Pro NO
  - AllowTailoredExperiencesWithDiagnosticData (DisableTailoredExperiencesWithDiagnosticData, User, HKCU\Software\Policies\Microsoft\Windows\CloudContent): Pro YES, Win10 1703+
  - AllowThirdPartySuggestionsInWindowsSpotlight (DisableThirdPartySuggestions, User): Pro YES
  - DoNotShowFeedbackNotifications (HKLM DataCollection): Pro YES, Win10 1607+
  - AllowFindMyDevice (HKLM FindMyDevice): Pro YES
  - AllowCortana: Pro YES
  - DisableGetStarted, DisableShareAppPromotions, DisableTextTranslation, DisableInlineCompose (Win11 24H2+): Pro NO
  - Note: CSP edition tables list Pro/Ent/Edu/IoT only; Home is never listed in the CSP tables.
  — [D-official] [Experience Policy CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-experience)

### Cited Findings (raw, batch 2)
- Delivery Optimization reference (ms.date 2026-11-04): DODownloadMode is supported from 1511. **Default is LAN (1).** 0 = HTTP Only: "disables peer-to-peer caching but still allows Delivery Optimization to download content over HTTP ... This mode uses additional metadata provided by the Delivery Optimization cloud services". 1 = LAN: the DO cloud service finds peers behind the same public IP, then they connect by private subnet IP. 2 = Group. 3 = Internet. 99 = Simple: "disables the use of Delivery Optimization cloud services completely". 100 = Bypass: "Starting in Windows 11, this option is deprecated. Don't configure Download Mode to '100' (Bypass), which can cause some content to fail to download. If you want to disable peer-to-peer functionality, configure DownloadMode to (0)." On Win11, LAN mode by default restricts peers to the local subnet; on Win10 no peer restriction is applied by default. Peering is off by default on VPN and on battery. GP path: Computer Configuration\...\Windows Components\Delivery Optimization; registry HKLM\SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization\DODownloadMode (DWORD). — [D-official] [Delivery Optimization reference](https://learn.microsoft.com/en-us/windows/deployment/do/waas-delivery-optimization-reference)
- WindowsAI Policy CSP (ms.date 2026-10-14). Registry key HKLM or HKCU \SOFTWARE\Policies\Microsoft\Windows\WindowsAI, ADMX WindowsCopilot.admx:
  - AllowRecallEnablement (Device; Pro YES; Win11 24H2 with KB5055627, build 26100.3915+): 0 = Recall isn't available. When disabled, "the bits for Recall will be removed from the device", existing snapshots are deleted, and a restart is needed.
  - DisableAIDataAnalysis (Device and User; Pro YES; same build): 1 = disable saving snapshots, and previously saved snapshots are deleted.
  - DisableClickToDo (Device and User; Pro YES; listed as "Windows Insider Preview" in the applicability column as of this date): 1 = disabled.
  - DisableCocreator / DisableGenerativeFill / DisableImageCreator (Paint; HKLM\Software\Microsoft\Windows\CurrentVersion\Policies\Paint; Pro YES; Win11 22H2 22621.4870+ and 24H2 26100.3360+): 1 = disabled.
  - TurnOffWindowsCopilot (User only; HKCU\SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot; Pro YES; Win10 21H2/22H2 with KB5032278 and Win11 22H2+): "This policy is deprecated". It "isn't for the new Copilot experience" (the Copilot app).
  - RemoveMicrosoftCopilotApp (Device and User; **Pro NO** in the table, although the text says "Enterprise, Professional and Education"; Win11 24H2+): uninstalls the Copilot app only if Microsoft 365 Copilot and Microsoft Copilot are both installed, the user didn't install it, and it wasn't launched in 28 days. Users can reinstall. GP mapping only; no registry value name is documented on the page.
  - SetCopilotHardwareKey (User; Pro YES): AUMID string under HKCU\SOFTWARE\Policies\Microsoft\Windows\CopilotKey.
  - DisableSettingsAgent, AllowRecallExport, SetDenyAppListForRecall, the Recall storage limits, and the agent policies: Pro NO and/or Insider-only.
  — [D-official] [WindowsAI Policy CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-windowsai)

### Cited Findings (raw, batch 3: Defender, DNS)
- Defender Policy CSP (ms.date 2026-10-14). SubmitSamplesConsent (HKLM\Software\Policies\Microsoft\Windows Defender\Spynet\SubmitSamplesConsent, DWORD; GP "Send file samples when further analysis is required"): 0 = Always prompt, **1 (Default) = Send safe samples automatically**, 2 = Never send, 3 = Send all samples automatically. AllowCloudProtection (GP "Join Microsoft MAPS", value SpynetReporting under the same Spynet key; Pro YES, Win10 1507+): 0 = "Turns off the Microsoft Active Protection Service", 1 = Default. "In Windows 10, Basic membership is no longer available, so setting the value to 1 or 2 enrolls the device into Advanced membership." "Changes to this setting aren't applied when tamper protection is enabled." — [D-official] [Defender Policy CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-defender)
- OpenDNS setup guide: "Our nameservers are always:" 208.67.222.222 and 208.67.220.220. FamilyShield: 208.67.222.123 and 208.67.220.123. No IPv6 on that page (footer © 2026). — [D-official] [OpenDNS setup guide](https://www.opendns.com/setupguide/)
- The old OpenDNS KB "Does OpenDNS support IPv6" (support.opendns.com/hc/en-us/articles/227986667) now 301-redirects to the Cisco Community OpenDNS board, and community.cisco.com returned HTTP 403 to automated fetch. The search-result snippet for that KB lists 2620:119:35::35 and 2620:119:53::53 and says OpenDNS supports "recursive IPv6 DNS resolution and security filtering for IPv6 traffic". (Snippet only; I could not read the page.) — [D-official, snippet] [OpenDNS KB 227986667](https://support.opendns.com/hc/en-us/articles/227986667-does-opendns-support-ipv6)
- Pi-hole discourse, 28 Oct 2018: the filtered OpenDNS IPv6 set was updated that week to 2620:119:35::35 / 2620:119:53::53. 2620:0:ccc::2 / 2620:0:ccd::2 are the unfiltered "RFC-compliant" set. No not-answering reports in that thread. — [D-community] [Pi-hole: Updated IPv6 addresses for the OpenDNS servers](https://discourse.pi-hole.net/t/updated-ipv6-addresses-for-the-opendns-servers/14016)
- Search-result summaries of Cisco Community threads (not fetchable; 403): an older thread reports nslookup "connection timed out; no servers could be reached" against OpenDNS IPv6, and later replies say responses came back. A 2020 reply says that IPv6 addresses can't be registered on the dashboard, so dashboard (custom filtering) policies don't apply to IPv6 queries. A Dec 2025 thread "IPv6 not filtering" shows 2620:119:35::35 answering. — [D-community, unread snippets] [Cisco Community: What are the IPv6 addresses for OpenDNS](https://community.cisco.com/t5/opendns/what-are-the-ipv6-addresses-for-opendns/td-p/5183392); [Cisco Community: IPv6 not filtering (2025-12-07)](https://community.cisco.com/t5/opendns/ipv6-not-filtering/m-p/5353042)
- Microsoft DoH client doc (Server 2022 page, updated 2026-10-12): DoH can be configured only if the adapter's DNS server is on the known DoH server list. The default list is Cloudflare (1.1.1.1, 1.0.0.1, 2606:4700:4700::1111, ::1001), Google (8.8.8.8, 8.8.4.4, 2001:4860:4860::8888, ::8844) and Quad9 (9.9.9.9, 149.112.112.112, 2620:fe::fe, 2620:fe::fe:9). **OpenDNS isn't on the default list.** Add one with `Add-DnsClientDohServerAddress -ServerAddress '<ip>' -DohTemplate '<template>' -AllowFallbackToUdp $False -AutoUpgrade $True`. GP: Computer Configuration\Administrative Templates\Network\DNS Client\Configure DNS over HTTPS (DoH) name resolution = Allow / Prohibit / Require ("Require" means resolution fails if the server lacks DoH). UI modes: Encrypted only / Encrypted preferred, unencrypted allowed (no notification on fallback) / Unencrypted only. With `Set-DnsClientServerAddress`, DoH behaviour depends on whether the server is in the known list. — [D-official] [Secure DNS Client over HTTPS (DoH)](https://learn.microsoft.com/en-us/windows-server/networking/dns/doh-client-support)
- Set-DnsClientServerAddress (DnsClient module, available in Windows PowerShell 5.1): parameter sets ByAlias (-InterfaceAlias), ByName (-InterfaceIndex UInt32[]) and InputObject. -ServerAddresses String[] (alias Addresses), -ResetServerAddresses (alias ResetAddresses: "resets the DNS client to use the default DNS server addresses specified by DHCP"), -Validate ("Validates that one or more IP addresses are responsive DNS servers before the IP addresses are set"), -PassThru, -WhatIf. "This cmdlet statically adds DNS server addresses to the interface ... will override any DHCP configuration for that interface." The doc does not say whether one array can mix IPv4 and IPv6. — [D-official] [Set-DnsClientServerAddress](https://learn.microsoft.com/en-us/powershell/module/dnsclient/set-dnsclientserveraddress)
- Resolve-DnsName: -Server String[] (IPs or host names; defaults to the interface servers), -DnsOnly (no LLMNR/NetBIOS), -NoHostsFile, -QuickTimeout ("Uses shorter timeouts"), -CacheOnly, -TcpOnly, -NoRecursion, -Type (default A_AAAA). Output is Microsoft.DnsClient.Commands.DnsRecord. — [D-official] [Resolve-DnsName](https://learn.microsoft.com/en-us/powershell/module/dnsclient/resolve-dnsname)

### Cited Findings (raw, batch 4: System/Search/Privacy CSP, community tools, feature-update reset)
- System Policy CSP (ms.date 2026-10-14), AllowTelemetry (Device and User; Pro YES; HKLM or HKCU Software\Policies\Microsoft\Windows\DataCollection\AllowTelemetry): "Diagnostic data off (not recommended) ... This value is only supported on Enterprise, Education, and Server editions." Value-table note for 0: "Using this setting on other devices is equivalent to setting the value of 1." Setting 1 "disables the 'Optional diagnostic data' control in the Settings app". The policy also "restricts the user from increasing the amount of diagnostic data collection via the Settings app." Values in the table: 0, 1 (default), 3. — [D-official] [System Policy CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-system)
- Same page: AllowDeviceNameInDiagnosticData (the GP/registry value is AllowDeviceNameInDiagnosticData, not "AllowDeviceNameInTelemetry"; HKLM\Software\Policies\Microsoft\Windows\DataCollection; Pro YES; Win10 1809+): "If you disable or don't configure this policy setting, then device name won't be sent". So the default is already private; set 0 or leave absent. DisableOneSettingsDownloads (Pro YES; **Win11 21H2+ only**): when enabled, "Windows won't attempt to connect with the OneSettings Service". LimitDiagnosticLogCollection / LimitDumpCollection (Pro YES; Win11 21H2+ only); diagnostic logs are only sent when optional diagnostic data is on. ConfigureTelemetryOptInSettingsUx and ConfigureTelemetryOptInChangeNotification (Pro YES; Win10 1803+). DisableDiagnosticDataViewer (Pro YES; 1809+). AllowExperimentation (Pro YES; 1607+). AllowLocation maps to DisableLocation (Pro YES; 1507+). There's also a policy that logs OneSettings attempts to Microsoft\Windows\Privacy-Auditing\Operational, which is useful for verification. — same source
- Search Policy CSP (ms.date 2026-10-14): **DoNotUseWebResults (registry ConnectedSearchUseWeb under HKLM\SOFTWARE\Policies\Microsoft\Windows\Windows Search): Pro NO** (Ent/Edu/IoT only; Win10 1803+). 0 = queries aren't performed on the web. AllowSearchHighlights (registry EnableDynamicContentInWSB; Pro YES; Win10 20H2+ with KB5011543 / Win11 22H2+): 0 = highlights off. AllowCloudSearch (Pro YES): 0 = no OneDrive/SharePoint cloud search. AllowSearchToUseLocation (Pro YES): 0. DisableSearch (Win11 22H2+, Pro YES) fully disables the Search UI. **Don't use it**: it breaks Start search. — [D-official] [Search Policy CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-search)
- Privacy Policy CSP: DisableAdvertisingId → HKLM Software\Policies\Microsoft\Windows\AdvertisingInfo\DisabledByGroupPolicy (Pro YES; 1607+; 1 = Enabled, i.e. advertising ID disabled; 65535 = not configured). AllowInputPersonalization → HKLM Software\Policies\Microsoft\InputPersonalization\AllowInputPersonalization (Pro YES; 0 = not allowed). This is the online speech recognition / input personalization policy. EnableActivityFeed (Pro YES; 1709+): 0 = "Apps and the OS can't publish activities, and roaming is disabled." DisablePrivacyExperience (HKLM Software\Policies\Microsoft\Windows\OOBE; Pro YES; 1809+): 1 = don't show the privacy-settings screen. Per the RTLFB, that screen can appear after upgrades. LetAppsAccess* values: 0 = User in control, 1 = Force allow, 2 = Force deny. — [D-official] [Privacy Policy CSP](https://learn.microsoft.com/en-us/windows/client-management/mdm/policy-csp-privacy)
- Chris Titus winutil tweaks.json (main branch, read 2026-11-25):
  - "Telemetry": sets DiagTrack and WerSvc to Disabled; HKCU AdvertisingInfo Enabled=0; HKCU ...\Privacy TailoredExperiencesWithDiagnosticDataEnabled=0; HKCU Speech_OneCore\...\OnlineSpeechPrivacy HasAccepted=0; HKCU Input\TIPC Enabled=0; HKCU InputPersonalization RestrictImplicitInk/TextCollection=1; TrainedDataStore HarvestContacts=0; Personalization\Settings AcceptedPrivacyPolicy=0; HKLM\...\CurrentVersion\Policies\DataCollection AllowTelemetry=0; Start_TrackProgs=0; PublishUserActivities=0; Siuf\Rules NumberOfSIUFInPeriod=0; **Defender SubmitSamplesConsent=2 (Never send)**; POWERSHELL_TELEMETRY_OPTOUT=1. The only description is "Disables Microsoft Telemetry" (no breakage warnings).
  - Activity: EnableActivityFeed=**1**, PublishUserActivities=0, UploadUserActivities=0 ("preserving clipboard history"). Note the deliberate 1 on EnableActivityFeed.
  - Location: lfsvc Disabled; ConsentStore\location Value="Deny"; Sensor Overrides {BFA794E4-...} SensorPermissionState=0; HKLM\SYSTEM\Maps AutoUpdateEnabled=0.
  - ConsumerFeatures: HKLM CloudContent DisableWindowsConsumerFeatures=1.
  - WindowsAI: removes Copilot/MicrosoftOfficeHub AppX, disables WSAIFabricSvc, disables the Recall optional feature, sets SettingsPageVisibility "hide:aicomponents", Notepad DisableAIFeatures=1. No undo is defined.
  - Bing: HKCU\Software\Microsoft\Windows\CurrentVersion\Search BingSearchEnabled (toggle).
  - DO: DODownloadMode=**0**. Microsoft's current doc says 0 still uses DO cloud metadata; 99 cuts the DO cloud entirely; 1 = LAN default.
  — [D-community] [winutil config/tweaks.json](https://raw.githubusercontent.com/ChrisTitusTech/winutil/main/config/tweaks.json)
- O&O ShutUp10++ product page: version 3.7.1143, "Released on: 11/10/2026". Only the paid "Premium" edition is described as re-applying settings: "automatically restores them, even after Windows updates or system changes." This is vendor evidence that updates revert settings. — [D-community/vendor] [O&O ShutUp10++](https://www.oo-software.com/en/shutup10)
- Search summary (unread pages): an AskWoody user reports re-disabling telemetry in O&O after each monthly update (Win10). A 2015 Softpedia report says the Win10 November Update (1511) re-enabled data collection disabled by third-party apps. The O&O manual claims feature updates can reset registry/local-GP privacy settings. (AskWoody returned 403 when I tried to read it.) — [D-community, snippet] [AskWoody thread](https://askwoody.com/forums/topic/stop-windows-from-changing-telemetry-settings-during-update); [Softpedia 2015](https://news.softpedia.com/news/windows-10-update-re-enables-all-data-collection-features-disabled-by-third-party-apps-497277.shtml)
- Safeguard holds (ms.date 2025-08-15): Microsoft "uses quality and compatibility data" to apply feature-update holds. Check HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Appraiser\GWX\GStatus (2 = no hold, 0 = hold). An outdated hold can persist "if the mechanism to update this information on the Windows device isn't working correctly", most commonly from SSL inspection of adl.windows.com and settings-win.data.microsoft.com / settings.data.microsoft.com. Blocking the settings endpoint means "an app that uses this endpoint might stop working" (examples given: SIUF feedback, the Xbox app). — [D-official] [Safeguard holds for Windows](https://learn.microsoft.com/en-us/windows/deployment/update/safeguard-holds)
- Community: users report the Microsoft Compatibility Appraiser task re-enables itself after being disabled in Task Scheduler. — [D-community] [Microsoft Q&A / Answers: Unable to disable Microsoft Compatibility Appraiser](https://answers.microsoft.com/en-us/windows/forum/all/unable-to-disable-microsoft-compatibility/5e66c24e-a8a4-4424-a9a6-ca2237938f54) (search snippet only)

### Batch 5 (location, ranges, adapters, captive portals)
- Find My Device needs a Microsoft personal account and an Administrator account, must be turned on first, and "works when location is turned on for your device". — [D-official] [Find and lock a lost Windows device](https://support.microsoft.com/en-us/windows/find-and-lock-a-lost-windows-device-890bf25e-b8ba-d3fe-8253-e98a12f26316)
- Auto time zone: with location off, the Date & time page shows "Location services for this device is off". — [D-community, snippet] [Microsoft Q&A](https://learn.microsoft.com/en-gb/answers/questions/2117907/windows-11-time-zone-not-updating-correctly)
- IANA (updated 2025-10-09). Not globally reachable:
  - IPv4: 10/8, 172.16/12 and 192.168/16 (RFC 1918); 169.254/16 (RFC 3927); 100.64/10 (RFC 6598 CGNAT); 127/8.
  - IPv6: fc00::/7 (RFC 4193), fe80::/10 and ::1 (RFC 4291).
  - fec0::/10 is not in the registry.
  — [D-official] [IANA IPv4](https://www.iana.org/assignments/iana-ipv4-special-registry/iana-ipv4-special-registry.xhtml); [IANA IPv6](https://www.iana.org/assignments/iana-ipv6-special-registry/iana-ipv6-special-registry.xhtml)
- Get-NetAdapter: -Physical "gets all physical network adapters"; -IncludeHidden adds hidden adapters. — [D-official] [Get-NetAdapter](https://learn.microsoft.com/en-us/powershell/module/netadapter/get-netadapter)
- Captive portals: custom or static DNS often bypasses the portal's DNS interception, so the login page never appears. Encrypted DNS and VPNs also block it. Fix: revert to automatic DNS, log in, then re-apply. — [D-community, snippets] [NameSilo](https://www.namesilo.com/blog/en/dns/why-your-website-wont-load-on-public-wi-fi-dns-captive-portals); [Netgate](https://forum.netgate.com/post/784029); [NextDNS](https://help.nextdns.io/t/60hzg38/with-a-particular-librarys-wifi-i-have-to-temporarily-disable-nextdns-to-get-to-wifi-landing-page-how-can-we-avoid-this?r=q6hzgp2)
- DiagTrack: the Diagnostic Data Viewer needs DiagTrack running. I found no authoritative source that disabling it breaks Windows Update or the Store. — [D-community, snippet] [ElevenForum](https://www.elevenforum.com/t/enable-or-disable-diagnostic-data-viewer-in-windows-11.7629)

## Synthesis by task

### P13.1 Takeaways and inferences
- **Diagnostic level.** Write AllowTelemetry=**1** on Home and Pro, not 0. A 0 reads back as 0 but behaves as 1, so the A13.1 read-back would falsely report "zero achieved". Also set ConfigureTelemetryOptInSettingsUx=1 and report "Home/Pro floor = Required".
- **Win11-only policies.** DisableOneSettingsDownloads, LimitDiagnosticLogCollection and LimitDumpCollection exist only on Win11 21H2+. Report them as "not applicable" on Win10 22H2.
- **DisableOneSettingsDownloads should be opt-in.** Microsoft says don't block settings-win, warns that apps may stop working, and ties the settings endpoints to safeguard-hold freshness.
- **Telemetry tasks.** Keep the .209 set (Consolidator, UsbCeip, DmClient, DmClientOnScenarioDownload). **Do not add the Compatibility Appraiser or ProgramDataUpdater.** The Appraiser feeds safeguard holds (Appraiser\GWX\GStatus), and it re-enables itself, which would trip guardrail rule 6 as RECURRING.
- **WerSvc stays unchanged.** S03 crash analysis depends on it. winutil disables it; this tool shouldn't.
- **Pro-NO policies.** DisableWindowsConsumerFeatures, DisableSoftLanding, DisableWindowsSpotlightFeatures, DisableCloudOptimizedContent, ConnectedSearchUseWeb and RemoveMicrosoftCopilotApp are no-ops on Home and Pro. Apply the HKCU user values instead and report "not effective on this edition".
- **Search on Home/Pro.** The documented-effective levers are EnableDynamicContentInWSB=0, AllowCloudSearch=0, AllowSearchToUseLocation=0 and the user value BingSearchEnabled=0. Never set DisableSearch: it breaks Start search.
- **Copilot.** On Home/Pro there is no effective policy for the current Copilot app. TurnOffWindowsCopilot is deprecated and covers only the old pane. AppX removal is possible as an operator opt-in, but it has no undo and the app may return.
- **Recall.** Apply AllowRecallEnablement=0 and DisableAIDataAnalysis=1 only on build 26100.3915 or later. AllowRecallEnablement=0 needs a reboot.
- **Delivery Optimization.** Write 1 (LAN) explicitly to match the scope, or 99 if the operator wants maximum privacy over bandwidth. **Never 100.** 0 still contacts the DO cloud.
- **Defender.** The tool writes nothing under the Spynet key and only reads the values. Tamper Protection silently ignores policy writes there anyway.

### P13.2 Apply and read-back
- Add these fields to each privacy.json entry: requires_reboot, effective_check (service StartType/Status, task State), ignored_if (TamperProtection on), and before=absent. Revert deletes the value; it doesn't write a default.
- Privacy entries are an idempotent config class. Re-applying drift is allowed and is not RECURRING under guardrail rule 6.

### P13.3 D-04 input
- **Desktops:** DisableLocation=1.
- **Laptops:** LetAppsAccessLocation=2 + AllowSearchToUseLocation=0, keeping the system location service on so auto time zone and Find My Device keep working. This needs a VM test first. Alternatively, accept DisableLocation=1 with a manual time zone.
- **Sample submission:** keep 1. 2 means slightly less protection. 0 prompts on every suspicious file, which is bad for an unattended run. 3 sends more data. Never touch SpynetReporting.

### P13.4 DNS rule, with D-02 input
- **Mixed-family trap.** At home the IPv4 DNS is the Pi-hole. If the router also advertises an ISP IPv6 resolver, the rule "every configured server private" misclassifies home as public and overwrites the Pi-hole. Use "ANY server private => local", or decide per address family.
- **Treat as local:** 127/8 and ::1 (a local DNS proxy).
- **Ignore:** fec0:0:0:ffff::1-3, the IPv6 placeholders Windows shows when there is no IPv6 DNS (from memory, unverified).
- **100.64/10 is not local.** It is carrier/hotel CGNAT space. Tailscale's 100.100.100.100 sits on its own adapter, which is excluded anyway.
- **Adapter filter (PS 5.1):** `Get-NetAdapter -Physical | ? Status -eq Up`, then exclude descriptions matching `Hyper-V|VirtualBox|VMware|Tailscale|WireGuard|Wintun|TAP-Windows|VPN|Virtual Private Network` (DO uses the same VPN keywords), then require a default gateway from Get-NetIPConfiguration.
- **IPv6.** Set OpenDNS IPv6 only when the adapter has a global 2000::/3 address and each server passes the verify step.
- **DoH.** Replacing Cloudflare, Google or Quad9 with OpenDNS silently drops DoH, because OpenDNS isn't in the known list. Log it.
- **D-02:** keep laptops on report only. Best alternative: make OpenDNS the Pi-hole's upstream, so laptops get OpenDNS at home through DHCP. Optional future mode: a known-network allowlist.

### P13.5 Verify or revert
- Per server x 3 names: `Resolve-DnsName <n> -Server <ip> -DnsOnly -NoHostsFile -QuickTimeout -Type A -ErrorAction Stop` in try/catch. Then one query without -Server to confirm the adapter path.
- Revert DHCP adapters with `Set-DnsClientServerAddress -InterfaceIndex $i -ResetServerAddresses`. Revert static adapters by re-setting the snapshot list. Then `Clear-DnsClientCache`.

### P13.6 Re-apply
- Official evidence: Reset this PC removes the settings, egress occurs during updates and upgrades, and an Insider upgrade forces Optional diagnostics.
- Community/vendor evidence: O&O Premium restores settings "even after Windows updates"; the 2015 Win10 1511 report; AskWoody reports after monthly updates.
- Add DisablePrivacyExperience=1 so the post-upgrade privacy OOBE screen doesn't nudge the user back to defaults.

### Remaining gaps (with tests)
- **ContentDeliveryManager HKCU value names.** Unverified. Test: toggle each Settings switch on a VM and diff the key.
- **DisableSearchBoxSuggestions.** Unverified. Test it on Home and Pro VMs.
- **Telemetry task paths.** Unverified. Test: `Get-ScheduledTask` on each build.
- **Home honouring of Pro-YES policies.** Undocumented. Test: A13.1 behaviour check, not only read-back.
- **Mixing IPv4 and IPv6 in one `-ServerAddresses` call.** Undocumented. Test: one mixed call, then `Get-DnsClientServerAddress` (check AddressFamily 2 and 23).
- **Static vs DHCP DNS detection.** Candidate source: Tcpip\Parameters\Interfaces\{GUID} NameServer vs DhcpNameServer (from memory). Test on a VM.
- **fec0 placeholders.** Unverified. Test: `Get-DnsClientServerAddress -AddressFamily IPv6` on an adapter with no IPv6 DNS.
- **LetAppsAccessLocation=2 vs auto time zone.** Untested. VM test.
- **OpenDNS DoH template and FamilyShield IPv6.** Not found.
- **Feature-update diff.** Test on a VM: apply, export HKLM\SOFTWARE\Policies and HKCU, run a feature update, re-export, diff.

## Candidate config\privacy.json table
| id | scope | path | name=value | effective on | may break | default | source |
|---|---|---|---|---|---|---|---|
| diag.level | HKLM pol | ...\Policies\Microsoft\Windows\DataCollection | AllowTelemetry=1 (0 only on Ent/Edu/Server) | Pro, Home? | none | apply | System CSP |
| diag.ux | HKLM pol | same | ConfigureTelemetryOptInSettingsUx=1 | Pro 1803+ | none | apply | System CSP |
| diag.name | HKLM pol | same | AllowDeviceNameInDiagnosticData=0/absent | Pro 1809+ | none | apply | System CSP |
| diag.logs/dumps | HKLM pol | same | LimitDiagnosticLogCollection=1, LimitDumpCollection=1 | Pro, Win11 only | crash triage quality | apply on Win11 | System CSP |
| diag.onesettings | HKLM pol | same | DisableOneSettingsDownloads=1 | Pro, Win11 | apps may stop working; stale safeguard holds | opt-in | Manage conn., Safeguard |
| diag.feedback | HKLM pol | same | DoNotShowFeedbackNotifications=1 | Pro 1607+ | none | apply | Experience CSP |
| svc.diagtrack | service | DiagTrack | Disabled | all (community) | Diagnostic Data Viewer; unsupported | apply (.209) | winutil, ElevenForum |
| task.ceip/siuf | task | Consolidator, UsbCeip, DmClient, DmClientOnScenarioDownload | Disabled | all | feedback scenarios | apply (.209) | .209 handoff |
| task.appraiser | task | Compatibility Appraiser, ProgramDataUpdater | leave | - | safeguard holds | never | Safeguard |
| svc.wersvc | service | WerSvc | leave | - | S03 crash data | never | - |
| ads | HKLM pol + HKCU | AdvertisingInfo | DisabledByGroupPolicy=1; HKCU Enabled=0 | Pro 1607+ | personalised ads | apply | Privacy CSP |
| tailored | HKCU pol + HKCU | CloudContent / ...\Privacy | DisableTailoredExperiencesWithDiagnosticData=1; TailoredExperiencesWithDiagnosticDataEnabled=0 | Pro 1703+ | none | apply | Experience CSP |
| activity | HKLM pol | ...\Windows\System | EnableActivityFeed=0, PublishUserActivities=0, UploadUserActivities=0 | Pro 1709+ | clipboard history? (winutil keeps EnableActivityFeed=1) | apply + test | Privacy CSP |
| cc.consumer/tips/spotlight/cloudopt | HKLM/HKCU pol | CloudContent | DisableWindowsConsumerFeatures, DisableSoftLanding, DisableWindowsSpotlightFeatures, DisableCloudOptimizedContent =1 | Ent/Edu only | Spotlight | report "not effective" | Experience CSP |
| cc.3rdparty | HKCU pol | CloudContent | DisableThirdPartySuggestions=1 | Pro | none | apply | Experience CSP |
| start | HKCU | Explorer\Advanced | Start_TrackDocs=0, Start_TrackProgs=0 | user pref | recent items in Start | apply | Manage conn. |
| search.web | HKLM pol | Windows Search | ConnectedSearchUseWeb=0 | Ent/Edu only | - | report | Search CSP |
| search.misc | HKLM pol | Windows Search | EnableDynamicContentInWSB=0, AllowCloudSearch=0, AllowSearchToUseLocation=0 | Pro | cloud file results | apply | Search CSP |
| search.bing | HKCU | ...\CurrentVersion\Search | BingSearchEnabled=0 | user pref | - | apply + test | winutil |
| ink | HKCU | InputPersonalization | RestrictImplicitInkCollection=1, RestrictImplicitTextCollection=1; TrainedDataStore\HarvestContacts=0 | user pref | prediction quality | apply | Manage conn. |
| speech | HKLM pol + HKCU | Policies\Microsoft\InputPersonalization; Speech_OneCore\...\OnlineSpeechPrivacy | AllowInputPersonalization=0; HasAccepted=0 | Pro | voice typing | apply | Privacy CSP |
| ai.recall | HKLM pol | ...\Windows\WindowsAI | AllowRecallEnablement=0, DisableAIDataAnalysis=1 | Pro, 26100.3915+ | Recall; reboot needed | apply if build qualifies | WindowsAI CSP |
| ai.paint | HKLM pol | ...\Policies\Paint | DisableCocreator, DisableGenerativeFill, DisableImageCreator =1 | Pro, Win11 | Paint AI | apply | WindowsAI CSP |
| copilot.legacy | HKCU pol | WindowsCopilot | TurnOffWindowsCopilot=1 | Pro (deprecated) | none | apply | WindowsAI CSP |
| copilot.app | package | Copilot AppX | remove | all | no undo | opt-in | winutil |
| do.mode | HKLM pol | DeliveryOptimization | DODownloadMode=1 (or 99; never 100) | all | 99 = no LAN savings | apply 1 | DO ref |
| loc | HKLM pol | LocationAndSensors / AppPrivacy | DisableLocation=1 / LetAppsAccessLocation=2 | Pro | auto time zone, Find My Device | D-04 | Manage conn., FMD |
| oobe | HKLM pol | ...\Windows\OOBE | DisablePrivacyExperience=1 | Pro 1809+ | none | apply | Privacy CSP |
| def.* | read-only | Windows Defender\Spynet | SubmitSamplesConsent (default 1), SpynetReporting | - | floor | never write | Defender CSP |

## Verdicts on [D]/[K]/[U] facts
| # | Fact | Verdict | Evidence / test |
|---|---|---|---|
| 1 | AllowTelemetry=0 only on Ent/Edu/Server | **CONFIRMED** [D-official]. 0 elsewhere behaves as 1, so write 1 | System CSP; Diag-data page |
| 2 | Feature updates reset settings [D] | **CORRECTED to partly official / [D-community]** | Manage conn. (reset, upgrade egress, Insider forces Optional); O&O; Softpedia. Test: VM diff across a feature update |
| 3 | OpenDNS IPv4 208.67.222.222 / .220.220 | **CONFIRMED** [D-official] | OpenDNS setup guide |
| 4 | OpenDNS IPv6 2620:119:35::35 / 2620:119:53::53 | **CONFIRMED (weak)**. The KB is snippet-only now; Pi-hole dates the change to 2018. Dashboard filtering doesn't apply over IPv6 | KB snippet, Pi-hole, Cisco Community |
| 5 | Forum report: IPv6 didn't answer | **STILL UNVERIFIED** | Test: `Resolve-DnsName example.com -Server 2620:119:35::35 -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop` on an adapter with a global IPv6 address |
| 6 | DisableWindowsConsumerFeatures is Ent/Edu only | **CONFIRMED** (Pro NO), along with SoftLanding, Spotlight, CloudOptimized and ConnectedSearchUseWeb | Experience CSP, Search CSP |
| 7 | "AllowDeviceNameInTelemetry" | **CORRECTED**: AllowDeviceNameInDiagnosticData; the default is not sent | System CSP |
| 8 | DO limited to LAN | **CONFIRMED**: 1 is the default; 100 is deprecated on Win11; 99 cuts the DO cloud | DO ref |
| 9 | Copilot policy | **CORRECTED**: only the deprecated legacy policy applies on Home/Pro; RemoveMicrosoftCopilotApp is Ent/Edu and conditional | WindowsAI CSP |
| 10 | Sample submission default "safe" | **CONFIRMED** (=1). Writes are ignored under Tamper Protection | Defender CSP |
| 11 | Location off breaks auto time zone and Find My Device | **CONFIRMED** for Find My Device (official). Time zone is community-only | FMD page, Q&A |
| 12 | Scope 8.1 private ranges | **CONFIRMED**. Add loopback; ignore fec0 placeholders (unverified); 100.64/10 not local | IANA |
| 13 | "All servers private => local" | **CORRECTION SUGGESTED**: IPv6 RDNSS trap | inference |
| 14 | OpenDNS in the DoH auto list | **CORRECTED: not listed** | DoH doc |
| 15 | Mixing IPv4 and IPv6 in one Set-DnsClientServerAddress call | **STILL UNVERIFIED** | the doc is silent; test above |

## Numbered source list
(Full URLs are inline in the batch sections above.)
1. Configure Windows diagnostic data — MS, official, 2025-09-11.
2. Manage connections from Windows OS components — MS, official, 2026-02-12.
3. Policy CSP Experience — MS, official, 2026-10-14.
4. Policy CSP System — MS, official, 2026-10-14.
5. Policy CSP Search — MS, official, 2026-10-14.
6. Policy CSP Privacy — MS, official.
7. Policy CSP WindowsAI — MS, official, 2026-10-14.
8. Policy CSP Defender — MS, official, 2026-10-14.
9. Delivery Optimization reference — MS, official, 2026-11-04.
10. Safeguard holds — MS, official, 2025-08-15.
11. Find and lock a lost Windows device — MS, official.
12. DoH client support — MS, official, 2026-10-12.
13. Set-DnsClientServerAddress — MS, official.
14. Resolve-DnsName — MS, official.
15. Get-NetAdapter — MS, official, 2026-11-25.
16. OpenDNS setup guide — Cisco, official, 2026.
17. OpenDNS KB 227986667 — Cisco, official (snippet).
18. IANA IPv4 special-purpose registry — IANA, official, 2025-10-09.
19. IANA IPv6 special-purpose registry — IANA, official, 2025-10-09.
20. winutil tweaks.json — community.
21. O&O ShutUp10++ 3.7.1143 — vendor, 11/10/2026.
22. Pi-hole discourse — community, 2018-10-28.
23. Cisco Community OpenDNS threads — community (snippets), 2016-2025.
24. Microsoft Answers Appraiser thread — community (snippet).
25. Microsoft Q&A time-zone thread — community (snippet).
26. ElevenForum threads — community (snippets).
27. NameSilo / Netgate / NextDNS (captive portals) — community (snippets).
28. AskWoody / Softpedia (update resets) — community (snippets).
