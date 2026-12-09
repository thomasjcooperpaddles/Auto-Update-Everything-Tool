# Build-AutTestCache.ps1 - a TEST-ONLY download cache on the host (dev only), so VM
# cycles don't wait on the same downloads every time. Caches the third-party apps from
# a Ninite-style list (temp\testcache\ninite-map.csv maps each to a winget id), each as
# the LATEST and one OLDER version, so the tool has real updates to find in the VM.
# Installers come from "winget download". Windows Update / Store content isn't cached -
# the tool fetches that itself. Resumable; logs to temp\testcache\cache-build.log, the
# per-app result goes in cache-manifest.json.
param(
    [string]$CacheRoot = 'D:\AI\TechSupportCHAT\AutoUpateToolWorkfolder\temp\testcache',
    [int]$OlderIndex = 3,          # versions are listed newest first: index 3 = 3 releases back (or the oldest listed)
    [string[]]$Only = @(),         # ninite keys, for a partial (re)run
    [switch]$IncludeAntivirus      # AV products are cached too, but only with this switch
)
$ErrorActionPreference = 'Continue'
$Only = @($Only | ForEach-Object { [string]$_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })   # -File passes "a,b" as one string
$apps = Join-Path $CacheRoot 'apps'
New-Item -ItemType Directory -Path $apps -Force | Out-Null
$log = Join-Path $CacheRoot 'cache-build.log'
function Write-CacheLog([string]$t) { $l = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + ' ' + $t; Write-Host $l; [IO.File]::AppendAllText($log, $l + "`r`n") }
$wg = (Get-Command winget -ErrorAction SilentlyContinue).Source   # presence test
if (-not $wg) { Write-CacheLog 'winget not found: nothing cached'; exit 1 }
$common = @('-s', 'winget', '--accept-source-agreements', '--disable-interactivity')
$rows = @(Import-Csv -LiteralPath (Join-Path $CacheRoot 'ninite-map.csv'))
$manPath = Join-Path $CacheRoot 'cache-manifest.json'
$man = [ordered]@{}
if (Test-Path -LiteralPath $manPath) { $old = [IO.File]::ReadAllText($manPath) | ConvertFrom-Json; foreach ($p in $old.PSObject.Properties) { $man[$p.Name] = $p.Value } }
Write-CacheLog ('=== cache build: ' + $rows.Count + ' Ninite entries, winget ' + (& $wg --version))

function Get-WingetVersions([string]$Id) {
    # 'winget show --versions': header, dashed line, then one version per line (newest first).
    $o = @(& $wg show --id $Id -e --versions @common 2>&1 | ForEach-Object { [string]$_ })
    $code = $LASTEXITCODE
    $i = -1; for ($k = 0; $k -lt $o.Count; $k++) { if ($o[$k] -match '^-{5,}') { $i = $k; break } }
    if ($code -ne 0 -or $i -lt 0) { return [pscustomobject]@{ Ok = $false; Versions = @(); Text = (($o | Select-Object -Last 3) -join ' | ') } }
    $v = @($o[($i + 1)..($o.Count - 1)] | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -notmatch '\s' })
    return [pscustomobject]@{ Ok = ($v.Count -gt 0); Versions = $v; Text = $null }
}

function Save-WingetVersion([string]$Id, [string]$Version, [string]$Arch, [string]$Dir) {
    if ((Test-Path -LiteralPath $Dir) -and @(Get-ChildItem -LiteralPath $Dir -File | Where-Object { $_.Extension -notmatch '\.ya?ml$' }).Count -gt 0) { return [pscustomobject]@{ Ok = $true; Cached = $true; Exit = 0; Note = 'already cached' } }
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $a = @('download', '--id', $Id, '-e', '-v', $Version, '-d', $Dir, '--accept-package-agreements') + $common
    $o = @(& $wg @a -a $Arch 2>&1 | ForEach-Object { [string]$_ }); $code = $LASTEXITCODE
    if ($code -ne 0) {   # some packages publish one architecture only: try without -a
        $o2 = @(& $wg @a 2>&1 | ForEach-Object { [string]$_ }); $code2 = $LASTEXITCODE
        if ($code2 -eq 0) { $o = $o2; $code = 0; $o += '(retried without -a ' + $Arch + ')' }
    }
    $files = @(Get-ChildItem -LiteralPath $Dir -File | Where-Object { $_.Extension -notmatch '\.ya?ml$' })
    return [pscustomobject]@{ Ok = ($code -eq 0 -and $files.Count -gt 0); Cached = $false; Exit = $code; Note = (($o | Where-Object { $_ -match '\S' } | Select-Object -Last 2) -join ' | ') }
}

foreach ($r in $rows) {
    if ($Only.Count -gt 0 -and $Only -notcontains $r.ninite) { continue }
    $entry = [ordered]@{ ninite = $r.ninite; name = $r.name; winget_id = $r.winget_id; arch = $r.arch; group = $r.group; note = $r.note; latest = $null; older = $null; results = @() }
    if ([string]::IsNullOrEmpty($r.winget_id)) { $entry.status = 'not cacheable: ' + $r.note; $man[$r.ninite] = $entry; Write-CacheLog ($r.ninite + ': skipped (' + $r.note + ')'); continue }
    if ($r.group -eq 'security' -and -not $IncludeAntivirus) { $entry.status = 'antivirus: not cached without -IncludeAntivirus'; $man[$r.ninite] = $entry; Write-CacheLog ($r.ninite + ': antivirus, skipped this pass'); continue }
    $vs = Get-WingetVersions -Id $r.winget_id
    if (-not $vs.Ok) { $entry.status = 'winget id not found or no versions: ' + $vs.Text; $man[$r.ninite] = $entry; Write-CacheLog ($r.ninite + ' (' + $r.winget_id + '): NOT FOUND ' + $vs.Text); continue }
    $entry.latest = $vs.Versions[0]
    $entry.older = $(if ($vs.Versions.Count -gt 1) { $vs.Versions[[Math]::Min($OlderIndex, $vs.Versions.Count - 1)] } else { $null })
    $res = @()
    foreach ($ver in @($entry.older, $entry.latest) | Where-Object { $_ }) {
        $dir = Join-Path (Join-Path (Join-Path $apps ($r.winget_id)) $r.arch) $ver
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $s = Save-WingetVersion -Id $r.winget_id -Version $ver -Arch $r.arch -Dir $dir
        $bytes = [int64](@(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum)   # presence test
        $res += [ordered]@{ version = $ver; ok = $s.Ok; cached_before = $s.Cached; exit = $s.Exit; dir = $dir; bytes = $bytes; seconds = [int]$sw.Elapsed.TotalSeconds; note = $s.Note }
        Write-CacheLog ($r.ninite + ' ' + $r.winget_id + ' ' + $r.arch + ' ' + $ver + ': ' + $(if ($s.Ok) { 'OK' } else { 'FAILED exit ' + $s.Exit }) + ' ' + [math]::Round($bytes / 1MB, 1) + ' MB ' + [int]$sw.Elapsed.TotalSeconds + ' s' + $(if (-not $s.Ok) { ' :: ' + $s.Note } else { '' }))
    }
    $entry.results = $res
    $entry.status = $(if (@($res | Where-Object { -not $_.ok }).Count -eq 0) { 'cached' } else { 'partly cached' })
    if (-not $entry.older) { $entry.status += ' (only one version published: no update to test)' }
    $man[$r.ninite] = $entry
    [IO.File]::WriteAllText($manPath, (ConvertTo-Json -InputObject $man -Depth 6), (New-Object Text.UTF8Encoding($false)))
}
[IO.File]::WriteAllText($manPath, (ConvertTo-Json -InputObject $man -Depth 6), (New-Object Text.UTF8Encoding($false)))
$all = @($man.Values)
$total = [int64]0; foreach ($e in $all) { foreach ($x in @($e.results)) { if ($x) { $total += [int64]$x.bytes } } }
Write-CacheLog ('=== done: ' + @($all | Where-Object { [string]$_.status -like 'cached*' }).Count + ' cached, ' + @($all | Where-Object { [string]$_.status -like 'partly*' }).Count + ' partly, ' + @($all | Where-Object { [string]$_.status -like 'winget id not found*' }).Count + ' not found, ' + @($all | Where-Object { [string]$_.status -like 'not cacheable*' -or [string]$_.status -like 'antivirus*' }).Count + ' skipped; ' + [math]::Round($total / 1GB, 2) + ' GB')
exit 0
