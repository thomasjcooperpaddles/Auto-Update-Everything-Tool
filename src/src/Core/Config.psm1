# Config.psm1 - loads and checks config\settings.json. Bad settings throw 'CONFIG: ...'
# and the run exits 4. All by hand because 5.1 has no Test-Json, and watch out:
# ConvertFrom-Json returns NOTHING (no error) for empty input, chokes on comments and
# quietly keeps the last of two duplicate keys. StrictMode throws on a missing
# property, so always check PSObject.Properties first.

Set-StrictMode -Version 2.0

$script:SupportedSchema = 1

function Get-AutPropertyNames {
    # Property names of anything, @() for $null. "$x.PSObject.Properties.Name" throws
    # under StrictMode when $x has none (JSON {}, or a registry key with no values).
    param($Object)
    if ($null -eq $Object) { return @() }
    return @($Object.PSObject.Properties | ForEach-Object { $_.Name })
}

function Test-AutHasProperty {
    param($Object, [string]$Name)
    return (@(Get-AutPropertyNames $Object) -contains $Name)
}

function Assert-AutConfigNumber {
    # Throws unless Object.Name is there, a whole number, and in range.
    param($Object, [string]$Name, [string]$PathText, [int64]$Min, [int64]$Max)
    if (-not (Test-AutHasProperty -Object $Object -Name $Name)) {
        throw ('CONFIG: missing setting "' + $PathText + '".')
    }
    $v = $Object.$Name
    if (-not ($v -is [int] -or $v -is [int64] -or $v -is [long])) {
        throw ('CONFIG: setting "' + $PathText + '" must be a whole number (found: ' + [string]$v + ').')
    }
    if ($v -lt $Min -or $v -gt $Max) {
        throw ('CONFIG: setting "' + $PathText + '" = ' + $v + ' is outside ' + $Min + '..' + $Max + '.')
    }
}

function Import-AutConfig {
    param([Parameter(Mandatory = $true)][string]$Path)
    $ErrorActionPreference = 'Stop'
    if (-not (Test-Path -LiteralPath $Path)) {
        throw ('CONFIG: settings file not found: ' + $Path)
    }
    $text = [IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($text)) {
        throw ('CONFIG: settings file is empty: ' + $Path)
    }
    try {
        $cfg = $text | ConvertFrom-Json
    } catch {
        throw ('CONFIG: settings file is not valid JSON (comments are not allowed): ' + $Path + ' - ' + $_.Exception.Message)
    }
    if ($null -eq $cfg) {
        throw ('CONFIG: settings file produced no object: ' + $Path)
    }

    Assert-AutConfigNumber -Object $cfg -Name 'schema_version' -PathText 'schema_version' -Min 1 -Max 1000
    if ($cfg.schema_version -ne $script:SupportedSchema) {
        throw ('CONFIG: schema_version ' + $cfg.schema_version + ' is not supported (expected ' + $script:SupportedSchema + ').')
    }
    Assert-AutConfigNumber -Object $cfg -Name 'event_window_days' -PathText 'event_window_days' -Min 1 -Max 365

    if (-not (Test-AutHasProperty -Object $cfg -Name 'free_space_min_gb')) {
        throw 'CONFIG: missing setting "free_space_min_gb".'
    }
    Assert-AutConfigNumber -Object $cfg.free_space_min_gb -Name 'system_drive' -PathText 'free_space_min_gb.system_drive' -Min 0 -Max 10000
    Assert-AutConfigNumber -Object $cfg.free_space_min_gb -Name 'stick' -PathText 'free_space_min_gb.stick' -Min 0 -Max 10000

    if (-not (Test-AutHasProperty -Object $cfg -Name 'timeouts_sec')) {
        throw 'CONFIG: missing setting "timeouts_sec".'
    }
    Assert-AutConfigNumber -Object $cfg.timeouts_sec -Name 'default' -PathText 'timeouts_sec.default' -Min 1 -Max 86400
    foreach ($prop in $cfg.timeouts_sec.PSObject.Properties) {
        Assert-AutConfigNumber -Object $cfg.timeouts_sec -Name $prop.Name -PathText ('timeouts_sec.' + $prop.Name) -Min 1 -Max 86400
    }

    Assert-AutConfigNumber -Object $cfg -Name 'kill_switch_failures' -PathText 'kill_switch_failures' -Min 1 -Max 100

    # Health thresholds.
    if (-not (Test-AutHasProperty -Object $cfg -Name 'health')) {
        throw 'CONFIG: missing setting "health".'
    }
    foreach ($h in 'wear_fail_pct', 'wear_warn_pct', 'battery_worn_wear_pct', 'battery_replace_wear_pct') {
        Assert-AutConfigNumber -Object $cfg.health -Name $h -PathText ('health.' + $h) -Min 0 -Max 100
    }
    Assert-AutConfigNumber -Object $cfg.health -Name 'timeout_events_fail' -PathText 'health.timeout_events_fail' -Min 0 -Max 100000
    if ($cfg.health.wear_warn_pct -gt $cfg.health.wear_fail_pct) { throw 'CONFIG: health.wear_warn_pct must not exceed health.wear_fail_pct.' }
    if ($cfg.health.battery_worn_wear_pct -gt $cfg.health.battery_replace_wear_pct) { throw 'CONFIG: health.battery_worn_wear_pct must not exceed health.battery_replace_wear_pct.' }

    if (-not (Test-AutHasProperty -Object $cfg -Name 'audits')) { throw 'CONFIG: missing setting "audits".' }
    Assert-AutConfigNumber -Object $cfg.audits -Name 'signature_max_user_writable_files' -PathText 'audits.signature_max_user_writable_files' -Min 0 -Max 1000000
    Assert-AutConfigNumber -Object $cfg.audits -Name 'full_scan_max_age_hours' -PathText 'audits.full_scan_max_age_hours' -Min 0 -Max 87600
    Assert-AutConfigNumber -Object $cfg.audits -Name 'full_scan_max_age_hours_dev' -PathText 'audits.full_scan_max_age_hours_dev' -Min 0 -Max 87600
    if (-not (Test-AutHasProperty -Object $cfg -Name 'store')) { throw 'CONFIG: missing setting "store".' }
    Assert-AutConfigNumber -Object $cfg.store -Name 'settle_sec' -PathText 'store.settle_sec' -Min 0 -Max 3600
    Assert-AutConfigNumber -Object $cfg.store -Name 'max_minutes' -PathText 'store.max_minutes' -Min 1 -Max 240
    Assert-AutConfigNumber -Object $cfg.store -Name 'idle_minutes' -PathText 'store.idle_minutes' -Min 1 -Max 60
    if ($cfg.store.settle_sec -ge ($cfg.store.max_minutes * 60)) { throw 'CONFIG: store.settle_sec must be shorter than store.max_minutes.' }
    # watchdog block is optional: poll_sec 10-600, stage_minutes { default; Sxx } 5-1440.
    if (Test-AutHasProperty -Object $cfg -Name 'watchdog') {
        if (Test-AutHasProperty -Object $cfg.watchdog -Name 'poll_sec') { Assert-AutConfigNumber -Object $cfg.watchdog -Name 'poll_sec' -PathText 'watchdog.poll_sec' -Min 10 -Max 600 }
        if (Test-AutHasProperty -Object $cfg.watchdog -Name 'stage_minutes') {
            foreach ($pp in $cfg.watchdog.stage_minutes.PSObject.Properties) {
                if ($pp.Name -ne 'default' -and $pp.Name -notmatch '^S\d{2}$') { throw ('CONFIG: watchdog.stage_minutes.' + $pp.Name + ' is not a stage id.') }
                Assert-AutConfigNumber -Object $cfg.watchdog.stage_minutes -Name $pp.Name -PathText ('watchdog.stage_minutes.' + $pp.Name) -Min 5 -Max 1440
            }
        }
    }
    # oem block is optional; both switches have to be real true/false.
    if (Test-AutHasProperty -Object $cfg -Name 'oem') {
        if (-not (Test-AutHasProperty -Object $cfg.oem -Name 'install_missing_tool') -or -not ($cfg.oem.install_missing_tool -is [bool])) { throw 'CONFIG: oem.install_missing_tool must be true or false.' }
        if ((Test-AutHasProperty -Object $cfg.oem -Name 'driver_packs') -and -not ($cfg.oem.driver_packs -is [bool])) { throw 'CONFIG: oem.driver_packs must be true or false.' }
    }
    if (Test-AutHasProperty -Object $cfg -Name 'patchmypc') {
        if (-not (Test-AutHasProperty -Object $cfg.patchmypc -Name 'args') -or @($cfg.patchmypc.args).Count -eq 0 -or @($cfg.patchmypc.args | Where-Object { -not ($_ -is [string]) }).Count -gt 0) { throw 'CONFIG: patchmypc.args must be a non-empty array of strings.' }
        Assert-AutConfigNumber -Object $cfg.patchmypc -Name 'timeout_sec' -PathText 'patchmypc.timeout_sec' -Min 60 -Max 86400
    }
    return $cfg
}

function Get-AutToolTimeout {
    # Per-tool time limit in seconds, else timeouts_sec.default.
    param([Parameter(Mandatory = $true)]$Config, [Parameter(Mandatory = $true)][string]$Tool)
    if (Test-AutHasProperty -Object $Config.timeouts_sec -Name $Tool) {
        return [int]$Config.timeouts_sec.$Tool
    }
    return [int]$Config.timeouts_sec.default
}

function Get-AutConfigList {
    # String list from <Section>.<Name>, or Default when it's missing or empty (so older
    # settings files keep working).
    param($Config, [Parameter(Mandatory = $true)][string]$Section, [Parameter(Mandatory = $true)][string]$Name, [string[]]$Default = @())
    if ($null -ne $Config -and (Test-AutHasProperty -Object $Config -Name $Section)) {
        $s = $Config.$Section
        if ($null -ne $s -and (Test-AutHasProperty -Object $s -Name $Name)) {
            $v = @($s.$Name | Where-Object { $_ } | ForEach-Object { [string]$_ })
            if ($v.Count -gt 0) { return $v }
        }
    }
    return $Default
}

function Get-AutTimeServers {
    # NIST by IP first (works with DNS dead), then time.windows.com.
    param($Config)
    return @(Get-AutConfigList -Config $Config -Section 'time' -Name 'ntp_servers' -Default @('129.6.15.28', '129.6.15.29', 'time.windows.com'))
}

function Get-AutDefaultDns {
    # The tool's DNS (8.8.8.8 unless settings.json says otherwise). -> { V4; V6 }
    param($Config)
    return [pscustomobject]@{
        V4 = @(Get-AutConfigList -Config $Config -Section 'dns' -Name 'servers_ipv4' -Default @('8.8.8.8', '8.8.4.4'))
        V6 = @(Get-AutConfigList -Config $Config -Section 'dns' -Name 'servers_ipv6' -Default @('2001:4860:4860::8888', '2001:4860:4860::8844'))
    }
}

Export-ModuleMember -Function Import-AutConfig, Get-AutToolTimeout, Get-AutPropertyNames, Get-AutConfigList, Get-AutTimeServers, Get-AutDefaultDns
