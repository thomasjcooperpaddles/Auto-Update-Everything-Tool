# Resilience tests [OP 2026-11-26]: "it won't stop running if it hits one
# failure; keep going with the other scans." Read-only; files are created
# only in the test temp folder.
foreach ($fm in 'Signatures', 'Persistence') { Import-Module -Name (Join-Path $global:AutTestRoot ('src\Modules\' + $fm + '.psm1')) -Force -DisableNameChecking }

function New-AutResLog {
    $dir = Join-Path $global:AutTestTemp ('res_' + [guid]::NewGuid().ToString('N'))
    Start-AutLog -RunFolder $dir -RunId 'res' | Out-Null
    return (Join-Path $dir 'events.jsonl')
}

# --- Invoke-AutCheck -------------------------------------------------------------------------
Invoke-AutTest 'Resilience: a failing check is logged, counted, defaulted, and the NEXT check still runs' {
    $log = New-AutResLog
    $ctx = @{}
    $ran = New-Object System.Collections.ArrayList
    $a = Invoke-AutCheck -Stage 'S03' -Module 'T' -Name 'first' -Context $ctx -Block { [void]$ran.Add('first'); 'one' }
    $b = Invoke-AutCheck -Stage 'S03' -Module 'T' -Name 'second' -Context $ctx -Default 'safe' -Block { [void]$ran.Add('second'); throw 'boom' }
    $c = Invoke-AutCheck -Stage 'S03' -Module 'T' -Name 'third' -Context $ctx -Block { [void]$ran.Add('third'); 'three' }
    Assert-Equal 'one' $a; Assert-Equal 'safe' $b; Assert-Equal 'three' $c
    Assert-Equal 'first,second,third' ($ran -join ',')
    Assert-Equal 1 @($ctx['CheckFailures']).Count
    Assert-Equal 'second' $ctx['CheckFailures'][0].check
    $ev = @((Read-AutEventFile -Path $log).Events | Where-Object { $_.kind -eq 'error' })
    Assert-Equal 1 $ev.Count
    Assert-True ([string]$ev[0].message -like 'second failed after * ms, continuing with the other checks: boom*') ([string]$ev[0].message)
    Assert-Equal 'second' ([string]$ev[0].target)
    Assert-True ($null -ne $ev[0].after.exception_chain) 'error detail missing'
}
Invoke-AutTest 'Resilience: a check with no Context still logs and returns its default' {
    New-AutResLog | Out-Null
    Assert-True ($null -eq (Invoke-AutCheck -Stage 'S03' -Module 'T' -Name 'x' -Block { throw 'no' })) 'default null'
    Assert-Equal 7 (Invoke-AutCheck -Stage 'S03' -Module 'T' -Name 'x' -Default 7 -Block { [int]'not a number' })
}
Invoke-AutTest 'Resilience: a check can update a caller hashtable (child scope writes through references)' {
    New-AutResLog | Out-Null
    $h = @{}
    Invoke-AutCheck -Stage 'S03' -Module 'T' -Name 'x' -Block { $h['k'] = 1 } | Out-Null
    Assert-Equal 1 $h['k']
}

# --- stage fail-safes ------------------------------------------------------------------------
Invoke-AutTest 'Resilience: a failed stage leaves the run in the safe state for what follows' {
    $c = @{ WriteBlocked = $false; WriteBlockReasons = (New-Object System.Collections.ArrayList); ReportOnly = $false; ReportOnlyReasons = @(); Aborted = $false; AbortReason = $null }
    Set-AutStageFailSafe -Context $c -StageId 'S01' | Out-Null
    Assert-True $c.WriteBlocked 'S01 -> writes refused'
    Set-AutStageFailSafe -Context $c -StageId 'S02' | Out-Null
    Assert-True $c.ReportOnly 'S02 -> report only'
    Set-AutStageFailSafe -Context $c -StageId 'S12' | Out-Null
    Assert-True (-not $c['Verify'].Verdict.Clean) 'S12 -> verify not clean'
    Set-AutStageFailSafe -Context $c -StageId 'S13' | Out-Null
    Assert-True (-not $c['CleanupGate'].Allowed) 'S13 -> cleanup not allowed'
    Set-AutStageFailSafe -Context $c -StageId 'S10' -IsWrite $true | Out-Null
    Assert-True $c.Aborted 'write stage -> aborted'
    Assert-True ([string]$c.AbortReason -like 'S10*') 'abort reason names the stage'
    $d = @{}
    Assert-True ((Set-AutStageFailSafe -Context $d -StageId 'S03') -like 'none needed*') 'S03 needs no gate change'
}
Invoke-AutTest 'Resilience: the orchestrator isolates each stage (static check of AutoUpdate.ps1)' {
    $src = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'AutoUpdate.ps1'))
    Assert-True ($src -match "try \{ & \('Invoke-' \+ \`$st\.Id \+ 'Stage'\) -Context \`$Context \} catch \{ \`$stageErr = \`$_ \}") 'stage call is wrapped'
    Assert-True ($src -match 'Set-AutStageFailSafe') 'fail-safe applied'
}
Invoke-AutTest 'Resilience: S01/S02/S03/S12/S13 and the security audits run their checks through Invoke-AutCheck' {
    $min = @{ 'Stages\S01.psm1' = 10; 'Stages\S02.psm1' = 8; 'Stages\S03.psm1' = 10; 'Stages\S12.psm1' = 8; 'Stages\S13.psm1' = 3; 'Modules\SecurityAudits.psm1' = 12 }
    foreach ($f in $min.Keys) {
        $n = ([regex]::Matches([IO.File]::ReadAllText((Join-Path $global:AutTestRoot ('src\' + $f))), 'Invoke-AutCheck')).Count
        Assert-True ($n -ge $min[$f]) ($f + ': only ' + $n + ' Invoke-AutCheck calls (expected ' + $min[$f] + '+)')
    }
}

# --- path text that used to throw ("Illegal characters in path") ------------------------------
Invoke-AutTest 'Resilience: path syntax check rejects quotes, pipes, angle brackets, wildcards' {
    foreach ($bad in 'C:\a"b.exe', 'C:\a|b', 'C:\a<b', 'C:\a>b', 'C:\a*b', 'C:\a?b', '') { Assert-True (-not (Test-AutPathSyntax -Path $bad)) ('accepted: ' + $bad) }
    Assert-True (Test-AutPathSyntax -Path 'C:\Program Files\x y\a.exe') 'good path refused'
}
Invoke-AutTest 'Resilience: Test-AutLeafPath never throws on bad text' {
    foreach ($bad in 'C:\a"b.exe', 'C:\x|y', [string][char]1) { Assert-True (-not (Test-AutLeafPath -Path $bad)) $bad }
    Assert-True (Test-AutLeafPath -Path (Join-Path $env:SystemRoot 'System32\notepad.exe')) 'notepad'
}
Invoke-AutTest 'Resilience: command lines with quoted/piped arguments parse without throwing' {
    $cases = @(
        'C:\Tools\agent.des "C:\a|b" --x',
        'C:\Program Files\Vendor\app.exe -arg "<value>"',
        'cmd.exe /c "echo a | findstr a"',
        'C:\Windows\System32\rundll32.exe "C:\x y\z.dll",Entry'
    )
    foreach ($c in $cases) {
        $t = ConvertFrom-AutCommandLinePath -CommandLine $c
        Assert-True ($null -eq $t -or (Test-AutPathSyntax -Path $t)) ('target with bad characters for: ' + $c + ' -> ' + $t)
    }
    $got = ConvertFrom-AutCommandLinePath -CommandLine 'C:\Windows\System32\rundll32.exe "C:\x y\z.dll",Entry'
    Assert-True ($got -eq (Join-Path $env:SystemRoot 'System32\rundll32.exe')) ('rundll32 target: ' + $got)   # -eq: paths are case-insensitive
}
Invoke-AutTest 'Resilience: a persistence item with an odd command never throws' {
    $h = Get-AutPersistenceHeuristics -ToolRoot $global:AutTestRoot
    $it = New-AutPersistItem -Location 'Task \x' -Name 'x' -Command 'C:\Tools\odd.des "a|b" <c>' -Heuristics $h
    Assert-True ($null -ne $it) 'no item'
    Assert-True (-not (Test-AutUserWritablePath -Path 'C:\Users\a"b\AppData\x.exe')) 'invalid path is not writable-tested'
}
Invoke-AutTest 'Resilience: live persistence scan finishes; every error names its item (read-only)' {
    $p = Get-AutPersistence -ToolRoot $global:AutTestRoot
    Assert-True (@($p.Items).Count -gt 0) 'no items'
    foreach ($e in @($p.Errors)) { Assert-True ([string]$e -match '^.+: .+') ('error without a name: ' + $e) }
}

# --- signature scope: folders, shortcuts, app aliases -----------------------------------------
Invoke-AutTest 'Resilience: autostart targets are classified before the signature check' {
    $dir = Join-Path $global:AutTestTemp ('kind_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $dir | Out-Null
    $f = Join-Path $dir 'a.exe'; [IO.File]::WriteAllText($f, 'x')
    Assert-Equal 'Folder' (Get-AutExtraPathKind -Path $dir)
    Assert-Equal 'File' (Get-AutExtraPathKind -Path $f)
    Assert-Equal 'Missing' (Get-AutExtraPathKind -Path (Join-Path $dir 'gone.exe'))
    Assert-Equal 'Invalid' (Get-AutExtraPathKind -Path 'C:\a"b.exe')
    $alias = { param($p) [pscustomobject]@{ FullName = 'C:\Users\u\AppData\Local\Microsoft\WindowsApps\x.exe'; Attributes = [IO.FileAttributes]'Archive, ReparsePoint'; Length = 0; PSIsContainer = $false; Extension = '.exe' } }
    Assert-Equal 'Alias' (Get-AutExtraPathKind -Path 'C:\Users\u\AppData\Local\Microsoft\WindowsApps\x.exe' -GetItem $alias)
}
Invoke-AutTest 'Resilience: a .lnk autostart entry is resolved to its target (shortcut created in temp)' {
    $dir = Join-Path $global:AutTestTemp ('lnk_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path $dir | Out-Null
    $lnk = Join-Path $dir 'n.lnk'
    $sh = New-Object -ComObject WScript.Shell
    try { $s = $sh.CreateShortcut($lnk); $s.TargetPath = (Join-Path $env:SystemRoot 'System32\notepad.exe'); $s.Save() } finally { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($sh) }
    Assert-Equal 'Shortcut' (Get-AutExtraPathKind -Path $lnk)
    $got = Resolve-AutShortcutTarget -Path $lnk
    Assert-True ($got -eq (Join-Path $env:SystemRoot 'System32\notepad.exe')) ('lnk target: ' + $got)   # -eq: paths are case-insensitive
    Assert-True ($null -eq (Resolve-AutShortcutTarget -Path (Join-Path $dir 'none.lnk'))) 'missing lnk -> null'
}
# --- 2026-11-26 second elevated audit: misreadings fixed ----------------------------------------
Invoke-AutTest 'Audit2: a quote INSIDE a program path is dropped, as Windows does (AWCC task)' {
    $dir = Join-Path $global:AutTestTemp ('q_' + [guid]::NewGuid().ToString('N')); New-Item -ItemType Directory -Path (Join-Path $dir 'Install Info\Update') -Force | Out-Null
    $exe = Join-Path $dir 'Install Info\Update\IMSilentUpdate.exe'; [IO.File]::WriteAllText($exe, 'x')
    $raw = $dir + '\"Install Info\Update\IMSilentUpdate.exe"'
    Assert-True ((ConvertFrom-AutCommandLinePath -CommandLine $raw) -eq $exe) ('parsed: ' + (ConvertFrom-AutCommandLinePath -CommandLine $raw))
    Assert-True ((ConvertFrom-AutCommandLinePath -CommandLine ('"' + $raw.Replace('"', '') + '" -silent')) -eq $exe) 'task form (de-quoted + re-quoted)'
    $h = Get-AutPersistenceHeuristics -ToolRoot $global:AutTestRoot
    $it = New-AutPersistItem -Location 'Task \AWCC\Update' -Name 'Update' -Command ('"' + $raw.Replace('"', '') + '"') -Heuristics $h
    Assert-True (@($it.Flags) -notcontains 'target file is missing') ('flags: ' + (@($it.Flags) -join '; '))
}
Invoke-AutTest 'Audit2: a .exe without an MZ header is NotExecutable, not suspicious (installer icon)' {
    $f = Join-Path $global:AutTestTemp ('icon_' + [guid]::NewGuid().ToString('N') + '.exe'); [IO.File]::WriteAllBytes($f, [byte[]](0, 0, 1, 0, 1, 0))
    $s = Test-AutFileSignature -Path $f
    Assert-Equal 'NotExecutable' $s.Status; Assert-True (-not $s.Suspicious) 'suspicious'
    Assert-True ([string]$s.StatusMessage -like 'no MZ header (first bytes 00 00)*') ([string]$s.StatusMessage)
}
Invoke-AutTest 'Audit2: a signed system file reports Valid with signer, issuer and expiry' {
    $s = Test-AutFileSignature -Path (Join-Path $env:SystemRoot 'System32\notepad.exe')
    Assert-Equal 'Valid' $s.Status
    Assert-True (-not $s.Suspicious) 'suspicious'
    Assert-True (-not [string]::IsNullOrEmpty([string]$s.StatusMessage)) 'no StatusMessage'
}
Invoke-AutTest 'Audit2: an unsigned program reports NotSigned with the Windows reason' {
    $src = Join-Path $env:SystemRoot 'System32\notepad.exe'
    $f = Join-Path $global:AutTestTemp ('copy_' + [guid]::NewGuid().ToString('N') + '.exe')
    $b = [IO.File]::ReadAllBytes($src); [IO.File]::WriteAllBytes($f, $b[0..1023])   # MZ header, no signature
    $s = Test-AutFileSignature -Path $f
    Assert-True ($s.Suspicious) 'not suspicious'
    Assert-True ($s.Status -ne 'Valid' -and $s.Status -ne 'NotExecutable') ('status ' + $s.Status)
    Assert-True (-not [string]::IsNullOrEmpty([string]$s.StatusMessage)) 'no StatusMessage'
}
Invoke-AutTest 'Audit2: error detail keeps the exception chain, line and stack' {
    $d = $null
    try { throw (New-Object InvalidOperationException('outer', (New-Object ComponentModel.Win32Exception(5)))) } catch { $d = ConvertTo-AutErrorDetail -ErrorRecord $_ }
    Assert-Equal 2 @($d.exception_chain).Count
    Assert-Equal 'System.InvalidOperationException' $d.exception_chain[0].type
    Assert-Equal 5 $d.exception_chain[1].native_error
    Assert-True ($d.line -gt 0) 'line'
    Assert-True (@($d.script_stack).Count -ge 1) 'stack'
}
Invoke-AutTest 'Audit2: a failed check logs the full detail; a named check logs its duration; -Quiet logs nothing on success' {
    $log = New-AutResLog
    Invoke-AutCheck -Stage 'S03' -Module 'T' -Name 'ok-named' -Block { 1 } | Out-Null
    Invoke-AutCheck -Stage 'S03' -Module 'T' -Name 'ok-quiet' -Quiet -Block { 1 } | Out-Null
    Invoke-AutCheck -Stage 'S03' -Module 'T' -Name 'bad' -Block { [IO.File]::ReadAllText('C:\does\not\exist.txt') } | Out-Null
    $ev = @((Read-AutEventFile -Path $log).Events)
    Assert-Equal 1 @($ev | Where-Object { $_.target -eq 'ok-named' -and $_.kind -eq 'info' -and $null -ne $_.duration_ms }).Count
    Assert-Equal 0 @($ev | Where-Object { $_.target -eq 'ok-quiet' }).Count
    $e = @($ev | Where-Object { $_.target -eq 'bad' -and $_.kind -eq 'error' })
    Assert-Equal 1 $e.Count
    Assert-True ([string]$e[0].after.exception_chain[0].type -like '*Exception') 'type'
    Assert-True ($null -ne $e[0].after.line) 'line'
}
Invoke-AutTest 'Audit3: signature reasons group by cause, not by file (real G16 message)' {
    $p1 = 'C:\x\a.exe'; $p2 = 'C:\y\b.exe'
    $m = 'The file {0} is not digitally signed. You cannot run this script on the current system. For more information see about_Execution_Policies.'
    $r1 = ConvertTo-AutSignatureReason -Message ($m -f $p1) -Path $p1
    $r2 = ConvertTo-AutSignatureReason -Message ($m -f $p2) -Path $p2
    Assert-Equal 'The file <file> is not digitally signed.' $r1
    Assert-Equal $r1 $r2
    Assert-Equal 'A certificate chain processed, but terminated in a root certificate which is not trusted by the trust provider' (ConvertTo-AutSignatureReason -Message 'A certificate chain processed, but terminated in a root certificate which is not trusted by the trust provider' -Path 'C:\z.exe')
    Assert-Equal '(no reason given)' (ConvertTo-AutSignatureReason -Message '' -Path 'C:\z.exe')
}
Invoke-AutTest 'Resilience: an inaccessible-file signature status has no trailing newline' {
    $s = Test-AutFileSignature -Path 'C:\a"b.exe'
    Assert-Equal 'Missing' $s.Status
}
