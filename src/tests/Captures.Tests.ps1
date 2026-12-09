# Parsers against REAL G16 captures (morning plan 3d, 2026-11-26, read-only
# elevated captures in tests\fixtures). Pure: no command is run.
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Modules\Cleanup.psm1') -Force -DisableNameChecking
$fx = Join-Path $global:AutTestRoot 'tests\fixtures'

Invoke-AutTest '3d: real "no rollback" output (DISM Error: 1168) is no window, not a 1168-day window' {
    $t = [IO.File]::ReadAllText((Join-Path $fx 'dism_uninstallwindow_G16.txt'))
    Assert-True ($t -match 'Error: 1168') 'fixture is the real error output'
    Assert-True ($null -eq (ConvertFrom-AutUninstallWindow -Text $t)) 'text alone'
    Assert-True ($null -eq (ConvertFrom-AutUninstallWindow -Text $t -ExitCode 1168)) 'with exit code'
}
Invoke-AutTest '3d: uninstall window outside 2-60 days or a non-zero exit is no window' {
    Assert-Equal 10 (ConvertFrom-AutUninstallWindow -Text "Uninstall Window : 10`r`n" -ExitCode 0)
    Assert-True ($null -eq (ConvertFrom-AutUninstallWindow -Text "Uninstall Window : 10`r`n" -ExitCode 5)) 'exit 5'
    Assert-True ($null -eq (ConvertFrom-AutUninstallWindow -Text "Uninstall Window : 0`r`n")) '0 days'
    Assert-True ($null -eq (ConvertFrom-AutUninstallWindow -Text "Uninstall Window : 365`r`n")) '365 days'
}
Invoke-AutTest '3d: real AnalyzeComponentStore output (with progress bars and a date line) -> Yes, 2 reclaimable' {
    $a = ConvertFrom-AutComponentAnalysis -Text ([IO.File]::ReadAllText((Join-Path $fx 'dism_analyze_G16.txt')))
    Assert-True ($a.Recommended -eq $true) 'recommended'
    Assert-Equal 2 $a.Reclaimable
}
Invoke-AutTest '3d: real VolumeCaches handlers (31): user data and the stick are never cleaned, gate or not' {
    $h = @(Get-Content -LiteralPath (Join-Path $fx 'volumecaches_G16.txt') | Where-Object { $_ })
    Assert-Equal 31 $h.Count
    $prof = Get-AutCleanmgrProfile -ToolRoot $global:AutTestRoot
    foreach ($gate in $false, $true) {
        $plan = @(Get-AutCleanmgrPlan -Handlers $h -CleanProfile $prof -IncludeGateOnly $gate)
        Assert-Equal 31 $plan.Count
        foreach ($n in 'Recycle Bin', 'DownloadsFolder', 'User file versions', 'Update Cleanup', 'Device Driver Packages', 'System error minidump files', 'Windows Reset Log Files') {
            Assert-Equal 0 (@($plan | Where-Object { $_.Name -eq $n })[0].Value) ($n + ' gate=' + $gate)
        }
        Assert-True ($null -eq (@($plan | Where-Object { $_.Name -eq 'Offline Pages Files' })[0].Value)) 'Offline Pages Files: never written'
        Assert-Equal $(if ($gate) { 2 } else { 0 }) (@($plan | Where-Object { $_.Name -eq 'Previous Installations' })[0].Value) ('Previous Installations gate=' + $gate)
        Assert-Equal 2 (@($plan | Where-Object { $_.Name -eq 'Temporary Files' })[0].Value) 'Temporary Files'
    }
}
Invoke-AutTest '3d: live defrag inputs on this machine: no internal SSD/NVMe is ever eligible (read-only)' {
    foreach ($r in @(Get-AutDefragInputs)) {
        $e = Test-AutDefragEligible -Row $r
        if ([int]$r.MediaType -ne 3) { Assert-True (-not $e.Eligible) ('' + $r.DriveLetter + ' media ' + $r.MediaType + ' eligible') }
    }
}
