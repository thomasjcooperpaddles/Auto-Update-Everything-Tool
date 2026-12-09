# Assert.psm1 - minimal test harness (roadmap P0.13).
# [R 2026-11-25, p00 P0.13] Pester 3.4 is inbox (verified on the G16
# 2026-11-26) but Pester 3 and 5 assertion syntax are incompatible; this
# small harness removes that dependency and installs nothing.
# [OP 2026-11-26] "log every detail": each result keeps its file, duration,
# exception type, inner exceptions, the failing line and the script stack, so
# Run-Tests can write a full results file next to the console output.

Set-StrictMode -Version 2.0

$script:Results = New-Object System.Collections.ArrayList
$script:CurrentFile = $null

function Set-AutTestFile { param([string]$Name) $script:CurrentFile = $Name }

function Get-AutErrorDetail {
    # Every detail of one ErrorRecord, for logs: type, message, inner chain,
    # failing line, position and the PowerShell script stack.
    param([Parameter(Mandatory = $true)]$ErrorRecord)
    $chain = New-Object System.Collections.ArrayList
    $e = $ErrorRecord.Exception
    while ($null -ne $e) {
        $hr = $null; try { $hr = ('0x{0:X8}' -f $e.HResult) } catch { $hr = $null }
        [void]$chain.Add([ordered]@{ type = $e.GetType().FullName; message = [string]$e.Message; hresult = $hr })
        $e = $e.InnerException
    }
    $ii = $ErrorRecord.InvocationInfo
    $target = $null
    if ($null -ne $ErrorRecord.TargetObject) { $target = [string]$ErrorRecord.TargetObject; if ($target.Length -gt 500) { $target = $target.Substring(0, 500) + '...' } }
    return [ordered]@{
        exception_chain = $chain.ToArray()
        category = [string]$ErrorRecord.CategoryInfo
        fully_qualified_id = [string]$ErrorRecord.FullyQualifiedErrorId
        target_object = $target
        script = $(if ($null -ne $ii) { [string]$ii.ScriptName } else { $null })
        line = $(if ($null -ne $ii) { [int]$ii.ScriptLineNumber } else { $null })
        line_text = $(if ($null -ne $ii -and $ii.Line) { ([string]$ii.Line).Trim() } else { $null })
        script_stack = [string]$ErrorRecord.ScriptStackTrace
    }
}

function Invoke-AutTest {
    param([Parameter(Mandatory = $true)][string]$Name, [Parameter(Mandatory = $true)][scriptblock]$Body)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        & $Body
        $sw.Stop()
        [void]$script:Results.Add([pscustomobject]@{ Name = $Name; File = $script:CurrentFile; Passed = $true; Message = $null; DurationMs = [int64]$sw.ElapsedMilliseconds; Detail = $null })
        Write-Host ('  PASS ' + $Name + ' (' + $sw.ElapsedMilliseconds + ' ms)')
    } catch {
        $sw.Stop()
        $d = Get-AutErrorDetail -ErrorRecord $_
        [void]$script:Results.Add([pscustomobject]@{ Name = $Name; File = $script:CurrentFile; Passed = $false; Message = $_.Exception.Message; DurationMs = [int64]$sw.ElapsedMilliseconds; Detail = $d })
        Write-Host ('  FAIL ' + $Name + ' :: ' + $_.Exception.Message)
        Write-Host ('       at ' + $d.script + ':' + $d.line + '  ' + $d.line_text)
        foreach ($s in @(([string]$d.script_stack) -split "`r?`n" | Where-Object { $_ } | Select-Object -First 6)) { Write-Host ('       ' + $s) }
    }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Because = '')
    if (-not ($Expected -ceq $Actual)) {
        $et = $(if ($null -eq $Expected) { 'null' } else { $Expected.GetType().Name }); $at = $(if ($null -eq $Actual) { 'null' } else { $Actual.GetType().Name })
        throw ('expected [' + [string]$Expected + '] (' + $et + ') got [' + [string]$Actual + '] (' + $at + ') ' + $Because)
    }
}

function Assert-True {
    param($Condition, [string]$Because = '')
    if (-not $Condition) { throw ('condition was false ' + $Because) }
}

function Assert-Throws {
    param([Parameter(Mandatory = $true)][scriptblock]$Body, [string]$Like = '*')
    $threw = $false
    try { & $Body } catch {
        $threw = $true
        if ($_.Exception.Message -notlike $Like) { throw ('threw [' + $_.Exception.Message + '] which is not like [' + $Like + ']') }
    }
    if (-not $threw) { throw 'expected an exception, none was thrown' }
}

function Get-AutTestResults { return $script:Results.ToArray() }
function Reset-AutTestResults { $script:Results.Clear() }

Export-ModuleMember -Function Invoke-AutTest, Assert-Equal, Assert-True, Assert-Throws, Get-AutTestResults, Reset-AutTestResults, Set-AutTestFile, Get-AutErrorDetail
