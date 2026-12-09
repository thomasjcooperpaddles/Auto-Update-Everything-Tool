# S02 + S03 stage integration test: real collectors, read-only, unelevated.
foreach ($fm in 'Preflight', 'Health', 'Diagnose') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Stages\S02.psm1') -Prefix 'T02' -Force -DisableNameChecking
Import-Module -Name (Join-Path $global:AutTestRoot 'src\Stages\S03.psm1') -Prefix 'T03' -Force -DisableNameChecking

Invoke-AutTest 'S02+S03: run for real; log valid; no internal errors; Fix Plan built' {
    $rf = Join-Path $global:AutTestTemp ('s0203_' + [guid]::NewGuid().ToString('N'))
    $sd = Join-Path $rf 'state'; New-Item -ItemType Directory -Path $sd -Force | Out-Null
    Start-AutLog -RunFolder $rf -RunId 'test-s0203' | Out-Null
    $c = @{
        ToolRoot = $global:AutTestRoot; RunId = 'test-s0203'; RunFolder = $rf; Mode = 'Audit'; StateDir = $sd
        Config = (Import-AutConfig -Path (Join-Path $global:AutTestRoot 'config\settings.json'))
        Refused = $false; WriteBlocked = $false; Offline = $false; LowSystemSpace = $false; ClockOffsetSec = 0.02
        Preflight = [ordered]@{ Identity = (Get-AutIdentity); PendingReboot = (Get-AutPendingReboot); Power = (Get-AutPowerState) }
        ReportOnly = $false; ReportOnlyReasons = @(); HealthEvents = $null; Flags = @{}; Findings = $null; FixPlan = $null; MeasurementsBefore = $null
    }
    Invoke-T02Stage -Context $c
    Invoke-T03Stage -Context $c
    $ev = Read-AutEventFile -Path (Join-Path $rf 'events.jsonl')
    Assert-Equal 0 @($ev.BadLines).Count
    $errs = @($ev.Events | Where-Object { $_.kind -eq 'error' })
    Assert-Equal 0 $errs.Count (($errs | ForEach-Object { $_.message }) -join ' | ')
    Assert-True ($null -ne $c.FixPlan) 'no Fix Plan'
    Assert-True ($null -ne $c.MeasurementsBefore) 'no measurements'
    Assert-True (Test-Path -LiteralPath (Join-Path $sd 'history.json')) 'history.json not written'
    foreach ($e in @($c.FixPlan)) { Assert-True ($e.Status -notmatch '^will run') ('audit plan says will run: ' + $e.RuleId) }
    if ($env:COMPUTERNAME -eq 'DESKTOP-62SE062') {
        # The G16's health events are all on USB disks that are gone: the gate must pass.
        Assert-Equal 'Pass' $c.Health.Gate (($c.Health.Fails) -join ' | ')
        # [2026-11-28] only while tvnserver is actually stopped: it was stopped on
        # 2026-11-26 and is running now, so the old unconditional check failed.
        $tv = @(Get-CimInstance -ClassName Win32_Service -Filter "Name='tvnserver'") | Select-Object -First 1
        if ($tv -and $tv.StartMode -eq 'Auto' -and $tv.State -ne 'Running') { Assert-True (@($c.FixPlan | Where-Object { $_.RuleId -eq 'svc-other-auto-stopped' -and $_.Instance -eq 'tvnserver' }).Count -eq 1) 'tvnserver not reported' }
    }
}
