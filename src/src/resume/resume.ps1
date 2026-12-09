# resume.ps1 - run at logon by the "AutoUpdateTool-Resume" task after a restart.
# Lives in C:\ProgramData\AutoUpdateTool\ (ACL locked down when armed). Finds the
# stick by its GUID marker file, because drive letters move and an exFAT serial
# changes on reformat, waits up to 5 min for it, then starts Start-AutoUpdate.cmd
# -Auto -Resume from the stick. Changes nothing itself. Every outcome, errors
# included, goes to resume_log.txt next to this file.

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$log = Join-Path $here 'resume_log.txt'
function Write-ResumeLog([string]$t) { try { [IO.File]::AppendAllText($log, ([DateTime]::UtcNow.ToString('o') + ' ' + $t + "`r`n"), (New-Object Text.UTF8Encoding($false))) } catch { } }

try {
    Write-ResumeLog ('started as ' + [Security.Principal.WindowsIdentity]::GetCurrent().Name + ', PID ' + $PID)
    $ptrFile = Join-Path $here 'pointer.json'
    if (-not (Test-Path -LiteralPath $ptrFile)) { Write-ResumeLog 'no pointer.json: nothing to resume'; exit 0 }
    $ptr = [IO.File]::ReadAllText($ptrFile) | ConvertFrom-Json
    $marker = [string]$ptr.marker
    $deadline = (Get-Date).AddMinutes(5)
    $root = $null
    $tries = 0
    while ($null -eq $root -and (Get-Date) -lt $deadline) {
        $tries++
        foreach ($d in @(Get-PSDrive -PSProvider FileSystem)) {
            try {
                $f = Join-Path ($d.Root) 'AutoUpdateTool.id'
                if (Test-Path -LiteralPath $f) {
                    if (([IO.File]::ReadAllText($f)).Trim() -eq $marker) { $root = $d.Root; break }
                }
                $f2 = Join-Path ($d.Root) ('AutoUpdateTool\AutoUpdateTool.id')
                if (Test-Path -LiteralPath $f2) {
                    if (([IO.File]::ReadAllText($f2)).Trim() -eq $marker) { $root = Join-Path $d.Root 'AutoUpdateTool'; break }
                }
            } catch { Write-ResumeLog ('drive ' + $d.Root + ' not readable: ' + $_.Exception.Message) }
        }
        if ($null -eq $root) { Start-Sleep -Seconds 10 }
    }
    if ($null -eq $root) {
        Write-ResumeLog ('stick not found within 5 minutes (' + $tries + ' scans)')
        Write-Host 'AutoUpdate Tool: insert the AutoUpdateTool stick, then sign out and back in to continue the run.'
        Start-Sleep -Seconds 30
        exit 0
    }
    $cmd = Join-Path $root 'Start-AutoUpdate.cmd'
    $extra = ''
    if (@($ptr.PSObject.Properties | ForEach-Object { $_.Name }) -contains 'dev_mode' -and [bool]$ptr.dev_mode) { $extra = ' -DevMode' }   # dev mode still needs dev\DEV_MODE on the stick
    Write-ResumeLog ('stick found at ' + $root + ' after ' + $tries + ' scan(s); launching ' + $cmd + ' -Auto -Resume' + $extra)
    & (Join-Path $env:SystemRoot 'System32\cmd.exe') /c ('"' + $cmd + '" -Auto -Resume' + $extra)
    Write-ResumeLog ('tool exited with ' + $LASTEXITCODE)
} catch {
    Write-ResumeLog ('ERROR ' + $_.Exception.GetType().FullName + ': ' + $_.Exception.Message + ' at line ' + $_.InvocationInfo.ScriptLineNumber)
    Write-Host ('AutoUpdate Tool resume failed: ' + $_.Exception.Message + ' (see ' + $log + ')')
    Start-Sleep -Seconds 30
    exit 1
}
