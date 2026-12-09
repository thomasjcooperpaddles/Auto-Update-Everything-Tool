# State.psm1 tests.

Invoke-AutTest 'State: junk serials rejected' {
    foreach ($j in @('', '   ', 'To be filled by O.E.M.', 'default STRING', '0000000', 'System Serial Number')) {
        Assert-True (Test-AutJunkId -Value $j -Kind Serial) ('not rejected: [' + $j + ']')
    }
    Assert-True (-not (Test-AutJunkId -Value 'ABC1234' -Kind Serial)) 'real serial rejected'
}
Invoke-AutTest 'State: junk UUIDs rejected' {
    Assert-True (Test-AutJunkId -Value '00000000-0000-0000-0000-000000000000' -Kind Uuid) 'zeros'
    Assert-True (Test-AutJunkId -Value 'ffffffff-ffff-ffff-ffff-ffffffffffff' -Kind Uuid) 'all F'
    Assert-True (Test-AutJunkId -Value '03000200-0400-0500-0006-000700080009' -Kind Uuid) 'AMI placeholder'
    Assert-True (-not (Test-AutJunkId -Value '4C4C4544-0042-3510-8051-B2C04F4E5A33' -Kind Uuid)) 'real UUID rejected'
}
Invoke-AutTest 'State: machine key on this machine is sourced and folder-safe' {
    $k = Get-AutMachineKey
    Assert-True ($k.Key -match '^(SN|UUID|HOST)-') ('key: ' + $k.Key)
    Assert-True ($k.Key -notmatch '[\\/:*?"<>|\s]') ('unsafe key: ' + $k.Key)
}
Invoke-AutTest 'State: write then read round-trips' {
    $p = Join-Path $global:AutTestTemp 'state_rt.json'
    Write-AutStateFile -Path $p -Data ([ordered]@{ a = 1; list = @('x', 'y') }) | Out-Null
    $r = Read-AutStateFile -Path $p
    Assert-True ($r.Exists -and -not $r.Corrupt) 'read failed'
    Assert-Equal 1 ([int]$r.Data.a)
    Assert-Equal 2 @($r.Data.list).Count
}
Invoke-AutTest 'State: corrupt file is renamed, not discarded' {
    $p = Join-Path $global:AutTestTemp 'state_bad.json'
    [IO.File]::WriteAllText($p, '{ broken', (New-Object Text.UTF8Encoding($false)))
    $r = Read-AutStateFile -Path $p
    Assert-True $r.Corrupt 'not flagged corrupt'
    Assert-True (Test-Path -LiteralPath $r.RenamedTo) 'renamed file missing'
    Assert-True (-not (Test-Path -LiteralPath $p)) 'original still present'
}
Invoke-AutTest 'State: key collision gets a suffixed folder' {
    $root = Join-Path $global:AutTestTemp ('root_' + [guid]::NewGuid().ToString('N'))
    $a = [pscustomobject]@{ Key = 'SN-SAME'; Source = 'BiosSerial'; Manufacturer = 'Dell'; Model = 'A'; Hostname = 'h1' }
    $b = [pscustomobject]@{ Key = 'SN-SAME'; Source = 'BiosSerial'; Manufacturer = 'ASRock'; Model = 'B'; Hostname = 'h2' }
    $d1 = Get-AutMachineStateDir -ToolRoot $root -Identity $a
    $d2 = Get-AutMachineStateDir -ToolRoot $root -Identity $b
    Assert-True (-not $d1.Collision) 'first flagged as collision'
    Assert-True $d2.Collision 'collision not detected'
    Assert-True ($d1.Path -ne $d2.Path) 'same folder used'
}
