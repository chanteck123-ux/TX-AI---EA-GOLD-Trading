#requires -Version 7.5
using namespace OfflineResearch.S8

[CmdletBinding()]
param([Parameter(Mandatory)][string] $InputDirectory,
      [string] $Assembly = "$PSScriptRoot/bin/Release/net10.0/S8Audit.dll")
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ([Environment]::Version.Major -lt 10) { throw 'Use PowerShell hosted on .NET 10 or newer' }
if ('OfflineResearch.S8.S8Hss' -as [type]) { throw 'Use a fresh PowerShell process to pin the assembly' }
$receipt = Get-Content "$PSScriptRoot/BUILD_RECEIPT.json" -Raw | ConvertFrom-Json
$actualHash = (Get-FileHash -LiteralPath $Assembly).Hash.ToLowerInvariant()
if ($actualHash -ne $receipt.recheck.sha256.'bin/Release/net10.0/S8Audit.dll') { throw 'Requires the archived recheck DLL' }
if ((Get-FileHash "$PSScriptRoot/protocol.json").Hash -ne $receipt.protocol_sha256 -or
    (Get-FileHash "$PSScriptRoot/results.json").Hash -ne $receipt.published_results_sha256_lf) { throw 'Protocol or results changed' }
Add-Type -LiteralPath $Assembly
$source = Get-Content "$PSScriptRoot/protocol.json" -Raw | ConvertFrom-Json
$expected = Get-Content "$PSScriptRoot/results.json" -Raw | ConvertFrom-Json
$groups = [Collections.Generic.List[object]]::new()
$index = 0
foreach ($window in $source.inputs) {
    $tf = [int]$window.tf.Substring(1)
    $file = Join-Path $InputDirectory $window.input
    if ((Get-FileHash -LiteralPath $file).Hash -ne $window.sha256) { throw 'Unexpected monthly extract' }
    $bars = [Collections.Generic.List[Bar]]::new()
    $modes = [Collections.Generic.List[object]]::new()
    foreach ($seed in $false,$true) {
        $modes.Add(@{
            settings = @(foreach ($n in 1..3) { [S8Params]::new($tf, $n, 100, $seed) })
            hits = [Collections.Generic.List[string]]::new()
            sides = [Collections.Generic.List[string]]::new()
            counts = @(0,0,0)
            positions = [Collections.Generic.List[int]]::new()
        })
    }
    $quoteAccepted = 0
    $quoteRejected = 0
    $rejected = [Collections.Generic.List[string]]::new()
    foreach ($r in (Import-Csv -LiteralPath $file)) {
        $time = [DateTimeOffset]::FromUnixTimeSeconds([long]$r.server_epoch).DateTime
        $bid = [decimal]::Parse($r.close,[Globalization.CultureInfo]::InvariantCulture)
        $bars.Add([Bar]::new($time,[decimal]::Parse($r.open,[Globalization.CultureInfo]::InvariantCulture),[decimal]::Parse($r.high,[Globalization.CultureInfo]::InvariantCulture),[decimal]::Parse($r.low,[Globalization.CultureInfo]::InvariantCulture),$bid,[long]$r.tick_volume))
        if ($bars.Count -lt 100 -or ($time - $bars[$bars.Count-4].OpenTime).TotalMinutes -ne 3*$tf) { continue }
        $at = $time.AddMinutes($tf)
        foreach ($m in $modes) {
            foreach ($p in $m.settings) {
                $sig = [S8Hss]::Evaluate($bars,$bid,$bid,$at,$p)
                if ($sig.Side -eq [S8Side]::None) {
                    if ($sig.Reasons.Count -ne 4) { throw "Unexpected rejection at row $($bars.Count): $($sig.Reasons -join ', ')" }
                    break
                }
                $n = $p.VolumeLookback
                $key = '{0}/{1}/N{2}' -f $bars.Count,$sig.Side,$n
                $m.hits.Add($key)
                $m.sides.Add("$n/$($sig.Side)")
                $m.counts[$n-1]++
                if ($n -eq 1) { $m.positions.Add($bars.Count) }
                if ($p.EmaSmaSeed) { continue }
                $quote = [S8Hss]::Evaluate($bars,$bid,($bid + $p.TickSize),$at,$p)
                if ($quote.Side -eq [S8Side]::None) {
                    $rejected.Add("$key/$($quote.Reasons[$quote.Reasons.Count-1])")
                    if ($n -eq 1) { $quoteRejected++ }
                } else {
                    $entry = if ($sig.Side -eq [S8Side]::Long) { $bid + $p.TickSize } else { $bid }
                    if ($quote.Side -ne $sig.Side -or $quote.Entry -ne $entry -or $quote.Reward -lt $quote.Risk) { throw 'Synthetic quote error' }
                    if ($n -eq 1) { $quoteAccepted++ }
                }
            }
        }
    }
    $base = $modes[0]
    $test = $modes[1]
    $ref = $expected.output[$index++]
    if ($bars.Count -ne $window.rows -or $ref.timeframe -ne $window.tf -or $window.month -ne ('2026-{0:D2}' -f $ref.month) -or
        $quoteAccepted+$quoteRejected -ne $base.counts[0]) { throw 'Window or spread counts' }
    foreach ($v in $ref.variants) {
        if ($base.counts[$v.N-1] -ne $v.signals -or
            @($base.sides | Where-Object { $_ -eq "$($v.N)/Long" }).Count -ne $v.longs -or
            @($base.sides | Where-Object { $_ -eq "$($v.N)/Short" }).Count -ne $v.shorts) { throw 'Baseline drift' }
    }
    $groups.Add([ordered]@{
        timeframe=$window.tf
        month=$window.month
        first_close_counts=$base.counts
        sma_counts=$test.counts
        first_close_trigger_rows=$base.positions
        sma_trigger_rows=$test.positions
        baseline_in_first_300=@($base.positions | Where-Object { $_ -le 300 }).Count
        added=@($test.hits | Where-Object { $_ -notin $base.hits })
        removed=@($base.hits | Where-Object { $_ -notin $test.hits })
        one_tick_accepted_unique=$quoteAccepted
        one_tick_rejected_unique=$quoteRejected
        one_tick_accepted_all=$base.hits.Count-$rejected.Count
        one_tick_rejected_all=$rejected.Count
        one_tick_rejections=$rejected
    })
}
[ordered]@{
    preregistration='d7f813c4f9a34dee2dac0c9699dd9740b8437543'
    check_id='S8-EMA-SEED-01'
    dll_sha256=$actualHash
    scope='DEVELOPMENT_BAR_AND_SYNTHETIC_QUOTE_CHECK_NO_FILLS'
    groups=$groups
} | ConvertTo-Json -Depth 8
