# Send-AutLiveCmd.ps1 - HOST side (dev only). Runs a local .ps1 ELEVATED in the test VM
# through the live sidecar and prints its output. 300 s limit; the sidecar picks up new
# commands every ~30 s. Never sends accounts.json content.
#   powershell -File Send-AutLiveCmd.ps1 -Script C:\path\probe.ps1 [-WaitSec 360]
param([Parameter(Mandatory = $true)][string]$Script, [string]$Vm = 'AUT-Win11-Test', [int]$WaitSec = 400)
$ErrorActionPreference = 'Stop'
$vmDir = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $vmDir 'AutVm.psm1') -Force -DisableNameChecking
$acc = (Get-AutVmAccountFor -Path (Join-Path $vmDir 'accounts.json') -Vm $Vm)
$ps = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'
if ((Get-AutVmState $Vm) -ne 'running') { 'VM ' + $Vm + ' is not running'; exit 2 }
$name = ([IO.Path]::GetFileNameWithoutExtension($Script) -replace '[^A-Za-z0-9_-]', '_') + '-' + [DateTime]::Now.ToString('HHmmss')
$tmp = Join-Path $env:TEMP ('aut-live-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tmp | Out-Null
Copy-Item -LiteralPath $Script -Destination (Join-Path $tmp ($name + '.ps1'))
# Copy to an inbox first, then move - the sidecar must never run a half-copied file.
$r = Copy-AutVmTo -Vm $Vm -Account $acc -Source (Join-Path $tmp ($name + '.ps1')) -Dest 'C:\aut\live\inbox'
Remove-Item -LiteralPath $tmp -Recurse -Force
if ($r.Exit -ne 0) { 'copy failed: ' + $r.Out; exit 1 }
$mv = Invoke-AutVmRun -Vm $Vm -Account $acc -Exe $ps -Arguments @('-NoProfile', '-Command', ("Move-Item -LiteralPath 'C:\aut\live\inbox\" + $name + ".ps1' -Destination 'C:\aut\live\cmd\" + $name + ".ps1' -Force; 'MOVED'")) -TimeoutSec 60
if ($mv.Out -notmatch 'MOVED') { 'move failed: ' + $mv.Out; exit 1 }
$deadline = (Get-Date).AddSeconds($WaitSec)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 15
    $c = Invoke-AutVmRun -Vm $Vm -Account $acc -Exe $ps -Arguments @('-NoProfile', '-Command', ("if (Test-Path -LiteralPath 'C:\aut\live\done\" + $name + ".out.txt') { 'DONE'; Get-Content -Raw -LiteralPath 'C:\aut\live\done\" + $name + ".out.txt' } else { 'PENDING' }")) -TimeoutSec 60
    if ($c.Out -match '^\s*DONE') { ($c.Out -replace '^\s*DONE\s*', ''); exit 0 }
}
'no answer from the sidecar in ' + $WaitSec + ' s (is AUT-Live running? see live.log)'
exit 3
