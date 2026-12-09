# Config.psm1 tests (A0.5 at unit level).

function New-AutTestConfig([string]$Text) {
    $p = Join-Path $global:AutTestTemp ('cfg_' + [guid]::NewGuid().ToString('N') + '.json')
    [IO.File]::WriteAllText($p, $Text, (New-Object Text.UTF8Encoding($false)))
    return $p
}

Invoke-AutTest 'Config: the shipped settings.json is valid' {
    $c = Import-AutConfig -Path (Join-Path $global:AutTestRoot 'config\settings.json')
    Assert-Equal 1 $c.schema_version
    Assert-Equal 1200 (Get-AutToolTimeout -Config $c -Tool 'no-such-tool')   # falls back to default
    Assert-Equal 1800 (Get-AutToolTimeout -Config $c -Tool 'winget')         # set explicitly (2026-11-26 review)
    Assert-Equal 3600 (Get-AutToolTimeout -Config $c -Tool 'defender_scan')
}
Invoke-AutTest 'Config: patchmypc block is validated (args array of strings, timeout range)' {
    $base = [IO.File]::ReadAllText((Join-Path $global:AutTestRoot 'config\settings.json')) | ConvertFrom-Json
    $base.patchmypc.args = @()
    Assert-Throws { Import-AutConfig -Path (New-AutTestConfig ($base | ConvertTo-Json -Depth 6)) } -Like 'CONFIG:*patchmypc.args*'
    $base.patchmypc.args = @('/silent'); $base.patchmypc.timeout_sec = 5
    Assert-Throws { Import-AutConfig -Path (New-AutTestConfig ($base | ConvertTo-Json -Depth 6)) } -Like 'CONFIG:*patchmypc.timeout_sec*'
}
Invoke-AutTest 'Config: empty file -> CONFIG error' {
    $p = New-AutTestConfig ''
    Assert-Throws { Import-AutConfig -Path $p } -Like 'CONFIG:*empty*'
}
Invoke-AutTest 'Config: corrupt JSON -> CONFIG error' {
    $p = New-AutTestConfig '{ "schema_version": 1, '
    Assert-Throws { Import-AutConfig -Path $p } -Like 'CONFIG:*not valid JSON*'
}
Invoke-AutTest 'Config: comments are rejected' {
    $p = New-AutTestConfig "{ // note`n ""schema_version"": 1 }"
    Assert-Throws { Import-AutConfig -Path $p } -Like 'CONFIG:*'
}
Invoke-AutTest 'Config: missing setting -> CONFIG error naming it' {
    $p = New-AutTestConfig '{ "schema_version": 1, "event_window_days": 30 }'
    Assert-Throws { Import-AutConfig -Path $p } -Like '*free_space_min_gb*'
}
Invoke-AutTest 'Config: wrong type -> CONFIG error' {
    $p = New-AutTestConfig '{ "schema_version": 1, "event_window_days": "30", "free_space_min_gb": {"system_drive":20,"stick":8}, "timeouts_sec": {"default":1200}, "kill_switch_failures": 2 }'
    Assert-Throws { Import-AutConfig -Path $p } -Like '*event_window_days*whole number*'
}
Invoke-AutTest 'Config: unsupported schema_version -> CONFIG error' {
    $p = New-AutTestConfig '{ "schema_version": 2, "event_window_days": 30, "free_space_min_gb": {"system_drive":20,"stick":8}, "timeouts_sec": {"default":1200}, "kill_switch_failures": 2 }'
    Assert-Throws { Import-AutConfig -Path $p } -Like '*schema_version*not supported*'
}
