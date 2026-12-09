# Static.psm1 - the static bug checks behind build\Test-Static.ps1 and tests\Static.Tests.ps1
# (dev only, read-only). See Test-Static.ps1 for what each check finds.
Set-StrictMode -Version 2.0

function Get-AutStaticFiles {
    param([Parameter(Mandatory = $true)][string]$Root, [switch]$IncludeTests)
    $skip = [regex]'\\(logs|state|temp|tests\\results|tests\\fixtures)\\'
    $all = @(Get-ChildItem -LiteralPath $Root -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psm1' -and -not $skip.IsMatch($_.FullName.Substring($Root.Length)) })
    if ($IncludeTests) { return $all }
    return @($all | Where-Object { $_.FullName -notmatch '\\tests\\' })
}

function Read-AutStaticAst {
    param([Parameter(Mandatory = $true)][string]$Path)
    $tok = $null; $err = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tok, [ref]$err)
    if (@($err).Count -gt 0) { throw ('parse error in ' + $Path + ': ' + $err[0].Message) }
    return $ast
}

function Test-AutStaticCalls {
    # -> @( issue strings ). Files: every .ps1 / .psm1 (tests included: they call the tool).
    param([Parameter(Mandatory = $true)][string]$Root)
    $defs = @{}; $exports = @{}; $asts = @{}
    foreach ($f in @(Get-AutStaticFiles -Root $Root -IncludeTests)) {
        $ast = Read-AutStaticAst -Path $f.FullName
        $asts[$f.FullName] = $ast
        foreach ($fn in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            $params = @(); $mand = @()
            $pl = @(); if ($fn.Body.ParamBlock) { $pl = @($fn.Body.ParamBlock.Parameters) } elseif ($fn.Parameters) { $pl = @($fn.Parameters) }
            foreach ($p in $pl) {
                $n = $p.Name.VariablePath.UserPath; $params += $n
                foreach ($a in $p.Attributes) {
                    if ($a -is [Management.Automation.Language.AttributeAst] -and $a.TypeName.Name -eq 'Parameter') {
                        foreach ($na in $a.NamedArguments) { if ($na.ArgumentName -eq 'Mandatory' -and $na.Argument.Extent.Text -ne '$false') { $mand += $n } }
                    }
                }
            }
            $name = $fn.Name.Replace('global:', '')
            if (-not $defs.ContainsKey($name)) { $defs[$name] = New-Object System.Collections.ArrayList }
            [void]$defs[$name].Add([pscustomobject]@{ File = $f.FullName; Params = $params; Mandatory = $mand })
        }
        $names = New-Object System.Collections.ArrayList; $has = $false
        foreach ($c in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Export-ModuleMember' }, $true)) {
            $has = $true
            foreach ($s in $c.FindAll({ param($n) $n -is [Management.Automation.Language.StringConstantExpressionAst] }, $true)) { [void]$names.Add([string]$s.Value) }
        }
        $exports[$f.FullName] = [pscustomobject]@{ Has = $has; Names = $names.ToArray() }
    }
    $common = 'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'InformationAction', 'ErrorVariable', 'WarningVariable', 'InformationVariable', 'OutVariable', 'OutBuffer', 'PipelineVariable', 'WhatIf', 'Confirm'
    $issues = New-Object System.Collections.ArrayList
    foreach ($path in $asts.Keys) {
        $rel = $path.Substring($Root.Length + 1)
        foreach ($c in $asts[$path].FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
            $name = $c.GetCommandName()
            if (-not $name) { continue }
            $at = $rel + ':' + $c.Extent.StartLineNumber + ' ' + $name
            if (-not $defs.ContainsKey($name)) {
                if ($name -cmatch '^[A-Z][a-z]+-Aut[A-Z]') { [void]$issues.Add('CALLS undefined function  ' + $at) }
                continue
            }
            $cands = @($defs[$name])
            $d = @($cands | Where-Object { $_.File -eq $path })
            $d = $(if ($d.Count -gt 0) { $d[0] } else { $cands[0] })
            if ($d.File -ne $path -and $d.File -match '\.psm1$') {
                $any = @($cands | Where-Object { $exports[$_.File].Has -and ($exports[$_.File].Names -contains $name) })
                if ($any.Count -eq 0 -and $exports[$d.File].Has) { [void]$issues.Add('CALLS not exported       ' + $at + ' (defined in ' + $d.File.Substring($Root.Length + 1) + ')') }
            }
            $given = @(); $splat = $false
            foreach ($e in $c.CommandElements) {
                if ($e -is [Management.Automation.Language.CommandParameterAst]) { $given += $e.ParameterName }
                elseif ($e -is [Management.Automation.Language.VariableExpressionAst] -and $e.Splatted) { $splat = $true }
            }
            foreach ($g in $given) {
                if ($common -contains $g) { continue }
                if ($d.Params -contains $g) { continue }
                $pre = @($d.Params | Where-Object { $_ -like ($g + '*') })
                if ($pre.Count -eq 0) { [void]$issues.Add('CALLS unknown parameter   ' + $at + ' -' + $g + ' (has: ' + ($d.Params -join ',') + ')') }
                elseif ($pre.Count -gt 1) { [void]$issues.Add('CALLS ambiguous parameter ' + $at + ' -' + $g) }
            }
            $piped = ($c.Parent -is [Management.Automation.Language.PipelineAst] -and $c.Parent.PipelineElements.Count -gt 1 -and $c.Parent.PipelineElements[0] -ne $c)
            if (-not $splat -and -not $piped) {
                $positional = 0; $prevParam = $false
                foreach ($e in @($c.CommandElements | Select-Object -Skip 1)) {
                    if ($e -is [Management.Automation.Language.CommandParameterAst]) { $prevParam = $true } elseif (-not $prevParam) { $positional++ } else { $prevParam = $false }
                }
                foreach ($m in $d.Mandatory) {
                    $hit = @($given | Where-Object { $m -like ($_ + '*') }).Count -gt 0
                    if (-not $hit -and $positional -eq 0) { [void]$issues.Add('CALLS missing mandatory  ' + $at + ' needs -' + $m) }
                }
            }
        }
    }
    return $issues.ToArray()
}

function Test-AutStaticVars {
    param([Parameter(Mandatory = $true)][string]$Root)
    $auto = @('_', 'args', 'input', 'true', 'false', 'null', 'PSItem', 'this', 'Matches', 'Error', 'Host', 'ExecutionContext', 'PSScriptRoot', 'PSCommandPath', 'MyInvocation',
        'ErrorActionPreference', 'ProgressPreference', 'VerbosePreference', 'WarningPreference', 'DebugPreference', 'InformationPreference', 'ConfirmPreference', 'WhatIfPreference', 'PSVersionTable', 'LASTEXITCODE', 'HOME', 'PWD', 'PID',
        'StackTrace', 'PSBoundParameters', 'PSCmdlet', 'foreach', 'switch', 'Event', 'Sender', 'ShellId', 'NestedPromptLevel', 'OFS', 'PSCulture', 'PSUICulture', 'PSHOME', 'IsWindows', 'PSDefaultParameterValues', 'Profile')
    $issues = New-Object System.Collections.ArrayList
    $strip = { param($s) ($s -replace '^(script|global|local|private):', '') }
    foreach ($f in @(Get-AutStaticFiles -Root $Root)) {
        $ast = Read-AutStaticAst -Path $f.FullName
        $top = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
        $inFn = { param($node) $p = $node.Parent; while ($p) { if ($p -is [Management.Automation.Language.FunctionDefinitionAst]) { return $true }; $p = $p.Parent }; return $false }
        foreach ($a in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] }, $true)) {
            $scoped = ($a.Left.Extent.Text -match '^\$(script|global):')
            if ((-not (& $inFn $a)) -or $scoped) { foreach ($v in $a.Left.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true)) { [void]$top.Add((& $strip $v.VariablePath.UserPath)) } }
        }
        foreach ($fe in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.ForEachStatementAst] }, $true)) { if (-not (& $inFn $fe)) { [void]$top.Add($fe.Variable.VariablePath.UserPath) } }
        if ($ast.ParamBlock) { foreach ($pp in $ast.ParamBlock.Parameters) { [void]$top.Add($pp.Name.VariablePath.UserPath) } }
        foreach ($fn in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
            if (& $inFn $fn) { continue }   # nested functions are covered by their outer function
            $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
            foreach ($x in $fn.FindAll({ param($n) $n -is [Management.Automation.Language.ParameterAst] }, $true)) { [void]$set.Add($x.Name.VariablePath.UserPath) }
            foreach ($x in $fn.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] }, $true)) { foreach ($v in $x.Left.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true)) { [void]$set.Add((& $strip $v.VariablePath.UserPath)) } }
            foreach ($x in $fn.FindAll({ param($n) $n -is [Management.Automation.Language.ForEachStatementAst] }, $true)) { [void]$set.Add($x.Variable.VariablePath.UserPath) }
            foreach ($x in $fn.FindAll({ param($n) $n -is [Management.Automation.Language.ForStatementAst] -and $null -ne $n.Initializer }, $true)) { foreach ($v in $x.Initializer.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true)) { [void]$set.Add($v.VariablePath.UserPath) } }
            foreach ($x in $fn.FindAll({ param($n) $n -is [Management.Automation.Language.ConvertExpressionAst] -and $n.Type.TypeName.Name -eq 'ref' }, $true)) { foreach ($v in $x.Child.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true)) { [void]$set.Add($v.VariablePath.UserPath) } }
            foreach ($x in $fn.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
                $els = $x.CommandElements
                for ($i = 1; $i -lt $els.Count - 1; $i++) {
                    if ($els[$i] -is [Management.Automation.Language.CommandParameterAst] -and $els[$i].ParameterName -match '^(OutVariable|ov|ErrorVariable|ev|WarningVariable|wv|InformationVariable|iv|PipelineVariable|pv|Variable)$') { [void]$set.Add(([string]$els[$i + 1].Extent.Text).Trim("'", '"', '+')) }
                }
                if ($x.GetCommandName() -in 'Set-Variable', 'New-Variable') { foreach ($e in $els) { if ($e -is [Management.Automation.Language.StringConstantExpressionAst]) { [void]$set.Add([string]$e.Value) } } }
            }
            $seen = @{}
            foreach ($r in $fn.FindAll({ param($n) $n -is [Management.Automation.Language.VariableExpressionAst] }, $true)) {
                $up = $r.VariablePath.UserPath
                if ($up -match '^(env|using|variable|function|alias):') { continue }
                $up = & $strip $up
                if ($auto -contains $up -or $set.Contains($up) -or $top.Contains($up) -or $seen.ContainsKey($up)) { continue }
                $seen[$up] = 1
                [void]$issues.Add('VARS read but never set    ' + $f.FullName.Substring($Root.Length + 1) + ':' + $r.Extent.StartLineNumber + ' function ' + $fn.Name + ' reads $' + $up)
            }
        }
    }
    return $issues.ToArray()
}

function Test-AutStaticCmdlets {
    param([Parameter(Mandatory = $true)][string]$Root)
    $files = @(Get-AutStaticFiles -Root $Root -IncludeTests)
    $asts = @{}; $defined = @{}
    foreach ($f in $files) {
        $ast = Read-AutStaticAst -Path $f.FullName; $asts[$f.FullName] = $ast
        foreach ($fn in $ast.FindAll({ param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] }, $true)) { $defined[$fn.Name.Replace('global:', '')] = 1 }
    }
    $common = 'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'InformationAction', 'ErrorVariable', 'WarningVariable', 'InformationVariable', 'OutVariable', 'OutBuffer', 'PipelineVariable', 'WhatIf', 'Confirm', 'EV', 'EA', 'WA', 'IA', 'IV', 'OV', 'OB', 'PV', 'VB', 'DB', 'WV'
    $provider = 'Get-ChildItem', 'Get-Item', 'Get-Content', 'Set-Content', 'Add-Content', 'New-Item', 'Copy-Item', 'Move-Item', 'Remove-Item', 'Get-ItemProperty', 'Set-ItemProperty', 'New-ItemProperty', 'Test-Path', 'Get-Acl', 'Set-Acl', 'Rename-Item', 'Clear-Item', 'Get-ItemPropertyValue', 'Remove-ItemProperty'
    $cache = @{}; $issues = New-Object System.Collections.ArrayList
    foreach ($path in $asts.Keys) {
        foreach ($c in $asts[$path].FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true)) {
            $name = $c.GetCommandName()
            if (-not $name -or $defined.ContainsKey($name)) { continue }
            if (-not $cache.ContainsKey($name)) {
                $cmd = @(Get-Command $name -ErrorAction SilentlyContinue | Select-Object -First 1)   # presence test: an unknown name is simply not a built-in
                $set = $null
                if ($cmd.Count -gt 0) {
                    $cm = $cmd[0]
                    if ($cm.CommandType -eq 'Alias') { $cm = $cm.ResolvedCommand }
                    if ($null -ne $cm -and $cm.CommandType -in 'Cmdlet', 'Function') {
                        $set = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
                        foreach ($k in $cm.Parameters.Keys) { [void]$set.Add($k); foreach ($al in $cm.Parameters[$k].Aliases) { [void]$set.Add($al) } }
                        if ($provider -contains $cm.Name) {
                            foreach ($pp in 'C:\Windows', 'HKLM:\SOFTWARE') { try { $dyn = Get-Command $cm.Name -ArgumentList $pp -ErrorAction Stop; foreach ($k in $dyn.Parameters.Keys) { [void]$set.Add($k) } } catch { } }
                        }
                    }
                }
                $cache[$name] = $set
            }
            $set = $cache[$name]
            if ($null -eq $set) { continue }
            foreach ($e in $c.CommandElements) {
                if ($e -isnot [Management.Automation.Language.CommandParameterAst]) { continue }
                $g = $e.ParameterName
                if ($common -contains $g -or $set.Contains($g)) { continue }
                if (@($set | Where-Object { $_ -like ($g + '*') }).Count -ge 1) { continue }
                [void]$issues.Add('CMDLETS unknown parameter ' + $path.Substring($Root.Length + 1) + ':' + $c.Extent.StartLineNumber + ' ' + $name + ' -' + $g + ' (PowerShell ' + $PSVersionTable.PSVersion + ')')
            }
        }
    }
    return $issues.ToArray()
}


Export-ModuleMember -Function Get-AutStaticFiles, Test-AutStaticCalls, Test-AutStaticVars, Test-AutStaticCmdlets
