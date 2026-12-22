#requires -Version 7.5
# Offline only. Mutate isolated fixtures, never the original evidence.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$checks=0
function Confirm-Queue([bool]$condition,[string]$label){
    if(!$condition){throw "Failed: $label"}
    $script:checks++
}
function Get-Cents([double]$amount){
    if(![double]::IsFinite($amount) -or [math]::Abs($amount*100-[math]::Round($amount*100)) -gt 1e-8){throw 'Non-cent input'}
    [long][math]::Round($amount*100)
}
function Confirm-Rejection([scriptblock]$action,[string]$label,[string]$expected){
    $denied=$false
    try{$null=& $action}catch{$denied=$_.Exception.Message.Contains($expected)}
    Confirm-Queue $denied $label
}
$root=[IO.Directory]::CreateTempSubdirectory('tb8-review-').FullName
try {
    $f=Join-Path $root 'factors'
    foreach($folder in 'factors/paired','EIGHT_TESTER/evidence'){
        [void][IO.Directory]::CreateDirectory((Join-Path $root $folder))
    }
    foreach($file in 'Sync-Research.ps1','Review-Factors.ps1','Review-Reserve.ps1','Review-Headroom.ps1','catalog.json','development.json','observations.json','reviews.json','../candidate.template.json'){
        Copy-Item -LiteralPath "$PSScriptRoot/$file" -Destination "$f/$file"
    }
    $paths='paired/results.json','../EIGHT_TESTER/evidence/hss.json','../EIGHT_TESTER/evidence/execution-review.json','../EIGHT_TESTER/evidence/match-vfi.json','../EIGHT_TESTER/evidence/R4-regression.json'
    $paths+='../EIGHT_TESTER/evidence/entry-risk.json'
    $paths+='../EIGHT_TESTER/evidence/reserve-results.json'
    $paths+='../EIGHT_TESTER/evidence/headroom.json','../EIGHT_TESTER/evidence/clock.json'
    $paths+='../EIGHT_TESTER/evidence/midpoint.json'
    $paths+='../EIGHT_TESTER/evidence/overrun-trace.json'
    foreach($path in $paths){Copy-Item -LiteralPath "$PSScriptRoot/$path" -Destination "$f/$path"}
    $tool="$f/Sync-Research.ps1"
    $archive=Join-Path $root 'snapshots'
    $a=& $tool -Archive $archive
    $b=& $tool -Archive $archive
    $q=$a|ConvertFrom-Json -AsHashtable
    $expected=[IO.File]::ReadAllText("$PSScriptRoot/research-queue.json").Replace([string][char]13,'').TrimEnd()
    Confirm-Queue ($a -ceq $expected -and $b -ceq $a) 'exact replay'
    $files=@(Get-ChildItem -LiteralPath $archive -File)
    Confirm-Queue ($files.Count -eq 1 -and (Get-FileHash $files[0]).Hash -ieq $files[0].BaseName) 'idempotent archive'
    Confirm-Queue (!$q.starts_new_tests -and !$q.live_actions -and !$q.approved -and !$q.permits_promotion -and $null -eq $q.score) 'research only'
    Confirm-Queue ($q.S4.runs -eq 4 -and $q.S4.state -ceq 'HOLD_FOR_RECONCILIATION' -and !$q.S4.review_complete) 'S4 blocked'
    Confirm-Queue ($q.S8.runs -eq 12 -and $q.S8.state -ceq 'HOLD_FOR_DATA' -and $q.S8.no_trade_pairs -eq 7 -and $q.S8.filled_opportunities -eq 2) 'S8 sample'
    $rows=$q.S4.entry_reserve.Values
    $trial=$q.S4.reserve_comparison
    Confirm-Queue (!$trial.promotion -and $trial.runs -eq 4 -and $trial.matched -eq 174 -and $trial.status -ceq 'RETAIN_R4_HOLD_R7') 'no unapproved adoption'
    Confirm-Queue ($trial.months.JUNE.common -eq 48 -and $trial.months.JUNE.only_control -eq 2 -and
        $trial.months.JUNE.only_candidate -eq 1 -and (Get-Cents $trial.months.JUNE.delta.net_usd) -eq 2637 -and
        $trial.months.JUNE.delta.overruns -eq 1) 'June economics cannot override risk'
    . "$f/Review-Reserve.ps1"
    $study=Get-Content "$f/../EIGHT_TESTER/evidence/reserve-results.json" -Raw|ConvertFrom-Json -AsHashtable
    $study.decision='PROMOTE'
    Confirm-Rejection {Get-ReserveDecision $study} 'promotion' 'No promotion'
    $study.months.JUNE.control.entry_ticks=4
    Confirm-Rejection {Get-ReserveDecision $study} 'mislabelled control' 'Unverified entry comparison'
    . "$f/Review-Headroom.ps1"
    $sizing=Get-Content "$f/../EIGHT_TESTER/evidence/headroom.json" -Raw|ConvertFrom-Json -AsHashtable
    $clock=Get-Content "$f/../EIGHT_TESTER/evidence/clock.json" -Raw|ConvertFrom-Json -AsHashtable
    $h=$q.S4.headroom
    Confirm-Queue ($h.status -ceq 'RETAIN_R4_HOLD_R10' -and $h.runs -eq 4 -and $h.matched -eq 174 -and
        $h.control_overruns -eq 5 -and $h.candidate_overruns -eq 0 -and !$h.promotion -and !$h.changes_live_config) 'hold despite lower overruns'
    Confirm-Queue ($h.months.JUNE.blocked_at_least_once -eq 25 -and $h.months.JUNE.eventually_traded -eq 20 -and
        $h.months.JUNE.never_traded_after_holdback -eq 5 -and (Get-Cents $h.months.JUNE.delta.net_usd) -eq -3014) 'June holdbacks and net'
    Confirm-Queue ($h.months.AUG.blocked_at_least_once -eq 17 -and $h.months.AUG.eventually_traded -eq 17 -and
        (Get-Cents $h.months.AUG.delta.net_usd) -eq 717 -and (Get-Cents $h.months.AUG.delta.equity_dd_usd) -eq 780) 'August net and drawdown'
    Confirm-Queue ($h.closed_during_request_across_runs -eq 2 -and
        'TEST_OPEN_POSITION_UNCONFIRMED_MODIFICATION_SEPARATELY' -cin $q.S4.next -and
        'TRACE_POSITION_CLOSURE_DURING_PROTECTION_REQUEST' -cnotin $q.S4.next) 'follow-up for open positions'
    $clock.server_effective_ms=250
    Confirm-Rejection {Get-HeadroomDecision $sizing $clock} 'invented server time' 'Headroom study outside scope'
    $clock.server_effective_ms=$null
    $case=$clock.months.T8_R9_S4_AUG.closed_instead[0]
    $case.modification_confirmed=$true
    Confirm-Rejection {Get-HeadroomDecision $sizing $clock} 'closed mislabelled as confirmed' 'Closed request timing mismatch'
    $case.modification_confirmed=$false
    $case.exit_msc++
    Confirm-Rejection {Get-HeadroomDecision $sizing $clock} 'deal time drift' 'Closed request timing mismatch'
    $case.exit_msc--
    $sizing.decision='PROMOTE'
    Confirm-Rejection {Get-HeadroomDecision $sizing $clock} 'sizing promotion' 'Headroom policy mismatch'
    $sizing.decision=$h.status
    $sizing.months.JUNE.candidate.sizing.max_planned_pct_of_logged_hard=91
    Confirm-Rejection {Get-HeadroomDecision $sizing $clock} 'sizing cap' 'Unverified headroom comparison'
    Confirm-Queue ($q.S4.midpoint.runs -eq 2 -and !$q.S4.midpoint.promotion -and
        $q.S4.midpoint.status -ceq 'RETAIN_R4_HOLD_R11') 'no adoption after increased August overrun count'
    $incident=$q.S4.midpoint.incident
    Confirm-Queue ($incident.adverse_ticks -eq 105 -and $incident.exit_delay_from_fill_ms -eq 303 -and
        $incident.excess_risk_usd -eq 0.351 -and $incident.realized_net_usd -eq -0.46) 'planned exposure and realized net'
    Confirm-Queue ($q.S4.midpoint.months.JUNE.overruns -eq 0 -and $q.S4.midpoint.months.AUG.overruns -eq 1 -and
        $q.S4.midpoint.months.AUG.closed_instead -eq 3) 'keep closures distinct from stop acknowledgements'
    Confirm-Queue ($q.schema -eq 6 -and $q.evidence.Count -eq $paths.Count -and $rows.Count -eq 4 -and ($rows|Measure-Object above_reserve -Sum).Sum -eq 71 -and
        ($rows|Measure-Object covered -Sum).Sum -eq 60 -and ($rows|Measure-Object overruns -Sum).Sum -eq 11 -and
        ($rows|Measure-Object at_min_lot -Sum).Sum -eq 11) 'budget versus reserve'
    Confirm-Queue ((($rows|ForEach-Object {Get-Cents $_.net_on_overrun_trades_usd})|Measure-Object -Sum).Sum -eq -227) 'net overrun trades'
    Confirm-Queue (($rows.p95_adverse_ticks -join ',') -ceq '39,39,16,20') 'adverse percentiles'
    $m5=$q.S8.fixed_stop_audit.M5
    $m15=$q.S8.fixed_stop_audit.M15
    Confirm-Queue ($m5.planned_stop_and_target_ticks -eq 267 -and $m5.filled_stop_ticks -eq 232 -and $m5.filled_target_ticks -eq 302 -and $m5.filled_gross_R -gt 1) 'M5 fill'
    Confirm-Queue ($m15.planned_stop_and_target_ticks -eq 317 -and $m15.filled_stop_ticks -eq 319 -and $m15.filled_target_ticks -eq 315 -and $m15.filled_gross_R -lt 1) 'M15 fill'
    foreach($month in 'JUNE','AUG'){
        $row=$q.S4.matched_attribution[$month]
        Confirm-Queue ((Get-Cents $row.realized_on_previously_blocked_usd)+(Get-Cents $row.other_realized_change_usd) -eq (Get-Cents $row.net_change_off_usd)) "attribution $month"
    }
    foreach($path in $paths){
        [IO.File]::AppendAllText("$f/$path"," ")
        Confirm-Rejection { & $tool } "tamper $path" 'Missing or revised evidence'
        Copy-Item -LiteralPath "$PSScriptRoot/$path" -Destination "$f/$path" -Force
    }
    [IO.File]::AppendAllText($files[0].FullName," ")
    Confirm-Rejection { & $tool -Archive $archive } 'archive tamper' 'Archived data mismatch'
    "PASS $checks checks. No native launches."
} finally {
    $tmp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')
    $actual=(Resolve-Path -LiteralPath $root).Path
    if((Split-Path -Parent $actual) -eq $tmp -and (Split-Path -Leaf $actual) -like 'tb8-review-*'){
        Remove-Item -LiteralPath $actual -Recurse -Force
    }
}
