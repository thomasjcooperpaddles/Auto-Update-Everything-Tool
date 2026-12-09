# New-AutUnattend.ps1 - writes autounattend.xml for a throwaway test VM (dev only).
# OOBE blocks local accounts in the UI, so the answer file creates it. The Win11
# hardware checks get LabConfig bypass keys as a fallback (the VM has EFI + TPM anyway).
# The product key is Microsoft's published generic INSTALL key - it picks the edition,
# it doesn't activate. The password comes from accounts.json (never committed).
param(
    [Parameter(Mandatory = $true)][string]$OutFile,
    [Parameter(Mandatory = $true)][int]$ImageIndex,
    [Parameter(Mandatory = $true)][ValidateSet('Home', 'Pro')][string]$Edition,
    [Parameter(Mandatory = $true)][string]$User,
    [Parameter(Mandatory = $true)][string]$Password,
    [Parameter(Mandatory = $true)][string]$ComputerName
)
$key = @{ 'Home' = 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7'; 'Pro' = 'VK7JG-NPHTM-C97JM-9MPGT-3V66T' }[$Edition]
function Esc([string]$s) { return [Security.SecurityElement]::Escape($s) }
$u = Esc $User; $p = Esc $Password
$arch = 'processorArchitecture="amd64" publicKeyToken="31bf3856ad364e35" language="neutral" versionScope="nonSxS" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State"'
$lab = @(
    'reg add HKLM\SYSTEM\Setup\LabConfig /v BypassTPMCheck /t REG_DWORD /d 1 /f',
    'reg add HKLM\SYSTEM\Setup\LabConfig /v BypassSecureBootCheck /t REG_DWORD /d 1 /f',
    'reg add HKLM\SYSTEM\Setup\LabConfig /v BypassRAMCheck /t REG_DWORD /d 1 /f'
)
$i = 0
$labXml = ($lab | ForEach-Object { $i++; '<RunSynchronousCommand wcm:action="add"><Order>' + $i + '</Order><Path>' + (Esc $_) + '</Path></RunSynchronousCommand>' }) -join "`r`n          "
# First logon (elevated): C:\aut\out, Guest Additions (certs first so the driver
# doesn't prompt), the AUT-Runner task, no sleep / monitor-off / hibernate, a marker,
# then a restart so the Additions load fully. VBoxManage unattended puts the Additions
# in \vboxadditions\ on its aux CD, not the root, so both get searched.
$first = @(
    'cmd /c mkdir C:\aut\out',
    'cmd /c (for %d in (D E F G H I J K) do for %p in (%d:\vboxadditions %d:) do if exist %p\VBoxWindowsAdditions.exe (echo found %p &amp; %p\cert\VBoxCertUtil.exe add-trusted-publisher %p\cert\vbox*.cer --root %p\cert\vbox*.cer &amp; start /wait %p\VBoxWindowsAdditions.exe /S &amp; if errorlevel 1 (echo additions install FAILED) else (echo additions install ok))) &gt;&gt; C:\aut\ga-install.log 2&gt;&amp;1',
    ('schtasks /create /tn AUT-Runner /tr "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\aut\runner.ps1" /sc once /st 00:00 /rl highest /it /ru ' + $u + ' /f'),
    'powercfg /change standby-timeout-ac 0',
    'powercfg /change monitor-timeout-ac 0',
    'powercfg /hibernate off',
    'cmd /c echo ready > C:\aut\setup-done.txt',
    'shutdown /r /t 10'
)
$i = 0
$firstXml = ($first | ForEach-Object { $i++; '<SynchronousCommand wcm:action="add"><Order>' + $i + '</Order><CommandLine>' + $_ + '</CommandLine><RequiresUserInput>false</RequiresUserInput></SynchronousCommand>' }) -join "`r`n          "
$xml = @"
<?xml version="1.0" encoding="utf-8"?>
<unattend xmlns="urn:schemas-microsoft-com:unattend">
  <settings pass="windowsPE">
    <component name="Microsoft-Windows-International-Core-WinPE" $arch>
      <SetupUILanguage><UILanguage>en-US</UILanguage></SetupUILanguage>
      <InputLocale>en-US</InputLocale><SystemLocale>en-US</SystemLocale><UILanguage>en-US</UILanguage><UserLocale>en-US</UserLocale>
    </component>
    <component name="Microsoft-Windows-Setup" $arch>
      <RunSynchronous>
          $labXml
      </RunSynchronous>
      <DiskConfiguration>
        <Disk wcm:action="add">
          <DiskID>0</DiskID><WillWipeDisk>true</WillWipeDisk>
          <CreatePartitions>
            <CreatePartition wcm:action="add"><Order>1</Order><Type>EFI</Type><Size>300</Size></CreatePartition>
            <CreatePartition wcm:action="add"><Order>2</Order><Type>MSR</Type><Size>16</Size></CreatePartition>
            <CreatePartition wcm:action="add"><Order>3</Order><Type>Primary</Type><Extend>true</Extend></CreatePartition>
          </CreatePartitions>
          <ModifyPartitions>
            <ModifyPartition wcm:action="add"><Order>1</Order><PartitionID>1</PartitionID><Format>FAT32</Format><Label>System</Label></ModifyPartition>
            <ModifyPartition wcm:action="add"><Order>2</Order><PartitionID>2</PartitionID></ModifyPartition>
            <ModifyPartition wcm:action="add"><Order>3</Order><PartitionID>3</PartitionID><Format>NTFS</Format><Label>Windows</Label><Letter>C</Letter></ModifyPartition>
          </ModifyPartitions>
        </Disk>
      </DiskConfiguration>
      <ImageInstall>
        <OSImage>
          <InstallFrom><MetaData wcm:action="add"><Key>/IMAGE/INDEX</Key><Value>$ImageIndex</Value></MetaData></InstallFrom>
          <InstallTo><DiskID>0</DiskID><PartitionID>3</PartitionID></InstallTo>
        </OSImage>
      </ImageInstall>
      <UserData>
        <AcceptEula>true</AcceptEula>
        <ProductKey><Key>$key</Key><WillShowUI>Never</WillShowUI></ProductKey>
      </UserData>
    </component>
  </settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" $arch>
      <ComputerName>$(Esc $ComputerName)</ComputerName>
      <TimeZone>Eastern Standard Time</TimeZone>
    </component>
    <component name="Microsoft-Windows-Deployment" $arch>
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add"><Order>1</Order><Path>reg add HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\OOBE /v BypassNRO /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
        <!-- [2026-11-27] 24H2+ turns Device Encryption on at OOBE when a TPM is present; the tool's
             BitLocker gate (correctly) refuses to run on an encrypted drive. PreventDeviceEncryption
             is Microsoft's documented switch to stop the automatic encryption on a test VM. -->
        <RunSynchronousCommand wcm:action="add"><Order>2</Order><Path>reg add HKLM\SYSTEM\CurrentControlSet\Control\BitLocker /v PreventDeviceEncryption /t REG_DWORD /d 1 /f</Path></RunSynchronousCommand>
      </RunSynchronous>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" $arch>
      <InputLocale>en-US</InputLocale><SystemLocale>en-US</SystemLocale><UILanguage>en-US</UILanguage><UserLocale>en-US</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" $arch>
      <OOBE>
        <HideEULAPage>true</HideEULAPage><HideOEMRegistrationScreen>true</HideOEMRegistrationScreen>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens><HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <ProtectYourPC>3</ProtectYourPC>
      </OOBE>
      <UserAccounts>
        <LocalAccounts>
          <LocalAccount wcm:action="add">
            <Name>$u</Name><DisplayName>$u</DisplayName><Group>Administrators</Group>
            <Password><Value>$p</Value><PlainText>true</PlainText></Password>
          </LocalAccount>
        </LocalAccounts>
      </UserAccounts>
      <AutoLogon>
        <Enabled>true</Enabled><Username>$u</Username><LogonCount>9999</LogonCount>
        <Password><Value>$p</Value><PlainText>true</PlainText></Password>
      </AutoLogon>
      <FirstLogonCommands>
          $firstXml
      </FirstLogonCommands>
    </component>
  </settings>
</unattend>
"@
[IO.File]::WriteAllText($OutFile, $xml, (New-Object Text.UTF8Encoding($false)))
[xml]$check = [IO.File]::ReadAllText($OutFile)   # throws if the XML is malformed
Write-Host ('autounattend written: ' + $OutFile + ' (edition ' + $Edition + ', image index ' + $ImageIndex + ')')
