# Run-Tests.ps1 - runs every tests\*.Tests.ps1 (unelevated, no live writes
# outside a temp folder). Exit code = number of failed tests (0 = all pass).
# [OP 2026-11-26] Full detail per run: tests\results\tests_<time>.json holds
# every test (file, duration, pass/fail, exception chain, failing line,
# script stack) plus machine, PowerShell and elevation facts. A test FILE
# that throws while loading is recorded as a failure, and the next file runs.

param([string]$Root, [string]$ResultsDir)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrEmpty($Root)) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }
if ([string]::IsNullOrEmpty($ResultsDir)) { $ResultsDir = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'results' }

Import-Module -Name (Join-Path $PSScriptRoot 'Assert.psm1') -Force -DisableNameChecking
foreach ($m in 'Log', 'Exec', 'Config', 'Guard', 'State', 'Report', 'Rules', 'Queue') {
    Import-Module -Name (Join-Path $Root ('src\Core\' + $m + '.psm1')) -Force -DisableNameChecking
}

$global:AutTestRoot = $Root
$global:AutTestTemp = Join-Path ([IO.Path]::GetTempPath()) ('AutoUpdateTests_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $global:AutTestTemp | Out-Null
$started = [DateTime]::UtcNow
$fileErrors = New-Object System.Collections.ArrayList

try {
    foreach ($t in @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.Tests.ps1' | Sort-Object Name)) {
        Write-Host ('== ' + $t.Name)
        Set-AutTestFile -Name $t.Name
        try { . $t.FullName } catch {
            # The file itself broke (not one test): record it and go on.
            $d = Get-AutErrorDetail -ErrorRecord $_
            [void]$fileErrors.Add([ordered]@{ file = $t.Name; detail = $d })
            Write-Host ('  FILE ERROR ' + $t.Name + ' :: ' + $_.Exception.Message + ' at ' + $d.script + ':' + $d.line)
        }
    }
} finally {
    try { Remove-Item -LiteralPath $global:AutTestTemp -Recurse -Force } catch { Write-Warning ('test temp folder not fully removed: ' + $_.Exception.Message) }
}

$res = @(Get-AutTestResults)
$failed = @($res | Where-Object { -not $_.Passed })
$nFail = $failed.Count + $fileErrors.Count
Write-Host ''
if ($failed.Count -gt 0) {
    Write-Host 'Failed tests:'
    foreach ($f in $failed) { Write-Host ('  ' + $f.File + ' :: ' + $f.Name + ' :: ' + $f.Message) }
}
Write-Host ('Tests: ' + $res.Count + ' run, ' + ($res.Count - $failed.Count) + ' passed, ' + $failed.Count + ' failed' + $(if ($fileErrors.Count -gt 0) { ', ' + $fileErrors.Count + ' test file(s) failed to load' } else { '' }))

# Full results file (never fails the run if it cannot be written).
try {
    if (-not (Test-Path -LiteralPath $ResultsDir)) { New-Item -ItemType Directory -Path $ResultsDir | Out-Null }
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $elev = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.SecurityIdentifier]'S-1-5-32-544')
    $byFile = [ordered]@{}
    foreach ($g in @($res | Group-Object File)) { $byFile[[string]$g.Name] = [ordered]@{ run = $g.Count; failed = @($g.Group | Where-Object { -not $_.Passed }).Count; duration_ms = [int64](($g.Group | Measure-Object DurationMs -Sum).Sum) } }
    $doc = [ordered]@{
        started_utc = $started.ToString('yyyy-MM-ddTHH:mm:ssZ'); finished_utc = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
        machine = $env:COMPUTERNAME; user = $id.Name; elevated = $elev
        powershell = $PSVersionTable.PSVersion.ToString(); os = [Environment]::OSVersion.VersionString; is64 = [Environment]::Is64BitProcess
        root = $Root
        totals = [ordered]@{ run = $res.Count; passed = $res.Count - $failed.Count; failed = $failed.Count; file_errors = $fileErrors.Count }
        by_file = $byFile
        slowest = @($res | Sort-Object DurationMs -Descending | Select-Object -First 10 | ForEach-Object { [ordered]@{ file = $_.File; name = $_.Name; duration_ms = $_.DurationMs } })
        failures = @($failed | ForEach-Object { [ordered]@{ file = $_.File; name = $_.Name; message = $_.Message; duration_ms = $_.DurationMs; detail = $_.Detail } })
        file_errors = $fileErrors.ToArray()
        tests = @($res | ForEach-Object { [ordered]@{ file = $_.File; name = $_.Name; passed = $_.Passed; duration_ms = $_.DurationMs; message = $_.Message } })
    }
    $out = Join-Path $ResultsDir ('tests_' + (Get-Date).ToString('yyyyMMdd-HHmmss') + '.json')
    [IO.File]::WriteAllText($out, ($doc | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
    Write-Host ('Results file: ' + $out)
} catch { Write-Warning ('results file not written: ' + $_.Exception.Message) }

exit $nFail
