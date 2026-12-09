# Invoke-AutDryRun.ps1 - dev only. Runs the READ-ONLY stages (S01-S03) in-process on
# THIS PC, without admin, in Audit mode, into a temp run folder - no UAC, no changes
# (Audit refuses every write anyway). Handy for seeing how the checks behave on real
# hardware before a real run. "Access denied" on admin-only reads (BitLocker) is expected.
param([string]$Stages = 'S01,S02,S03')   # one string - -File passes arrays as text
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$ToolRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
foreach ($m in 'Log', 'Exec', 'Config', 'Guard', 'State', 'Report', 'Rules', 'Queue', 'Watchdog') { Import-Module -Name (Join-Path $ToolRoot ('src\Core\' + $m + '.psm1')) -Force -DisableNameChecking }
foreach ($fm in @(Get-ChildItem -LiteralPath (Join-Path $ToolRoot 'src\Modules') -Filter '*.psm1' -File)) { Import-Module -Name $fm.FullName -Force -DisableNameChecking }
$Config = Import-AutConfig -Path (Join-Path $ToolRoot 'config\settings.json')
$RunId = [guid]::NewGuid().ToString()
$RunFolder = Join-Path ([IO.Path]::GetTempPath()) ('AutDryRun_' + $env:COMPUTERNAME + '_' + (Get-Date).ToString('yyyyMMdd-HHmmss'))
Start-AutLog -RunFolder $RunFolder -RunId $RunId | Out-Null
$Context = @{
    ToolRoot = $ToolRoot; RunId = $RunId; RunFolder = $RunFolder; Mode = 'Audit'
    Config = $Config; DevModeInfo = (Test-AutDevMode -ToolRoot $ToolRoot -SwitchGiven $true)
    Instance = $null; LockFile = $null; Identity = $null; StateDir = (Join-Path $RunFolder 'state')
    Refused = $false; RefuseReason = $null; ExitCode = 4; ExitMeaning = $null
    WriteBlocked = $false; WriteBlockReasons = (New-Object System.Collections.ArrayList)
    Offline = $false; LowSystemSpace = $false; ClockOffsetSec = $null; Preflight = $null
    ReportOnly = $false; ReportOnlyReasons = @(); Health = $null; HealthRam = $null; HealthBattery = $null; HealthEvents = $null
    Findings = $null; FixPlan = $null; Flags = @{}; MeasurementsBefore = $null; Security = $null
    DecisionQueue = (New-Object System.Collections.ArrayList)
    WingetPlan = $null; RebootReasons = (New-Object System.Collections.ArrayList)
    SnapshotOk = $false; Aborted = $false; AbortReason = $null; RunOnlySettings = (New-Object System.Collections.ArrayList)
    FirewallBefore = $null; AppChanges = (New-Object System.Collections.ArrayList); SnapshotRegistryKeys = @()
    ResumeFrom = $null; NextStage = $null; StopForRestart = $false; ResumeAction = $null
}
New-Item -ItemType Directory -Path $Context.StateDir -Force | Out-Null
Write-Host ('dry run folder: ' + $RunFolder)
$stageList = @(([string]$Stages) -split '[,; ]+' | Where-Object { $_ })
foreach ($s in $stageList) {
    Import-Module -Name (Join-Path $ToolRoot ('src\Stages\' + $s + '.psm1')) -Prefix $s -Force -DisableNameChecking
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try { & ('Invoke-' + $s + 'Stage') -Context $Context; Write-Host ($s + ' finished in ' + [int]$sw.Elapsed.TotalSeconds + ' s') }
    catch { Write-Host ($s + ' THREW after ' + [int]$sw.Elapsed.TotalSeconds + ' s: ' + $_.Exception.Message + ' @ ' + $_.InvocationInfo.ScriptName + ':' + $_.InvocationInfo.ScriptLineNumber) }
}
$ev = @(Get-Content -LiteralPath (Join-Path $RunFolder 'events.jsonl') | ForEach-Object { $_ | ConvertFrom-Json })
Write-Host ('events: ' + $ev.Count)
foreach ($e in @($ev | Where-Object { $_.kind -eq 'error' -or $_.kind -eq 'failed' })) { Write-Host ('  ' + $e.kind.ToUpper() + ' ' + $e.stage + ' ' + $e.module + ' ' + $e.target + ' :: ' + ([string]$e.message).Substring(0, [Math]::Min(220, ([string]$e.message).Length))) }
foreach ($e in @($ev | Where-Object { $_.PSObject.Properties['duration_ms'] -and $null -ne $_.duration_ms -and [int64]$_.duration_ms -gt 30000 -and $_.stage -ne 'EXEC' })) { Write-Host ('  SLOW ' + $e.stage + ' ' + $e.target + ' ' + [int]([int64]$e.duration_ms / 1000) + ' s') }
foreach ($e in @($ev | Where-Object { $_.stage -eq 'S01' -and $_.kind -eq 'found' })) { Write-Host ('  S01 ' + $e.target + ' :: ' + ([string]$e.message).Substring(0, [Math]::Min(160, ([string]$e.message).Length))) }
