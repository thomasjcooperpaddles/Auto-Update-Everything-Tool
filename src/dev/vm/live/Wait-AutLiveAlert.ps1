# Wait-AutLiveAlert.ps1 - HOST side (dev only). Blocks until the mirrored live.log has a
# line worth a look after FromLine (ALERT, STAGE, RUN DONE, SLOW, CLOCK, QUEUE ...) or
# MaxWaitSec passes. Prints the new lines (newest MaxLines) and NEXT=<n> for next time.
param([int]$FromLine = 0, [int]$MaxWaitSec = 540, [int]$MaxLines = 60, [string]$Vm = 'AUT-Win11-Test')
$f = Join-Path "D:\VMs\results\$Vm\live" 'live.log'
$pat = 'ALERT|\bSTAGE\b|RUN DONE|NEW GUEST LOG|\bSLOW\b|\bEXEC\b|CLOCK|SIDECAR|WATCH stop|QUEUE .*(done|finished|start|STOP)|\bCMD\b'
$deadline = (Get-Date).AddSeconds($MaxWaitSec)
$lines = @()
while ($true) {
    $lines = $(if (Test-Path -LiteralPath $f) { @(Get-Content -LiteralPath $f) } else { @() })
    $new = $(if ($lines.Count -gt $FromLine) { @($lines[$FromLine..($lines.Count - 1)]) } else { @() })
    if (@($new | Where-Object { $_ -match $pat }).Count -gt 0) { break }
    if ((Get-Date) -ge $deadline) { break }
    Start-Sleep -Seconds 15
}
$new = $(if ($lines.Count -gt $FromLine) { @($lines[$FromLine..($lines.Count - 1)]) } else { @() })
if ($new.Count -gt $MaxLines) { '(' + ($new.Count - $MaxLines) + ' older new line(s) skipped)'; $new = @($new | Select-Object -Last $MaxLines) }
if ($new.Count -eq 0) { '(nothing new in ' + $MaxWaitSec + ' s)' }
$new
'NEXT=' + $lines.Count
