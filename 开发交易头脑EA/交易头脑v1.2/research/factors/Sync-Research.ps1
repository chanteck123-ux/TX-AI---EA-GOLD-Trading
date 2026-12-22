#requires -Version 7.5
# One offline reconciliation after the S4 and S8 evidence collectors publish a snapshot.
[CmdletBinding()]
param([string]$Archive)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$receipts=[ordered]@{}
function Get-FrozenEvidence([string]$relative,[string]$expected) {
    $path=Join-Path $PSScriptRoot $relative
    $data=[IO.File]::ReadAllBytes($path)
    $hash=[Convert]::ToHexStringLower([Security.Cryptography.SHA256]::HashData($data))
    if($expected -cne $hash){throw "Missing or revised evidence requires a new policy: $relative"}
    $receipts[$relative]=$hash
    [Text.Encoding]::UTF8.GetString($data)|ConvertFrom-Json -AsHashtable
}
$on=Get-FrozenEvidence 'paired/results.json' '166e1d0a70fb7459bf10cc7b90854bccbc943d8a77d0506d0152bf1616882da0'
$hss=Get-FrozenEvidence '../EIGHT_TESTER/evidence/hss.json' 'f15945aa44c953d7ee9cec66cfc0d6c13290abbd8d1f703c12d4a00db9f32c1c'
$exec=Get-FrozenEvidence '../EIGHT_TESTER/evidence/execution-review.json' 'a4e3230e1ae7acc698be1df2b49da7c9a95285eee2e017efe33fac6edc4469a6'
$joint=Get-FrozenEvidence '../EIGHT_TESTER/evidence/match-vfi.json' '299f83c3185cc016e88845bac4dde9905c7ea430706bda889a9e8c9198c7b4ed'
$risk=Get-FrozenEvidence '../EIGHT_TESTER/evidence/entry-risk.json' 'c295f541027f99ec07fd173bc74e3ad9e7f0a281b9d6608e601b1f60f63aefad'
$rd=Get-FrozenEvidence '../EIGHT_TESTER/evidence/R4-regression.json' 'd20ae2395272c64ce583a9b50c22165eba402db3e0b0e70e49637b3390284c4f'
$discovery=(& "$PSScriptRoot/Review-Factors.ps1")|ConvertFrom-Json -AsHashtable
if($discovery.reviewed_batches -or $discovery.weight_version -cne $on.weight_version -or
   $on.completed -ne 4 -or $on.reviewed -or $on.active_trading -or $on.automatic_promotion -or
   $hss.completed -ne 12 -or $hss.invalid.Count -or $hss.active_trading -or $hss.automatic_promotion -or
   $exec.status -cne 'RECONCILED_R1_ONLY' -or $exec.runs -ne $hss.completed){throw 'Decision state or review chain has changed'}
if($joint.status -cne 'RECONCILED' -or $rd.version -cne 'R4' -or $rd.missing.Count){throw 'Regression or opportunity evidence incomplete'}
foreach($item in $rd.runs.Values){
    if(($item.Contains('all_streams_equal') -and !$item.all_streams_equal) -or
       ($item.Contains('fetch_errors') -and ($item.fetch_errors -or $item.catchup))){throw 'Reconcile execution drift before continuing'}
}
$attribution=[ordered]@{}
if($risk.status -cne 'RECONCILED_S4' -or $risk.promotion -or $risk.entry_reserve_ticks -ne 2 -or
   $risk.runs.Count -ne 4){throw 'Unknown reserve study'}
$entry=[ordered]@{}
$s4Tasks=[Collections.Generic.List[string]]::new()
foreach($month in 'JUNE','AUG'){
    $delta=$on.months[$month].off_minus_on
    $matched=$joint.months[$month]
    foreach($arm in 'ON','OFF'){
        $name="VF1_$($arm)_$month"
        if($on.runs[$name].evidence.manifest_sha256 -ine $joint.native_sha256[$name]){throw 'Mismatched paired run'}
        $a=$risk.runs[$name]
        if($risk.native_sha256[$name] -ine $joint.native_sha256[$name] -or $a.trades -ne $matched[$arm.ToLowerInvariant()].trades -or
           $a.above_reserve -ne $a.above_but_covered+$a.overruns){throw 'Risk runs out of sync'}
        $entry[$name]=[ordered]@{p95_adverse_ticks=$a.adverse_ticks.p95;above_reserve=$a.above_reserve
            covered=$a.above_but_covered;overruns=$a.overruns;at_min_lot=$a.overruns_at_min_lot
            net_on_overrun_trades_usd=$a.net_on_overrun_trades_usd}
    }
    $control=$rd.runs["T8_R4_S4_$month"]
    if($control.reference_receipt -ine $joint.native_sha256["VF1_ON_$month"] -or
        $control.trades -ne $matched.on.trades -or $matched.delta_net_usd -ne $delta.net_usd){throw 'Cross-run mismatch'}
    $blocked=$matched.groups.OFF_ONLY_VFI_BLOCK
    $attribution[$month]=[ordered]@{
        matched=$matched.matched_setups;net_change_off_usd=$matched.delta_net_usd
        newly_traded_after_removal=$blocked.n;realized_on_previously_blocked_usd=$blocked.off_minus_on
        other_realized_change_usd=[math]::Round(($matched.delta_net_usd-$blocked.off_minus_on),2)
        common_trade_entry_time_differences=$matched.both_differences.entry_msc
    }
    if($delta.net_usd -lt 0 -or $delta.equity_dd_usd -gt 0 -or $delta.equity_relative_pct -gt 0) {
        $s4Tasks.Add("RETAIN_CONTROL_$month")
    }
}
. "$PSScriptRoot/Review-Reserve.ps1"
$trial=Get-FrozenEvidence '../EIGHT_TESTER/evidence/reserve-results.json' '1a626bb454aa010618829d24be08f7568ab2f78cf65cc65ea71f7e605ee8020c'
$review=Get-ReserveDecision $trial
. "$PSScriptRoot/Review-Headroom.ps1"
$sizing=Get-FrozenEvidence '../EIGHT_TESTER/evidence/headroom.json' '048afe782bdb922dad1137fccd82d8c3b9cef0254dccf0ef55c5eea92eddc9fa'
$clock=Get-FrozenEvidence '../EIGHT_TESTER/evidence/clock.json' '141e08567d192071d7869fd4723922b820957699057e937dab7f1dbee3c702be'
$headroom=Get-HeadroomDecision $sizing $clock
$mid=Get-FrozenEvidence '../EIGHT_TESTER/evidence/midpoint.json' '71f6a571fbf1d3dbf13bccf894b233581c6a620e4cfaf0a3d96c8f7be6635f18'
if($mid.status -cne 'RECONCILED' -or $mid.id -cne 'S4_MIDPOINT_01' -or $mid.live -or $mid.approved -or
   $mid.decision -cne 'RETAIN_R4_HOLD_R11' -or $mid.flags -cnotcontains 'AUG_MORE_OVERRUNS_THAN_R10'){
    throw 'Midpoint policy or disposition changed'
}
$midpoint=[ordered]@{status=$mid.decision;runs=2;months=[ordered]@{};promotion=$false}
foreach($month in 'JUNE','AUG'){
    $sample=$mid.months[$month];$test=$sample.R11;$delta=$sample.versus_R9.test_minus_base
    if($test.id -cne "T8_R11_S4_$month" -or $test.headroom_pct -ne 5 -or
       $test.sizing.max_planned_pct_of_logged_hard -gt 95.000001 -or !$test.protection.consistent -or
       $test.entry.overruns -ne $test.protection.overrun_closes -or $test.protection.new_risk_events_during_locks -or
       $sample.versus_R9.matched -ne $attribution[$month].matched -or
       $sample.R9.evidence.ex5_sha256 -ine $sizing.months[$month].control.evidence.ex5_sha256 -or
       $sample.R10.evidence.ex5_sha256 -ine $sizing.months[$month].candidate.evidence.ex5_sha256){
        throw "Midpoint verification failed $month"
    }
    $midpoint.months[$month]=[ordered]@{complete=$test.trades;overruns=$test.entry.overruns;versus_R9=$delta
        closed_instead=$test.protection.closed_without_modification_confirmation;flags=$sample.flags}
}
$trace=Get-FrozenEvidence '../EIGHT_TESTER/evidence/overrun-trace.json' '5446e790edbca89effee6384376577779a43adad1b60e92b0a598167de6126d1'
$gap=$trace.arms.R11
if($trace.status -cne 'MATCHED_AUGUST_INCIDENT' -or $trace.lots -ne 0.01 -or
   $mid.months.AUG.R11.entry.overruns_at_min_lot -ne 1 -or !$gap.overrun_close.confirmed -or
   [math]::Abs($gap.reserved_usd+($gap.adverse_ticks-$trace.entry_reserve_ticks)*$trace.usd_per_tick-$gap.initial_risk_usd) -gt 1e-7 -or
   [math]::Abs($gap.initial_risk_usd-$gap.hard_usd-$gap.overrun_close.risk_above_hard_usd) -gt 1e-7 -or
   [math]::Abs($gap.net_usd-$mid.months.AUG.R11.entry.net_on_overrun_trades_usd) -gt 1e-7){throw 'Incident mismatch'}
$midpoint.incident=[ordered]@{adverse_ticks=$gap.adverse_ticks;excess_risk_usd=$gap.overrun_close.risk_above_hard_usd
    realized_net_usd=$gap.net_usd;exit_delay_from_fill_ms=$gap.overrun_close.before_close_quote_minus_fill_ms+$gap.overrun_close.exit_minus_before_close_quote_ms}
$s4Tasks.Add('VERIFY_MINIMUM_LOT_EXECUTION_GAPS_WITH_FIXED_RISK_AND_DELAY_STRESS')
foreach($month in 'JUNE','AUG'){
    if($headroom.months[$month].matched -ne $attribution[$month].matched -or
       $sizing.months[$month].control.trades -ne $rd.runs["T8_R4_S4_$month"].trades){throw 'Headroom baseline mismatch'}
}
# Keep the R6/R7 action list intact under reserve_comparison. The R9/R10 clock
# study now accounts for the closure, with still-open requests a separate case.
foreach($item in $review.next){
    if($item -cne 'TRACE_POSITION_CLOSURE_DURING_PROTECTION_REQUEST'){$s4Tasks.Add($item)}
}
foreach($item in $headroom.next){$s4Tasks.Add($item)}
if($on.safety_review -match '/EMERGENCY_EQUITY_STOP$'){$s4Tasks.Add('OFF_CONTROL_HALTED_TO_END_RESTART_UNVERIFIED')}
$s8Tasks=[Collections.Generic.List[string]]::new()
$d=$exec.distinct_by_period_trigger_direction
if($d.triggers -ne $hss.unique_trigger_count -or $d.closed -ne $hss.unique_reserved_setups -or
   $d.triggers -ne $d.min_lot+$d.spread_absolute+$d.spread_relative+$d.closed){throw 'Distinct funnel drift'}
if($d.min_lot -gt $d.closed){$s8Tasks.Add('COLLECT_MINIMUM_LOT_RISK_AT_ALL_TRIGGERS_WITHOUT_CHANGING_RISK')}
$below=@($exec.same_execution_groups | Where-Object {$_.trade.gross_reward_risk_at_fill -lt 1})
# Audit-Executions verified TP - quote = quote - SL before fills. Recover distances
# in price ticks at 100 oz per lot, USD 1/tick/lot. Never charge these reserves to net.
$reward=[ordered]@{}
function Convert-ReportedDecimal([double]$value){
    $culture=[cultureinfo]::InvariantCulture
    [decimal]::Parse($value.ToString('R',$culture),[Globalization.NumberStyles]::Float,$culture)
}
foreach($g in $exec.same_execution_groups){
    $x=$g.trade
    $tf=$g.cells[0].Split('_')[2]
    $lots=Convert-ReportedDecimal $x.lots
    $stop=(Convert-ReportedDecimal $x.planned_risk_usd)/$lots-19D
    $slip=Convert-ReportedDecimal $x.adverse_entry_ticks
    $after=$stop+$slip
    $target=$stop-$slip
    if($reward.Contains($tf) -or $tf -cnotin 'M5','M15' -or $lots -ne 0.01D -or $slip%1D -ne 0 -or
       $stop%1D -ne 0 -or $after -le 0 -or $target -le 0 -or
       ($after+17D)*$lots -ne (Convert-ReportedDecimal $x.initial_risk_usd) -or
       [decimal]::Round($target/$after,6) -ne (Convert-ReportedDecimal $x.gross_reward_risk_at_fill)){throw 'S8 distance mismatch'}
    $reward[$tf]=[ordered]@{planned_stop_and_target_ticks=[int]$stop;adverse_ticks=[int]$slip
        filled_stop_ticks=[int]$after;filled_target_ticks=[int]$target
        planned_gross_R=1;filled_gross_R=$x.gross_reward_risk_at_fill;net_usd=$x.net_usd}
}
if($reward.Count -ne $d.closed){throw 'Missing S8 distinct trades'}
if($below.Count){$s8Tasks.Add('REVIEW_S8_SUB_ONE_R_FILL_WITHOUT_MOVING_INITIAL_STOP')}
$noTrade=@($hss.pairs|Where-Object assessment -ceq 'NO_TRADE_IN_ONE_OR_BOTH').Count
if($noTrade){$s8Tasks.Add('REQUIRE_NEW_DEVELOPMENT_OPPORTUNITIES_BEFORE_WINDOW_SELECTION')}
$result=[ordered]@{
    schema=6; role='USED_DEVELOPMENT_DIAGNOSTIC_ONLY'; evidence=$receipts
    score=$null; score_status='SCORE_TARGETS_UNSET'; weights=$on.weight_version
    S4=[ordered]@{candidate='S4_REMOVE_v1';runs=$on.completed;result=$on.economic_rule;state=$on.result
        review_complete=$false;matched_attribution=$attribution;entry_reserve=$entry;reserve_comparison=$review
        headroom=$headroom;midpoint=$midpoint;next=$s4Tasks.ToArray()}
    S8=[ordered]@{candidate=$hss.family;runs=$hss.completed;result=$hss.state;state='HOLD_FOR_DATA'
        distinct_triggers=$d.triggers;filled_opportunities=$d.closed;below_gross_one_R_at_fill=$below.Count
        no_trade_pairs=$noTrade;fixed_stop_audit=$reward;next=$s8Tasks.ToArray()}
    starts_new_tests=$false;approved=$false;live_actions=$false;permits_promotion=$false
}
$json=($result|ConvertTo-Json -Depth 8).Replace([string][char]13,'')+[char]10
if($Archive){
    $bytes=[Text.Encoding]::UTF8.GetBytes($json)
    $key=[Convert]::ToHexStringLower([Security.Cryptography.SHA256]::HashData($bytes))
    $root=[IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Archive)).FullName
    $dest=Join-Path $root "$key.json"
    if(!(Test-Path -LiteralPath $dest)){
        $tmp=Join-Path $root ([guid]::NewGuid().ToString('N')+'.partial')
        [IO.File]::WriteAllBytes($tmp,$bytes)
        [IO.File]::Move($tmp,$dest,$false)
    }
    if((Get-FileHash -LiteralPath $dest).Hash -ine $key){throw 'Archived data mismatch'}
}
$json.TrimEnd()
