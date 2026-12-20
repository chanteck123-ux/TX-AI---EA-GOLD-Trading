#requires -Version 7.3
# Check the published, non-trading study. With a private snapshot, also rebuild and replay.
[CmdletBinding()]
param([string] $InputDirectory)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
function Confirm-S8Hash([string] $File, [string] $Expected) {
    if ((Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -ne $Expected) {
        throw "SHA-256 mismatch: $([IO.Path]::GetFileName($File))"
    }
}
$receipt = Get-Content -LiteralPath "$PSScriptRoot/BUILD_RECEIPT.json" -Raw | ConvertFrom-Json
Confirm-S8Hash "$PSScriptRoot/protocol.json" $receipt.protocol_sha256
Confirm-S8Hash "$PSScriptRoot/results.json" $receipt.published_results_sha256_lf
foreach ($name in 'Audit.cs','S8Hss.cs','S8Audit.csproj') {
    Confirm-S8Hash "$PSScriptRoot/$name" $receipt.recheck.sha256.$name
}
$protocol = Get-Content -LiteralPath "$PSScriptRoot/protocol.json" -Raw | ConvertFrom-Json
$results = Get-Content -LiteralPath "$PSScriptRoot/results.json" -Raw | ConvertFrom-Json
if ($results.scope -cne 'S8_BAR_PREDICATES_NO_FILLS' -or $protocol.execution -or
    $results.output.Count -ne 4 -or $receipt.first.sha256.'run-01.json' -cne $receipt.recheck.private_sha256.'run-02.json') {
    throw 'Wrong scope, group count or replay identity'
}
$total = 0
$unique = 0
for ($i=0; $i -lt 4; $i++) {
    $g = $results.output[$i]
    $inputRow = $protocol.inputs[$i]
    if ($g.timeframe -cne $inputRow.tf -or ('2026-{0:D2}' -f $g.month) -cne $inputRow.month -or
        $g.rows -ne $inputRow.rows -or ($g.variants.N -join ',') -cne '1,2,3' -or
        $g.structure -lt $g.clean -or $g.clean -lt $g.doji) { throw "Wrong group $i" }
    $failures = ($g.firstFailureN1.PSObject.Properties.Value | Measure-Object -Sum).Sum
    if ($g.warmup + $g.excludedGap + $failures + $g.variants[0].signals -ne $g.rows) { throw "Missing bars in $i" }
    $unique += $g.variants[0].signals
    $limit = $g.doji
    foreach ($v in $g.variants) {
        if ($v.longs + $v.shorts -ne $v.signals -or $v.signals -gt $limit -or
            $v.sameColor -gt $v.signals -or [Math]::Min($v.longs,$v.shorts) -lt 0) { throw "Bad counts in $i" }
        $limit = $v.signals
        $total += $limit
    }
}
if ($total -ne $results.positiveCases -or $total -ne $results.equalityCases -or
    $unique -ne $receipt.distinct_timeframe_bar_triggers) { throw 'Overlapping totals' }
"PASS public evidence: $unique timeframe/bar triggers, $total variant passes"
if (!$InputDirectory) { return }
$directory = (Resolve-Path -LiteralPath $InputDirectory).Path
foreach ($f in $protocol.inputs) { Confirm-S8Hash (Join-Path $directory $f.input) $f.sha256 }
& dotnet build "$PSScriptRoot/S8Audit.csproj" --configuration Release --nologo
if ($LASTEXITCODE) { throw 'Build failed' }
$actual = & dotnet "$PSScriptRoot/bin/Release/net10.0/S8Audit.dll" "$PSScriptRoot/protocol.json" $directory
if ($LASTEXITCODE) { throw 'Replay failed' }
$expected = [IO.File]::ReadAllText("$PSScriptRoot/results.json").TrimEnd()
if (($actual -join "`n") -cne $expected) { throw 'Replay output changed' }
'PASS private reproduction: matched all 12 diagnostic cells'
