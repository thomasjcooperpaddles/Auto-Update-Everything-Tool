# AutoUpdate.ps1 - the orchestrator. Runs stages S00-S15 in order; each stage module
# exports Invoke-Stage -Context and gets imported with a prefix (Invoke-S04Stage etc).
# -Audit (default, changes nothing) or -Auto.
#
# Unelevated it only loads config, starts the log and relaunches itself elevated
# (same run id and folder), then passes the child's exit code on. The elevated copy
# starts in System32, so every path here comes from $PSScriptRoot.
#
# Exit codes: 0 done, 1 done but restart needed, 2 refused at a gate,
# 3 aborted (restore point, kill switch, health gate), 4 internal error / bad
# config, 5 audit finished.

[CmdletBinding()]
param(
    [switch]$Audit,
    [switch]$Auto,
    [switch]$DevMode,
    # Set by the logon task (resume.ps1) after a restart.
    [switch]$Resume,
    # Internal: the unelevated parent hands these to its elevated child.
    [string]$RunId,
    [string]$RunFolder
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$ToolRoot = $PSScriptRoot
$ExitMeanings = @{
    0 = 'completed, no reboot needed'; 1 = 'completed, reboot required'
    2 = 'refused at a gate'; 3 = 'aborted'; 4 = 'internal error'; 5 = 'audit run completed'
}

# Stage list (scope 5). Write = changes the machine.
$Stages = @(
    @{ Id = 'S00'; Name = 'Launch guard';      Write = $false; InAudit = $true;  Phase = 'P0' },
    @{ Id = 'S01'; Name = 'Preflight';         Write = $false; InAudit = $true;  Phase = 'P1' },
    @{ Id = 'S02'; Name = 'Health gate';       Write = $false; InAudit = $true;  Phase = 'P7' },
    @{ Id = 'S03'; Name = 'Diagnose';          Write = $false; InAudit = $true;  Phase = 'P8' },
    @{ Id = 'S04'; Name = 'Snapshot';          Write = $true;  InAudit = $false; Phase = 'P2' },
    @{ Id = 'S05'; Name = 'Norton removal';    Write = $true;  InAudit = $false; Phase = 'P11' },
    @{ Id = 'S06'; Name = 'Basic performance'; Write = $true;  InAudit = $false; Phase = 'P10' },
    @{ Id = 'S07'; Name = 'Defender';          Write = $true;  InAudit = $false; Phase = 'P11' },
    @{ Id = 'S08'; Name = 'Advanced repair';   Write = $true;  InAudit = $false; Phase = 'P12' },
    @{ Id = 'S09'; Name = 'Configure';         Write = $true;  InAudit = $false; Phase = 'P13' },
    @{ Id = 'S10'; Name = 'Updates';           Write = $true;  InAudit = $false; Phase = 'P3' },
    @{ Id = 'S11'; Name = 'Firewall reconcile'; Write = $true; InAudit = $false; Phase = 'P5' },
    @{ Id = 'S12'; Name = 'Verify';            Write = $false; InAudit = $false; Phase = 'P16' },
    @{ Id = 'S13'; Name = 'Cleanup gate';      Write = $false; InAudit = $false; Phase = 'P16' },
    @{ Id = 'S14'; Name = 'Deep cleanup';      Write = $true;  InAudit = $false; Phase = 'P16' },
    @{ Id = 'S15'; Name = 'Finalize';          Write = $true;  InAudit = $true;  Phase = 'P0' }
)

# ---- Modules (failing to load = internal error, exit 4) ---------------------
try {
    foreach ($m in 'Log', 'Exec', 'Config', 'Guard', 'State', 'Report', 'Rules', 'Queue', 'Watchdog') {
        Import-Module -Name (Join-Path $ToolRoot ('src\Core\' + $m + '.psm1')) -Force -DisableNameChecking
    }
    foreach ($fm in @(Get-ChildItem -LiteralPath (Join-Path $ToolRoot 'src\Modules') -Filter '*.psm1' -File)) {
        Import-Module -Name $fm.FullName -Force -DisableNameChecking
    }
} catch {
    Write-Host ('INTERNAL ERROR loading core modules: ' + $_.Exception.Message)
    exit 4
}

# ---- Mode ------------------------------------------------------------------
if ($Audit -and $Auto) {
    Write-Host 'Refused: -Audit and -Auto cannot be used together.'
    exit 2
}
$Mode = 'Audit'
if ($Auto) { $Mode = 'Auto' }

# ---- Config: bad settings = exit 4 with a clear message --------------------
try {
    $Config = Import-AutConfig -Path (Join-Path $ToolRoot 'config\settings.json')
} catch {
    Write-Host ''
    Write-Host ('Settings error: ' + $_.Exception.Message)
    Write-Host 'Fix config\settings.json on the stick and run again. Nothing was changed.'
    exit 4
}

# ---- Resume: the elevated copy carries on the run that armed it ------------
$ResumeState = $null; $ResumeDecision = $null; $ResumeStatePath = $null
if ($Resume) {
    if ($Mode -ne 'Auto') { Write-Host 'Refused: -Resume is only valid with -Auto.'; exit 2 }
    if (-not (Test-AutElevated)) {
        $ra = @('-Auto', '-Resume'); if ($DevMode) { $ra += '-DevMode' }
        $el = Invoke-AutSelfElevate -ScriptPath $PSCommandPath -ArgumentString (Join-AutArguments -ArgumentList $ra)
        if ($el.Outcome -eq 'Elevated') { exit ([int]$el.ExitCode) }
        if ($el.Outcome -eq 'Declined') { Write-Host 'Refused: administrator rights were declined.'; exit 2 }
        Write-Host ('Internal error: elevation failed: ' + $el.Message); exit 4
    }
    $key = (Get-AutMachineKey).Key
    $ResumeStatePath = Join-Path $ToolRoot ('state\machines\' + $key + '\resume.json')
    $rs = Read-AutStateFile -Path $ResumeStatePath
    if ($rs.Exists -and -not $rs.Corrupt) { $ResumeState = $rs.Data }
    $ResumeDecision = Get-AutResumeDecision -ResumeState $ResumeState -LastBootUtc (Get-AutLastBootUtc) -MaxResumes 3
    if ($ResumeDecision.Action -eq 'Resume') {
        $RunId = [string]$ResumeState.run_id
        $RunFolder = Join-Path $ToolRoot ([string]$ResumeState.run_folder)
        # Count this resume before anything runs, so a resume loop can't go forever.
        $ResumeState | Add-Member -NotePropertyName resume_count -NotePropertyValue $ResumeDecision.NextCount -Force
        Write-AutStateFile -Path $ResumeStatePath -Data $ResumeState | Out-Null
    }
}

# ---- Run ID and run folder -------------------------------------------------
$IsChild = -not [string]::IsNullOrEmpty($RunId)
if (-not $IsChild) {
    $RunId = [guid]::NewGuid().ToString()
    $RunFolder = Join-Path $ToolRoot ('logs\' + $env:COMPUTERNAME + '_' + (Get-Date).ToString('yyyyMMdd-HHmmss'))
}
try {
    Start-AutLog -RunFolder $RunFolder -RunId $RunId | Out-Null
} catch {
    Write-Host ('INTERNAL ERROR starting the event log in ' + $RunFolder + ': ' + $_.Exception.Message)
    exit 4
}

# ---- Elevation: the unelevated copy only elevates and passes the code on ---
if (-not (Test-AutElevated)) {
    if ($IsChild) {
        Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'error' -Message 'elevated child is not elevated' | Out-Null
        exit 4
    }
    Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'info' -Target $PSCommandPath -Method 'Start-Process -Verb RunAs' -Message ('not elevated: requesting elevation (mode ' + $Mode + ')') | Out-Null
    $uac = Get-AutUacPolicy
    Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind $(if ($uac.Silent) { 'found' } else { 'info' }) -Target 'UAC policy' -After $uac.Values -Method 'HKLM\...\Policies\System' -Message $(if ($uac.Silent) { 'WARNING: ' + $uac.Reason + ' - no prompt will appear (report only)' } else { [string]$uac.Reason }) | Out-Null
    $childArgs = @('-' + $Mode)
    if ($DevMode) { $childArgs += '-DevMode' }
    $childArgs += @('-RunId', $RunId, '-RunFolder', $RunFolder)
    $el = Invoke-AutSelfElevate -ScriptPath $PSCommandPath -ArgumentString (Join-AutArguments -ArgumentList $childArgs)
    if ($el.Outcome -eq 'Declined') {
        Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'skipped' -Target 'UAC' -After ([ordered]@{ error_type = $el.ErrorType; native_error = $el.NativeErrorCode }) -Message ('refused: elevation declined (' + $el.Message + ')') | Out-Null
        Write-Host 'Refused: administrator rights were declined. Nothing was changed.'
    }
    if ($el.Outcome -eq 'Failed') {
        Write-AutEvent -Stage 'S00' -Module 'Guard' -Kind 'error' -Target 'UAC' -After ([ordered]@{ error_type = $el.ErrorType; native_error = $el.NativeErrorCode }) -Message ('elevation failed: ' + $el.Message) | Out-Null
        Write-Host ('Internal error: elevation failed: ' + $el.Message)
    }
    exit (Get-AutElevationExit -Result $el)
}

# ---- Elevated run ----------------------------------------------------------
$Context = @{
    ToolRoot = $ToolRoot; RunId = $RunId; RunFolder = $RunFolder; Mode = $Mode
    Config = $Config; DevModeInfo = (Test-AutDevMode -ToolRoot $ToolRoot -SwitchGiven ([bool]$DevMode))
    Instance = $null; LockFile = $null; Identity = $null; StateDir = $null
    Refused = $false; RefuseReason = $null; ExitCode = 4; ExitMeaning = $null
    # S01 sets these: write stages refused, read stages still run.
    WriteBlocked = $false; WriteBlockReasons = (New-Object System.Collections.ArrayList)
    Offline = $false; LowSystemSpace = $false; ClockOffsetSec = $null; Preflight = $null
    # S02 sets these: health gate failed = report-only run, exit 3 in -Auto.
    ReportOnly = $false; ReportOnlyReasons = @(); Health = $null; HealthRam = $null; HealthBattery = $null; HealthEvents = $null
    Findings = $null; FixPlan = $null; Flags = @{}; MeasurementsBefore = $null; Security = $null
    DecisionQueue = (New-Object System.Collections.ArrayList)
    WingetPlan = $null; RebootReasons = (New-Object System.Collections.ArrayList)
    SnapshotOk = $false; Aborted = $false; AbortReason = $null; RunOnlySettings = (New-Object System.Collections.ArrayList)
    FirewallBefore = $null; AppChanges = (New-Object System.Collections.ArrayList); SnapshotRegistryKeys = @()
    ResumeFrom = $null; NextStage = $null; StopForRestart = $false; ResumeAction = $null
}
if ($Resume) {
    $Context.ResumeAction = $ResumeDecision.Action
    Write-AutEvent -Stage 'S00' -Module 'Resume' -Kind 'info' -Target 'resume.json' -After $ResumeDecision -Message ('resume: ' + $ResumeDecision.Action + ' - ' + $ResumeDecision.Reason) | Out-Null
    if ($ResumeDecision.Action -eq 'Resume') {
        $Context.ResumeFrom = [string]$ResumeState.next_stage
        if ($Context.ResumeFrom -eq 'S05') { $Context['NortonRemovalStarted'] = $true }   # S05 verifies after the last removal step
        $Context.SnapshotOk = [bool]$ResumeState.snapshot_ok   # the restore point was verified before the restart
        foreach ($x in @($ResumeState.run_only_settings)) { if ($null -ne $x) { [void]$Context.RunOnlySettings.Add([ordered]@{ kind = [string]$x.kind; data = $x.data }) } }
    } else {
        Write-Host ('AutoUpdate Tool resume: ' + $ResumeDecision.Reason)
    }
}

try { Start-AutTranscript -RunFolder $RunFolder | Out-Null } catch { Write-Warning ('transcript not started: ' + $_.Exception.Message) }

try {
    $idx = -1
    foreach ($st in $Stages) {
        $idx++
        if ($st.Id -eq 'S15') { continue }
        if ($Context.Refused) { break }
        # Resume said Wait / GiveUp / Orphan: only S00 runs (S15 needs its state folder).
        if ($Resume -and $Context.ResumeAction -ne 'Resume' -and $st.Id -ne 'S00') { break }
        if ($null -ne $Context.ResumeFrom -and $st.Write -and [string]::CompareOrdinal($st.Id, $Context.ResumeFrom) -lt 0) {
            Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'skipped' -Message ($st.Name + ': done before the restart') | Out-Null
            continue
        }
        if ($Mode -eq 'Audit' -and -not $st.InAudit) {
            Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'skipped' -Message ($st.Name + ': not run in audit mode') | Out-Null
            continue
        }
        if ($st.Write -and $st.Id -ne 'S04' -and -not $Context.SnapshotOk) {
            # No change of any kind without a verified restore point (B7).
            Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'skipped' -Message ($st.Name + ': skipped, no verified restore point this run (B7)') | Out-Null
            continue
        }
        if ($st.Write -and $Context.Aborted) {
            Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'skipped' -Message ($st.Name + ': skipped, writes aborted (' + $Context.AbortReason + ')') | Out-Null
            continue
        }
        if ($st.Write -and $Context.ReportOnly) {
            Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'skipped' -Message ($st.Name + ': skipped, health gate (report-only run)') | Out-Null
            continue
        }
        if ($st.Write -and $Context.WriteBlocked) {
            Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'skipped' -Message ($st.Name + ': write stage refused by preflight (' + (@($Context.WriteBlockReasons) -join ' | ') + ')') | Out-Null
            continue
        }
        $modPath = Join-Path $ToolRoot ('src\Stages\' + $st.Id + '.psm1')
        if (-not (Test-Path -LiteralPath $modPath)) {
            Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'skipped' -Message ($st.Name + ': not built yet (' + $st.Phase + ')') | Out-Null
            continue
        }
        Import-Module -Name $modPath -Prefix $st.Id -Force -DisableNameChecking
        $rebootsBefore = @($Context.RebootReasons).Count
        # Heartbeat for the watchdog: which stage, and its time limit.
        Write-AutHeartbeat -Context $Context -Stage $st.Id
        $sw = [Diagnostics.Stopwatch]::StartNew()
        # A stage that throws doesn't end the run: it's logged, a fail-safe kicks in
        # and the next stage runs. Except S00 (lock + state folder) - that one ends it.
        $stageErr = $null
        try { & ('Invoke-' + $st.Id + 'Stage') -Context $Context } catch { $stageErr = $_ }
        $sw.Stop()
        if ($null -ne $stageErr) {
            if ($st.Id -eq 'S00') { throw $stageErr }
            $safe = Set-AutStageFailSafe -Context $Context -StageId $st.Id -IsWrite ([bool]$st.Write)
            if (-not $Context.ContainsKey('StageFailures') -or $null -eq $Context['StageFailures']) { $Context['StageFailures'] = New-Object System.Collections.ArrayList }
            $sd = $null; try { $sd = ConvertTo-AutErrorDetail -ErrorRecord $stageErr } catch { $sd = $null }
            [void]$Context['StageFailures'].Add([ordered]@{ stage = $st.Id; error = $stageErr.Exception.Message; where = $stageErr.InvocationInfo.PositionMessage; fail_safe = $safe; detail = $sd })
            Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'error' -DurationMs ([int64]$sw.ElapsedMilliseconds) -After $sd -Message ($st.Name + ': stage failed (' + $stageErr.Exception.GetType().FullName + ': ' + $stageErr.Exception.Message + ' at ' + $stageErr.InvocationInfo.PositionMessage + '); fail-safe: ' + $safe + '; continuing with the next stage') | Out-Null
            continue
        }
        Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'info' -DurationMs ([int64]$sw.ElapsedMilliseconds) -Message ($st.Name + ': stage finished') | Out-Null
        Save-AutRunOnlySettings -Context $Context   # so the watchdog can undo them after a kill / crash
        if ($st.Id -eq 'S00') {
            # The watchdog stops a stage that runs past its limit and records crashes.
            $wd = Start-AutWatchdog -Context $Context
            Write-AutEvent -Stage 'S00' -Module 'Watchdog' -Kind $(if ($wd.Ok) { 'info' } else { 'error' }) -Target 'watchdog' -After $wd -Message $(if ($wd.Ok) { 'watchdog started (PID ' + $wd.Pid + '): a stage past its time limit is stopped, a crash is recorded' } else { 'watchdog NOT started: ' + $wd.Error }) | Out-Null
        }
        # A write stage that needs a restart stops the run here. S15 arms the resume
        # at the next stage - the tool never restarts the PC itself (B6).
        if ($st.Write -and @($Context.RebootReasons).Count -gt $rebootsBefore -and $st.Id -ne 'S14') {
            $Context.StopForRestart = $true
            $Context.NextStage = $Stages[$idx + 1].Id
            # Some stages run again after the restart (S05: Family first, then the main product).
            if ($Context.ContainsKey('RepeatStageAfterRestart') -and $Context['RepeatStageAfterRestart']) { $Context.NextStage = [string]$Context['RepeatStageAfterRestart'] }
            Write-AutEvent -Stage $st.Id -Module 'Orchestrator' -Kind 'info' -Message ('restart required (' + (@($Context.RebootReasons) -join '; ') + '): stopping; the run resumes at ' + $Context.NextStage + ' after the operator restarts') | Out-Null
            break
        }
    }
    if ($Context.Refused) { $Context.ExitCode = 2 }
    elseif ($Mode -eq 'Audit') { $Context.ExitCode = 5 }
    elseif ($Context.Aborted) {
        $Context.ExitCode = 3
        $Context.RefuseReason = $Context.AbortReason
    }
    elseif ($Context.ReportOnly) {
        # Health gate failed = report-only run, also exit 3.
        $Context.ExitCode = 3
        $Context.RefuseReason = 'health gate: ' + (@($Context.ReportOnlyReasons) -join ' | ')
    }
    elseif ($Context.WriteBlocked) {
        # -Auto, but the write stages were refused at a gate.
        $Context.ExitCode = 2
        $Context.Refused = $true
        $Context.RefuseReason = 'write stages refused: ' + (@($Context.WriteBlockReasons) -join ' | ')
    }
    else { $Context.ExitCode = 0 }
    if ($Context.ExitCode -eq 0 -and @($Context.RebootReasons).Count -gt 0) { $Context.ExitCode = 1 }
    if ($Resume -and $Context.ResumeAction -eq 'Wait') { $Context.ExitCode = 2; $Context.Refused = $true; $Context.RefuseReason = $ResumeDecision.Reason }
    if ($Resume -and $Context.ResumeAction -eq 'GiveUp') { $Context.ExitCode = 3; $Context.RefuseReason = $ResumeDecision.Reason }
} catch {
    $Context.ExitCode = 4
    try {
        Write-AutEvent -Stage 'S00' -Module 'Orchestrator' -Kind 'error' -Message ('internal error: ' + $_.Exception.GetType().FullName + ': ' + $_.Exception.Message + ' at ' + $_.InvocationInfo.PositionMessage) | Out-Null
    } catch {
        Write-Host ('INTERNAL ERROR (and logging failed): ' + $_.Exception.Message)
    }
}

$Context.ExitMeaning = $ExitMeanings[$Context.ExitCode]
if ($Context.Refused) { $Context.ExitMeaning = $Context.ExitMeaning + ': ' + $Context.RefuseReason }

# ---- S15 always runs (summary, resume, decisions) ---------------------------
try {
    Import-Module -Name (Join-Path $ToolRoot 'src\Stages\S15.psm1') -Prefix 'S15' -Force -DisableNameChecking
    try { Write-AutHeartbeat -Context $Context -Stage 'S15' } catch { }
    Invoke-S15Stage -Context $Context
} catch {
    Write-Host ('INTERNAL ERROR in finalize: ' + $_.Exception.Message)
    $Context.ExitCode = 4
} finally {
    try { Write-AutHeartbeat -Context $Context -Done } catch { }   # the watchdog exits
    Exit-AutSingleInstance -Instance $Context.Instance
    Stop-AutTranscript
}

# The elevated window closes on exit, so leave the summary up until Enter.
if ($IsChild -and [Environment]::UserInteractive) {
    Read-Host 'Press Enter to close this window' | Out-Null
}
exit $Context.ExitCode
