# Test-Parse.ps1 - parser check for every .ps1 / .psm1. Run it under 5.1
# (powershell.exe), never pwsh - pwsh happily parses PS 7-only syntax.
#   1. syntax errors (file:line:col)
#   2. PS 7-only PARAMETERS and commands, which still parse fine in 5.1 (AST scan)
#   3. text rules: no '2>$null'; 'SilentlyContinue' only on a line marked
#      '# presence test'; no non-ASCII in files without a BOM (5.1 reads them as ANSI)
# Exit: 0 clean, 1 any finding.

param([string]$Root)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrEmpty($Root)) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }

$bannedParams = @('AsHashtable', 'Parallel', 'EnumsAsStrings', 'EscapeHandling', 'SkipLimitCheck')
$bannedCommands = @('Invoke-Expression', 'iex')
$findings = New-Object System.Collections.ArrayList
# Filter by Extension: in 5.1, -Include is ignored with -LiteralPath.
$files = @(Get-ChildItem -LiteralPath $Root -Recurse -File | Where-Object { ($_.Extension -eq '.ps1' -or $_.Extension -eq '.psm1') -and $_.FullName -notmatch '\\logs\\' })

foreach ($f in $files) {
    $tokens = $null
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
    foreach ($e in $errors) {
        [void]$findings.Add(('{0}:{1}:{2} PARSE {3} {4}' -f $f.FullName, $e.Extent.StartLineNumber, $e.Extent.StartColumnNumber, $e.ErrorId, $e.Message))
    }
    $params = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandParameterAst] }, $true)
    foreach ($p in $params) {
        if ($bannedParams -contains $p.ParameterName) {
            [void]$findings.Add(('{0}:{1} BANNED-PARAM -{2} (PowerShell 7 only)' -f $f.FullName, $p.Extent.StartLineNumber, $p.ParameterName))
        }
    }
    $cmds = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true)
    foreach ($c in $cmds) {
        $name = $c.GetCommandName()
        if ($null -ne $name -and $bannedCommands -contains $name) {
            [void]$findings.Add(('{0}:{1} BANNED-COMMAND {2}' -f $f.FullName, $c.Extent.StartLineNumber, $name))
        }
    }

    $bytes = [IO.File]::ReadAllBytes($f.FullName)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    if (-not $hasBom) {
        $line = 1
        foreach ($b in $bytes) {
            if ($b -eq 10) { $line++ }
            elseif ($b -gt 127) {
                [void]$findings.Add(('{0}:{1} NON-ASCII byte 0x{2:X2} in a file without BOM' -f $f.FullName, $line, $b))
                break
            }
        }
    }
    $lines = [IO.File]::ReadAllLines($f.FullName)
    for ($i = 0; $i -lt $lines.Length; $i++) {
        $t = $lines[$i]
        if ($t.Contains('2>$null') -and -not $t.TrimStart().StartsWith('#')) {
            [void]$findings.Add(('{0}:{1} RULE stderr suppressed (2>$null)' -f $f.FullName, ($i + 1)))
        }
        # Only error suppression is banned ($ProgressPreference isn't an error stream).
        if ($t.Contains('SilentlyContinue') -and $t.Contains('ErrorAction') -and -not $t.TrimStart().StartsWith('#') -and -not $t.Contains('# presence test')) {
            [void]$findings.Add(('{0}:{1} RULE SilentlyContinue without a "# presence test" marker' -f $f.FullName, ($i + 1)))
        }
    }
}

# This file names the banned strings itself, inside literals - skip those hits.
$self = $PSCommandPath
$real = @($findings | Where-Object { -not ($_.StartsWith($self + ':') -and $_ -match ' RULE ') })

Write-Host ('Test-Parse: ' + $files.Count + ' files checked under ' + $Root)
foreach ($x in $real) { Write-Host $x }
if ($real.Count -gt 0) {
    Write-Host ('Test-Parse: FAIL (' + $real.Count + ' findings)')
    exit 1
}
Write-Host 'Test-Parse: PASS'
exit 0
