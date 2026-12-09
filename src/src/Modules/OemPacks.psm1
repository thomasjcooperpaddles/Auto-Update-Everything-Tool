# OemPacks.psm1 - drivers straight from the PC maker, no vendor app (the user's call:
# "if the driver can be installed from a manufacturer, without using their software
# suite; do that").
#
# How it goes: the maker's official driver-pack catalog -> the pack for this model and
# Windows -> downloaded from the maker's HTTPS server with Windows' own curl.exe ->
# hash checked against the catalog -> signature checked (valid AND signed by that
# maker) -> unpacked (expand for a cab, the maker's signed self-extractor in
# extract-only mode for an exe) -> only INFs naming hardware that's actually in this
# PC, never a Firmware-class INF -> pnputil /add-driver <inf> /install, ONE INF at a
# time (that's what gives a meaningful return value). pnputil only installs where
# Windows ranks the driver better than the current one, so a pack never downgrades
# anything. S10 still does its before/after device check and per-device undo.
#
# Catalogs (sources in docs\research_2026-12-08_oem_drivers.md):
#   Dell   DriverPackCatalog.cab - Latitude, OptiPlex, Precision, XPS notebooks; not
#          Inspiron / G-series.
#   HP     HPClientDriverPackCatalog.cab - matched on the baseboard product id;
#          business models only.
#   Lenovo catalogv2.xml - matched on the machine type (first 4 chars of the model).
#   ASUS / Acer have no public catalog and no silent tool, so theirs come via Windows Update.
#   pnputil: 0 ok, 3010 restart needed, 259 nothing to do (no device, or already as good).

Set-StrictMode -Version 2.0

$script:PackCatalogs = @{
    Dell   = @('https://downloads.dell.com/catalog/DriverPackCatalog.cab')
    HP     = @('https://hpia.hpcloud.hp.com/downloads/driverpackcatalog/HPClientDriverPackCatalog.cab', 'https://ftp.hp.com/pub/caps-softpaq/cmit/HPClientDriverPackCatalog.cab')
    Lenovo = @('https://download.lenovo.com/cdrt/td/catalogv2.xml')
}
# Downloads only from the maker's own hosts, HTTPS only.
$script:PackHosts = @{
    Dell   = @('downloads.dell.com', 'dl.dell.com')
    HP     = @('ftp.hp.com', 'ftp.ext.hp.com', 'hpia.hpcloud.hp.com')
    Lenovo = @('download.lenovo.com')
}
# The certificate subject each maker signs with.
$script:PackSigners = @{ Dell = '(?i)\bO=Dell\b|CN=Dell'; HP = '(?i)\bO=HP Inc\b|CN=HP Inc'; Lenovo = '(?i)\bO=Lenovo\b|CN=Lenovo' }
$script:FirmwareClassGuid = '{f2e7dd72-6468-4e36-b6f1-6488f42c1b52}'

# Pure
function Get-AutOemPackRoute {
    # Pure. Maker -> Dell / HP / Lenovo / ASUS / Acer / Other.
    param([string]$Manufacturer)
    $m = [string]$Manufacturer
    if ($m -match '(?i)^dell') { return 'Dell' }
    if ($m -match '(?i)^lenovo') { return 'Lenovo' }
    if ($m -match '(?i)^(hp|hewlett)') { return 'HP' }
    if ($m -match '(?i)^asus') { return 'ASUS' }
    if ($m -match '(?i)^acer') { return 'Acer' }
    return 'Other'
}

function Test-AutPackUrlAllowed {
    # Pure. HTTPS and one of the maker's own hosts.
    param([string]$Url, [Parameter(Mandatory = $true)][string]$Route)
    if (-not $script:PackHosts.ContainsKey($Route)) { return $false }
    $u = $null
    if (-not [Uri]::TryCreate([string]$Url, [UriKind]::Absolute, [ref]$u)) { return $false }
    return ($u.Scheme -eq 'https' -and @($script:PackHosts[$Route]) -contains $u.Host.ToLowerInvariant())
}

function ConvertTo-AutHttpsUrl {
    # Pure. Some catalogs list packs as http:// on the same host - ask for https.
    param([string]$Url)
    return ([string]$Url -replace '^(?i)http://', 'https://')
}

function Get-AutWindowsGeneration {
    # Pure. Build -> 11 (22000+) or 10.
    param([int]$Build)
    if ($Build -ge 22000) { return 11 }
    return 10
}

function Select-AutDellDriverPack {
    # Pure. The newest "Win" pack for this model (system id first, then name), this
    # Windows, x64. $null = not listed.
    param([Parameter(Mandatory = $true)][xml]$Xml, [string]$ModelName, [string]$SystemId, [int]$Build)
    $gen = Get-AutWindowsGeneration -Build $Build
    $root = $Xml.DriverPackManifest
    if ($null -eq $root) { return $null }
    $base = [string]$root.GetAttribute('baseLocation')
    $best = $null
    foreach ($p in @($root.GetElementsByTagName('DriverPackage'))) {
        if ([string]$p.GetAttribute('type') -ne 'Win') { continue }
        $models = @($p.GetElementsByTagName('Model'))
        $hit = $false
        foreach ($mo in $models) {
            if ($SystemId -and [string]::Equals([string]$mo.GetAttribute('systemID'), $SystemId, [StringComparison]::OrdinalIgnoreCase)) { $hit = $true }
            if ($ModelName -and [string]::Equals(([string]$mo.GetAttribute('name')).Trim(), $ModelName.Trim(), [StringComparison]::OrdinalIgnoreCase)) { $hit = $true }
        }
        if (-not $hit) { continue }
        $osOk = $false
        foreach ($os in @($p.GetElementsByTagName('OperatingSystem'))) {
            if ([string]$os.GetAttribute('osArch') -ne 'x64') { continue }
            $code = [string]$os.GetAttribute('osCode')
            if ($code) { if ($code -match ('(?i)^Windows' + $gen)) { $osOk = $true } }
            elseif ($gen -eq 10 -and [string]$os.GetAttribute('majorVersion') -eq '10') { $osOk = $true }
        }
        if (-not $osOk) { continue }
        $when = [string]$p.GetAttribute('dateTime')
        if ($null -eq $best -or [string]::CompareOrdinal($when, $best.Date) -gt 0) {
            $path = ([string]$p.GetAttribute('path')).TrimStart('/')
            $best = [pscustomobject]@{ Route = 'Dell'; Id = [string]$p.GetAttribute('releaseID'); Version = [string]$p.GetAttribute('dellVersion'); Date = $when; Url = ('https://' + $base.TrimEnd('/') + '/' + $path); Hash = [string]$p.GetAttribute('hashMD5'); Size = [int64]([string]$p.GetAttribute('size') -replace '[^0-9]', '' -replace '^$', '0'); FileName = (Split-Path -Leaf $path) }
        }
    }
    return $best
}

function Select-AutHpDriverPack {
    # Pure. The pack for this baseboard id and Windows (newest OS release). $null = not listed.
    param([Parameter(Mandatory = $true)][xml]$Xml, [string]$PlatformId, [int]$Build)
    if (-not $PlatformId) { return $null }
    $gen = Get-AutWindowsGeneration -Build $Build
    $cat = $Xml.NewDataSet.HPClientDriverPackCatalog
    if ($null -eq $cat) { return $null }
    $best = $null
    foreach ($pp in @($cat.ProductOSDriverPackList.ProductOSDriverPack)) {
        if ($null -eq $pp) { continue }
        $ids = @(([string]$pp.SystemId) -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if (@($ids | Where-Object { [string]::Equals($_, $PlatformId, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0) { continue }
        if ([string]$pp.OSName -notmatch ('(?i)Windows ' + $gen + '\b.*64')) { continue }
        $osId = 0; [void][int]::TryParse([string]$pp.OSId, [ref]$osId)
        if ($null -eq $best -or $osId -gt $best.OsId) { $best = [pscustomobject]@{ OsId = $osId; SoftPaqId = [string]$pp.SoftPaqId; OsName = [string]$pp.OSName } }
    }
    if ($null -eq $best) { return $null }
    $sp = @($cat.SoftPaqList.SoftPaq | Where-Object { $null -ne $_ -and [string]$_.Id -eq $best.SoftPaqId }) | Select-Object -First 1
    if ($null -eq $sp) { return $null }
    $hash = $(if ([string]$sp.SHA256) { [string]$sp.SHA256 } else { [string]$sp.MD5 })
    $url = ConvertTo-AutHttpsUrl -Url ([string]$sp.Url)
    return [pscustomobject]@{ Route = 'HP'; Id = $best.SoftPaqId; Version = [string]$sp.Version; Date = [string]$sp.DateReleased; Url = $url; Hash = $hash; Size = [int64]([string]$sp.Size -replace '[^0-9]', '' -replace '^$', '0'); FileName = (Split-Path -Leaf $url); OsName = $best.OsName }
}

function Select-AutLenovoDriverPack {
    # Pure. The SCCM pack for this machine type and Windows (newest version). $null = not listed.
    param([Parameter(Mandatory = $true)][xml]$Xml, [string]$MachineType, [int]$Build)
    if (-not $MachineType -or $MachineType.Length -lt 4) { return $null }
    $mt = $MachineType.Substring(0, 4)
    $gen = Get-AutWindowsGeneration -Build $Build
    $best = $null
    foreach ($m in @($Xml.ModelList.Model)) {
        if ($null -eq $m) { continue }
        $types = @(@($m.Types.Type) | ForEach-Object { ([string]$_) -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        if (@($types | Where-Object { [string]::Equals($_, $mt, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0) { continue }
        foreach ($s in @($m.SCCM)) {
            if ($null -eq $s -or [string]$s.os -ne ('win' + $gen)) { continue }
            $ver = [string]$s.version
            if ($null -eq $best -or [string]::CompareOrdinal($ver, $best.Version) -gt 0 -or ($ver -eq $best.Version -and [string]::CompareOrdinal([string]$s.date, $best.Date) -gt 0)) {
                $url = ConvertTo-AutHttpsUrl -Url ([string]$s.'#text').Trim()
                $best = [pscustomobject]@{ Route = 'Lenovo'; Id = (Split-Path -Leaf $url); Version = $ver; Date = [string]$s.date; Url = $url; Hash = [string]$s.crc; Size = [int64]0; FileName = (Split-Path -Leaf $url); Model = [string]$m.name }
            }
        }
    }
    return $best
}

function Get-AutInfHardwareIds {
    # Pure. INF text -> the hardware / compatible ids its model lines name
    # ("desc = section, ID1, ID2"), upper case.
    param([AllowEmptyString()][string]$Text)
    $ids = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($m in [regex]::Matches([string]$Text, '(?im)^[^;\r\n]*=[^;\r\n,]*,([^;\r\n]+)')) {
        foreach ($tok in ($m.Groups[1].Value -split ',')) {
            $t = $tok.Trim().Trim('"')
            if ($t -match '^[A-Za-z0-9_]+\\[^\s]+$') { [void]$ids.Add($t.ToUpperInvariant()) }
        }
    }
    return @($ids)   # plain strings - a HashSet wrapped in an array hid them from -contains
}

function Test-AutInfFirmware {
    # Pure. Firmware-class INF (capsule / firmware update)? Those are never installed.
    param([AllowEmptyString()][string]$Text)
    $t = [string]$Text
    return ($t -match '(?im)^\s*Class\s*=\s*"?Firmware"?\s*(;.*)?$' -or $t.ToLowerInvariant().Contains($script:FirmwareClassGuid))
}

function Test-AutInfForPresentHardware {
    # Pure. Does the INF name at least one id of a device in this PC?
    param([AllowEmptyString()][string]$Text, $PresentIds)
    foreach ($id in (Get-AutInfHardwareIds -Text $Text)) { if ($PresentIds.Contains($id)) { return $true } }
    return $false
}

function ConvertTo-AutPnputilOutcome {
    # Pure. pnputil return value -> updated / reboot / none / failed.
    param([int]$ExitCode)
    switch ($ExitCode) {
        0 { return 'updated' }
        3010 { return 'reboot' }
        259 { return 'none' }
        default { return 'failed' }
    }
}

function Test-AutHashMatch {
    # Pure. Expected MD5 (32 hex) or SHA-256 (64 hex) vs the file's.
    param([string]$Expected, [string]$Md5, [string]$Sha256)
    $e = ([string]$Expected).Trim().ToUpperInvariant()
    if ($e.Length -eq 32) { return ($e -eq ([string]$Md5).ToUpperInvariant()) }
    if ($e.Length -eq 64) { return ($e -eq ([string]$Sha256).ToUpperInvariant()) }
    return $false
}

function Test-AutUsableHash {
    # Pure. Only an MD5 or SHA-256 can prove the file; a CRC or nothing doesn't count.
    param([string]$Hash)
    return ([string]$Hash).Trim() -match '^([0-9A-Fa-f]{32}|[0-9A-Fa-f]{64})$'
}

function Get-AutPackExtractArgs {
    # Pure. Extract-only switches for the maker's self-extractor: Dell DUP /s /e=<dir>,
    # HP SoftPaq /s /e /f <dir>, Lenovo (Inno Setup) /VERYSILENT /DIR=<dir> /EXTRACT=YES.
    param([Parameter(Mandatory = $true)][string]$Route, [Parameter(Mandatory = $true)][string]$Dir)
    switch ($Route) {
        'Dell' { return @('/s', ('/e=' + $Dir)) }
        'HP' { return @('/s', '/e', '/f', $Dir) }
        'Lenovo' { return @('/VERYSILENT', ('/DIR=' + $Dir), '/EXTRACT=YES') }
    }
    return @()
}

# Read only
function Get-AutOemPackIdentity {
    # Read only. What the catalogs match on: Dell system SKU, HP baseboard product,
    # Lenovo model (machine type).
    $ErrorActionPreference = 'Stop'
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem
    $bb = $null; try { $bb = Get-CimInstance -ClassName Win32_BaseBoard | Select-Object -First 1 } catch { $bb = $null }
    $sku = $null; if (@($cs.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'SystemSKUNumber') { $sku = [string]$cs.SystemSKUNumber }
    return [pscustomobject]@{ Manufacturer = ([string]$cs.Manufacturer).Trim(); Model = ([string]$cs.Model).Trim(); SystemSku = $(if ($sku) { $sku.Trim() } else { $null }); BaseBoard = $(if ($null -ne $bb) { ([string]$bb.Product).Trim() } else { $null }) }
}

function Get-AutPresentHardwareIds {
    # Read only. Upper-case set of every present device's hardware + compatible ids.
    $set = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($d in @(Get-CimInstance -ClassName Win32_PnPEntity -ErrorAction Stop)) {
        foreach ($p in 'HardwareID', 'CompatibleID') {
            if (@($d.PSObject.Properties | ForEach-Object { $_.Name }) -contains $p) { foreach ($h in @($d.$p)) { if ($h) { [void]$set.Add(([string]$h).ToUpperInvariant()) } } }
        }
    }
    return , $set
}

function Test-AutVendorSignature {
    # Read only. Signature valid AND signed by this route's maker.
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][string]$Route)
    $s = Get-AuthenticodeSignature -LiteralPath $Path
    $subj = $(if ($null -ne $s.SignerCertificate) { [string]$s.SignerCertificate.Subject } else { '' })
    $ok = ([string]$s.Status -eq 'Valid' -and $subj -match $script:PackSigners[$Route])
    return [pscustomobject]@{ Ok = $ok; Status = [string]$s.Status; Signer = $subj }
}

function Save-AutPackFile {
    # One download with Windows' curl.exe (HTTPS, the maker's hosts only).
    param([Parameter(Mandatory = $true)][string]$Url, [Parameter(Mandatory = $true)][string]$Route, [Parameter(Mandatory = $true)][string]$Dest, [string]$ArtifactDir, [int]$TimeoutSec = 3600)
    if (-not (Test-AutPackUrlAllowed -Url $Url -Route $Route)) { return [pscustomobject]@{ Ok = $false; Path = $null; Error = ('refused: not an HTTPS URL on ' + $Route + '''s own servers: ' + $Url) } }
    $curl = Join-Path $env:SystemRoot 'System32\curl.exe'
    if (-not (Test-Path -LiteralPath $curl)) { return [pscustomobject]@{ Ok = $false; Path = $null; Error = 'curl.exe not found in System32' } }
    $d = Split-Path -Parent $Dest; if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    # --proto =https: never follow a redirect down to plain HTTP.
    $r = Invoke-AutTool -FilePath $curl -ArgumentList @('--fail', '--silent', '--show-error', '--location', '--proto', '=https', '--retry', '2', '--connect-timeout', '30', '--output', $Dest, $Url) -Name ('download-' + $Route.ToLowerInvariant() + '-' + (Split-Path -Leaf $Dest)) -TimeoutSec $TimeoutSec -ArtifactDir $ArtifactDir
    if ($r.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $Dest)) { return [pscustomobject]@{ Ok = $false; Path = $null; Error = ('curl exit ' + $r.ExitCode + $(if ($r.TimedOut) { ' (timed out)' } else { '' }) + ': ' + ([string]$r.StdErr).Trim()) } }
    return [pscustomobject]@{ Ok = $true; Path = $Dest; Error = $null }
}

function Get-AutPackCatalog {
    # Downloads and reads the catalog. Cab catalogs (Dell, HP) must carry the maker's
    # valid signature.
    param([Parameter(Mandatory = $true)][string]$Route, [Parameter(Mandatory = $true)][string]$WorkDir, [string]$ArtifactDir)
    $errs = New-Object System.Collections.ArrayList
    foreach ($u in @($script:PackCatalogs[$Route])) {
        $leaf = Split-Path -Leaf $u
        $dest = Join-Path $WorkDir $leaf
        $dl = Save-AutPackFile -Url $u -Route $Route -Dest $dest -ArtifactDir $ArtifactDir -TimeoutSec 600
        if (-not $dl.Ok) { [void]$errs.Add($u + ': ' + $dl.Error); continue }
        $xmlPath = $dest
        if ($leaf -match '\.cab$') {
            $sig = Test-AutVendorSignature -Path $dest -Route $Route
            if (-not $sig.Ok) { [void]$errs.Add($u + ': catalog signature ' + $sig.Status + ' (' + $sig.Signer + ')'); continue }
            $xmlPath = Join-Path $WorkDir ($leaf -replace '\.cab$', '.xml')
            $ex = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\expand.exe') -ArgumentList @($dest, $xmlPath) -Name ('expand-catalog-' + $Route.ToLowerInvariant()) -TimeoutSec 300 -ArtifactDir $ArtifactDir
            if ($ex.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $xmlPath)) { [void]$errs.Add($u + ': expand exit ' + $ex.ExitCode); continue }
        }
        try {
            $xml = New-Object System.Xml.XmlDocument
            $xml.XmlResolver = $null   # no external entities
            $xml.Load($xmlPath)
            return [pscustomobject]@{ Ok = $true; Xml = $xml; Url = $u; Error = $null }
        } catch { [void]$errs.Add($u + ': XML not readable: ' + $_.Exception.Message) }
    }
    return [pscustomobject]@{ Ok = $false; Xml = $null; Url = $null; Error = (@($errs) -join ' | ') }
}

# Write
function Install-AutPackInfs {
    # pnputil /add-driver <inf> /install, one INF at a time - present hardware only,
    # never Firmware-class.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Dir, [Parameter(Mandatory = $true)]$PresentIds, [string]$ArtifactDir)
    Assert-AutWriteAllowed -Context $Context -What 'maker driver pack install (pnputil)'
    $pnp = Join-Path $env:SystemRoot 'System32\pnputil.exe'
    $rows = New-Object System.Collections.ArrayList
    $n = [ordered]@{ Considered = 0; Skipped = 0; Firmware = 0; Updated = 0; Reboot = 0; None = 0; Failed = 0 }
    foreach ($inf in @(Get-ChildItem -LiteralPath $Dir -Recurse -File -Filter '*.inf')) {
        $n.Considered++
        $text = ''
        try { $text = [IO.File]::ReadAllText($inf.FullName) } catch { $text = '' }
        if (Test-AutInfFirmware -Text $text) { $n.Firmware++; continue }
        if (-not (Test-AutInfForPresentHardware -Text $text -PresentIds $PresentIds)) { $n.Skipped++; continue }
        $r = Invoke-AutTool -FilePath $pnp -ArgumentList @('/add-driver', $inf.FullName, '/install') -Name ('pnputil-pack-' + $inf.BaseName) -TimeoutSec 600 -ArtifactDir $ArtifactDir
        $o = $(if ($r.TimedOut) { 'failed' } else { ConvertTo-AutPnputilOutcome -ExitCode $r.ExitCode })
        switch ($o) { 'updated' { $n.Updated++ } 'reboot' { $n.Reboot++ } 'none' { $n.None++ } default { $n.Failed++ } }
        [void]$rows.Add([pscustomobject]@{ Inf = $inf.FullName.Substring($Dir.Length).TrimStart('\'); Exit = $r.ExitCode; Outcome = $o })
    }
    return [pscustomobject]@{ Considered = $n.Considered; Skipped = $n.Skipped; Firmware = $n.Firmware; Updated = $n.Updated; Reboot = $n.Reboot; None = $n.None; Failed = $n.Failed; Rows = $rows.ToArray() }
}

function Invoke-AutOemPackUpdate {
    # The whole maker-pack path for one route.
    # Status: applied / not_listed / no_catalog / refused / failed / skipped.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Route, [Parameter(Mandatory = $true)]$Identity, [int]$Build, [string]$ArtifactDir)
    Assert-AutWriteAllowed -Context $Context -What ('maker driver pack (' + $Route + ')')
    $work = Join-Path $Context.RunFolder ('artifacts\oem_pack_' + $Route.ToLowerInvariant())
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    $res = { param($s, $d, $p, $i, $rb) [pscustomobject]@{ Route = $Route; Status = $s; Detail = $d; Pack = $p; Install = $i; Reboot = [bool]$rb } }
    $cat = Get-AutPackCatalog -Route $Route -WorkDir $work -ArtifactDir $ArtifactDir
    if (-not $cat.Ok) { return (& $res 'no_catalog' ('catalog not available: ' + $cat.Error) $null $null $false) }
    $pack = $null
    switch ($Route) {
        'Dell' { $pack = Select-AutDellDriverPack -Xml $cat.Xml -ModelName $Identity.Model -SystemId $Identity.SystemSku -Build $Build }
        'HP' { $pack = Select-AutHpDriverPack -Xml $cat.Xml -PlatformId $Identity.BaseBoard -Build $Build }
        'Lenovo' { $pack = Select-AutLenovoDriverPack -Xml $cat.Xml -MachineType $Identity.Model -Build $Build }
    }
    if ($null -eq $pack) { return (& $res 'not_listed' ('this model is not in ' + $Route + '''s driver-pack catalog (' + $Identity.Model + $(if ($Identity.SystemSku) { ', id ' + $Identity.SystemSku } else { '' }) + $(if ($Route -eq 'HP' -and $Identity.BaseBoard) { ', platform ' + $Identity.BaseBoard } else { '' }) + '): Windows Update drivers only') $null $null $false) }
    if (-not (Test-AutPackUrlAllowed -Url $pack.Url -Route $Route)) { return (& $res 'refused' ('pack URL is not HTTPS on the maker''s own server: ' + $pack.Url) $pack $null $false) }
    $c = Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':'))
    $needGb = [math]::Ceiling(([double]$pack.Size * 3 + 5GB) / 1GB)
    if ($c.Free -lt ($needGb * 1GB)) { return (& $res 'skipped' ('not enough free space on ' + $env:SystemDrive + ' for the pack (needs ' + $needGb + ' GB)') $pack $null $false) }
    $file = Join-Path $work $pack.FileName
    $dl = Save-AutPackFile -Url $pack.Url -Route $Route -Dest $file -ArtifactDir $ArtifactDir -TimeoutSec 7200
    if (-not $dl.Ok) { return (& $res 'failed' ('download failed: ' + $dl.Error) $pack $null $false) }
    $hashNote = 'no usable hash in the catalog: maker signature only'
    if (Test-AutUsableHash -Hash $pack.Hash) {
        $md5 = (Get-FileHash -LiteralPath $file -Algorithm MD5).Hash; $sha = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
        if (-not (Test-AutHashMatch -Expected $pack.Hash -Md5 $md5 -Sha256 $sha)) { Remove-Item -LiteralPath $file -Force; return (& $res 'refused' ('hash does not match the catalog (' + $pack.Hash + '): pack deleted, not used') $pack $null $false) }
        $hashNote = 'catalog hash matches'
    }
    $sig = Test-AutVendorSignature -Path $file -Route $Route
    if (-not $sig.Ok) { Remove-Item -LiteralPath $file -Force; return (& $res 'refused' ('signature ' + $sig.Status + ' / signer "' + $sig.Signer + '" is not ' + $Route + ': pack deleted, not used') $pack $null $false) }
    $dir = Join-Path $work 'extracted'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    if ($pack.FileName -match '(?i)\.cab$') {
        $ex = Invoke-AutTool -FilePath (Join-Path $env:SystemRoot 'System32\expand.exe') -ArgumentList @($file, '-F:*', $dir) -Name ('expand-pack-' + $Route.ToLowerInvariant()) -TimeoutSec 1800 -ArtifactDir $ArtifactDir
    } else {
        $ex = Invoke-AutTool -FilePath $file -ArgumentList @(Get-AutPackExtractArgs -Route $Route -Dir $dir) -Name ('extract-pack-' + $Route.ToLowerInvariant()) -TimeoutSec 1800 -ArtifactDir $ArtifactDir
    }
    if (@(Get-ChildItem -LiteralPath $dir -Recurse -File -Filter '*.inf' -ErrorAction SilentlyContinue).Count -eq 0) { return (& $res 'failed' ('unpacking gave no driver files (exit ' + $ex.ExitCode + ')') $pack $null $false) }   # presence test: none = failed
    $present = Get-AutPresentHardwareIds
    $ins = Install-AutPackInfs -Context $Context -Dir $dir -PresentIds $present -ArtifactDir $ArtifactDir
    # The pack and unpacked files aren't kept (GBs); the run log has every pnputil result.
    try { Remove-Item -LiteralPath $file -Force; Remove-Item -LiteralPath $dir -Recurse -Force } catch { }
    $detail = ('pack ' + $pack.Id + ' ' + $pack.Version + ' (' + $pack.Date + '; ' + $hashNote + ', signed by ' + $Route + '): ' + $ins.Considered + ' INF(s), ' + $ins.Skipped + ' for hardware not in this PC, ' + $ins.Firmware + ' firmware (never installed), ' + ($ins.Updated + $ins.Reboot) + ' installed/updated' + $(if ($ins.Reboot -gt 0) { ' (' + $ins.Reboot + ' need a restart)' } else { '' }) + ', ' + $ins.None + ' already current, ' + $ins.Failed + ' failed')
    return (& $res $(if ($ins.Failed -gt 0 -and ($ins.Updated + $ins.Reboot) -eq 0) { 'failed' } else { 'applied' }) $detail $pack $ins ($ins.Reboot -gt 0))
}

Export-ModuleMember -Function Get-AutOemPackRoute, Test-AutPackUrlAllowed, ConvertTo-AutHttpsUrl, Get-AutWindowsGeneration, Select-AutDellDriverPack, Select-AutHpDriverPack, Select-AutLenovoDriverPack, Get-AutInfHardwareIds, Test-AutInfFirmware, Test-AutInfForPresentHardware, ConvertTo-AutPnputilOutcome, Test-AutHashMatch, Test-AutUsableHash, Get-AutPackExtractArgs, Get-AutOemPackIdentity, Get-AutPresentHardwareIds, Test-AutVendorSignature, Save-AutPackFile, Get-AutPackCatalog, Install-AutPackInfs, Invoke-AutOemPackUpdate
