# OEM drivers for the top 5 consumer brands, without vendor apps (2026-12-08)

Operator: "add functionality not just for dell but the top 5 consumer pc
brands for updating drivers" ... "ideally dont install a tool, if the driver
can be installed from a manufacturer, without using their software suite; do
that." Research by reading pages only (nothing downloaded). Weights:
[D-official] maker / Microsoft docs > [D-community] (OSD / LSUClient source,
forums). [I] = my inference.

## What each maker offers

| Brand | Silent CLI tool | Machine-readable driver catalog | Consumer lines covered |
|---|---|---|---|
| Dell | Dell Command Update (business); Dell Update / Alienware Update (consumer) ended 31 Dec 2024, SupportAssist recommended [D-official 1, 2] | DriverPackCatalog.cab, signed, XSD published [D-official 3] | XPS notebooks; NOT Inspiron / G-series [D-official 3] |
| HP | HP Image Assistant: "HP business computers" [D-official 4, 5]; consumer = HP Support Assistant (app) [D-community 6] | HPClientDriverPackCatalog.cab (SoftPaqList + ProductOSDriverPackList) [D-community 7, 8] | business only [I] |
| Lenovo | System Update / Thin Installer: ThinkPad, ThinkCentre, ThinkStation [D-official 9, 10] | catalogv2.xml: ModelList/Model/Types/Type + SCCM (os, version, date, crc) = pack URL [D-community 11] | Think lines; IdeaPad / Legion not confirmed [I] |
| ASUS | MyASUS (app, no CLI); business: Driver Command / SCCM packs / Intune plug-in [D-official 12] | none public | - |
| Acer | Acer Care Center (app, no CLI; self-updating) [D-official 13] | none public | - |

Windows Update: makers publish drivers there; optional drivers are
"BrowseOnly" and never installed automatically [D-official 14, 15].
pnputil return values: 0 ok, 3010 restart needed, 259 no matching device or
an equal / better driver already installed; it never forces a lower-ranked
driver; Microsoft advises one INF per call for meaningful return values
[D-official 16, 17]. Dell DUP switches: /s silent, /e=<dir> extract,
/l=<log> [D-official 18].

## Built (OemPacks.psm1, S10)

Dell / HP / Lenovo: official pack catalog -> pack for this model + Windows
11/10 x64 -> curl.exe over HTTPS from the maker's own hosts only (--proto
=https) -> catalog hash (MD5 / SHA-256; a non-hash "crc" is not used) ->
Authenticode valid AND signed by the maker -> unpack only (cab: expand; exe:
the maker's self-extractor, extract switches) -> only INFs that name a
hardware id present in the PC, never a Firmware-class INF (B8) -> pnputil
/add-driver <inf> /install one at a time. Pack + unpacked files deleted
after; S10's device before/after check and per-device revert stay.
ASUS / Acer / others: Windows Update drivers, with the reason logged.
Fallback when the catalog does not list the model: a maker tool that is
ALREADY installed (Dell Command Update) is used; nothing is installed.
settings.json oem.driver_packs (default true).

## Not verified (needs a real business-model PC or the VM with network)

- HP catalog URL hpia.hpcloud.hp.com/downloads/driverpackcatalog (CMSL
  default per [D-community 8]) and whether that cab is Authenticode-signed;
  the ftp.hp.com path is the fallback.
- HP SoftPaq extract switches (/s /e /f <dir>) and Lenovo SCCM pack switches
  (/VERYSILENT /DIR= /EXTRACT=YES): widely used, maker docs not read here [I].
- Lenovo "crc" attribute: if it is not MD5 / SHA-256 the pack is checked by
  the Lenovo signature only (logged).
- No end-to-end run: no catalog or pack was downloaded (operator 2026-12-08).
  This PC (Dell G16 7630, system id 0BF9) is not in Dell's pack catalog
  (consumer G-series), so it stays on Windows Update drivers.

## Sources (18)

1. https://www.dell.com/support/kbdoc/en-us/000187189/dell-update-and-alienware-update
2. https://www.dell.com/support/kbdoc/en-us/000149088/dell-update
3. https://www.dell.com/support/kbdoc/en-us/000122176/driver-pack-catalog
4. https://ftp.ext.hp.com/pub/caps-softpaq/cmit/HPIA.html
5. https://ftp.ext.hp.com/pub/caps-softpaq/cmit/whitepapers/HPIAUserGuide.pdf
6. https://h30434.www3.hp.com/t5/Notebook-Software-and-How-To-Questions/Difference-between-HP-support-assistant-and-HP-Image/td-p/8459342
7. https://powershellgallery.com/packages/OSD/22.5.25.2/Content/Public/Functions/Catalog/Get-OSDCatalogHPDriverPack.ps1
8. https://developers.hp.com/node/213366
9. https://lenovomobilesupport.lenovo.com/in/nb/downloads/DS012808
10. https://lenovo.com/us/en/software/thin-installer
11. https://www.powershellgallery.com/packages/OSDCloud/26.7.25.1/Content/private%5Ccore%5CGet-OSDCloudCatalogLenovo.ps1
12. https://asus.com/business/services/driver-management
13. https://www.acer.com/sg-en/support/alerts-recalls/acer-care-center
14. https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-uamg/40e093d5-696e-472d-bd7e-170e055aa749
15. https://docs.microsoft.com/windows-hardware/drivers/dashboard/understanding-windows-update-automatic-and-optional-rules-for-driver-distribution
16. https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-return-values
17. https://learn.microsoft.com/windows-hardware/drivers/devtest/pnputil-command-syntax
18. https://www.dell.com/support/kbdoc/en-ie/000148745/dup-bios-updates
