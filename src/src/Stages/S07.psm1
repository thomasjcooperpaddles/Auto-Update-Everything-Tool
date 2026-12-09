# S07.psm1 - Defender signature update + quick scan (only when Defender is the active AV).

Set-StrictMode -Version 2.0

function Invoke-Stage {
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    $ErrorActionPreference = 'Stop'
    $d = Get-AutDefenderState
    if (-not (Test-AutDefenderActive -State $d)) {
        Write-AutEvent -Stage 'S07' -Module 'Defender' -Kind 'skipped' -Target 'Defender' -After $d -Message ('Defender is not the active antivirus (mode ' + $d.Mode + $(if ($d.Error) { ', ' + $d.Error } else { '' }) + '): update and scan skipped') | Out-Null
        return
    }
    if ($Context.Offline) { Write-AutEvent -Stage 'S07' -Module 'Defender' -Kind 'skipped' -Target 'signatures' -Message 'offline: signature update skipped' | Out-Null }
    else {
        $u = Update-AutDefenderSignatures -Context $Context
        Write-AutEvent -Stage 'S07' -Module 'Defender' -Kind $(if ($u.Fresh) { 'fixed' } else { 'failed' }) -Target 'signatures' -Before $d.SigAgeHours -After $u.Steps -Method 'Update-MpSignature chain' -Message ($(if ($u.Fresh) { 'signatures under 24 h old' } else { 'signatures still older than 24 h after every update method' })) | Out-Null
    }
    # The quick scan runs in the background while S08-S11 work, and S12 collects it.
    # Its start time is carried, so a restart in between still gets a real result.
    $b = Start-AutDefenderScanBackground -Context $Context
    $Context['DefenderScan'] = $b
    Set-AutRunCarry -Context $Context -Name 'DefenderScanStartUtc' -Value @($b.StartUtc.ToString('o'))
    Write-AutEvent -Stage 'S07' -Module 'Defender' -Kind $(if ($b.Error) { 'failed' } else { 'info' }) -Target 'quick scan' -Method 'Start-MpScan -ScanType QuickScan -AsJob' -Message $(if ($b.Error) { 'quick scan could not start: ' + $b.Error } else { 'quick scan started in the background; the result is collected in S12' }) | Out-Null
}

Export-ModuleMember -Function Invoke-Stage
