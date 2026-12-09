# Install-AutTestApps.ps1 - runs INSIDE the test VM, elevated (AUT-Runner). Dev only.
# Installs every app in C:\aut\apps-plan.json silently, mostly at an OLDER version so
# the tool has a real update to find. Each installer is copied to C:\aut\inst first
# (some refuse UNC paths), run with a 10-min limit (the process tree gets killed - an
# installer showing a window would hang the build otherwise), then deleted. Results ->
# C:\aut\apps-install.json, installed programs after -> C:\aut\apps-inventory.json.
param([string]$PlanPath = 'C:\aut\apps-plan.json', [string]$Share = 'auto', [int]$TimeoutSec = 600)
# Shared folders don't work in this guest (GA 7.0.2 on build 26300), so the host inserts
# the installers as a virtual DVD (VISO) with aut-apps-cache.txt at its root. 'auto' =
# that drive; the plan's paths are the DVD's short paths (aNNN\name).
$cacheSrc = $Share
if ($cacheSrc -eq 'auto') {
    for ($t = 1; $t -le 12 -and $cacheSrc -eq 'auto'; $t++) {
        foreach ($dr in @(Get-PSDrive -PSProvider FileSystem)) { if (Test-Path -LiteralPath (Join-Path $dr.Root 'aut-apps-cache.txt')) { $cacheSrc = $dr.Root; break } }
        if ($cacheSrc -eq 'auto') { Start-Sleep -Seconds 10 }
    }
    if ($cacheSrc -eq 'auto') { Add-Content -LiteralPath 'C:\aut\apps-share-diag.txt' -Value ('no drive with aut-apps-cache.txt: ' + ((Get-PSDrive -PSProvider FileSystem | ForEach-Object { $_.Root }) -join ' ')); $cacheSrc = 'Z:\no-apps-dvd' }
}
$ErrorActionPreference = 'Continue'
# 5.1 ConvertFrom-Json hands back a JSON array as ONE object, so @(... | ConvertFrom-Json)
# held all the apps in one item and nothing got installed. foreach flattens it.
$planRaw = [IO.File]::ReadAllText($PlanPath) | ConvertFrom-Json
$apps = @(); foreach ($pe in $planRaw) { $apps += $pe }  # not $plan - that's the [string]$Plan parameter (names are case-insensitive) and the array became one string
# The guest once couldn't read the share: 149 silent copy errors. So check first, keep
# diagnostics, retry, map a drive letter, then give up.
$diag = 'C:\aut\apps-share-diag.txt'
$shareOk = $false; $shareRoot = $cacheSrc
for ($try = 1; $try -le 12 -and -not $shareOk; $try++) {
    $shareOk = Test-Path -LiteralPath $cacheSrc
    if (-not $shareOk) {
        $d = @(('try ' + $try + ' ' + (Get-Date).ToString('s') + ' share ' + $cacheSrc + ' missing'), (& net.exe use | Out-String), (& cmd.exe /c 'dir \\VBoxSvr' | Out-String), (Get-Service -Name 'VBox*' | Out-String))
        Add-Content -LiteralPath $diag -Value $d
        if ($try -eq 6) { & net.exe use Z: $cacheSrc | Out-Null; if (Test-Path -LiteralPath 'Z:\') { $shareRoot = 'Z:\'; $shareOk = $true } }   # drive-letter mapping as a fallback
        if (-not $shareOk) { Start-Sleep -Seconds 15 }
    }
}
if (-not $shareOk) { throw ('test cache share not reachable: ' + $cacheSrc + ' (see ' + $diag + ')') }
$work = 'C:\aut\inst'
$res = New-Object System.Collections.ArrayList
$outPath = 'C:\aut\apps-install.json'
function Save-Res { [IO.File]::WriteAllText($outPath, (ConvertTo-Json -InputObject @($res.ToArray()) -Depth 4)) }
function Invoke-Inst([string]$Exe, [string]$ArgLine) {
    $p = Start-Process -FilePath $Exe -ArgumentList $ArgLine -PassThru -WindowStyle Hidden
    if (-not $p.WaitForExit($TimeoutSec * 1000)) { & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null; return 'timeout' }
    return [string]$p.ExitCode
}
$i = 0
foreach ($a in $apps) {
    $i++
    $sw = [Diagnostics.Stopwatch]::StartNew(); $code = $null; $note = ''
    try {
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
        New-Item -ItemType Directory -Path $work -Force | Out-Null
        $src = Join-Path $shareRoot $a.rel
        $dst = Join-Path $work ([IO.Path]::GetFileName($a.rel))
        Copy-Item -LiteralPath $src -Destination $dst -Force
        $type = [string]$a.type; $file = $dst; $sil = [string]$a.silent
        if ($type -eq 'zip') {
            $x = Join-Path $work 'x'; Expand-Archive -LiteralPath $dst -DestinationPath $x -Force
            if ([string]$a.nested_type -eq 'portable' -or -not $a.nested_file) { $code = 'skipped'; $note = 'portable app in a zip: winget-only install, not a real install' }
            else { $file = Join-Path $x $a.nested_file; $type = [string]$a.nested_type }
        }
        if ($null -eq $code) {
            switch -regex ($type) {
                '^(msi|wix)$' { $code = Invoke-Inst (Join-Path $env:SystemRoot 'System32\msiexec.exe') ('/i "' + $file + '" ' + $(if ($sil) { $sil } else { '/qn /norestart' }) + ' ALLUSERS=1 ' + [string]$a.custom) }
                '^msix$' { try { Add-AppxPackage -Path $file -ErrorAction Stop; $code = '0' } catch { $code = 'error'; $note = $_.Exception.Message } }
                '^(burn|inno|nullsoft|exe)$' {
                    if (-not $sil) { $sil = @{ burn = '/quiet /norestart'; inno = '/SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART'; nullsoft = '/S'; exe = '' }[$type] }
                    # An exe with no silent switch in its manifest: winget runs those with
                    # no arguments (Squirrel installers like Discord are silent anyway),
                    # so do the same - the time limit covers one that isn't.
                    if (-not $sil) { $note = 'exe with no silent switch: run without arguments, as winget does' }
                    $argLine = ([string]$sil + ' ' + [string]$a.custom).Trim()
                    if ($argLine) { $code = Invoke-Inst $file $argLine } else { $p = Start-Process -FilePath $file -PassThru -WindowStyle Hidden; if (-not $p.WaitForExit($TimeoutSec * 1000)) { & taskkill.exe /T /F /PID $p.Id 2>&1 | Out-Null; $code = 'timeout' } else { $code = [string]$p.ExitCode } }
                }
                default { $code = 'skipped'; $note = 'installer type ' + $type + ' not handled' }
            }
        }
    } catch { $code = 'error'; $note = $_.Exception.Message }
    [void]$res.Add([ordered]@{ n = $i; key = $a.key; id = $a.id; version = $a.version; older = $a.older; type = $a.type; exit = $code; sec = [int]$sw.Elapsed.TotalSeconds; note = $note })
    Write-Host ('[' + $i + '/' + $apps.Count + '] ' + $a.id + ' ' + $a.version + ' -> ' + $code + ' ' + $note)
    Save-Res
}
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
# Installed programs afterwards (uninstall registry, both views, machine + this user).
$keys = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
$inv = @(foreach ($k in $keys) { Get-ItemProperty -Path $k -ErrorAction SilentlyContinue | Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName } | ForEach-Object { [ordered]@{ name = [string]$_.DisplayName; version = $(if ($_.PSObject.Properties['DisplayVersion']) { [string]$_.DisplayVersion } else { '' }); key = $k } } })   # presence test
[IO.File]::WriteAllText('C:\aut\apps-inventory.json', (ConvertTo-Json -InputObject $inv -Depth 3))
Save-Res
exit 0
