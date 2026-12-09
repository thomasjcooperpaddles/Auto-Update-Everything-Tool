# Norton.psm1 - find and remove Norton (the one removal the tool does).
#   - match: name starts with Norton AND the publisher is Gen Digital / NortonLifeLock /
#     Symantec, or it's the NortonInstaller InstStub path. Symantec Endpoint Protection
#     is left out, and so are Avast / AVG / Avira (same owner, not Norton).
#   - Norton has no documented silent removal. Order: Norton Family first (it asks
#     for the PARENT account password - the user types it, never the tool), restart,
#     then the main product, restart, then Norton Private Browser.
#   - a QuietUninstallString is only used when the product registers one.

Set-StrictMode -Version 2.0

function Get-AutNortonSignatures {
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    return ([IO.File]::ReadAllText((Join-Path $ToolRoot 'config\norton-signatures.json'), [Text.Encoding]::UTF8) | ConvertFrom-Json)
}

function Test-AutNortonEntry {
    # Pure. One uninstall entry -> is it Norton?
    param([Parameter(Mandatory = $true)]$Entry, [Parameter(Mandatory = $true)]$Sig)
    $dn = [string]$Entry.DisplayName
    if ($dn -match [string]$Sig.exclude_display_regex) { return $false }
    if ($dn -notmatch [string]$Sig.display_name_regex) { return $false }
    return (([string]$Entry.Publisher -match [string]$Sig.publisher_regex) -or ([string]$Entry.UninstallString -match [string]$Sig.uninstall_path_regex))
}

function Get-AutNortonProducts {
    # Read only. Products (with Role Family / PrivateBrowser / Main), services, Security Center.
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $ErrorActionPreference = 'Stop'
    $sig = Get-AutNortonSignatures -ToolRoot $ToolRoot
    $prods = New-Object System.Collections.ArrayList
    foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall') {
        if (-not (Test-Path -LiteralPath $k)) { continue }
        foreach ($s in @(Get-ChildItem -LiteralPath $k)) {
            $e = [pscustomobject]@{ DisplayName = [string]$s.GetValue('DisplayName'); Publisher = [string]$s.GetValue('Publisher'); UninstallString = [string]$s.GetValue('UninstallString'); QuietUninstallString = [string]$s.GetValue('QuietUninstallString'); Version = [string]$s.GetValue('DisplayVersion') }
            if (-not $e.DisplayName -or -not (Test-AutNortonEntry -Entry $e -Sig $sig)) { continue }
            $role = 'Main'
            if ($e.DisplayName -match [string]$sig.family_regex) { $role = 'Family' } elseif ($e.DisplayName -match [string]$sig.private_browser_regex) { $role = 'PrivateBrowser' }
            $e | Add-Member -NotePropertyName Role -NotePropertyValue $role
            [void]$prods.Add($e)
        }
    }
    $svcs = @(Get-Service | Where-Object { $_.Name -match [string]$sig.service_name_regex } | ForEach-Object { [string]$_.Name })
    $wsc = @()
    try { $wsc = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName AntiVirusProduct | ForEach-Object { [pscustomobject]@{ DisplayName = [string]$_.displayName; ProductState = [int]$_.productState } }) } catch { $wsc = @() }
    return [pscustomobject]@{ Products = $prods.ToArray(); Services = $svcs; Wsc = $wsc; Present = ($prods.Count -gt 0 -or $svcs.Count -gt 0) }
}

function Get-AutNortonRemovalStep {
    # Pure. Next step: Family -> Main -> PrivateBrowser, one per run (each needs a restart).
    param([object[]]$Products = @())
    foreach ($role in 'Family', 'Main', 'PrivateBrowser') {
        $p = @($Products | Where-Object { $_.Role -eq $role }) | Select-Object -First 1
        if ($null -eq $p) { continue }
        if (-not [string]::IsNullOrWhiteSpace($p.QuietUninstallString)) { return [pscustomobject]@{ Product = $p; Method = 'QuietUninstallString'; Command = $p.QuietUninstallString; Interactive = $false; Reason = 'registered quiet uninstall' } }
        $why = 'no documented silent removal: the uninstaller window opens and the operator completes it'
        if ($role -eq 'Family') { $why = 'Norton Family asks for the parent account email and password: the operator types them (the tool never does)' }
        return [pscustomobject]@{ Product = $p; Method = 'UninstallString'; Command = $p.UninstallString; Interactive = $true; Reason = $why }
    }
    return $null
}

function Get-AutUninstallArguments {
    # Pure. The arguments after the program in an uninstall string. A quoted bit stays
    # one argument with its quotes dropped - splitting on spaces broke "C:\a b\x" in two,
    # and cutting at the expanded exe length went wrong for %ProgramFiles% strings.
    param([AllowEmptyString()][string]$CommandLine)
    $c = [Environment]::ExpandEnvironmentVariables(([string]$CommandLine).Trim())
    $rest = ''
    if ($c.StartsWith('"')) { $e = $c.IndexOf('"', 1); if ($e -gt 0) { $rest = $c.Substring($e + 1) } }
    else { $m = [regex]::Match($c, '(?i)\.exe(?=\s|$)'); if ($m.Success) { $rest = $c.Substring($m.Index + 4) } }
    return @([regex]::Matches($rest, '(?:[^\s"]+|"[^"]*")+') | ForEach-Object { $_.Value -replace '"', '' })
}

function Invoke-AutNortonRemovalStep {
    # Launches ONE uninstaller and waits (the user may need to click through it).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)]$Step, [int]$TimeoutSec = 3600)
    Assert-AutWriteAllowed -Context $Context -What ('uninstall ' + $Step.Product.DisplayName)
    $exe = ConvertFrom-AutCommandLinePath -CommandLine $Step.Command
    $argv = @(Get-AutUninstallArguments -CommandLine $Step.Command)
    $r = Invoke-AutTool -FilePath $exe -ArgumentList $argv -Name 'norton-uninstall' -TimeoutSec $TimeoutSec -ArtifactDir (Join-Path $Context.RunFolder 'artifacts')
    return [pscustomobject]@{ ExitCode = $r.ExitCode; TimedOut = $r.TimedOut; Evidence = $r.StdOutFile }
}

Export-ModuleMember -Function Get-AutNortonSignatures, Test-AutNortonEntry, Get-AutNortonProducts, Get-AutNortonRemovalStep, Get-AutUninstallArguments, Invoke-AutNortonRemovalStep
