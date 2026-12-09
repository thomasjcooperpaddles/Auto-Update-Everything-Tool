# New-AutAppsSnapshot.ps1 - builds the "normal machine with older apps" snapshot (dev
# only): clean VM + a Ninite-style app list from the test cache, at the OLDER cached
# version where there is one, so a cycle shows whether the tool spots and updates
# third-party apps. Antivirus is left out (several real-time AVs make Windows unusable
# and turn Defender passive), and so are portable zip apps (winget only unpacks them).
# Results: D:\VMs\results\<vm>\apps-1\.
param(
    [string]$Vm = 'AUT-Win11-Test',
    [string]$Cache = 'D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\temp\testcache',
    [string]$ResultsRoot = 'D:\VMs\results',
    [string[]]$Only = @(),
    [int]$Scenario = 0   # 21-23: an extra fault from ..\broken\break.ps1 after the apps
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$vmDir = Split-Path -Parent $here
Import-Module (Join-Path $vmDir 'AutVm.psm1') -Force -DisableNameChecking
Assert-AutSingleTestVm -Vm $Vm
$Only = @($Only | ForEach-Object { [string]$_ -split ',' } | Where-Object { $_ })
# All 149 apps took ~4.4 min each in the VM (Discord 21 min, Brave 10) - ~11 h, past the
# 7-h build limit. So without -Only, D:\VMs\results\<vm>\apps-subset.txt (one key per
# line, # = comment) picks the apps.
$subset = Join-Path (Join-Path $ResultsRoot $Vm) 'apps-subset.txt'
if ($Only.Count -eq 0 -and (Test-Path -LiteralPath $subset)) { $Only = @([IO.File]::ReadAllLines($subset) | ForEach-Object { ($_ -replace '#.*$', '').Trim() } | Where-Object { $_ }) }
$name = $(if ($Scenario -gt 0) { 'apps-' + $Scenario } else { 'apps-1' })
$out = Join-Path (Join-Path $ResultsRoot $Vm) $name
New-Item -ItemType Directory -Path $out -Force | Out-Null
Set-AutVmLog -Path (Join-Path $out 'build.log')
$acc = (Get-AutVmAccountFor -Path (Join-Path $vmDir 'accounts.json') -Vm $Vm)
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
$appsRoot = Join-Path $Cache 'apps'

# 1. Plan
function Get-YamlValue([string[]]$Lines, [string]$Key) {
    foreach ($l in $Lines) { $m = [regex]::Match($l, '^\s*-?\s*' + [regex]::Escape($Key) + ':\s*(.*)$'); if ($m.Success) { return $m.Groups[1].Value.Trim().Trim("'").Trim('"') } }
    return $null
}
$man = [IO.File]::ReadAllText((Join-Path $Cache 'cache-manifest.json')) | ConvertFrom-Json
$plan = New-Object System.Collections.ArrayList
$left = New-Object System.Collections.ArrayList
foreach ($p in $man.PSObject.Properties) {
    $e = $p.Value
    if ($Only.Count -gt 0 -and $Only -notcontains $e.ninite) { continue }
    if ($e.group -eq 'security') { [void]$left.Add($e.ninite + ': antivirus (separate variant)'); continue }
    $ok = @($e.results | Where-Object { $_ -and $_.ok })
    if ($ok.Count -eq 0) { [void]$left.Add($e.ninite + ': not cached (' + $e.status + ')'); continue }
    $pick = @($ok | Where-Object { $_.version -eq $e.older }) + @($ok | Where-Object { $_.version -eq $e.latest }) | Select-Object -First 1
    $files = @(Get-ChildItem -LiteralPath $pick.dir -File)
    $inst = @($files | Where-Object { $_.Extension -notmatch '\.ya?ml$' }) | Select-Object -First 1
    $yml = @($files | Where-Object { $_.Extension -match '\.ya?ml$' }) | Select-Object -First 1
    $lines = @(); if ($yml) { $lines = [IO.File]::ReadAllLines($yml.FullName) }
    $type = Get-YamlValue $lines 'InstallerType'
    [void]$plan.Add([ordered]@{
        key = $e.ninite; id = $e.winget_id; version = $pick.version; older = ($pick.version -eq $e.older); latest = $e.latest
        rel = $inst.FullName.Substring($appsRoot.Length + 1); type = $type
        nested_type = (Get-YamlValue $lines 'NestedInstallerType'); nested_file = ((Get-YamlValue $lines 'RelativeFilePath') -replace '/', '\')
        silent = (Get-YamlValue $lines 'Silent'); custom = (Get-YamlValue $lines 'Custom')
    })
}
$planPath = Join-Path $out 'apps-plan.json'
[IO.File]::WriteAllText($planPath, (ConvertTo-Json -InputObject @($plan.ToArray()) -Depth 3))
[IO.File]::WriteAllLines((Join-Path $out 'apps-left-out.txt'), [string[]]@($left.ToArray()))
Write-AutVmLog ('=== build ' + $name + ': ' + $plan.Count + ' apps planned (' + @($plan | Where-Object { $_.older }).Count + ' at an older version), ' + $left.Count + ' left out')

# 2. VM
if ((Get-AutVmState $Vm) -notin @('poweroff', 'saved', 'aborted')) { Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null; Start-Sleep 5 }
Reset-AutTestVm -Vm $Vm   # one test VM, remade from the baseline's clean
$r = Invoke-AutVbm -Arguments @('startvm', $Vm, '--type', 'headless'); if ($r.Exit -ne 0) { throw ('startvm failed: ' + $r.Out) }
if (-not (Wait-AutVmGuest -Vm $Vm -TimeoutMin 20)) { throw 'guest not ready' }
Start-Sleep -Seconds 60
# Shared folders don't work in this guest (\\VBoxSvr\<share> "cannot find the path",
# even with VBoxSF running and first in the provider order), so the older-apps build
# never installed anything. The installers now go in as a VirtualBox VISO: a virtual
# DVD that maps the host files (nothing copied), on SATA port 2. Joliet names max out at
# 64 chars (39 installers are longer), so each file gets a short path aNNN\<name>.<ext>.
$visoDir = Join-Path $out 'viso'; New-Item -ItemType Directory -Path $visoDir -Force | Out-Null
$marker = Join-Path $visoDir 'aut-apps-cache.txt'; [IO.File]::WriteAllText($marker, 'AutoUpdateTool test cache (apps) ' + (Get-Date).ToString('s'))
$vl = New-Object System.Collections.ArrayList
[void]$vl.Add('--iprt-iso-maker-file-marker-bourne-sh ' + [guid]::NewGuid().ToString())
[void]$vl.Add('--volume-id=AUTAPPS')
[void]$vl.Add("'/aut-apps-cache.txt=" + ($marker -replace '\\', '/') + "'")
$guestPlan = New-Object System.Collections.ArrayList; $k = 0
foreach ($p in $plan) {
    $k++
    $fn = [IO.Path]::GetFileName([string]$p.rel); $base = [IO.Path]::GetFileNameWithoutExtension($fn); $ext = [IO.Path]::GetExtension($fn)
    if ($base.Length -gt 50) { $base = $base.Substring(0, 50) }
    $short = ('a{0:D3}' -f $k) + '/' + ($base -replace "['=]", '_') + $ext
    [void]$vl.Add("'/" + $short + '=' + ((Join-Path $appsRoot $p.rel) -replace '\\', '/') + "'")
    $g = [ordered]@{}; foreach ($key in $p.Keys) { $g[$key] = $p[$key] }; $g['rel'] = ($short -replace '/', '\'); [void]$guestPlan.Add($g)
}
$visoPath = Join-Path $visoDir 'apps.viso'
[IO.File]::WriteAllLines($visoPath, [string[]]@($vl.ToArray()), (New-Object Text.ASCIIEncoding))
$guestPlanPath = Join-Path $visoDir 'apps-plan.json'
[IO.File]::WriteAllText($guestPlanPath, (ConvertTo-Json -InputObject @($guestPlan.ToArray()) -Depth 3))
$r = Invoke-AutVbm -Arguments @('storageattach', $Vm, '--storagectl', 'SATA', '--port', '2', '--device', '0', '--type', 'dvddrive', '--medium', $visoPath)
Write-AutVmLog ('apps cache DVD (VISO, ' + $plan.Count + ' installers): exit ' + $r.Exit + ' ' + $r.Out)
if ($r.Exit -ne 0) { throw ('could not insert the apps cache DVD: ' + $r.Out) }
foreach ($f in (Join-Path $here 'Install-AutTestApps.ps1'), $guestPlanPath) { $r = Copy-AutVmTo -Vm $Vm -Account $acc -Source $f -Dest 'C:\aut'; if ($r.Exit -ne 0) { throw ('copy failed: ' + $f + ' ' + $r.Out) } }
$b = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id 'apps' -Exe $ps -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'C:\aut\Install-AutTestApps.ps1') -TimeoutMin 420 -HostOut $out
Write-AutVmLog ('install: ok=' + $b.Ok + ' exit=' + $b.Exit + ' ' + $b.Console)
foreach ($f in 'C:\aut\apps-install.json', 'C:\aut\apps-inventory.json', 'C:\aut\apps-share-diag.txt') { Copy-AutVmFrom -Vm $Vm -Account $acc -Source $f -Dest $out | Out-Null }
$r = Invoke-AutVbm -Arguments @('storageattach', $Vm, '--storagectl', 'SATA', '--port', '2', '--device', '0', '--type', 'dvddrive', '--medium', 'emptydrive', '--forceunmount')   # the snapshot must not depend on the VISO
Write-AutVmLog ('apps cache DVD ejected: exit ' + $r.Exit)
$ij = Join-Path $out 'apps-install.json'
if (Test-Path -LiteralPath $ij) {
    # Flatten (5.1 returns a JSON array as one object), and refuse to snapshot a build
    # that installed nothing - it once ended "exit 0" with 0 of 149 installed.
    $irRaw = [IO.File]::ReadAllText($ij) | ConvertFrom-Json
    $ir = @(); foreach ($ie in $irRaw) { $ir += $ie }
    Write-AutVmLog ('results: ' + (($ir | Group-Object { if ($_.exit -eq '0' -or $_.exit -eq '3010' -or $_.exit -eq '1641') { 'ok' } else { [string]$_.exit } } | ForEach-Object { $_.Name + '=' + $_.Count }) -Join ', '))
    $okCount = @($ir | Where-Object { [string]$_.exit -in @('0', '3010', '1641') }).Count   # 149 results with 0 installed used to pass
    if ($okCount -lt [int]($plan.Count / 2)) { throw ('install failed: only ' + $okCount + ' of ' + $plan.Count + ' apps installed (exit 0/3010/1641); no snapshot taken') }
    $badIds = @($ir | Where-Object { -not $_.id }).Count
    if ($ir.Count -lt $plan.Count -or $badIds -gt 0) { throw ('install incomplete: ' + $ir.Count + ' result(s) for ' + $plan.Count + ' planned apps, ' + $badIds + ' without an id; no snapshot taken') }
}
else { throw 'install produced no apps-install.json; no snapshot taken' }

# 2b. Normal-machine scenario (each round tests something new)
if ($Scenario -gt 0) {
    $r = Copy-AutVmTo -Vm $Vm -Account $acc -Source (Join-Path (Join-Path $vmDir 'broken') 'break.ps1') -Dest 'C:\aut'; if ($r.Exit -ne 0) { throw ('copy break.ps1 failed: ' + $r.Out) }
    $s = Invoke-AutVmElevated -Vm $Vm -Account $acc -Id ('scenario' + $Scenario) -Exe $ps -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', 'C:\aut\break.ps1', '-Variant', [string]$Scenario) -TimeoutMin 20 -HostOut $out
    Write-AutVmLog ('scenario ' + $Scenario + ': ok=' + $s.Ok + ' exit=' + $s.Exit + ' ' + $s.Console)
    Copy-AutVmFrom -Vm $Vm -Account $acc -Source 'C:\aut\broken.json' -Dest $out | Out-Null
}

# 3. A clean restart first (installers that asked for one), then shut down and snapshot
Invoke-AutVmRun -Vm $Vm -Account $acc -Exe 'C:\Windows\System32\shutdown.exe' -Arguments @('/r', '/t', '5', '/f') | Out-Null
Start-Sleep -Seconds 90
if (Wait-AutVmGuest -Vm $Vm -TimeoutMin 20) { Start-Sleep -Seconds 120 }
Invoke-AutVmRun -Vm $Vm -Account $acc -Exe 'C:\Windows\System32\shutdown.exe' -Arguments @('/s', '/t', '0', '/f') | Out-Null
$deadline = (Get-Date).AddMinutes(10)
while ((Get-Date) -lt $deadline -and (Get-AutVmState $Vm) -ne 'poweroff') { Start-Sleep -Seconds 10 }
if ((Get-AutVmState $Vm) -ne 'poweroff') { Invoke-AutVbm -Arguments @('controlvm', $Vm, 'poweroff') | Out-Null; Start-Sleep 5 }
$r = Save-AutBatchSnapshot -Vm $Vm -Description ('clean + ' + $plan.Count + ' Ninite-list apps from the test cache (older versions where cached), ' + (Get-Date).ToString('yyyy-MM-dd HH:mm'))
Write-AutVmLog ('snapshot ' + $name + ': exit ' + $r.Exit)
if ($r.Exit -ne 0) { throw ('snapshot take failed: ' + $r.Out) }
exit 0
