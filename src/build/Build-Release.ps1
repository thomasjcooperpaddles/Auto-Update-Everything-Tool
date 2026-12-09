# Build-Release.ps1 - copies the tool to an empty target folder (a stick) without the
# dev folders and writes RELEASE.json (every file + SHA-256, for your own records - the
# tool doesn't check itself against it). logs\ and state\ go over empty. Never formats
# anything. robocopy exits 0-7 are all success. Exit: 0 ok, 1 failure.

param(
    [Parameter(Mandatory = $true)][string]$Target,
    [Parameter(Mandatory = $true)][string]$Version,
    [string]$Source
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
# Default set here, not in param(): $PSScriptRoot was empty in a param() default under 5.1.
if ([string]::IsNullOrEmpty($Source)) { $Source = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }
Import-Module -Name (Join-Path $Source 'src\Core\Exec.psm1') -Force -DisableNameChecking

$src = (Resolve-Path -LiteralPath $Source).Path.TrimEnd('\')
$tgt = [IO.Path]::GetFullPath($Target).TrimEnd('\')
if ($tgt.StartsWith($src + '\', [StringComparison]::OrdinalIgnoreCase) -or $tgt -ieq $src) {
    Write-Host ('Refused: target ' + $tgt + ' is inside the source tree.')
    exit 1
}
if ((Test-Path -LiteralPath $tgt) -and @(Get-ChildItem -LiteralPath $tgt -Force).Count -gt 0) {
    Write-Host ('Refused: target ' + $tgt + ' is not empty. Use an empty folder.')
    exit 1
}

$robo = Join-Path $env:SystemRoot 'System32\robocopy.exe'
$xd = @('dev', 'tests', 'build', 'docs', 'logs', 'state') | ForEach-Object { Join-Path $src $_ }
$args1 = @($src, $tgt, '/E', '/R:1', '/W:1', '/NP', '/XD') + $xd
$r = Invoke-AutTool -FilePath $robo -ArgumentList $args1 -Name 'robocopy' -TimeoutSec 600
if ($r.ExitCode -lt 0 -or $r.ExitCode -gt 7) {
    Write-Host ('robocopy failed with exit ' + $r.ExitCode)
    Write-Host $r.StdOut
    Write-Host $r.StdErr
    exit 1
}
foreach ($d in 'logs', 'state\machines') {
    $p = Join-Path $tgt $d
    if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path $p | Out-Null }
}

$files = New-Object System.Collections.ArrayList
foreach ($f in @(Get-ChildItem -LiteralPath $tgt -Recurse -File | Sort-Object FullName)) {
    $rel = $f.FullName.Substring($tgt.Length + 1)
    $h = Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256
    [void]$files.Add([ordered]@{ path = $rel; size = $f.Length; sha256 = $h.Hash.ToLowerInvariant() })
}
$manifest = [ordered]@{
    tool = 'AutoUpdate Tool'; version = $Version
    built = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    built_on = $env:COMPUTERNAME; source = $src
    file_count = $files.Count; files = @($files.ToArray())
}
$mpath = Join-Path $tgt 'RELEASE.json'
[IO.File]::WriteAllText($mpath, (ConvertTo-Json -InputObject $manifest -Depth 10), (New-Object System.Text.UTF8Encoding($false)))
$check = [IO.File]::ReadAllText($mpath) | ConvertFrom-Json
if ($null -eq $check -or $check.file_count -ne $files.Count) {
    Write-Host 'RELEASE.json did not parse back correctly.'
    exit 1
}
Write-Host ('Release ' + $Version + ' written to ' + $tgt + ' (' + $files.Count + ' files; robocopy exit ' + $r.ExitCode + ')')
exit 0
