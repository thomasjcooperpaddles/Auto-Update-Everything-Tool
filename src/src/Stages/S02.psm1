# S02.psm1 - health gate, read only. Internal disks only (external disks and the stick
# are listed but never gate the run). If the gate fails the run turns report-only:
# every later write stage is skipped, and -Auto ends with exit 3. A failed disk /
# event / verdict check fails SAFE (health unknown = report only); RAM, battery and
# history are report-only and just get skipped. Writes history.json on the stick.

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $art = Join-Path $Context.RunFolder 'artifacts'
    $th = $Context.Config.health
    $chk = @{ Stage = 'S02'; Module = 'Health'; Context = $Context }
    $unknown = New-Object System.Collections.ArrayList   # gate inputs that could not be read

    $disks = @(Invoke-AutCheck @chk -Name 'physical disk health' -Default 'FAILED' -Block { , @(Get-AutPhysicalDiskHealth) } | Where-Object { $null -ne $_ })
    if ($disks.Count -eq 1 -and $disks[0] -is [string] -and $disks[0] -eq 'FAILED') { $disks = @(); [void]$unknown.Add('physical disk health could not be read') }
    foreach ($d in $disks) {
        Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'found' -Target $d.FriendlyName -Method 'Get-PhysicalDisk + Get-StorageReliabilityCounter' -After $d -Message ('health ' + $d.HealthStatus + ', bus ' + $d.BusType + ', external=' + $d.IsExternal + $(if ($d.CountersError) { ', reliability counters unavailable: ' + $d.CountersError } else { '' })) | Out-Null
    }
    $pred = Invoke-AutCheck @chk -Name 'SMART failure predict' -Default ([pscustomobject]@{ Available = $false; Error = 'check failed'; Items = @() }) -Block {
        $p = Get-AutFailurePredict
        Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'found' -Target 'MSStorageDriver_FailurePredictStatus' -After $p -Message ('SMART predict (secondary signal) available=' + $p.Available) | Out-Null
        $p
    }

    # Internal disk numbers and drive letters, so events can be pinned to a disk.
    $internalList = New-Object System.Collections.ArrayList   # a list, so the check's child scope can fill it
    $letters = @{}
    $okMap = Invoke-AutCheck @chk -Name 'disk / volume map' -Default $false -Block {
        $inv = @(Get-AutDiskInventory)
        foreach ($n in @($inv | Where-Object { -not $_.IsExternal } | ForEach-Object { [int]$_.Number })) { [void]$internalList.Add($n) }
        $map = Get-AutVolumeDiskMap
        foreach ($k in $map.Keys) { if ($k -match '^[A-Z]:$') { $letters[$k] = $map[$k] } }
        $true
    }
    $internal = @($internalList.ToArray())
    if (-not $okMap) { [void]$unknown.Add('disk / volume map could not be read (event attribution unknown)') }

    $ev = Invoke-AutCheck @chk -Name 'health events' -Default $null -Block { Get-AutHealthEvents -Days ([int]$Context.Config.event_window_days) }
    if ($null -eq $ev) { $ev = [pscustomobject]@{ Records = @(); ProvidersAbsent = @(); Errors = @() }; [void]$unknown.Add('health events could not be read') }
    $Context.HealthEvents = @($ev.Records)   # S03's rules use these too
    if (@($ev.ProvidersAbsent).Count -gt 0) {
        Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'info' -Target 'event providers' -After @($ev.ProvidersAbsent) -Message 'providers not present on this machine (skipped, not an error)' | Out-Null
    }
    foreach ($e in $ev.Errors) {
        Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'error' -Target 'Get-WinEvent' -Message ('event query failed: ' + $e) | Out-Null
    }

    $trend = @(Invoke-AutCheck @chk -Name 'disk history' -Default @() -Block { , @(Update-AutDiskHistory -StateDir $Context.StateDir -RunId $Context.RunId -Disks $disks -EventSummary @()) } | Where-Object { $null -ne $_ })
    $verdict = Invoke-AutCheck @chk -Name 'health verdict' -Block {
        $v = Get-AutHealthVerdict -Disks $disks -Records @($ev.Records) -PredictItems @($pred.Items) -InternalDisks $internal -LetterMap $letters -Thresholds $th -TrendFlags @($trend | Where-Object { $_.Severity -ne 'Info' })
        foreach ($t in @($trend | Where-Object { $_.Severity -eq 'Info' })) {
            Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'info' -Target 'history' -Message $t.Text | Out-Null
        }
        Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'found' -Target 'events' -Method ('Get-WinEvent System, last ' + $Context.Config.event_window_days + ' days, provider by provider') -After @($v.EventSummary) -Message ('' + @($ev.Records).Count + ' health-related events; internal disks ' + ($internal -join ',')) | Out-Null
        foreach ($w in $v.Warns) { Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'found' -Target 'health warning' -Message ('WARNING: ' + $w) | Out-Null }
        $v
    }
    if ($null -eq $verdict) {
        [void]$unknown.Add('health verdict could not be computed')
        $verdict = [pscustomobject]@{ Gate = 'Fail'; Fails = @(); Warns = @(); EventSummary = @() }
    }

    # RAM and battery: report only.
    Invoke-AutCheck @chk -Name 'memory report' -Block {
        $ram = Get-AutRamReport
        Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'found' -Target 'memory' -Method 'Win32_PhysicalMemory Speed / ConfiguredClockSpeed' -After $ram -Message ($(if ($ram.BelowRated) { 'memory runs below its rated speed (report only). ' } else { 'memory runs at its rated speed. ' }) + $ram.Note) | Out-Null
        $Context.HealthRam = $ram
    } | Out-Null
    if ($null -ne $Context.Preflight -and $Context.Preflight.Contains('Identity') -and $Context.Preflight.Identity.BatteryPresent) {
        Invoke-AutCheck @chk -Name 'battery report' -Block {
            $bat = Get-AutBatteryReport -ArtifactDir $art -Thresholds $th
            foreach ($b in $bat.Batteries) {
                Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'found' -Target 'battery' -Method 'powercfg /batteryreport /xml' -Evidence $bat.Path -ExitCode $bat.ExitCode -After $b -Message ('battery full charge ' + $b.FullMWh + ' of ' + $b.DesignMWh + ' mWh design (wear ' + $b.WearPct + '%, ' + $b.Band + '), cycles ' + $b.CycleCount + ' - report only') | Out-Null
            }
            if (@($bat.Batteries).Count -eq 0) { Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'info' -Target 'battery' -ExitCode $bat.ExitCode -Message 'battery report produced no battery entries' | Out-Null }
            $Context.HealthBattery = $bat
        } | Out-Null
    }

    $Context.Health = $verdict
    $fails = @($verdict.Fails) + @($unknown | ForEach-Object { 'health unknown: ' + $_ })
    if ($verdict.Gate -eq 'Fail' -or $unknown.Count -gt 0) {
        $Context.ReportOnly = $true
        $Context.ReportOnlyReasons = $fails
        Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'skipped' -Target 'health gate' -After $fails -Message ('health gate FAILED: report-only run. ' + ($fails -join ' | ')) | Out-Null
    } else {
        Write-AutEvent -Stage 'S02' -Module 'Health' -Kind 'info' -Target 'health gate' -Message ('health gate passed (' + @($verdict.Warns).Count + ' warnings)') | Out-Null
    }
}

Export-ModuleMember -Function Invoke-Stage
