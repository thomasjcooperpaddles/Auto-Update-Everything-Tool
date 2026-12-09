# Regression tests for the bugs found in the 2026-11-26 line-by-line review.
$ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$cmdExe = Join-Path $env:SystemRoot 'System32\cmd.exe'

Invoke-AutTest 'R1 Exec: background child holding the pipe does not hang the tool' {
    # cmd exits at once but leaves ping (8 s) holding stdout.
    $r = Invoke-AutTool -FilePath $cmdExe -ArgumentList @('/c', 'start /b ping -n 9 127.0.0.1 >nul & echo parent-done') -Name 'pipeheld' -TimeoutSec 60 -DrainTimeoutSec 2
    Assert-True ($r.DurationMs -lt 6000) ('took ' + $r.DurationMs + ' ms')
    Assert-True $r.StreamsIncomplete 'StreamsIncomplete not flagged'
    Assert-True ($r.StdOut -match 'parent-done') ('output before the drain deadline was lost: [' + $r.StdOut + ']')
    Assert-Equal 0 $r.ExitCode
}

Invoke-AutTest 'R1 Exec: normal tool still reports StreamsIncomplete = false' {
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', 'Write-Output ok') -Name 'normal' -TimeoutSec 60
    Assert-True (-not $r.StreamsIncomplete) 'flagged incomplete'
    Assert-True ($r.StdOut -match 'ok') 'output missing'
}

Invoke-AutTest 'R2 Guard: declined-UAC text match works without an InnerException' {
    # Reproduce the exact 5.1 shape: InvalidOperationException, message only.
    $cancelText = (New-Object System.ComponentModel.Win32Exception(1223)).Message
    $ex = New-Object System.InvalidOperationException('This command cannot be run due to the error: ' + $cancelText + '.')
    Assert-True ($null -eq (Find-AutWin32Exception -Exception $ex)) 'test setup: should have no Win32Exception'
    Assert-True ($ex.Message.Contains($cancelText)) 'cancel text not found'
}

# NOTE: Invoke-AutSelfElevate is NOT called in any test: it raises a real UAC
# prompt on the operator's screen (this happened once on 2026-11-26 before
# the test was removed). The live check is acceptance test A0.3.

Invoke-AutTest 'R3 Log: absent text fields are JSON null, not ""' {
    $dir = Join-Path $global:AutTestTemp ('reg_log_' + [guid]::NewGuid().ToString('N'))
    Start-AutLog -RunFolder $dir -RunId 'r' | Out-Null
    Write-AutEvent -Stage 'S00' -Module 'T' -Kind 'info' -Message 'm' | Out-Null
    $line = [IO.File]::ReadAllLines((Join-Path $dir 'events.jsonl'))[0]
    Assert-True ($line.Contains('"target":null')) $line
    Assert-True ($line.Contains('"method":null')) $line
    Assert-True ($line.Contains('"message":"m"')) $line
}

Invoke-AutTest 'R4 Exec: exit-code map accepts signed, unsigned and hex keys' {
    Assert-Equal ([uint32]2316632107) (ConvertTo-AutUInt32Code -Code (-1978335189))
    Assert-Equal ([uint32]2316632107) (ConvertTo-AutUInt32Code -Code 0x8A15002B)
    Assert-Equal ([uint32]3010) (ConvertTo-AutUInt32Code -Code 3010)
    $r = Invoke-AutTool -FilePath $ps -ArgumentList @('-NoProfile', '-Command', 'exit -1978335189') -Name 'signedkey' -TimeoutSec 60 -ExitCodeMap @{ -1978335189 = 'signed key matched' }
    Assert-Equal 'signed key matched' $r.Meaning
}

Invoke-AutTest 'R5 State: trailing dots and unsafe characters are removed from keys' {
    Assert-Equal 'ABC' (ConvertTo-AutSafeName -Value 'ABC...')
    Assert-Equal 'A_B_C' (ConvertTo-AutSafeName -Value ' A/B C ')
    Assert-Equal '_' (ConvertTo-AutSafeName -Value '...')
}

Invoke-AutTest 'R6 State: a leftover .tmp (crash mid-write) is recovered on read' {
    $p = Join-Path $global:AutTestTemp ('reg_tmp_' + [guid]::NewGuid().ToString('N') + '.json')
    [IO.File]::WriteAllText($p + '.tmp', '{"a":7}', (New-Object Text.UTF8Encoding($false)))
    $r = Read-AutStateFile -Path $p
    Assert-True $r.Exists 'not recovered'
    Assert-Equal 7 ([int]$r.Data.a)
    Assert-True (-not (Test-Path -LiteralPath ($p + '.tmp'))) '.tmp still present'
}

Invoke-AutTest 'R7 State: identity.json missing a property does not throw' {
    $root = Join-Path $global:AutTestTemp ('reg_id_' + [guid]::NewGuid().ToString('N'))
    $dir = Join-Path $root 'state\machines\SN-Q'
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    [IO.File]::WriteAllText((Join-Path $dir 'identity.json'), '{"key":"SN-Q"}', (New-Object Text.UTF8Encoding($false)))
    $id = [pscustomobject]@{ Key = 'SN-Q'; Source = 'BiosSerial'; Manufacturer = 'M'; Model = 'X'; Hostname = 'h' }
    $d = Get-AutMachineStateDir -ToolRoot $root -Identity $id
    Assert-True $d.Collision 'incomplete identity should count as a different machine'
}

Invoke-AutTest 'R8 State: two corrupt renames in the same second do not collide' {
    $p = Join-Path $global:AutTestTemp ('reg_c_' + [guid]::NewGuid().ToString('N') + '.json')
    [IO.File]::WriteAllText($p, '{ bad', (New-Object Text.UTF8Encoding($false)))
    $a = Read-AutStateFile -Path $p
    [IO.File]::WriteAllText($p, '{ bad', (New-Object Text.UTF8Encoding($false)))
    $b = Read-AutStateFile -Path $p
    Assert-True ($a.RenamedTo -ne $b.RenamedTo) 'same rename target'
    Assert-True ((Test-Path -LiteralPath $a.RenamedTo) -and (Test-Path -LiteralPath $b.RenamedTo)) 'a renamed file is missing'
}

# [Bug 2026-11-26] An existing registry key with no values makes
# Get-ItemProperty return $null, and "$x.PSObject.Properties.Name" throws
# under StrictMode for $null or an object with no properties (real case:
# HKCU\Software\Policies\Microsoft\Windows\CloudContent on the G16 broke S03).
Invoke-AutTest 'Regression: Get-AutPropertyNames is safe for $null, {} and empty registry keys' {
    Assert-Equal 0 @(Get-AutPropertyNames $null).Count
    Assert-Equal 0 @(Get-AutPropertyNames (New-Object psobject)).Count
    Assert-Equal 0 @(Get-AutPropertyNames ('{}' | ConvertFrom-Json)).Count
    Assert-Equal 2 @(Get-AutPropertyNames ([pscustomobject]@{ a = 1; b = 2 })).Count
}
Invoke-AutTest 'Regression: no module reads ".PSObject.Properties.Name" directly any more' {
    $hits = @(Get-ChildItem -LiteralPath (Join-Path $global:AutTestRoot 'src') -Recurse -File | Where-Object { $_.Extension -eq '.psm1' } | ForEach-Object { $f = $_; [IO.File]::ReadAllLines($f.FullName) | Where-Object { $_ -match '\.PSObject\.Properties\.Name' -and $_ -notmatch '^\s*#' } | ForEach-Object { $f.Name + ': ' + $_.Trim() } })
    Assert-Equal 0 $hits.Count ($hits -join ' | ')
}

Invoke-AutTest 'Hang guard: stages run the WUA search only as one timed search (-Type All)' {
    foreach ($st in 'S03', 'S12') {
        $txt = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot ('src\Stages\' + $st + '.psm1')))
        $calls = @([regex]::Matches($txt, 'Search-AutUpdates -(?!ErrorAction)[^\r\n]*') | ForEach-Object { $_.Value })
        Assert-True ($calls.Count -ge 1) ($st + ': no search')
        foreach ($c in $calls) { Assert-True ($c -match '-Type All') ($st + ': ' + $c) }
        Assert-True ($txt -match 'Invoke-AutTimedBlock') ($st + ': no time limit')
    }
}

# [Fix 2026-12-06, VM AUT-Win11-Test2 20261206-004222] PS 5.1 ConvertFrom-Json returns a JSON
# array as ONE object: the app installer read the 149-app plan as 1 element and installed nothing.
Invoke-AutTest 'Regression: app-build scripts flatten ConvertFrom-Json arrays (PS 5.1 nesting)' {
    $json = '[{"id":"a"},{"id":"b"},{"id":"c"}]'
    $raw = $json | ConvertFrom-Json
    $plan = @(); foreach ($pe in $raw) { $plan += $pe }
    Assert-Equal 3 $plan.Count
    Assert-Equal 'b' $plan[1].id
    foreach ($n in 'Install-AutTestApps.ps1', 'New-AutAppsSnapshot.ps1') {
        $txt = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot ('dev\vm\apps\' + $n)))
        Assert-True ($txt -notmatch '@\(\[IO\.File\]::ReadAllText\([^)]*\)\s*\|\s*ConvertFrom-Json\)') ($n + ': nested-array pattern is back')
    }
}

# [Fix 2026-12-06, research R10] break.ps1 scenario 23 piped ConvertFrom-Json straight into
# Where-Object: in PS 5.1 the filter saw the whole array once, so the "first older app" was all apps.
Invoke-AutTest 'Regression: no script filters ConvertFrom-Json output without unrolling it first (PS 5.1)' {
    $raw = '[{"id":"a","older":true},{"id":"b","older":false}]'
    $one = @($raw | ConvertFrom-Json | ForEach-Object { $_ } | Where-Object { $_.older }) | Select-Object -First 1
    Assert-Equal 'a' $one.id
    $bad = New-Object System.Collections.ArrayList
    foreach ($f in @(Get-ChildItem -LiteralPath $global:AutTestRoot -Recurse -File -Include '*.ps1', '*.psm1' | Where-Object { $_.FullName -notmatch '\\tests\\' })) {
        $i = 0
        foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
            $i++
            if ($line -match 'ConvertFrom-Json\s*\|\s*(Where-Object|Select-Object|Sort-Object|Group-Object|Measure-Object)\b') { [void]$bad.Add($f.Name + ':' + $i) }
        }
    }
    Assert-Equal 0 $bad.Count ('ConvertFrom-Json piped straight into a filter: ' + ($bad -join ', '))
}

# [Fix 2026-12-06, VM AUT-Win11-Test2 a0 00:59] the installer's [string]$Plan parameter and its
# `$plan = @(...)` list were the same variable (names are case-insensitive): the list became a string.
Invoke-AutTest 'Regression: Install-AutTestApps.ps1 has no local variable named like a parameter' {
    $f = Join-Path $global:AutTestRoot 'dev\vm\apps\Install-AutTestApps.ps1'
    $tokens = $null; $errs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($f, [ref]$tokens, [ref]$errs)
    $params = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath.ToLowerInvariant() })
    $assigned = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true) | ForEach-Object { $_.Left } | Where-Object { $_ -is [System.Management.Automation.Language.VariableExpressionAst] } | ForEach-Object { $_.VariablePath.UserPath.ToLowerInvariant() })
    $clash = @($assigned | Where-Object { $params -contains $_ })
    Assert-Equal 0 $clash.Count ('assigned parameter name(s): ' + ($clash -join ','))
}

# [2026-12-06, D: fault] operator: "only one single vm at a time ... ram to 16gb again".
Invoke-AutTest 'Harness: one test VM only, 16 GB, host disk-error guard wired in' {
    Import-Module -Name (Join-Path $global:AutTestRoot 'dev\vm\AutVm.psm1') -Force -DisableNameChecking
    $threw = $false; try { Assert-AutSingleTestVm -Vm 'AUT-Win11-Test2' } catch { $threw = ($_.Exception.Message -match 'only ONE test VM') }
    Assert-True $threw 'a second test VM name must be refused'
    $threw = $false; try { Assert-AutSingleTestVm -Vm 'AUT-Win11-Home' } catch { $threw = ($_.Exception.Message -match 'BASELINE') }
    Assert-True $threw 'the baseline must be refused'
    $e = Get-AutHostDiskErrors -Since ([DateTime]::Now.AddMinutes(5))
    Assert-Equal 0 $e.Count 'no events can come from the future'
    $vm = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'dev\vm\AutVm.psm1'))
    Assert-True ($vm -match '\[int\]\$MemoryMb = 16384') 'Reset-AutTestVm default must be 16384 MB'
    Assert-True ($vm -match 'stornvme' -and $vm -match '11, 129') 'disk guard must watch stornvme 11/129'
    $cy = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'dev\vm\Invoke-AutVmCycle.ps1'))
    Assert-True ($cy -match "'--memory', '16384'") 'cycle must set a powered-off snapshot to 16 GB'
    $pl = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'dev\vm\Invoke-AutPlanLoop.ps1'))
    Assert-True ($pl -match 'Assert-AutSingleTestVm -Vm \$Vm' -and $pl -match 'Stop-AutOnHostDiskError') 'plan loop must enforce one VM and the disk guard'
    $wa = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'dev\vm\live\Watch-AutVmLive.ps1'))
    Assert-True ($wa -match 'Stop-AutOnHostDiskError') 'watcher must run the disk guard every poll'
    foreach ($n in 'Invoke-AutVmCycle.ps1', 'broken\New-AutBrokenSnapshot.ps1', 'apps\New-AutAppsSnapshot.ps1') {
        Assert-True (([IO.File]::ReadAllText((Join-Path $global:AutTestRoot ('dev\vm\' + $n)))) -match 'Assert-AutSingleTestVm -Vm \$Vm') ($n + ' must refuse a second VM')
    }
}

# [2026-12-06 handover bug] "-File ... -WaitForPids 16488,4760" bound to [int[]] as ONE number,
# then the fix assigned an array back to the [string] parameter (text again). Every dev\vm
# script: no array assigned to a scalar-typed parameter.
Invoke-AutTest 'Regression: dev\vm scripts never assign an array to a scalar-typed parameter' {
    $bad = New-Object System.Collections.ArrayList
    foreach ($f in @(Get-ChildItem (Join-Path $global:AutTestRoot 'dev\vm') -Recurse -Filter *.ps1)) {
        $tokens = $null; $errs = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errs)
        if ($null -eq $ast.ParamBlock) { continue }
        $scalar = @{}
        foreach ($pa in $ast.ParamBlock.Parameters) { if ($pa.StaticType -in @([string], [int], [double], [bool], [int64])) { $scalar[$pa.Name.VariablePath.UserPath.ToLowerInvariant()] = $true } }
        foreach ($as in @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true))) {
            if ($as.Left -isnot [System.Management.Automation.Language.VariableExpressionAst]) { continue }
            $nm = $as.Left.VariablePath.UserPath.ToLowerInvariant()
            if ($scalar.ContainsKey($nm) -and $as.Right.Extent.Text -match '^\s*@\(') { [void]$bad.Add($f.Name + ': $' + $nm) }
        }
    }
    Assert-Equal 0 $bad.Count ('array assigned to a scalar parameter: ' + ($bad -join '; '))
}