#requires -Version 7.5
# Counterfactual money checks only. No change to real route enables, current policy or EA.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Package,
    [Parameter(Mandatory)][string]$Lab,
    [string]$StudyRoot=(Join-Path $PSScriptRoot '..')
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Assert-CollisionFact([bool]$Ok) {if(!$Ok){throw 'Collision evidence rejected'}}
function Test-SharedCap([decimal]$Used,[decimal]$Add,[decimal]$Capital){
    # Same double arithmetic and comparison order as Tb8BookBuild / Tb8Admit.
    Assert-CollisionFact ($Capital -gt 0D -and $Used -ge 0D -and $Add -gt 0D)
    $usedPct=[double]$Used/[double]$Capital*100.0
    $addPct=[double]$Add/[double]$Capital*100.0
    return !($usedPct+$addPct -gt 2.0+1.0e-6)
}
function Measure-AdmissionOrder($First,$Second,[decimal]$FixedCapital){
    # Redistribute nothing. Each replay starts empty. The first admitted risk is still in flight.
    $used=0D
    Assert-CollisionFact (Test-SharedCap $used $First.planned $FixedCapital)
    $used+=$First.planned
    $admitted=Test-SharedCap $used $Second.planned $FixedCapital
    $total=$used+$Second.planned
    $threshold=[math]::Ceiling($total*10000D/2.000001D)/100D
    Assert-CollisionFact ((Test-SharedCap 0D $First.planned $threshold) -and
        (Test-SharedCap $used $Second.planned $threshold) -and
        !(Test-SharedCap $used $Second.planned ($threshold-0.01D)))
    [ordered]@{
        first=$First.sid;first_planned_usd=$used;first_shared_cap='PASS'
        second=$Second.sid;second_planned_usd=$Second.planned
        in_flight_before_second_usd=$used
        second_shared_cap=if($admitted){'PASS'}else{'TOTAL_RISK'}
        retained_after_both_checks_usd=if($admitted){$total}else{$used}
        minimum_fixed_capital_usd_cent_grid=$threshold
        one_cent_below_rejected=$true
    }
}
$phase='BINDINGS'
try {
    $compare="$StudyRoot/analysis/Compare-Parallel.ps1"
    $archive="$StudyRoot/evidence/parallel-overlap.json"
    $bridge="$Lab/eight/R8/TB500_V12_Bridge.mqh"
    $src=(Get-FileHash -LiteralPath $compare).Hash.ToLowerInvariant()
    $ref=(Get-FileHash -LiteralPath $archive).Hash.ToLowerInvariant()
    $guard=(Get-FileHash -LiteralPath $bridge).Hash.ToLowerInvariant()
    Assert-CollisionFact ($src -ceq '93cb48d148d89c58b9d172389149d11f38dd7cb7ee18b51deee1d3561856d537' -and
        $ref -ceq 'dc191e5b92c7d61b03dcb2fc81fe9e4d335d5f3c7a549b15f9de4032680796d3' -and
        $guard -ceq '44bbaa4d9b37630c8456fb101224a0c00c1125e8cd8caef64af4d3213542373d')
    $phase='PARALLEL'
    # Reuse the pinned reader, assertions and archive manifest after a full reproduction.
    $reproduced=. $compare -Package $Package -RunsRoot "$Lab/eight_native/R1/PRODUCTION/TB500_S4S8_V12/runs" -StudyRoot $StudyRoot
    Assert-CollisionFact ((($reproduced -join [char]10).Replace([string][char]13,'').TrimEnd() -ceq
        [IO.File]::ReadAllText((Resolve-Path -LiteralPath $archive).Path).TrimEnd()) -and
        $benchmark -eq 10D -and $plan.mt5.deposit -eq 500 -and $plan.mt5.portfolio_pct -eq 2)
    $phase='RECONCILE'
    $pairs=[ordered]@{}
    foreach($month in 'JUNE','AUG'){
        $june=$month -ceq 'JUNE'
        $start=Get-ArchiveSecond $(if($june){'2026.06.01 00:00:00'}else{'2026.08.01 00:00:00'})
        $end=Get-ArchiveSecond $(if($june){'2026.07.01 00:00:00'}else{'2026.09.01 00:00:00'})
        $ticks=$months[$month].i18.report_ticks_per_replay
        $ledger=New-ParallelBook
        foreach($n in 1..6){
            $sid="S$n"
            $directory=Join-Path $Package "baseline_runs/$sid/$month"
            $receipt=Read-I18File "baseline_runs/$sid/$month/native_result.json"
            Add-EngineRows $ledger
        }
        $prior=$months[$month].i18.same_quote_msc_reserved_s1_s6
        $count=0
        foreach($g in ($ledger.reserve|Group-Object msc|Sort-Object {[long]$_.Name})){
            $legs=@($g.Group|Sort-Object sid)
            if(@($legs.sid|Sort-Object -Unique).Count -lt 2){continue}
            $count++
            $key=$legs.sid -join '+'
            $amount=$legs[0].planned+$legs[1].planned
            Assert-CollisionFact ($month -ceq 'AUG' -and $legs.Count -eq 2 -and
                $prior.by_route_set[$key] -eq 1 -and $prior.peak_static_planned_sum_usd_by_route_set[$key] -eq $amount)
            $attempts=@((Measure-AdmissionOrder $legs[0] $legs[1] 500D),(Measure-AdmissionOrder $legs[1] $legs[0] 500D))
            Assert-CollisionFact ($attempts[0].second_shared_cap -ceq $attempts[1].second_shared_cap -and
                $attempts[0].minimum_fixed_capital_usd_cent_grid -eq $attempts[1].minimum_fixed_capital_usd_cent_grid)
            $pairs.Add($key,[ordered]@{month='2026-08';planned_sum_usd=$amount;permutations=$attempts})
        }
        Assert-CollisionFact ($count -eq $prior.groups)
    }
    $phase='BOUNDARY'
    Assert-CollisionFact ($pairs.Count -eq 2 -and $pairs['S1+S4'].permutations[0].second_shared_cap -ceq 'TOTAL_RISK' -and
        $pairs['S1+S6'].permutations[0].second_shared_cap -ceq 'PASS' -and
        (Test-SharedCap 5D 5.000004D 500D) -and !(Test-SharedCap 5D 5.000006D 500D))
    [ordered]@{
        status='RECONCILED_OFFLINE_SHARED_CAP_ONLY'
        bridge_sha256=$guard;parallel_analysis_sha256=$src;parallel_evidence_sha256=$ref
        inputs='Two same-quote-millisecond I18 RESERVED pairs from separate runs; no ordering inferred'
        capital_usd=500;capital_basis='Fixed min(equity,balance); no lot resizing as capital varies'
        portfolio_pct=2;tolerance_percentage_points=0.000001;reference_limit_usd=10
        assumptions='Empty book per ordering. Both routes hypothetically enabled with available slots and all preceding checks passed. Count first planned risk once until second check.'
        exclusions='Actual R8 routes remain restricted. No observed shared book, no inferred portfolio breach or order acceptance, no return estimate.'
        pairs=$pairs;native_runs=0;combined_runtime_verified=$false
    }|ConvertTo-Json -Depth 8
} catch {
    [ordered]@{status='REJECTED';phase=$phase;line=$_.InvocationInfo.ScriptLineNumber}|ConvertTo-Json -Compress
    exit 1
}
