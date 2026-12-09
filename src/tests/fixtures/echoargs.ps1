# Fixture: prints each argument it received on its own line, as [arg].
foreach ($a in $args) { Write-Output ('[' + $a + ']') }
