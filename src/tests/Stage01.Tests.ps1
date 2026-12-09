# S01 stage integration test (read-only, unelevated). Only the BitLocker WMI
# read is replaced (it needs admin); every other check runs for real.
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Preflight.psm1') -Force -DisableNameChecking
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Stages\S01.psm1') -Prefix 'T01' -Force -DisableNameChecking

function New-AutTestContext {
    $rf = Join-Path $global:AutTestTemp ('s01_' + [guid]::NewGuid().ToString('N'))
    $sd = Join-Path $rf 'state'
    New-Item -ItemType Directory -Path $sd -Force | Out-Null
    Start-AutLog -RunFolder $rf -RunId 'test-s01' | Out-Null
    return @{
        ToolRoot = $global:AutTestRoot; RunId = 'test-s01'; RunFolder = $rf; Mode = 'Audit'; StateDir = $sd
        Config = (Import-AutConfig -Path (Join-Path $global:AutTestRoot 'config\settings.json'))
        Refused = $false; RefuseReason = $null; WriteBlocked = $false; WriteBlockReasons = (New-Object System.Collections.ArrayList)
        Offline = $false; LowSystemSpace = $false; ClockOffsetSec = $null; Preflight = $null
    }
}

Invoke-AutTest 'S01: encryption unreadable -> whole run refused (never assumed decrypted)' {
    function global:Get-AutEncryptionState { [pscustomobject]@{ Available = $false; Error = 'Access denied (test)'; Volumes = @() } }
    try {
        $c = New-AutTestContext
        Invoke-T01Stage -Context $c
        Assert-True $c.Refused 'not refused'
        Assert-True ($c.RefuseReason -match 'could not be read') $c.RefuseReason
    } finally { Remove-Item -LiteralPath function:\Get-AutEncryptionState -ErrorAction Stop }
}

Invoke-AutTest 'S01: internal volume encrypted -> refused, history written to stick state' {
    function global:Get-AutEncryptionState { [pscustomobject]@{ Available = $true; Error = $null; Volumes = @([pscustomobject]@{ DriveLetter = 'C:'; DeviceId = 'x'; DiskNumber = 0; BusType = 'NVMe'; IsExternal = $false; VolumeType = 0; EncryptionMethod = 6; ConversionStatus = 1; ConversionName = 'Fully encrypted'; ConvReturn = [uint32]0; EncryptionPercentage = 100; ProtectionStatus = 0; ProtReturn = [uint32]0 }) } }
    try {
        $c = New-AutTestContext
        Invoke-T01Stage -Context $c
        Assert-True $c.Refused 'not refused'
        $h = Read-AutStateFile -Path (Join-Path $c.StateDir 'bitlocker_history.json')
        Assert-True ($h.Exists -and -not $h.Corrupt) 'history missing'
    } finally { Remove-Item -LiteralPath function:\Get-AutEncryptionState -ErrorAction Stop }
}

Invoke-AutTest 'S01: decrypted machine runs every check for real; gates match the live state' {
    function global:Get-AutEncryptionState { [pscustomobject]@{ Available = $true; Error = $null; Volumes = @([pscustomobject]@{ DriveLetter = 'C:'; DeviceId = 'x'; DiskNumber = 0; BusType = 'NVMe'; IsExternal = $false; VolumeType = 0; EncryptionMethod = 0; ConversionStatus = 0; ConversionName = 'Fully decrypted'; ConvReturn = [uint32]0; EncryptionPercentage = 0; ProtectionStatus = 0; ProtReturn = [uint32]0 }) } }
    try {
        $c = New-AutTestContext
        Invoke-T01Stage -Context $c
        Assert-True (-not $c.Refused) ('refused: ' + $c.RefuseReason)
        $pf = $c.Preflight
        foreach ($k in 'Identity', 'Disks', 'Encryption', 'PendingReboot', 'Power', 'FreeSpaceSystem', 'Internet', 'Tooling') {
            Assert-True ($pf.Contains($k)) ('Preflight missing ' + $k)
        }
        # Write gate must equal what the live machine shows right now.
        $expectBlock = $pf.PendingReboot.Pending -or ($pf.Identity.IsLaptop -and $pf.Power.AcLine -ne 'Online')
        Assert-Equal $expectBlock $c.WriteBlocked ('reasons: ' + (@($c.WriteBlockReasons) -join ' | '))
        Assert-Equal (-not $pf.Internet.Online) $c.Offline
        if (-not $c.Offline) { Assert-True ($null -ne $c.ClockOffsetSec) 'clock not measured while online' }
        # Every line in the log is valid and nothing was logged as an internal error.
        $ev = Read-AutEventFile -Path (Join-Path $c.RunFolder 'events.jsonl')
        Assert-Equal 0 @($ev.BadLines).Count
        $errs = @($ev.Events | Where-Object { $_.kind -eq 'error' })
        Assert-Equal 0 $errs.Count (($errs | ForEach-Object { $_.message }) -join ' | ')
    } finally { Remove-Item -LiteralPath function:\Get-AutEncryptionState -ErrorAction Stop }
}
