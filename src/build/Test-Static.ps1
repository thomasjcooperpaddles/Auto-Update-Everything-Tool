# Test-Static.ps1 - static bug check of the whole tree, without running the tool.
# Added after a run of VM-cycle faults that this would have caught. Exit code = issues.
#   1 CALLS   every Verb-AutNoun call resolves to a function in the tree, that's
#             exported, with every named parameter real and no mandatory one missing.
#   2 VARS    a variable READ in a function that's never a parameter or assigned there
#             or at file level (a StrictMode throw waiting to happen). Dynamic scope can
#             give a false hit - check the line before changing code.
#   3 CMDLETS every named parameter on a built-in cmdlet exists on this host's 5.1.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File build\Test-Static.ps1 [-Root <src folder>]
# tests\Static.Tests.ps1 runs the same checks, so Run-Tests.ps1 covers them too.

param([string]$Root)
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrEmpty($Root)) { $Root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) }
Import-Module -Name (Join-Path $PSScriptRoot 'Static.psm1') -Force -DisableNameChecking

$all = New-Object System.Collections.ArrayList
foreach ($check in 'Calls', 'Vars', 'Cmdlets') {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $r = @(& ('Test-AutStatic' + $check) -Root $Root)
    Write-Host ('Test-Static ' + $check + ': ' + $r.Count + ' issue(s) in ' + [int]$sw.Elapsed.TotalSeconds + ' s')
    foreach ($i in $r) { Write-Host ('  ' + $i); [void]$all.Add($i) }
}
Write-Host ('Test-Static: ' + $(if ($all.Count -eq 0) { 'PASS' } else { 'FAIL (' + $all.Count + ')' }))
exit $all.Count
