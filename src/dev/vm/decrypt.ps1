# decrypt.ps1 - runs INSIDE the test VM via AUT-Runner, dev only. Does the user's part
# of the BitLocker gate (the tool itself never decrypts): 24H2+ encrypts C: at OOBE when
# there's a TPM. Waits until C: is fully decrypted (max 90 min) and stops Windows
# encrypting it again (PreventDeviceEncryption).
$ErrorActionPreference = 'Continue'
& reg.exe add HKLM\SYSTEM\CurrentControlSet\Control\BitLocker /v PreventDeviceEncryption /t REG_DWORD /d 1 /f
& manage-bde.exe -off C:
$deadline = (Get-Date).AddMinutes(90)
do {
    Start-Sleep -Seconds 20
    $s = (& manage-bde.exe -status C:) -join "`n"
    $pct = [regex]::Match($s, 'Percentage Encrypted:\s*([\d\.]+)').Groups[1].Value
    Write-Output ((Get-Date).ToString('HH:mm:ss') + ' encrypted ' + $pct + '%')
} until ($s -match 'Fully Decrypted' -or (Get-Date) -gt $deadline)
Write-Output $s
if ($s -match 'Fully Decrypted') { exit 0 } else { exit 1 }
