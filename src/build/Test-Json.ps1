# Test-Json.ps1 - parses every JSON in config\, rules\ and tests\fixtures\. In 5.1
# ConvertFrom-Json returns nothing (no error) for empty input, so $null = FAIL. Files
# are read as UTF-8 on purpose (5.1 assumes ANSI without a BOM). Duplicate keys aren't
# caught (ConvertFrom-Json just keeps the last). Exit: 0 clean, 1 any failure.

param([string]$Root)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrEmpty($Root)) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }

$dirs = @('config', 'rules', 'tests\fixtures')
$fails = New-Object System.Collections.ArrayList
$count = 0
foreach ($d in $dirs) {
    $p = Join-Path $Root $d
    if (-not (Test-Path -LiteralPath $p)) { continue }
    foreach ($f in @(Get-ChildItem -LiteralPath $p -Recurse -File -Filter '*.json')) {
        # *.invalid.json fixtures are broken on purpose.
        if ($f.Name -like '*.invalid.json') { continue }
        $count++
        $text = [IO.File]::ReadAllText($f.FullName, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($text)) { [void]$fails.Add($f.FullName + ': empty file'); continue }
        try {
            $obj = $text | ConvertFrom-Json
            if ($null -eq $obj) { [void]$fails.Add($f.FullName + ': parsed to nothing') }
        } catch {
            [void]$fails.Add($f.FullName + ': ' + $_.Exception.Message)
        }
    }
}
Write-Host ('Test-Json: ' + $count + ' files checked under ' + $Root)
foreach ($x in $fails) { Write-Host ('  FAIL ' + $x) }
if ($fails.Count -gt 0) { Write-Host 'Test-Json: FAIL'; exit 1 }
Write-Host 'Test-Json: PASS'
exit 0
