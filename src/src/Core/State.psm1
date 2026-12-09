# State.psm1 - per-machine state kept on the stick in state\machines\<key>\.
# The key: BIOS serial, else SMBIOS UUID, else host name + OS serial. Custom PCs and
# VMs love placeholder serials ("To be filled by O.E.M.", all zeros), so those are
# skipped. identity.json catches two different PCs landing on the same key. A
# corrupt state file gets renamed .corrupt-<time>, never just dropped.

Set-StrictMode -Version 2.0

$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

# Compared trimmed, case-insensitive. The ones after 'Default string' are common
# but not each sourced.
$script:JunkSerials = @(
    'To be filled by O.E.M.', 'Default string', 'System Serial Number',
    '0', '123456789', 'None', 'N/A', 'Not Specified', 'OEM',
    'Chassis Serial Number', 'Base Board Serial Number', 'Not Applicable'
)
$script:JunkUuids = @(
    '00000000-0000-0000-0000-000000000000',
    'FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF',
    '03000200-0400-0500-0006-000700080009'
)

function Test-AutJunkId {
    # True if Value is empty, all zeros, or a known placeholder.
    param([AllowEmptyString()][AllowNull()][string]$Value, [ValidateSet('Serial', 'Uuid')][string]$Kind)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $true }
    $v = $Value.Trim()
    if ($v -match '^[0\-\s]+$') { return $true }
    $list = $script:JunkSerials
    if ($Kind -eq 'Uuid') { $list = $script:JunkUuids }
    foreach ($j in $list) {
        if ([string]::Equals($v, $j, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function ConvertTo-AutSafeName {
    param([Parameter(Mandatory = $true)][string]$Value)
    $s = ($Value.Trim() -replace '[\\/:*?"<>|\s]', '_')
    # Windows quietly drops trailing dots from folder names, so 'ABC.' and 'ABC' collide.
    $s = $s.TrimEnd('.')
    if ($s.Length -eq 0) { $s = '_' }
    return $s
}

function Get-AutMachineKey {
    # Returns { Key; Source; Serial; Uuid; Manufacturer; Model; Hostname }.
    $ErrorActionPreference = 'Stop'
    $bios = Get-CimInstance -ClassName Win32_BIOS
    $prod = Get-CimInstance -ClassName Win32_ComputerSystemProduct
    $cs   = Get-CimInstance -ClassName Win32_ComputerSystem
    $os   = Get-CimInstance -ClassName Win32_OperatingSystem
    $serial = [string]$bios.SerialNumber
    $uuid = [string]$prod.UUID
    $key = $null
    $src = $null
    if (-not (Test-AutJunkId -Value $serial -Kind Serial)) {
        $key = 'SN-' + (ConvertTo-AutSafeName -Value $serial); $src = 'BiosSerial'
    } elseif (-not (Test-AutJunkId -Value $uuid -Kind Uuid)) {
        $key = 'UUID-' + (ConvertTo-AutSafeName -Value $uuid); $src = 'SmbiosUuid'
    } else {
        $key = 'HOST-' + (ConvertTo-AutSafeName -Value ($env:COMPUTERNAME + '_' + [string]$os.SerialNumber)); $src = 'HostAndOsSerial'
    }
    return [pscustomobject]@{
        Key = $key; Source = $src; Serial = $serial; Uuid = $uuid
        Manufacturer = [string]$cs.Manufacturer; Model = [string]$cs.Model; Hostname = $env:COMPUTERNAME
    }
}

function Read-AutStateFile {
    # Returns { Exists; Data; Corrupt; RenamedTo }.
    param([Parameter(Mandatory = $true)][string]$Path)
    $ErrorActionPreference = 'Stop'
    # Write-AutStateFile deletes the old file before moving the new one in. A crash in
    # between leaves only <Path>.tmp (already checked to parse), so finish the swap.
    $tmp = $Path + '.tmp'
    if (-not (Test-Path -LiteralPath $Path) -and (Test-Path -LiteralPath $tmp)) {
        Move-Item -LiteralPath $tmp -Destination $Path
    }
    if (-not (Test-Path -LiteralPath $Path)) {
        return [pscustomobject]@{ Exists = $false; Data = $null; Corrupt = $false; RenamedTo = $null }
    }
    $text = [IO.File]::ReadAllText($Path, $script:Utf8NoBom)
    $data = $null
    $bad = $false
    if ([string]::IsNullOrWhiteSpace($text)) {
        $bad = $true
    } else {
        try { $data = $text | ConvertFrom-Json } catch { $bad = $true }
        if ($null -eq $data) { $bad = $true }
    }
    if ($bad) {
        # ms + short GUID so two corrupt files in the same second don't collide.
        $new = $Path + '.corrupt-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss-fff') + '-' + [guid]::NewGuid().ToString('N').Substring(0, 6)
        Move-Item -LiteralPath $Path -Destination $new
        return [pscustomobject]@{ Exists = $true; Data = $null; Corrupt = $true; RenamedTo = $new }
    }
    return [pscustomobject]@{ Exists = $true; Data = $data; Corrupt = $false; RenamedTo = $null }
}

function Write-AutStateFile {
    # Write to .tmp, parse it back, then swap it in. Returns the path.
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)]$Data)
    $ErrorActionPreference = 'Stop'
    $json = ConvertTo-Json -InputObject $Data -Depth 10
    $tmp = $Path + '.tmp'
    [IO.File]::WriteAllText($tmp, $json, $script:Utf8NoBom)
    $check = [IO.File]::ReadAllText($tmp, $script:Utf8NoBom) | ConvertFrom-Json
    if ($null -eq $check) { throw ('State write produced unreadable JSON: ' + $tmp) }
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path }
    Move-Item -LiteralPath $tmp -Destination $Path
    return $Path
}

function Get-AutMachineStateDir {
    # Makes state\machines\<key>\ if needed and checks identity.json.
    # -> { Path; Key; Collision; Created }.
    param([Parameter(Mandatory = $true)][string]$ToolRoot, [Parameter(Mandatory = $true)]$Identity)
    $ErrorActionPreference = 'Stop'
    $key = $Identity.Key
    $dir = Join-Path $ToolRoot ('state\machines\' + $key)
    $collision = $false
    $created = $false
    $idFile = Join-Path $dir 'identity.json'
    if (Test-Path -LiteralPath $idFile) {
        $r = Read-AutStateFile -Path $idFile
        if (-not $r.Corrupt -and $null -ne $r.Data) {
            # Careful reads: StrictMode throws on a missing property.
            $names = @(Get-AutPropertyNames $r.Data)
            $oldMan = $null; $oldMod = $null
            if ($names -contains 'manufacturer') { $oldMan = [string]$r.Data.manufacturer }
            if ($names -contains 'model') { $oldMod = [string]$r.Data.model }
            if ($oldMan -ne $Identity.Manufacturer -or $oldMod -ne $Identity.Model) {
                # Same key, different PC: use a suffixed key instead.
                $collision = $true
                $key = $key + '_' + (ConvertTo-AutSafeName -Value ($Identity.Manufacturer + '_' + $Identity.Model))
                $dir = Join-Path $ToolRoot ('state\machines\' + $key)
                $idFile = Join-Path $dir 'identity.json'
            }
        }
    }
    if (-not (Test-Path -LiteralPath $dir)) {
        New-Item -ItemType Directory -Path $dir | Out-Null
        $created = $true
    }
    if (-not (Test-Path -LiteralPath $idFile)) {
        $idData = [ordered]@{
            key = $key; source = $Identity.Source; manufacturer = $Identity.Manufacturer
            model = $Identity.Model; hostname = $Identity.Hostname
            first_seen = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        }
        Write-AutStateFile -Path $idFile -Data $idData | Out-Null
    }
    return [pscustomobject]@{ Path = $dir; Key = $key; Collision = $collision; Created = $created }
}

Export-ModuleMember -Function Get-AutMachineKey, Test-AutJunkId, ConvertTo-AutSafeName, Read-AutStateFile, Write-AutStateFile, Get-AutMachineStateDir
