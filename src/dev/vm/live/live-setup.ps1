# live-setup.ps1 - runs INSIDE the test VM via AUT-Runner, once per cycle before the
# tool starts. Registers and starts the AUT-Live task (logon trigger, RunLevel Highest)
# that runs live-sidecar.ps1. Dev only.
$ErrorActionPreference = 'Stop'
$me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$act = New-ScheduledTaskAction -Execute 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' -Argument '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File C:\aut\live-sidecar.ps1'
$trg = New-ScheduledTaskTrigger -AtLogOn -User $me
$prn = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest
$set = New-ScheduledTaskSettingsSet -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
Register-ScheduledTask -TaskName 'AUT-Live' -Action $act -Trigger $trg -Principal $prn -Settings $set -Force | Out-Null
Start-ScheduledTask -TaskName 'AUT-Live'
Start-Sleep -Seconds 5
'AUT-Live state: ' + (Get-ScheduledTask -TaskName 'AUT-Live').State
