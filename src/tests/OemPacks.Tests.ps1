# Drivers straight from the maker (OemPacks.psm1, operator 2026-12-08). Pure
# logic with catalog fixtures shaped like the documented catalogs (Dell KB
# 000122176; HP / Lenovo catalog fields as parsed by the OSD modules), live
# READ-only identity reads, and source checks. Nothing is downloaded.
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\OemPacks.psm1') -Force -DisableNameChecking

$dellXml = [xml]@'
<DriverPackManifest baseLocation="downloads.dell.com" version="2026.12.01" schemaVersion="2.0">
  <DriverPackage releaseID="AB12C" type="Win" path="FOLDER11/Latitude-5440-WIN11-A07-AB12C.CAB" hashMD5="0123456789ABCDEF0123456789ABCDEF" size="1048576000" dateTime="2026-10-01T00:00:00-05:00" dellVersion="A07" format="cab">
    <SupportedSystems><Brand key="4" prefix="LAT"><Model systemID="0C0A" name="Latitude 5440" /></Brand></SupportedSystems>
    <SupportedOperatingSystems><OperatingSystem osCode="Windows11" osArch="x64" majorVersion="10" minorVersion="0" /></SupportedOperatingSystems>
  </DriverPackage>
  <DriverPackage releaseID="AB11B" type="Win" path="FOLDER10/Latitude-5440-WIN11-A06-AB11B.CAB" hashMD5="11111111111111111111111111111111" size="1000" dateTime="2026-06-01T00:00:00-05:00" dellVersion="A06" format="cab">
    <SupportedSystems><Brand key="4" prefix="LAT"><Model systemID="0C0A" name="Latitude 5440" /></Brand></SupportedSystems>
    <SupportedOperatingSystems><OperatingSystem osCode="Windows11" osArch="x64" majorVersion="10" minorVersion="0" /></SupportedOperatingSystems>
  </DriverPackage>
  <DriverPackage releaseID="WPE1" type="WinPE" path="FOLDER9/WinPE11.CAB" hashMD5="22222222222222222222222222222222" size="1" dateTime="2026-11-01T00:00:00-05:00" dellVersion="A01" format="cab">
    <SupportedOperatingSystems><OperatingSystem osCode="Windows11" osArch="x64" majorVersion="10" minorVersion="0" /></SupportedOperatingSystems>
  </DriverPackage>
</DriverPackManifest>
'@
Invoke-AutTest 'OEM packs: Dell catalog -> the newest Win11 x64 system pack for the model (by system id or name), never WinPE' {
    $p = Select-AutDellDriverPack -Xml $dellXml -ModelName 'Dell G16 7630' -SystemId '0C0A' -Build 26100
    Assert-Equal 'AB12C' $p.Id
    Assert-Equal 'https://downloads.dell.com/FOLDER11/Latitude-5440-WIN11-A07-AB12C.CAB' $p.Url
    Assert-Equal '0123456789ABCDEF0123456789ABCDEF' $p.Hash
    Assert-Equal 'AB12C' (Select-AutDellDriverPack -Xml $dellXml -ModelName 'Latitude 5440' -SystemId '' -Build 26100).Id
    Assert-True ($null -eq (Select-AutDellDriverPack -Xml $dellXml -ModelName 'Dell G16 7630' -SystemId '0BF9' -Build 26100)) 'consumer G16 not listed'
    Assert-True ($null -eq (Select-AutDellDriverPack -Xml $dellXml -ModelName 'Latitude 5440' -SystemId '0C0A' -Build 19045)) 'no Windows 10 pack listed'
}

$hpXml = [xml]@'
<NewDataSet><HPClientDriverPackCatalog>
  <SoftPaqList>
    <SoftPaq><Id>sp150000</Id><Name>HP EliteBook 840 G10 Driver Pack</Name><Version>1.00 A 3</Version><DateReleased>2026-09-01</DateReleased><Url>http://ftp.hp.com/pub/softpaq/sp150001-150500/sp150000.exe</Url><Size>900000000</Size><MD5>AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA</MD5><SHA256>BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB</SHA256></SoftPaq>
    <SoftPaq><Id>sp140000</Id><Name>old</Name><Version>1.00 A 1</Version><DateReleased>2025-09-01</DateReleased><Url>https://ftp.hp.com/pub/softpaq/sp140000.exe</Url><Size>1</Size><MD5>CCCCCCCCCCCCCCCCCCCCCCCCCCCCCCCC</MD5></SoftPaq>
  </SoftPaqList>
  <ProductOSDriverPackList>
    <ProductOSDriverPack><ProductType>Notebook</ProductType><SystemId>8B41,8B42</SystemId><SystemName>HP EliteBook 840 G10</SystemName><OSName>Windows 11 64-bit, 24H2</OSName><OSId>4500</OSId><SoftPaqId>sp150000</SoftPaqId></ProductOSDriverPack>
    <ProductOSDriverPack><ProductType>Notebook</ProductType><SystemId>8B41,8B42</SystemId><SystemName>HP EliteBook 840 G10</SystemName><OSName>Windows 11 64-bit, 22H2</OSName><OSId>4300</OSId><SoftPaqId>sp140000</SoftPaqId></ProductOSDriverPack>
  </ProductOSDriverPackList>
</HPClientDriverPackCatalog></NewDataSet>
'@
Invoke-AutTest 'OEM packs: HP catalog -> newest Win11 pack for the baseboard id, https URL, SHA-256 preferred' {
    $p = Select-AutHpDriverPack -Xml $hpXml -PlatformId '8b42' -Build 26100
    Assert-Equal 'sp150000' $p.Id
    Assert-Equal 'https://ftp.hp.com/pub/softpaq/sp150001-150500/sp150000.exe' $p.Url
    Assert-Equal 64 $p.Hash.Length
    Assert-True ($null -eq (Select-AutHpDriverPack -Xml $hpXml -PlatformId '0T0TCH' -Build 26100)) 'not listed'
    Assert-True ($null -eq (Select-AutHpDriverPack -Xml $hpXml -PlatformId '' -Build 26100)) 'no id'
}

$lenXml = [xml]@'
<ModelList>
  <Model name="ThinkPad X1 Carbon Gen 11">
    <Types><Type>21HM,21HN</Type></Types>
    <SCCM os="win11" version="23H2" date="2025-03-01" crc="0123456789abcdef0123456789abcdef">https://download.lenovo.com/pccbbs/mobiles/tp_x1carbon_mt21hm-21hn_w1123h2_202503.exe</SCCM>
    <SCCM os="win11" version="24H2" date="2026-08-01" crc="fedcba9876543210fedcba9876543210">https://download.lenovo.com/pccbbs/mobiles/tp_x1carbon_mt21hm-21hn_w1124h2_202608.exe</SCCM>
    <SCCM os="win10" version="22H2" date="2024-01-01" crc="11111111111111111111111111111111">https://download.lenovo.com/pccbbs/mobiles/old.exe</SCCM>
  </Model>
</ModelList>
'@
Invoke-AutTest 'OEM packs: Lenovo catalog -> newest Win11 SCCM pack for the machine type (first 4 of the model)' {
    $p = Select-AutLenovoDriverPack -Xml $lenXml -MachineType '21HMCTO1WW' -Build 26100
    Assert-Equal '24H2' $p.Version
    Assert-True ($p.Url -like 'https://download.lenovo.com/*w1124h2*') $p.Url
    Assert-True ($null -eq (Select-AutLenovoDriverPack -Xml $lenXml -MachineType '82XX' -Build 26100)) 'IdeaPad type not listed'
    Assert-Equal '22H2' (Select-AutLenovoDriverPack -Xml $lenXml -MachineType '21HN' -Build 19045).Version
}

Invoke-AutTest 'OEM packs: routes for the top 5 brands; downloads only over HTTPS from the maker''s own hosts' {
    foreach ($c in @(@('Dell Inc.', 'Dell'), @('HP', 'HP'), @('Hewlett-Packard', 'HP'), @('LENOVO', 'Lenovo'), @('ASUSTeK COMPUTER INC.', 'ASUS'), @('Acer', 'Acer'), @('Micro-Star International Co., Ltd.', 'Other'))) { Assert-Equal $c[1] (Get-AutOemPackRoute -Manufacturer $c[0]) }
    Assert-True (Test-AutPackUrlAllowed -Url 'https://downloads.dell.com/FOLDER1/x.cab' -Route 'Dell') 'dell https'
    Assert-True (-not (Test-AutPackUrlAllowed -Url 'http://downloads.dell.com/FOLDER1/x.cab' -Route 'Dell')) 'plain http refused'
    Assert-True (-not (Test-AutPackUrlAllowed -Url 'https://downloads.dell.com.evil.example/x.cab' -Route 'Dell')) 'look-alike host refused'
    Assert-True (-not (Test-AutPackUrlAllowed -Url 'https://ftp.hp.com/x.exe' -Route 'Dell')) 'other maker''s host refused'
    Assert-True (-not (Test-AutPackUrlAllowed -Url 'https://download.lenovo.com/x.exe' -Route 'ASUS')) 'no hosts for ASUS'
}

Invoke-AutTest 'OEM packs: only INFs for hardware in this PC; firmware INFs never; pnputil return values' {
    $present = New-Object 'System.Collections.Generic.HashSet[string]'
    [void]$present.Add('PCI\VEN_8086&DEV_7A50&SUBSYS_0BF91028'); [void]$present.Add('PCI\VEN_8086&DEV_7A50')
    $infNet = "[Version]`r`nSignature=`"`$WINDOWS NT`$`"`r`nClass=Net`r`nDriverVer=01/01/2026,1.2.3.4`r`n[Manufacturer]`r`n%Intel%=Intel,NTamd64`r`n[Intel.NTamd64]`r`n%Dev% = Install, PCI\VEN_8086&DEV_7A50 ; audio`r`n"
    $infOther = "[Version]`r`nClass=Display`r`n[M.NTamd64]`r`n%Dev% = Install, PCI\VEN_10DE&DEV_2820`r`n"
    $infFw = "[Version]`r`nClass=Firmware`r`nClassGuid={f2e7dd72-6468-4e36-b6f1-6488f42c1b52}`r`n[M.NTamd64]`r`n%Fw% = Fw, UEFI\RES_{11111111-2222-3333-4444-555555555555}`r`n"
    Assert-True (Test-AutInfForPresentHardware -Text $infNet -PresentIds $present) 'present device'
    Assert-True (-not (Test-AutInfForPresentHardware -Text $infOther -PresentIds $present)) 'absent device'
    Assert-True (Test-AutInfFirmware -Text $infFw) 'firmware class'
    Assert-True (-not (Test-AutInfFirmware -Text $infNet)) 'net class'
    Assert-True (@(Get-AutInfHardwareIds -Text $infNet) -contains 'PCI\VEN_8086&DEV_7A50') 'id read'
    Assert-True (@(Get-AutInfHardwareIds -Text $infNet) -notcontains '1.2.3.4') 'DriverVer is not an id'
    Assert-Equal 'updated' (ConvertTo-AutPnputilOutcome -ExitCode 0)
    Assert-Equal 'reboot' (ConvertTo-AutPnputilOutcome -ExitCode 3010)
    Assert-Equal 'none' (ConvertTo-AutPnputilOutcome -ExitCode 259)
    Assert-Equal 'failed' (ConvertTo-AutPnputilOutcome -ExitCode 5)
}

Invoke-AutTest 'OEM packs: hash checks (MD5 / SHA-256 only), extract-only switches per maker' {
    Assert-True (Test-AutHashMatch -Expected 'abcdefabcdefabcdefabcdefabcdefab' -Md5 'ABCDEFABCDEFABCDEFABCDEFABCDEFAB' -Sha256 '') 'md5'
    Assert-True (Test-AutHashMatch -Expected ('ab' * 32) -Md5 '' -Sha256 ('AB' * 32)) 'sha256'
    Assert-True (-not (Test-AutHashMatch -Expected 'deadbeef' -Md5 'deadbeef' -Sha256 '')) 'a CRC proves nothing'
    Assert-True (Test-AutUsableHash -Hash ('a' * 32)) 'md5 usable'; Assert-True (-not (Test-AutUsableHash -Hash 'deadbeef')) 'crc not usable'
    Assert-Equal '/e=C:\x' (Get-AutPackExtractArgs -Route 'Dell' -Dir 'C:\x')[1]
    Assert-Equal '/f' (Get-AutPackExtractArgs -Route 'HP' -Dir 'C:\x')[2]
    Assert-Equal '/EXTRACT=YES' (Get-AutPackExtractArgs -Route 'Lenovo' -Dir 'C:\x')[2]
}

Invoke-AutTest 'OEM packs: live identity read (read only) and S10 / config wiring' {
    $i = Get-AutOemPackIdentity
    Assert-True ($i.Manufacturer -and $i.Model) 'maker + model'
    $ids = Get-AutPresentHardwareIds
    Assert-True ($ids.Count -gt 10) ('present ids: ' + $ids.Count)
    $s10 = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Stages\S10.psm1'))
    Assert-True ($s10.Contains('Invoke-AutOemPackUpdate -Context $Context -Route $packRoute')) 'S10 calls the pack path'
    Assert-True ($s10.IndexOf('Invoke-AutOemPackUpdate') -lt $s10.IndexOf('$tool = Get-AutOemTool')) 'packs before any tool'
    $cfg = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'config\settings.json')) | ConvertFrom-Json
    Assert-True ($cfg.oem.driver_packs -is [bool]) 'oem.driver_packs'
    $m = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'src\Modules\OemPacks.psm1'))
    Assert-True ($m -match "'--proto', '=https'") 'curl never follows a redirect to http'
    Assert-True ($m -notmatch 'Net\.WebClient|Invoke-WebRequest|Invoke-RestMethod') 'no .NET networking'
}
