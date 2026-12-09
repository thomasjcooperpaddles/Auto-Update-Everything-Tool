# Test-Smoke.ps1 - calls every read-only tool function that takes no arguments
# (Get- / Test- / Find- / Read- / Measure-), WITHOUT admin, under StrictMode 2.0, on
# this PC. It catches runtime throws (missing property, unset variable, wrong type)
# that fixture-based unit tests never reach. No UAC.
#   ok           the call returned
#   needs admin  refused for lack of elevation (expected)
#   THREW        a real fault - read the message
# Exit code = number of THREW. Takes 1-2 min:
#   powershell -NoProfile -ExecutionPolicy Bypass -File build\Test-Smoke.ps1
param([string]$Root)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrEmpty($Root)) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }
$skip = @('Test-AutWuDriverAlreadyUpdated', 'Get-AutCommandFlags', 'Get-AutFindingKey')   # pure, they need real input objects
foreach ($m in 'Log', 'Exec', 'Config', 'Guard', 'State', 'Report', 'Rules', 'Queue', 'Watchdog') { Import-Module -Name (Join-Path $Root ('src\Core\' + $m + '.psm1')) -Force -DisableNameChecking }
foreach ($fm in @(Get-ChildItem -LiteralPath (Join-Path $Root 'src\Modules') -Filter '*.psm1' -File)) { Import-Module -Name $fm.FullName -Force -DisableNameChecking }
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('aut-smoke-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
Start-AutLog -RunFolder $tmp -RunId ([guid]::NewGuid().ToString()) | Out-Null
$names = New-Object System.Collections.ArrayList
foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $Root 'src\Modules') -Filter '*.psm1' -File) + @(Get-ChildItem -LiteralPath (Join-Path $Root 'src\Core') -Filter '*.psm1' -File)) {
    $ast = [Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$null)
    $exp = @((Get-Module | Where-Object { $_.Path -eq $f.FullName }).ExportedFunctions.Keys)
    foreach ($fn in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
        if ($fn.Name -notmatch '^(Get|Test|Find|Read|Measure)-' -or $exp -notcontains $fn.Name -or $skip -contains $fn.Name) { continue }
        $mand = $false
        if ($fn.Body.ParamBlock) { foreach ($p in $fn.Body.ParamBlock.Parameters) { foreach ($a in $p.Attributes) { if ($a.TypeName.Name -eq 'Parameter') { foreach ($na in $a.NamedArguments) { if ($na.ArgumentName -eq 'Mandatory' -and $na.Argument.Extent.Text -ne '$false') { $mand = $true } } } } } }
        if (-not $mand -and $fn.Name -ne 'Test-AutElevated') { [void]$names.Add($fn.Name) }
    }
}
$threw = 0; $admin = 0
foreach ($n in $names) {
    $sw = [Diagnostics.Stopwatch]::StartNew(); $r = 'ok'
    try { $null = & $n } catch {
        $msg = ($_.Exception.Message -replace '\s+', ' ')
        if ($msg -match 'requires elevation|Access is denied|Access denied|administrator') { $r = 'needs admin'; $admin++ } else { $r = 'THREW ' + $_.Exception.GetType().Name + ': ' + $msg.Substring(0, [math]::Min(220, $msg.Length)); $threw++ }
    }
    if ($r -ne 'ok') { Write-Host ('{0,-36} {1,7} ms  {2}' -f $n, $sw.ElapsedMilliseconds, $r) }
}
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue   # presence test: already gone is fine
Write-Host ('Test-Smoke: ' + $names.Count + ' functions called, ' + $admin + ' need admin, ' + $threw + ' threw: ' + $(if ($threw -eq 0) { 'PASS' } else { 'FAIL' }))
exit $threw
