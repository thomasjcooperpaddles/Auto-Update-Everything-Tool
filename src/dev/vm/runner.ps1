# runner.ps1 - runs INSIDE the test VM (dev only). Started by the "AUT-Runner" task
# (RunLevel Highest, the test user's session), so the tool runs elevated with no UAC
# prompt - same as after clicking Yes. The host drops C:\aut\cmd.json { id; exe;
# args[] }, starts the task, and waits for C:\aut\out\<id>.done.
$ErrorActionPreference = 'Stop'
$out = 'C:\aut\out'
if (-not (Test-Path -LiteralPath $out)) { New-Item -ItemType Directory -Path $out | Out-Null }
$id = 'unknown'
try {
    $c = [IO.File]::ReadAllText('C:\aut\cmd.json') | ConvertFrom-Json
    $id = [string]$c.id
    $log = Join-Path $out ($id + '.console.txt')
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $argList = @($c.args | ForEach-Object { [string]$_ })
    # stdin = NUL: the window's hidden, so any prompt (the decision queue) gets an empty
    # answer = its default, instead of waiting forever.
    $line = '"' + [string]$c.exe + '" ' + (($argList | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' ') + ' < NUL'
    # Continue, not Stop: with Stop, 5.1 turns any stderr line into a terminating
    # NativeCommandError and the real exit code gets lost (-1).
    $ErrorActionPreference = 'Continue'
    & (Join-Path $env:SystemRoot 'System32\cmd.exe') /c $line *>&1 | Out-File -LiteralPath $log -Encoding utf8
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    [IO.File]::WriteAllText((Join-Path $out ($id + '.done')), ('{"exit":' + [int]$code + ',"ms":' + $sw.ElapsedMilliseconds + ',"user":"' + ([Security.Principal.WindowsIdentity]::GetCurrent().Name -replace '\\', '\\') + '"}'))
} catch {
    [IO.File]::WriteAllText((Join-Path $out ($id + '.done')), ('{"exit":-1,"error":' + (ConvertTo-Json ([string]$_.Exception.Message)) + '}'))
}
