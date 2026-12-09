# New-AutTestVm.ps1 - builds a throwaway Windows 11 test VM in VirtualBox (dev only):
# EFI + TPM 2.0, Secure Boot attempted (LabConfig bypass as fallback), the consumer ISO
# (Home / Pro by image index), local account via autounattend. Logs every step.
# After setup (~60 min): wait for C:\aut\setup-done.txt + Guest Additions, check
# `manage-bde -status C:` (run decrypt.ps1 via AUT-Runner if encrypted), shut down,
# then `VBoxManage snapshot <vm> take clean`. The answer file holds the test password
# in plain text (throwaway VM).
param(
    [Parameter(Mandatory = $true)][string]$Name,
    [Parameter(Mandatory = $true)][ValidateSet('Home', 'Pro')][string]$Edition,
    [Parameter(Mandatory = $true)][string]$Iso,
    [Parameter(Mandatory = $true)][int]$ImageIndex,
    [string]$BaseFolder = 'D:\VMs',
    [int]$MemoryMb = 8192, [int]$Cpus = 4, [int]$DiskGb = 80
)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'AutVm.psm1') -Force -DisableNameChecking
$work = Join-Path $BaseFolder ($Name + '-build')
New-Item -ItemType Directory -Path $work -Force | Out-Null
Set-AutVmLog -Path (Join-Path $work 'build.log')
Write-AutVmLog ('=== build ' + $Name + ' (' + $Edition + ', index ' + $ImageIndex + ') from ' + $Iso)

# Test account: random password, kept in dev\vm\accounts.json (never committed).
$accFile = Join-Path $here 'accounts.json'
$acc = @{}
if (Test-Path -LiteralPath $accFile) { $j = [IO.File]::ReadAllText($accFile) | ConvertFrom-Json; foreach ($p in $j.PSObject.Properties) { $acc[$p.Name] = $p.Value } }
$chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
$rng = New-Object Security.Cryptography.RNGCryptoServiceProvider; $b = New-Object byte[] 20; $rng.GetBytes($b)
$pw = 'Aut-' + (-join ($b | ForEach-Object { $chars[$_ % $chars.Length] }))
$acc[$Name] = [ordered]@{ user = 'auttest'; password = $pw; created = (Get-Date).ToString('o'); note = 'disposable test VM account (dev only)' }
[IO.File]::WriteAllText($accFile, (ConvertTo-Json -InputObject $acc -Depth 4), (New-Object Text.UTF8Encoding($false)))

$ua = Join-Path $work 'autounattend.xml'
& (Join-Path $here 'New-AutUnattend.ps1') -OutFile $ua -ImageIndex $ImageIndex -Edition $Edition -User 'auttest' -Password $pw -ComputerName ('AUT-' + $Edition.ToUpper())

$existing = Invoke-AutVbm -Arguments @('showvminfo', $Name) -Quiet
if ($existing.Exit -eq 0) { Write-AutVmLog ('VM ' + $Name + ' exists: removing it (disposable)'); Invoke-AutVbm -Arguments @('controlvm', $Name, 'poweroff') -Quiet | Out-Null; Start-Sleep 3; Invoke-AutVbm -Arguments @('unregistervm', $Name, '--delete') | Out-Null }

$steps = @(
    @('createvm', '--name', $Name, '--ostype', 'Windows11_64', '--basefolder', $BaseFolder, '--register'),
    @('modifyvm', $Name, '--memory', [string]$MemoryMb, '--cpus', [string]$Cpus, '--firmware', 'efi', '--tpm-type', '2.0', '--graphicscontroller', 'vboxsvga', '--vram', '128', '--nic1', 'nat', '--audio', 'none', '--clipboard-mode', 'disabled', '--drag-and-drop', 'disabled', '--usb-ohci', 'off', '--boot1', 'dvd', '--boot2', 'disk', '--boot3', 'none', '--rtc-use-utc', 'on', '--hpet', 'on'),
    # --hpet on: without it build 26300 bluescreens 0x5C HAL_INITIALIZATION_FAILED right
    # after the kernel loads on VBox 7.0.2.
    @('storagectl', $Name, '--name', 'SATA', '--add', 'sata', '--controller', 'IntelAhci', '--portcount', '4'),
    @('createmedium', 'disk', '--filename', (Join-Path (Join-Path $BaseFolder $Name) ($Name + '.vdi')), '--size', [string]($DiskGb * 1024), '--format', 'VDI', '--variant', 'Standard'),
    @('storageattach', $Name, '--storagectl', 'SATA', '--port', '0', '--device', '0', '--type', 'hdd', '--medium', (Join-Path (Join-Path $BaseFolder $Name) ($Name + '.vdi')))
)
foreach ($s in $steps) { $r = Invoke-AutVbm -Arguments $s; if ($r.Exit -ne 0) { throw ('VBoxManage ' + $s[0] + ' failed: ' + $r.Out) } }
# Secure Boot with Microsoft keys. Not fatal if it fails (LabConfig covers it). VBox 7.0.2
# has no "modifynvram secureboot", so enrolling the PK is what turns Secure Boot on.
foreach ($s in @(@('modifynvram', $Name, 'inituefivarstore'), @('modifynvram', $Name, 'enrollmssignatures'), @('modifynvram', $Name, 'enrollorclpk'))) { Invoke-AutVbm -Arguments $s | Out-Null }

$r = Invoke-AutVbm -Arguments @('unattended', 'install', $Name, ('--iso=' + $Iso), '--user=auttest', ('--password=' + $pw), '--install-additions', ('--image-index=' + $ImageIndex), ('--script-template=' + $ua), '--locale=en_US', '--country=US', '--time-zone=EST', ('--hostname=aut-' + $Edition.ToLower() + '.local'), ('--auxiliary-base-path=' + (Join-Path $work 'aux_'))) -Redact $pw
if ($r.Exit -ne 0) { throw ('unattended install setup failed: ' + $r.Out) }
Invoke-AutVbm -Arguments @('showvminfo', $Name, '--machinereadable') -Quiet | ForEach-Object { [IO.File]::WriteAllText((Join-Path $work 'vminfo.txt'), $_.Out) }
Write-AutVmLog 'VM configured; starting headless'
$r = Invoke-AutVbm -Arguments @('startvm', $Name, '--type', 'headless')
if ($r.Exit -ne 0) { throw ('startvm failed: ' + $r.Out) }
# EFI DVD boot says "Press any key to boot from CD or DVD": press Enter for ~25 s.
for ($k = 0; $k -lt 25; $k++) { Start-Sleep -Seconds 1; Invoke-AutVbm -Arguments @('controlvm', $Name, 'keyboardputscancode', '1c', '9c') -Quiet | Out-Null }
Write-AutVmLog 'boot keys sent; Windows setup should now be running unattended'
