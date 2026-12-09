# Privacy.psm1 - as private as possible without going under the security floor. The
# settings live in config\privacy.json. Each one is read back straight after it's set,
# the before-value is kept for undo, and one a feature update put back is DRIFT.

Set-StrictMode -Version 2.0

function Get-AutPrivacyEntries {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    return @(([IO.File]::ReadAllText((Join-Path $ToolRoot 'config\privacy.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json).entries)
}

function Get-AutPrivacyDecision {
    # Pure. Apply or not, for one entry on this PC. Answers = the user's decisions,
    # e.g. @{ 'D-04' = 'location_unchanged' }.
    param([Parameter(Mandatory = $true)]$Entry, [Parameter(Mandatory = $true)][string]$EditionClass, [int]$Build = 0, [int]$Ubr = 0, [hashtable]$Answers = @{}, [bool]$IsLaptop = $false)
    $n = @(Get-AutPropertyNames $Entry)
    if ($n -contains 'min_build' -and $Build -lt [int]$Entry.min_build) { return [pscustomobject]@{ Apply = $false; Status = ('needs build ' + $Entry.min_build + '+') } }
    if ($n -contains 'min_ubr_on_min_build' -and $Build -eq [int]$Entry.min_build -and $Ubr -lt [int]$Entry.min_ubr_on_min_build) { return [pscustomobject]@{ Apply = $false; Status = ('needs ' + $Entry.min_build + '.' + $Entry.min_ubr_on_min_build + '+') } }
    $eds = @($Entry.editions)
    switch ([string]$Entry.action) {
        'never' { return [pscustomobject]@{ Apply = $false; Status = 'never changed (security/function floor)' } }
        'read_only' { return [pscustomobject]@{ Apply = $false; Status = 'read only' } }
        'opt_in' { return [pscustomobject]@{ Apply = $false; Status = 'opt-in only: not applied automatically' } }
        { $_ -eq 'location_desktop' -or $_ -eq 'location_laptop' } {
            # D-04 default is location OFF: desktops get DisableLocation=1, laptops only
            # deny apps (the system service stays for Find my device etc).
            if ($Answers.ContainsKey('D-04') -and [string]$Answers['D-04'] -eq 'location_unchanged') { return [pscustomobject]@{ Apply = $false; Status = 'location left as is (D-04 answered)' } }
            $want = $(if ([string]$Entry.action -eq 'location_laptop') { $true } else { $false })
            if ($IsLaptop -ne $want) { return [pscustomobject]@{ Apply = $false; Status = $(if ($IsLaptop) { 'desktop-only location setting (laptop keeps the location service)' } else { 'laptop-only location setting' }) } }
            if ($eds -contains $EditionClass -or $EditionClass -eq 'Home') { return [pscustomobject]@{ Apply = $true; Status = 'apply (D-04 default: location off)' } }
            return [pscustomobject]@{ Apply = $false; Status = ('not documented for ' + $EditionClass) }
        }
        'apply_enterprise_only' {
            if ($eds -contains $EditionClass) { return [pscustomobject]@{ Apply = $true; Status = 'apply' } }
            return [pscustomobject]@{ Apply = $false; Status = ('not effective on this edition (' + $EditionClass + ')') }
        }
        default {
            if ($eds -contains $EditionClass) { return [pscustomobject]@{ Apply = $true; Status = 'apply' } }
            if ($EditionClass -eq 'Home') { return [pscustomobject]@{ Apply = $true; Status = 'apply (effect on Home not documented: behaviour checked on the Home VM)' } }
            return [pscustomobject]@{ Apply = $false; Status = ('not documented for ' + $EditionClass) }
        }
    }
}

function Get-AutRegPath {
    param([string]$Hive, [string]$Path)
    if ($Hive -eq 'HKLM') { return ('HKLM:\' + $Path) }
    return ('HKCU:\' + $Path)
}

function Get-AutPrivacyCurrent {
    # Read only. Current value of one entry.
    param([Parameter(Mandatory = $true)]$Entry)
    switch ([string]$Entry.kind) {
        { $_ -eq 'reg' -or $_ -eq 'reg_read' } {
            $k = Get-AutRegPath -Hive $Entry.hive -Path $Entry.path
            if (-not (Test-Path -LiteralPath $k)) { return [pscustomobject]@{ Exists = $false; Value = $null } }
            $v = Get-ItemProperty -LiteralPath $k
            if (@(Get-AutPropertyNames $v) -contains [string]$Entry.name) { return [pscustomobject]@{ Exists = $true; Value = $v.([string]$Entry.name) } }
            return [pscustomobject]@{ Exists = $false; Value = $null }
        }
        'service' {
            $s = Get-CimInstance -ClassName Win32_Service -Filter ("Name='" + $Entry.name + "'")
            if ($null -eq $s) { return [pscustomobject]@{ Exists = $false; Value = $null } }
            return [pscustomobject]@{ Exists = $true; Value = [string]$s.StartMode }
        }
        'task' {
            $t = Get-ScheduledTask -TaskPath $Entry.path -TaskName $Entry.name -ErrorAction SilentlyContinue   # presence test
            if ($null -eq $t) { return [pscustomobject]@{ Exists = $false; Value = $null } }
            return [pscustomobject]@{ Exists = $true; Value = [string]$t.State }
        }
        default { return [pscustomobject]@{ Exists = $false; Value = $null } }
    }
}

function Test-AutPrivacyCompliant {
    # Pure. Already at the target?
    param([Parameter(Mandatory = $true)]$Entry, [Parameter(Mandatory = $true)]$Current)
    if (-not $Current.Exists) { return $false }
    if ([string]$Entry.kind -eq 'service') { return ([string]$Current.Value -eq 'Disabled') }
    if ([string]$Entry.kind -eq 'task') { return ([string]$Current.Value -eq 'Disabled') }
    return ([string]$Current.Value -eq [string]$Entry.value)
}

function Set-AutPrivacyEntry {
    # Applies one entry and reads it back.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$Entry)
    Assert-AutWriteAllowed -Context $Context -What ('privacy ' + $Entry.id)
    $before = Get-AutPrivacyCurrent -Entry $Entry
    switch ([string]$Entry.kind) {
        'reg' {
            $k = Get-AutRegPath -Hive $Entry.hive -Path $Entry.path
            if (-not (Test-Path -LiteralPath $k)) { New-Item -Path $k -Force | Out-Null }
            New-ItemProperty -LiteralPath $k -Name ([string]$Entry.name) -PropertyType DWord -Value ([int]$Entry.value) -Force | Out-Null
            $rv = $(if ($before.Exists) { 'set ' + $Entry.name + '=' + $before.Value } else { 'delete value ' + $Entry.name })
        }
        'service' { Set-Service -Name $Entry.name -StartupType Disabled; if ((Get-Service -Name $Entry.name).Status -eq 'Running') { Stop-Service -Name $Entry.name -Force }; $st = @{ 'Auto' = 'Automatic'; 'Manual' = 'Manual'; 'Disabled' = 'Disabled' }; $rv = ('Set-Service ' + $Entry.name + ' -StartupType ' + $(if ($before.Exists -and $st.ContainsKey([string]$before.Value)) { $st[[string]$before.Value] } else { 'Automatic' }) + ' (Win32_Service StartMode was ' + $before.Value + '; services_before.json has the delayed flag)') }
        'task' { Disable-ScheduledTask -TaskPath $Entry.path -TaskName $Entry.name | Out-Null; $rv = ('Enable-ScheduledTask ' + $Entry.path + $Entry.name) }
        default { return [pscustomobject]@{ Ok = $false; Before = $before; After = $null; Revert = $null } }
    }
    $after = Get-AutPrivacyCurrent -Entry $Entry
    return [pscustomobject]@{ Ok = (Test-AutPrivacyCompliant -Entry $Entry -Current $after); Before = $before; After = $after; Revert = $rv }
}

function Get-AutOperatorAnswers {
    # config\decisions.json -> only the answered decisions.
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $h = @{}
    $f = Join-Path $ToolRoot 'config\decisions.json'
    if (-not (Test-Path -LiteralPath $f)) { return $h }
    $j = [IO.File]::ReadAllText($f, [Text.Encoding]::UTF8) | ConvertFrom-Json
    foreach ($p in $j.PSObject.Properties) { if ($p.Name -like 'D-*' -and $null -ne $p.Value) { $h[$p.Name] = [string]$p.Value } }
    return $h
}

function ConvertTo-AutRegExePath {
    # Pure. 'HKLM' + 'SOFTWARE\X' -> 'HKEY_LOCAL_MACHINE\SOFTWARE\X' (reg.exe form).
    param([string]$Hive, [string]$Path)
    if ($Hive -eq 'HKLM') { return ('HKEY_LOCAL_MACHINE\' + $Path) }
    return ('HKEY_CURRENT_USER\' + $Path)
}

function Get-AutPrivacyPlan {
    # Read only. One row per entry: decision, current value, already set or not.
    param([Parameter(Mandatory = $true)][object[]]$Entries, [Parameter(Mandatory = $true)][string]$EditionClass, [int]$Build = 0, [int]$Ubr = 0, [hashtable]$Answers = @{}, [bool]$IsLaptop = $false)
    $out = New-Object System.Collections.ArrayList
    foreach ($e in $Entries) {
        $d = Get-AutPrivacyDecision -Entry $e -EditionClass $EditionClass -Build $Build -Ubr $Ubr -Answers $Answers -IsLaptop $IsLaptop
        $cur = $null; $ok = $false
        if ([string]$e.kind -ne 'appx_remove') { $cur = Get-AutPrivacyCurrent -Entry $e; if ([string]$e.kind -ne 'reg_read') { $ok = Test-AutPrivacyCompliant -Entry $e -Current $cur } }
        [void]$out.Add([pscustomobject]@{ Id = [string]$e.id; Entry = $e; Apply = [bool]$d.Apply; Status = [string]$d.Status; Current = $cur; Compliant = $ok })
    }
    return $out.ToArray()
}

Export-ModuleMember -Function Get-AutOperatorAnswers, ConvertTo-AutRegExePath, Get-AutPrivacyPlan, Get-AutPrivacyEntries, Get-AutPrivacyDecision, Get-AutPrivacyCurrent, Test-AutPrivacyCompliant, Set-AutPrivacyEntry
