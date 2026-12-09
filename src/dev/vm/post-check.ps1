# post-check.ps1 - runs INSIDE the test VM after a cycle (dev only, no admin). Records
# what the tool's own log can't prove: what's running after the last restart
# (PowerToys must NOT start at logon), leftover shortcuts / startup entries, service
# start types, firewall, DNS, proxy, hosts. -> C:\aut\post-check.json.
$ErrorActionPreference = 'Continue'
$o = [ordered]@{ utc = [DateTime]::UtcNow.ToString('o'); boot = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime.ToString('o') }
$o.processes = @(Get-Process | Select-Object -ExpandProperty ProcessName | Sort-Object -Unique)
$o.powertoys_running = [bool](@(Get-Process -Name 'PowerToys*' -ErrorAction SilentlyContinue).Count)   # presence test
$desk = @('C:\Users\Public\Desktop', (Join-Path $env:USERPROFILE 'Desktop'))
$o.desktop_shortcuts = @(foreach ($d in $desk) { Get-ChildItem -LiteralPath $d -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(lnk|url)$' } | ForEach-Object { $_.FullName } })   # presence test
$run = @()
foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run') {
    $p = Get-ItemProperty -LiteralPath $k -ErrorAction SilentlyContinue   # presence test
    if ($p) { foreach ($n in $p.PSObject.Properties) { if ($n.Name -notmatch '^PS') { $run += ($k + ' :: ' + $n.Name + ' = ' + [string]$n.Value) } } }
}
$o.run_entries = $run
$o.startup_folder = @(Get-ChildItem -LiteralPath (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Startup'), 'C:\ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp' -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })   # presence test
$o.logon_tasks = @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.State -ne 'Disabled' -and $_.TaskPath -notlike '\Microsoft\*' } | ForEach-Object { $_.TaskPath + $_.TaskName + ' [' + $_.State + ']' })   # presence test
$o.services = @(foreach ($n in 'wuauserv', 'BITS', 'UsoSvc', 'WaaSMedicSvc', 'CryptSvc', 'W32Time', 'Spooler', 'Themes', 'DiagTrack') { $s = Get-CimInstance Win32_Service -Filter ("Name='" + $n + "'"); if ($s) { $n + ' ' + $s.StartMode + ' ' + $s.State } })
$o.firewall = @(Get-NetFirewallProfile -ErrorAction SilentlyContinue | ForEach-Object { $_.Name + ' enabled=' + $_.Enabled })   # presence test
$o.dns = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ServerAddresses } | ForEach-Object { $_.InterfaceAlias + ' ' + ($_.ServerAddresses -join ',') })   # presence test
$o.winhttp = ((& netsh.exe winhttp show proxy) | Out-String).Trim()
$o.hosts = @([IO.File]::ReadAllLines((Join-Path $env:SystemRoot 'System32\drivers\etc\hosts')) | Where-Object { $_ -match '^\s*[^#\s]' })
$o.time_utc_guest = [DateTime]::UtcNow.ToString('o')
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
# Without admin the restore-point query is denied and would read as 0 - say "n/a" instead.
$o.restore_points = $(if ($isAdmin) { @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue | ForEach-Object { [string]$_.SequenceNumber + ' ' + $_.Description }).Count } else { 'n/a (unelevated; see the run log S04)' })   # presence test (needs admin)
$o.calc_len = (Get-Item (Join-Path $env:SystemRoot 'System32\calc.exe')).Length
$o.temp_junk_left = @(Get-ChildItem -LiteralPath (Join-Path $env:SystemRoot 'Temp\aut-junk'), (Join-Path $env:LOCALAPPDATA 'Temp\aut-junk') -File -ErrorAction SilentlyContinue).Count   # presence test
[IO.File]::WriteAllText('C:\aut\post-check.json', (ConvertTo-Json -InputObject $o -Depth 4))
exit 0
