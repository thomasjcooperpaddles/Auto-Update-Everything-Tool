# Resume.psm1 - picks the run back up after the user restarts.
#   - logon trigger for the SIGNED-IN user (Win32_ComputerSystem.UserName - not
#     $env:USERNAME, that's whoever elevated). Won't arm if that user isn't an admin.
#   - Interactive + RunLevel Highest = elevated with no UAC prompt.
#   - task defaults skip/stop on battery and allow 3 days, so those are overridden.
#   - C:\ProgramData subfolders are user-writable by default, so the folder ACL is
#     replaced by SID (SYSTEM + Administrators full, Users read).
#   - the stick is found by a GUID marker file (exFAT serials change on reformat).
#   - only a REAL restart counts toward the 3-resume limit - Fast Startup "Shut down"
#     and ARSO fire the logon trigger too.
#   - a resume.json that's missing / complete / someone else's removes the task.

Set-StrictMode -Version 2.0

$script:TaskName = 'AutoUpdateTool-Resume'
$script:PdDir = Join-Path $env:ProgramData 'AutoUpdateTool'

function Get-AutStickMarker {
    # The stick's marker GUID; made on the stick if it's not there yet.
    param([Parameter(Mandatory = $true)][string]$ToolRoot)
    $f = Join-Path $ToolRoot 'AutoUpdateTool.id'
    if (-not (Test-Path -LiteralPath $f)) { [IO.File]::WriteAllText($f, [guid]::NewGuid().ToString(), (New-Object Text.UTF8Encoding($false))) }
    return ([IO.File]::ReadAllText($f)).Trim()
}

function Get-AutLastBootUtc {
    return ([datetime](Get-CimInstance -ClassName Win32_OperatingSystem).LastBootUpTime).ToUniversalTime()
}

function Test-AutRealRestart {
    # Pure. Counts only if the PC booted after the run armed the resume.
    param([Parameter(Mandatory = $true)][datetime]$ArmedUtc, [Parameter(Mandatory = $true)][datetime]$LastBootUtc)
    # Compare as UTC both sides: DateTime compare ignores Kind, and a [datetime]'...Z'
    # cast gives LOCAL time.
    return ($LastBootUtc.ToUniversalTime() -gt $ArmedUtc.ToUniversalTime())
}

function Get-AutResumeDecision {
    # Pure. Resume / Wait / GiveUp / Orphan.
    param($ResumeState, [datetime]$LastBootUtc, [int]$MaxResumes = 3)
    if ($null -eq $ResumeState) { return [pscustomobject]@{ Action = 'Orphan'; Reason = 'no resume.json: nothing to resume'; NextCount = 0 } }
    $n = @(Get-AutPropertyNames $ResumeState)
    if ($n -contains 'complete' -and [bool]$ResumeState.complete) { return [pscustomobject]@{ Action = 'Orphan'; Reason = 'run already complete'; NextCount = 0 } }
    $armed = [datetime]::Parse([string]$ResumeState.armed_utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AdjustToUniversal)
    $count = [int]$ResumeState.resume_count
    if (-not (Test-AutRealRestart -ArmedUtc $armed -LastBootUtc $LastBootUtc)) { return [pscustomobject]@{ Action = 'Wait'; Reason = 'no restart since the run asked for one (Shut down with Fast Startup does not finish updates): use Restart'; NextCount = $count } }
    if ($count + 1 -gt $MaxResumes) { return [pscustomobject]@{ Action = 'GiveUp'; Reason = ('already resumed ' + $count + ' time(s); limit ' + $MaxResumes); NextCount = $count } }
    return [pscustomobject]@{ Action = 'Resume'; Reason = ('resume ' + ($count + 1) + ' of ' + $MaxResumes); NextCount = ($count + 1) }
}

function Get-AutOperatorAccount {
    # The signed-in console user, and whether they're a local admin.
    $ErrorActionPreference = 'Stop'
    $u = [string](Get-CimInstance -ClassName Win32_ComputerSystem).UserName
    if ([string]::IsNullOrEmpty($u)) { return [pscustomobject]@{ User = $null; IsAdmin = $false } }
    $isAdmin = $false
    try {
        $sid = (New-Object Security.Principal.NTAccount($u)).Translate([Security.Principal.SecurityIdentifier]).Value
        $adm = Get-AutLocalAdmins
        $isAdmin = (@($adm.Members | Where-Object { $_.Sid -eq $sid }).Count -gt 0)
    } catch { $isAdmin = $false }
    return [pscustomobject]@{ User = $u; IsAdmin = $isAdmin }
}

function Set-AutHardenedFolder {
    # Folder ACL by SID: SYSTEM + Administrators full, Users read/execute.
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$Path)
    Assert-AutWriteAllowed -Context $Context -What ('ACL on ' + $Path)
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path | Out-Null }
    $di = New-Object IO.DirectoryInfo($Path)
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $inh = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    foreach ($s in @(@('S-1-5-18', 'FullControl'), @('S-1-5-32-544', 'FullControl'), @('S-1-5-32-545', 'ReadAndExecute'))) {
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier($s[0])), $s[1], $inh, 'None', 'Allow')))
    }
    $acl.SetOwner((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')))
    $di.SetAccessControl($acl)
}

function Register-AutResume {
    # Arms the resume (-Auto only).
    param([Parameter(Mandatory = $true)][hashtable]$Context, [Parameter(Mandatory = $true)][string]$NextStage)
    Assert-AutWriteAllowed -Context $Context -What 'resume task'
    $ErrorActionPreference = 'Stop'
    $op = Get-AutOperatorAccount
    if ($null -eq $op.User) { return [pscustomobject]@{ Ok = $false; Reason = 'no signed-in console user to resume for' } }
    if (-not $op.IsAdmin) { return [pscustomobject]@{ Ok = $false; Reason = ('signed-in user ' + $op.User + ' is not a local administrator: an elevated resume task cannot run for it') } }
    # Any old folder gets REMOVED first: a file planted there earlier keeps its own
    # user-writable ACL even after the folder ACL changes, and Copy-Item over it keeps
    # that ACL too. So: fresh folder -> harden -> copy -> check owner and hash.
    if (Test-Path -LiteralPath $script:PdDir) { Remove-Item -LiteralPath $script:PdDir -Recurse -Force }
    Set-AutHardenedFolder -Context $Context -Path $script:PdDir
    $owner = (Get-Acl -LiteralPath $script:PdDir).GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($owner -ne 'S-1-5-32-544') { return [pscustomobject]@{ Ok = $false; Reason = ('resume folder owner is ' + $owner + ', not Administrators: resume not armed') } }
    $src = Join-Path $Context.ToolRoot 'src\resume\resume.ps1'
    $dst = Join-Path $script:PdDir 'resume.ps1'
    Copy-Item -LiteralPath $src -Destination $dst -Force
    $hs = (Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash; $hd = (Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash
    if ($hs -ne $hd) { return [pscustomobject]@{ Ok = $false; Reason = ('resume.ps1 copy does not match the stick (SHA-256 ' + $hd + ' vs ' + $hs + '): resume not armed') } }
    $marker = Get-AutStickMarker -ToolRoot $Context.ToolRoot
    # A dev-mode run resumes in dev mode (VM tests). Still two keys: the tool also
    # needs dev\DEV_MODE, which a release stick doesn't have.
    $dev = $false
    if ($Context.ContainsKey('DevModeInfo') -and $null -ne $Context['DevModeInfo'] -and (@(Get-AutPropertyNames $Context['DevModeInfo']) -contains 'Enabled')) { $dev = [bool]$Context['DevModeInfo'].Enabled }
    [IO.File]::WriteAllText((Join-Path $script:PdDir 'pointer.json'), (ConvertTo-Json -InputObject ([ordered]@{ marker = $marker; dev_mode = $dev }) -Depth 2), (New-Object Text.UTF8Encoding($false)))
    $prev = $null
    $rp = Join-Path $Context.StateDir 'resume.json'
    $r = Read-AutStateFile -Path $rp
    $count = 0; if ($r.Exists -and -not $r.Corrupt -and $null -ne $r.Data -and [string]$r.Data.run_id -eq $Context.RunId) { $count = [int]$r.Data.resume_count }
    $relFolder = $Context.RunFolder.Substring($Context.ToolRoot.TrimEnd('\').Length).TrimStart('\')
    Write-AutStateFile -Path $rp -Data ([ordered]@{ run_id = $Context.RunId; run_folder = $relFolder; next_stage = $NextStage; resume_count = $count; armed_utc = [DateTime]::UtcNow.ToString('o'); reasons = @($Context.RebootReasons); snapshot_ok = [bool]$Context.SnapshotOk; run_only_settings = @($Context.RunOnlySettings); complete = $false }) | Out-Null
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $act = New-ScheduledTaskAction -Execute $ps -Argument ('-NoProfile -ExecutionPolicy Bypass -File "' + $dst + '"')
    $trg = New-ScheduledTaskTrigger -AtLogOn -User $op.User
    $pri = New-ScheduledTaskPrincipal -UserId $op.User -LogonType Interactive -RunLevel Highest
    $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 8) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $script:TaskName -Action $act -Trigger $trg -Principal $pri -Settings $set -Force | Out-Null
    return [pscustomobject]@{ Ok = $true; Reason = ('armed for ' + $op.User + ', next stage ' + $NextStage + '; resume.ps1 SHA-256 ' + $hd + ', folder owner Administrators') }
}

function Unregister-AutResume {
    # Removes the task and the ProgramData folder, marks resume.json complete.
    param([Parameter(Mandatory = $true)][hashtable]$Context)
    Assert-AutWriteAllowed -Context $Context -What 'remove resume task'
    $removed = @()
    if ($null -ne (Get-ScheduledTask -TaskName $script:TaskName -ErrorAction SilentlyContinue)) { Unregister-ScheduledTask -TaskName $script:TaskName -Confirm:$false; $removed += 'task' }   # presence test
    if (Test-Path -LiteralPath $script:PdDir) { Remove-Item -LiteralPath $script:PdDir -Recurse -Force; $removed += 'ProgramData folder' }
    $rp = Join-Path $Context.StateDir 'resume.json'
    if (Test-Path -LiteralPath $rp) { $r = Read-AutStateFile -Path $rp; if ($r.Exists -and -not $r.Corrupt) { $d = $r.Data; $d | Add-Member -NotePropertyName complete -NotePropertyValue $true -Force; Write-AutStateFile -Path $rp -Data $d | Out-Null; $removed += 'resume.json marked complete' } }
    return $removed
}

Export-ModuleMember -Function Get-AutStickMarker, Get-AutLastBootUtc, Test-AutRealRestart, Get-AutResumeDecision, Get-AutOperatorAccount, Set-AutHardenedFolder, Register-AutResume, Unregister-AutResume
