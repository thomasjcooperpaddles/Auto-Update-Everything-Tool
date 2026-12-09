# Static.Tests.ps1 - the static bug checks (build\Static.psm1) must (1) catch seeded
# faults and (2) find nothing in the real tree. Added 2026-12-01 (bug check after
# repeated VM-cycle faults). The module is imported here, not dot-sourced.

Import-Module -Name (Join-Path $global:AutTestRoot 'build\Static.psm1') -Force -DisableNameChecking

function New-AutStaticSeedTree {
    $d = Join-Path $global:AutTestTemp ('static_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path (Join-Path $d 'src') -Force | Out-Null
    $psm1 = @'
function Get-AutFoo { param([Parameter(Mandatory = $true)][string]$Name, [int]$Count) return ($Name + $Count) }
function Get-AutHidden { return 1 }
function Get-AutReadsTypo { param($p) $x = 1; return ($x + $p + $typoVariable) }
function Get-AutFine { param($p) $x = $p; foreach ($i in 1..2) { $x += $i }; return $x }
Export-ModuleMember -Function Get-AutFoo, Get-AutReadsTypo, Get-AutFine
'@
    $ps1 = @'
Get-AutFoo -Name 'a' -Count 1
Get-AutFoo -Name 'a' -Bogus 2
Get-AutFoo
Get-AutHidden
Get-AutMissing -X 1
Get-ChildItem -NoSuchSwitch
'@
    [IO.File]::WriteAllText((Join-Path $d 'src\Seed.psm1'), $psm1, (New-Object Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText((Join-Path $d 'src\Caller.ps1'), $ps1, (New-Object Text.UTF8Encoding($false)))
    return $d
}

Invoke-AutTest 'Static checks: seeded faults are all found (the checker itself works)' {
    $d = New-AutStaticSeedTree
    $calls = @(Test-AutStaticCalls -Root $d)
    Assert-True (@($calls | Where-Object { $_ -match 'unknown parameter.*Get-AutFoo -Bogus' }).Count -eq 1) 'bad parameter not found'
    Assert-True (@($calls | Where-Object { $_ -match 'missing mandatory.*Get-AutFoo needs -Name' }).Count -eq 1) 'missing mandatory not found'
    Assert-True (@($calls | Where-Object { $_ -match 'not exported.*Get-AutHidden' }).Count -eq 1) 'unexported function not found'
    Assert-True (@($calls | Where-Object { $_ -match 'undefined function.*Get-AutMissing' }).Count -eq 1) 'undefined function not found'
    Assert-Equal 4 $calls.Count ('exactly the 4 seeded call faults, got: ' + ($calls -join ' || '))
    $vars = @(Test-AutStaticVars -Root $d)
    Assert-Equal 1 $vars.Count ('exactly the seeded variable fault, got: ' + ($vars -join ' || '))
    Assert-True ($vars[0] -match 'typoVariable') 'wrong variable reported'
    $cm = @(Test-AutStaticCmdlets -Root $d)
    Assert-Equal 1 $cm.Count ('exactly the seeded cmdlet parameter fault, got: ' + ($cm -join ' || '))
    Assert-True ($cm[0] -match 'NoSuchSwitch') 'wrong cmdlet parameter reported'
}
Invoke-AutTest 'Static checks: every call, variable and cmdlet parameter in the real tree resolves' {
    $r = @(Test-AutStaticCalls -Root $global:AutTestRoot) + @(Test-AutStaticVars -Root $global:AutTestRoot) + @(Test-AutStaticCmdlets -Root $global:AutTestRoot)
    Assert-Equal 0 $r.Count ('static issues: ' + ($r -join ' || '))
}
