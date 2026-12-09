# Winbindex.psm1 - checks a suspicious Windows system file's SHA-256 against Winbindex
# (winbindex.m417z.com, gzip JSON per file name, keyed by lowercase SHA-256).
# Ignore fileInfo.signingStatus - catalog-signed files show as "Unsigned" there.
# One fetch per file name, cached on the stick. The index isn't complete, so a miss
# just goes to the decision queue; nothing ever gets deleted.

Set-StrictMode -Version 2.0

function ConvertFrom-AutGzipBytes {
    param([Parameter(Mandatory = $true)][byte[]]$Bytes)
    $in = New-Object System.IO.MemoryStream(, $Bytes)
    $gz = New-Object System.IO.Compression.GZipStream($in, [IO.Compression.CompressionMode]::Decompress)
    $out = New-Object System.IO.MemoryStream
    try { $gz.CopyTo($out); return [Text.Encoding]::UTF8.GetString($out.ToArray()) } finally { $gz.Dispose(); $in.Dispose(); $out.Dispose() }
}

function Find-AutWinbindexHash {
    # Pure. Json = the unzipped Winbindex text for one file name.
    param([Parameter(Mandatory = $true)][string]$Json, [Parameter(Mandatory = $true)][string]$Sha256)
    $doc = $Json | ConvertFrom-Json
    $key = $Sha256.ToLowerInvariant()
    $hit = $null
    if ($null -ne $doc -and @(Get-AutPropertyNames $doc) -contains $key) { $hit = $doc.$key }
    $versions = @()
    if ($null -ne $hit -and @(Get-AutPropertyNames $hit) -contains 'windowsVersions') {
        $versions = @(Get-AutPropertyNames $hit.windowsVersions)
    }
    return [pscustomobject]@{ Indexed = $true; Match = ($null -ne $hit); Versions = $versions }
}

function Get-AutWinbindexData {
    # Cached fetch.
    param([Parameter(Mandatory = $true)][string]$FileName, [Parameter(Mandatory = $true)][string]$CacheDir, [switch]$Offline, [int]$TimeoutSec = 30)
    $ErrorActionPreference = 'Stop'
    $safe = ($FileName.ToLowerInvariant() -replace '[^a-z0-9_.-]', '_')
    $cache = Join-Path $CacheDir ($safe + '.json.gz')
    if (Test-Path -LiteralPath $cache) {
        return [pscustomobject]@{ Ok = $true; Json = (ConvertFrom-AutGzipBytes -Bytes ([IO.File]::ReadAllBytes($cache))); FromCache = $true; Error = $null; NotIndexed = $false }
    }
    if ($Offline) { return [pscustomobject]@{ Ok = $false; Json = $null; FromCache = $false; Error = 'offline'; NotIndexed = $false } }
    $url = 'https://winbindex.m417z.com/data/by_filename_compressed/' + [Uri]::EscapeDataString($FileName.ToLowerInvariant()) + '.json.gz'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $old = $ProgressPreference
    $ProgressPreference = 'SilentlyContinue'   # progress bar only
    try {
        $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec $TimeoutSec
        $bytes = $resp.RawContentStream.ToArray()
        if (-not (Test-Path -LiteralPath $CacheDir)) { New-Item -ItemType Directory -Path $CacheDir | Out-Null }
        [IO.File]::WriteAllBytes($cache, $bytes)
        return [pscustomobject]@{ Ok = $true; Json = (ConvertFrom-AutGzipBytes -Bytes $bytes); FromCache = $false; Error = $null; NotIndexed = $false }
    } catch {
        $code = $null
        if ($null -ne $_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
        return [pscustomobject]@{ Ok = $false; Json = $null; FromCache = $false; Error = $_.Exception.Message; NotIndexed = ($code -eq 404) }
    } finally { $ProgressPreference = $old }
}

function Test-AutWinbindexFile {
    # Result: match / no match / not indexed / unavailable.
    param([Parameter(Mandatory = $true)][string]$Path, [Parameter(Mandatory = $true)][string]$CacheDir, [switch]$Offline)
    $ErrorActionPreference = 'Stop'
    $h = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    $d = Get-AutWinbindexData -FileName ([IO.Path]::GetFileName($Path)) -CacheDir $CacheDir -Offline:$Offline
    if (-not $d.Ok) {
        if ($d.NotIndexed) { return [pscustomobject]@{ Path = $Path; Sha256 = $h; Result = 'not indexed'; Detail = 'Winbindex has no entry for this file name' } }
        return [pscustomobject]@{ Path = $Path; Sha256 = $h; Result = 'unavailable'; Detail = $d.Error }
    }
    $f = Find-AutWinbindexHash -Json $d.Json -Sha256 $h
    if ($f.Match) { return [pscustomobject]@{ Path = $Path; Sha256 = $h; Result = 'match'; Detail = ('known Microsoft build(s): ' + (@($f.Versions) -join ', ')) } }
    return [pscustomobject]@{ Path = $Path; Sha256 = $h; Result = 'no match'; Detail = 'hash not in Winbindex (incomplete index, or a modified file)' }
}

Export-ModuleMember -Function ConvertFrom-AutGzipBytes, Find-AutWinbindexHash, Get-AutWinbindexData, Test-AutWinbindexFile
