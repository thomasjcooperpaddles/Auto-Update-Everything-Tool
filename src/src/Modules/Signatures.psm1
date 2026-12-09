# Signatures.psm1 - report-only signature audit. In 5.1 Get-AuthenticodeSignature
# DOES check catalog signatures (and gives SignatureType / IsOSBinary), so it's the main
# check. sigcheck, if it's on the stick, only double-checks the failures - never with
# -v (that uploads to VirusTotal). Nothing is quarantined or deleted.

Set-StrictMode -Version 2.0

function Test-AutPathSyntax {
    # Pure. False for text that can never be a path (quotes, <>|, control chars, * or ?).
    # Test-Path THROWS on those in 5.1 - one task's arguments killed a whole audit once.
    param([AllowEmptyString()][string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $false }
    if ($Path.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0) { return $false }
    if ($Path.IndexOfAny([char[]]@('*', '?')) -ge 0) { return $false }
    return $true
}

function Test-AutLeafPath {
    # Never throws: a path that can't be tested counts as absent.
    param([AllowEmptyString()][string]$Path)
    if (-not (Test-AutPathSyntax -Path $Path)) { return $false }
    try { return [bool](Test-Path -LiteralPath $Path -PathType Leaf -ErrorAction Stop) } catch { return $false }
}

function ConvertFrom-AutCommandLinePath {
    # The program path out of a service ImagePath / Run value / task action. Handles
    # quotes, \SystemRoot\, \??\, system32\ driver paths, env vars, and unquoted paths
    # with spaces (shortest existing prefix ending in .exe / .sys / .dll etc).
    param([AllowEmptyString()][string]$CommandLine, [scriptblock]$Exists = { param($p) Test-AutLeafPath -Path $p })
    $c = [string]$CommandLine
    if ([string]::IsNullOrWhiteSpace($c)) { return $null }
    $c = [Environment]::ExpandEnvironmentVariables($c.Trim())
    if ($c.StartsWith('"')) {
        $end = $c.IndexOf('"', 1)
        if ($end -gt 1) { $c = $c.Substring(1, $end - 1) } else { $c = $c.Trim('"') }
        return (ConvertTo-AutFullSystemPath -Path $c)
    }
    $c = ConvertTo-AutFullSystemPath -Path $c
    $m = [regex]::Matches($c, '\.(exe|sys|dll|com|scr|bat|cmd|ps1|vbs|js|lnk|url)\b', [Text.RegularExpressions.RegexOptions]::IgnoreCase)
    foreach ($x in $m) {
        $cand = $c.Substring(0, $x.Index + $x.Length)
        if ((Test-AutPathSyntax -Path $cand) -and (& $Exists $cand)) { return $cand }
    }
    # A quote INSIDE the path (Dell AWCC task: C:\Program Files (x86)\"InstallShield
    # Installation Information\...\IMSilentUpdate.exe"). Windows drops those quotes when
    # it starts the program, so the de-quoted path is the real one.
    if ($c.Contains('"')) {
        $u = $c.Replace('"', '')
        foreach ($x in [regex]::Matches($u, '\.(exe|sys|dll|com|scr|bat|cmd|ps1|vbs|js|lnk|url)\b', [Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
            $cand = $u.Substring(0, $x.Index + $x.Length)
            if ((Test-AutPathSyntax -Path $cand) -and (& $Exists $cand)) { return $cand }
        }
    }
    # Odd extension (GameMon.des) or spaces in the path: grow the space-separated prefix
    # until one exists ('...\Start Menu\...\Tailscale.lnk' used to get cut at "Start").
    $parts = $c -split '(\s+)'
    $acc = ''
    foreach ($p in $parts) {
        $acc = $acc + $p; $t = $acc.Trim()
        if (-not (Test-AutPathSyntax -Path $t)) { break }   # ran into a quoted / piped argument
        if ($t.Length -gt 3 -and (& $Exists $t)) { return $t }
    }
    if ($m.Count -gt 0) {
        $first = $c.Substring(0, $m[0].Index + $m[0].Length)
        if ($first.Contains('"') -and $first.IndexOf('"') -gt 0) { $first = $first.Replace('"', '') }   # same embedded-quote rule
        return $first
    }
    return ($c -split '\s+')[0]
}

function ConvertTo-AutFullSystemPath {
    param([string]$Path)
    $p = $Path
    if ($p.StartsWith('\??\')) { $p = $p.Substring(4) }
    if ($p -match '^\\SystemRoot\\') { $p = $env:SystemRoot + $p.Substring(11) }
    elseif ($p -match '^(?i)system32\\') { $p = Join-Path $env:SystemRoot $p }
    return $p
}

function Test-AutAppExecAlias {
    # A Store "app execution alias": a 0-byte reparse point under WindowsApps.
    # Get-AuthenticodeSignature fails on those (56 errors on the G16) - the signature
    # belongs to the app package, not the alias.
    param([Parameter(Mandatory = $true)]$Item)
    return ($Item.FullName -match '(?i)\\WindowsApps\\' -and (($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) -and $Item.Length -eq 0)
}

function Resolve-AutShortcutTarget {
    # Read only. A .lnk's target (the shortcut isn't saved). $null with no file target.
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        $sh = New-Object -ComObject WScript.Shell
        try { $t = [string]$sh.CreateShortcut($Path).TargetPath } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }
        if ([string]::IsNullOrWhiteSpace($t)) { return $null }
        return [Environment]::ExpandEnvironmentVariables($t)
    } catch { return $null }
}

function Get-AutExtraPathKind {
    # Sorts an autostart target before the signature check:
    # File / Folder / Shortcut / Alias / Missing / Invalid.
    param([AllowEmptyString()][string]$Path, [scriptblock]$GetItem = { param($p) Get-Item -LiteralPath $p -Force -ErrorAction Stop })
    if (-not (Test-AutPathSyntax -Path $Path)) { return 'Invalid' }
    try { $it = & $GetItem $Path } catch { return 'Missing' }
    if ($null -eq $it) { return 'Missing' }
    if ($it.PSIsContainer) { return 'Folder' }
    if (Test-AutAppExecAlias -Item $it) { return 'Alias' }
    if ([string]$it.Extension -ieq '.lnk') { return 'Shortcut' }
    return 'File'
}

function Get-AutSignatureScope {
    # What gets checked: drivers, service binaries, autostart targets, plus .exe files in
    # user-writable places. A missing autostart / service target stays in - "Missing" is
    # a real finding (a dangling autostart entry).
    param([int]$MaxUserWritable = 5000, [string[]]$ExtraPaths = @())
    $ErrorActionPreference = 'Stop'
    $seen = @{}
    $out = New-Object System.Collections.ArrayList
    $skip = New-Object System.Collections.ArrayList
    $add = { param($p, $o) if (-not [string]::IsNullOrWhiteSpace($p) -and -not $seen.ContainsKey($p.ToLowerInvariant())) { $seen[$p.ToLowerInvariant()] = $true; [void]$out.Add([pscustomobject]@{ Path = $p; Origin = $o }) } }
    $no = { param($p, $o, $why) if (-not $seen.ContainsKey(('skip:' + $p).ToLowerInvariant())) { $seen[('skip:' + $p).ToLowerInvariant()] = $true; [void]$skip.Add([pscustomobject]@{ Path = $p; Origin = $o; Reason = $why }) } }
    foreach ($d in @(Get-CimInstance -ClassName Win32_SystemDriver)) { try { & $add (ConvertFrom-AutCommandLinePath -CommandLine ([string]$d.PathName)) 'driver' } catch { & $no ([string]$d.PathName) 'driver' ('path not parsed: ' + $_.Exception.Message) } }
    foreach ($s in @(Get-CimInstance -ClassName Win32_Service)) { try { & $add (ConvertFrom-AutCommandLinePath -CommandLine ([string]$s.PathName)) 'service' } catch { & $no ([string]$s.PathName) 'service' ('path not parsed: ' + $_.Exception.Message) } }
    foreach ($x in $ExtraPaths) {
        switch (Get-AutExtraPathKind -Path $x) {
            'File'     { & $add $x 'autostart' }
            'Missing'  { & $add $x 'autostart' }
            'Folder'   { & $no $x 'autostart' 'folder, not a file (browser extension)' }
            'Alias'    { & $no $x 'autostart' 'app execution alias: signed as part of its Store package' }
            'Invalid'  { & $no $x 'autostart' 'not a valid path' }
            'Shortcut' {
                $t = Resolve-AutShortcutTarget -Path $x
                if ($null -eq $t) { & $no $x 'autostart' 'shortcut without a file target' }
                else { & $add $t 'autostart (shortcut target)' }
            }
        }
    }
    $roots = @($env:TEMP, $env:APPDATA, $env:LOCALAPPDATA, $env:ProgramData, (Join-Path $env:SystemDrive 'Users\Public')) | Where-Object { $_ -and (Test-Path -LiteralPath $_) }
    $count = 0; $skipped = 0; $unreadable = 0
    foreach ($r in $roots) {
        $gciErr = $null
        # Access-denied folders don't stop the scan; they're counted, not hidden.
        # .exe only (.dll / .ps1 went in by mistake once: 486 unsigned DLLs of pure noise).
        $files = @(Get-ChildItem -LiteralPath $r -Recurse -File -Force -Filter '*.exe' -ErrorAction SilentlyContinue -ErrorVariable gciErr)   # presence test (errors are counted via -ErrorVariable)
        $unreadable += @($gciErr).Count
        $aliases = 0
        foreach ($f in $files) {
            if (Test-AutAppExecAlias -Item $f) { $aliases++; continue }
            if ($count -ge $MaxUserWritable) { $skipped++; continue }
            $count++
            & $add $f.FullName 'user-writable'
        }
        if ($aliases -gt 0) { & $no $r 'user-writable' ('' + $aliases + ' app execution alias(es) skipped: signed as part of their Store packages') }
    }
    return [pscustomobject]@{ Files = $out.ToArray(); NotChecked = $skip.ToArray(); UserWritableSkipped = $skipped; UnreadableFolders = $unreadable }
}

function Test-AutFileSignature {
    # Also keeps Windows' own reason (StatusMessage), Issuer and NotAfter, so the report
    # says WHY a file isn't valid. No 'MZ' header = not a program (an installer icon
    # saved as .exe gave UnknownError on the G16): NotExecutable, not suspicious.
    param([Parameter(Mandatory = $true)][string]$Path)
    $base = [ordered]@{ Path = $Path; Exists = $false; Status = $null; StatusMessage = $null; SignatureType = $null; IsOSBinary = $null; Signer = $null; Issuer = $null; NotAfter = $null; Suspicious = $true }
    if (-not (Test-AutLeafPath -Path $Path)) { $base.Status = 'Missing'; $base.StatusMessage = 'file not found'; return [pscustomobject]$base }
    $base.Exists = $true
    $hdr = Get-AutFileHeader -Path $Path
    if ($null -ne $hdr -and -not $hdr.IsPe) {
        $base.Status = 'NotExecutable'; $base.StatusMessage = ('no MZ header (first bytes ' + $hdr.FirstBytes + '): not a program, signature not applicable'); $base.Suspicious = $false
        return [pscustomobject]$base
    }
    try {
        $s = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
        $names = @(Get-AutPropertyNames $s)
        if ($names -contains 'SignatureType') { $base.SignatureType = [string]$s.SignatureType }
        if ($names -contains 'IsOSBinary') { $base.IsOSBinary = [bool]$s.IsOSBinary }
        if ($names -contains 'StatusMessage') { $base.StatusMessage = ([string]$s.StatusMessage).Trim() }
        if ($null -ne $s.SignerCertificate) { $base.Signer = [string]$s.SignerCertificate.Subject; $base.Issuer = [string]$s.SignerCertificate.Issuer; $base.NotAfter = $s.SignerCertificate.NotAfter.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
        $base.Status = [string]$s.Status
        $base.Suspicious = ([string]$s.Status -ne 'Valid')
    } catch {
        $base.Status = 'Error'
        $base.StatusMessage = ($_.Exception.GetType().Name + ': ' + ([string]$_.Exception.Message).Trim())
    }
    return [pscustomobject]$base
}

function ConvertTo-AutSignatureReason {
    # Pure. Groups results by cause: the file path in Windows' message becomes <file>
    # and only the first sentence is kept (otherwise every file was its own group).
    param([AllowEmptyString()][string]$Message, [AllowEmptyString()][string]$Path)
    $m = [string]$Message
    if ([string]::IsNullOrWhiteSpace($m)) { return '(no reason given)' }
    if (-not [string]::IsNullOrEmpty($Path)) { $m = $m.Replace($Path, '<file>') }
    $i = $m.IndexOf('. ')
    if ($i -gt 0) { $m = $m.Substring(0, $i + 1) }
    return $m.Trim()
}

function Get-AutFileHeader {
    # Read only. First two bytes of a file; $null if it can't be read (locked etc),
    # and then the signature check decides.
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        $fs = [IO.File]::Open($Path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
        try {
            $b = New-Object byte[] 2
            $n = $fs.Read($b, 0, 2)
            $fb = (@($b[0..([Math]::Max(0, $n - 1))]) | ForEach-Object { '{0:X2}' -f $_ }) -join ' '
            return [pscustomobject]@{ IsPe = ($n -eq 2 -and $b[0] -eq 0x4D -and $b[1] -eq 0x5A); FirstBytes = $fb; Length = $fs.Length }
        } finally { $fs.Dispose() }
    } catch { return $null }
}

function Invoke-AutSigcheck {
    # Double-checks one file with sigcheck if it's on the stick. Never -v.
    param([Parameter(Mandatory = $true)][string]$ToolRoot, [Parameter(Mandatory = $true)][string]$Path, [string]$ArtifactDir)
    $exe = Join-Path $ToolRoot 'tools\sigcheck\sigcheck64.exe'
    if (-not (Test-Path -LiteralPath $exe)) { return [pscustomobject]@{ Ran = $false; Verified = $null; Raw = $null; Reason = 'sigcheck not on the stick (needs operator-approved download)' } }
    $r = Invoke-AutTool -FilePath $exe -ArgumentList @('-accepteula', '-nobanner', '-ct', '-i', '-h', '-e', $Path) -Name 'sigcheck' -TimeoutSec 120 -ArtifactDir $ArtifactDir -Encoding Unicode
    return [pscustomobject]@{ Ran = $true; Verified = (ConvertFrom-AutSigcheckCsv -Text $r.StdOut); Raw = $r.StdOutFile; Reason = $null }
}

function ConvertFrom-AutSigcheckCsv {
    # Pure. sigcheck -ct output -> the first row's Verified column. sigcheck can quote
    # its fields ("Verified"), so quotes get stripped - the old exact match on the
    # header would have quietly found nothing.
    param([AllowEmptyString()][string]$Text)
    $lines = @(([string]$Text -split "`r?`n") | Where-Object { $_ })
    if ($lines.Count -lt 2) { return $null }
    $hdr = @($lines[0] -split "`t" | ForEach-Object { $_.Trim().Trim('"') })
    $row = @($lines[1] -split "`t" | ForEach-Object { $_.Trim().Trim('"') })
    $i = [array]::IndexOf($hdr, 'Verified')
    if ($i -ge 0 -and $i -lt $row.Count) { return $row[$i] }
    return $null
}

Export-ModuleMember -Function ConvertTo-AutSignatureReason, Get-AutFileHeader, Test-AutPathSyntax, Test-AutLeafPath, Test-AutAppExecAlias, Resolve-AutShortcutTarget, Get-AutExtraPathKind, ConvertFrom-AutCommandLinePath, ConvertTo-AutFullSystemPath, Get-AutSignatureScope, Test-AutFileSignature, Invoke-AutSigcheck, ConvertFrom-AutSigcheckCsv
