# Log.psm1 tests (A0.7 at unit level).

Invoke-AutTest 'Log: every line is valid JSON, seq monotonic, no BOM' {
    $dir = Join-Path $global:AutTestTemp ('log1_' + [guid]::NewGuid().ToString('N'))
    Start-AutLog -RunFolder $dir -RunId 'test-run' | Out-Null
    for ($i = 0; $i -lt 50; $i++) {
        Write-AutEvent -Stage 'S00' -Module 'Test' -Kind 'info' -Target ('t' + $i) -After ([ordered]@{ nested = [ordered]@{ deep = [ordered]@{ deeper = $i } } }) -Message 'x' | Out-Null
    }
    $p = Join-Path $dir 'events.jsonl'
    $bytes = [IO.File]::ReadAllBytes($p)
    Assert-True (-not ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB)) 'file has a BOM'
    $r = Read-AutEventFile -Path $p
    Assert-Equal 50 @($r.Events).Count
    Assert-Equal 0 @($r.BadLines).Count
    for ($i = 0; $i -lt 50; $i++) { Assert-Equal ($i + 1) ([int]$r.Events[$i].seq) }
    Assert-Equal 49 ([int]$r.Events[49].after.nested.deep.deeper) 'nested value truncated (Depth)'
    Assert-True ([string]$r.Events[0].ts -match '^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$') ('ts format: ' + $r.Events[0].ts)
}

Invoke-AutTest 'Log: second Start-AutLog on the same folder continues seq' {
    $dir = Join-Path $global:AutTestTemp ('log2_' + [guid]::NewGuid().ToString('N'))
    Start-AutLog -RunFolder $dir -RunId 'r' | Out-Null
    Write-AutEvent -Stage 'S00' -Module 'T' -Kind 'info' | Out-Null
    Write-AutEvent -Stage 'S00' -Module 'T' -Kind 'info' | Out-Null
    Start-AutLog -RunFolder $dir -RunId 'r' | Out-Null
    $s = Write-AutEvent -Stage 'S00' -Module 'T' -Kind 'info'
    Assert-Equal 3 $s
}

Invoke-AutTest 'Log: a partial last line (power cut) is skipped, not fatal' {
    $dir = Join-Path $global:AutTestTemp ('log3_' + [guid]::NewGuid().ToString('N'))
    Start-AutLog -RunFolder $dir -RunId 'r' | Out-Null
    Write-AutEvent -Stage 'S00' -Module 'T' -Kind 'info' | Out-Null
    $p = Join-Path $dir 'events.jsonl'
    [IO.File]::AppendAllText($p, '{"ts":"2026-01-01T00:00:00.000Z","run_id":"r","se', (New-Object Text.UTF8Encoding($false)))
    $r = Read-AutEventFile -Path $p
    Assert-Equal 1 @($r.Events).Count
    Assert-Equal 1 @($r.BadLines).Count
    Start-AutLog -RunFolder $dir -RunId 'r' | Out-Null
    Assert-Equal 2 (Write-AutEvent -Stage 'S00' -Module 'T' -Kind 'info')
}

Invoke-AutTest 'Log: invalid kind is rejected' {
    $dir = Join-Path $global:AutTestTemp ('log4_' + [guid]::NewGuid().ToString('N'))
    Start-AutLog -RunFolder $dir -RunId 'r' | Out-Null
    Assert-Throws { Write-AutEvent -Stage 'S00' -Module 'T' -Kind 'bogus' } -Like '*Invalid event kind*'
}
