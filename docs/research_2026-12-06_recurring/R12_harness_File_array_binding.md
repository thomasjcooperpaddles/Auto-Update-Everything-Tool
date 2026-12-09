# R12 - Harness handover: array passed through powershell.exe -File (recurring item 10)

Researched 2026-12-06, by hand. Weights: [D-official] > [D-blog] >
[D-community]. [P] = project data. [I] = my inference.

## The problem in one line

2026-12-06: Invoke-AutPlanLoop `-WaitForPids` arrived as one value through
`powershell.exe -File`, so the loop did not wait and cut off c3 and an apps
build. My first fix split the string but assigned the array back to the
`[string]` parameter, which joined it into one string again: the loop hung.
Final fix: split into a new variable `$waitIds`; dry-run tested; regression
test "no array assigned to a scalar-typed parameter in any dev\vm script".
FIXED.

## What the sources say

| # | Source | Weight | Finding |
|---|---|---|---|
| 1 | [about_PowerShell_exe (5.1)](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_powershell_exe?view=powershell-5.1) | D-official | "The File parameter can't support scripts using a parameter that expects an array of argument values ... it's passed as a string." Arguments after -File are taken literally (no PowerShell parsing). |
| 2 | [about_Pwsh](https://docs.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_pwsh) | D-official | Same limitation in PowerShell 7's -File. |
| 3 | [about_Type_Conversion](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_type_conversion?view=powershell-7.5) | D-official | Assigning to a type-constrained variable converts the value; `[string] @(1, 2, 3)` joins the elements with a space (or $OFS). A `[string]` parameter stays `[string]` for every later assignment - the cause of the hang. |
| 4 | [PowerShell team: What is $OFS](https://devblogs.microsoft.com/powershell/psmdtagfaq-what-is-ofs/) | D-blog | Array-to-string uses $OFS; changing it affects all later conversions. |
| 5 | [Join-String](https://learn.microsoft.com/powershell/module/microsoft.powershell.utility/join-string) | D-official | Prefer an explicit separator over $OFS. |
| 6 | [about_Parameters](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_parameters) | D-official | Parameter types are enforced at binding; arrays bind from PowerShell syntax (comma lists), not from a native command line. |
| 7 | [about_Arrays](https://learn.microsoft.com/powershell/module/microsoft.powershell.core/about/about_arrays) | D-official | The comma operator builds arrays only inside PowerShell parsing. |
| 8 | [Q&A: passing an array parameter to a PS script from a scheduled task](https://learn.microsoft.com/en-us/answers/questions/905242/passing-an-array-parameter-to-ps-script-from-sched) | D-community | Accepted answer: a true array cannot be passed with -File; pass one string and split it inside the script (our final fix). |
| 9 | [UVM: scheduled tasks, -file and array values](https://gcd.w3.uvm.edu/2016/05/scheduled-tasks-powershells-file-parameter) | D-community | Works interactively, fails under -File: the list arrives as one parameter. |
| 10 | [Docker forum: passing an array to a PowerShell image](https://forums.docker.com/t/passing-an-array-when-running-a-powershell-image/149689) | D-community | `[string[]]$Items` printed "a,b,c" as one item under -File. |
| 11 | [SO mirror: run script from command line and pass a string array](https://daily-blog.netlify.app/questions/2160432) | D-community | -Command parses arrays but loses the script's exit code - why -File plus split is the better choice for the harness. |
| 12 | [How PowerShell converts an array into a string](https://www.computerperformance.co.uk/powershell/array-string/) | D-community | Same join rule, with examples. |
| 13 | [PowerShell language spec ch. 7 (expressions / conversions)](https://learn.microsoft.com/hu-hu/powershell/scripting/lang-spec/chapter-07) | D-official | Formal conversion rules behind 3. |

## What this means for us

1. **Both halves of the bug are documented behaviour** (1, 3): -File passes a
   string; a `[string]` parameter re-joins anything assigned to it. The final
   fix (split into a new untyped variable) is the documented workaround (8).
2. **The bug class is wider than one parameter** [I]: any dev\vm script started
   with -File that declares `[int[]]` / `[string[]]` parameters gets ONE value.
   The regression test covers re-assignment; it does not yet check for array
   parameters in scripts that are started with -File.
3. Keep -File (exit codes, 11); pass lists as one delimited string.

## Options

| Option | Effect | Scope |
|---|---|---|
| A. Extend the regression test: a dev\vm script launched with -File must not declare an array-typed parameter (or must split a string) | closes the class | dev only. Checked 2026-12-06: Invoke-AutBrokenCycles `[int[]]$Variants / $AuditFor` are launched with -File (Invoke-AutPlanLoop:60, Invoke-AutNightQueue:20) but always with ONE value each - safe today; a comma list there would arrive as one string and fail to bind. |
| B. Leave as is | fixed for -WaitForPids | none |

## Sources (count: 13)
Listed in the table above.
