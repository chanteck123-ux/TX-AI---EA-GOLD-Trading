#requires -Version 7.5
# Analysis only. Runs after the registered R6/R7 reports have arrived.
function Get-ReserveDecision($batch){
    if($batch.id -cne 'S4_ENTRY_RESERVE_01' -or $batch.scope -cne 'TESTER_ONLY_USED_DEVELOPMENT' -or
       $batch.status -cne 'RECONCILED' -or $batch.approved -or $batch.live -or $batch.new_oos -or
       $batch.baseline -cne 'R4' -or $batch.months.Count -ne 2){throw 'Invalid entry study'}
    $n=0;$more=0;$unconfirmed=0;$old=0;$new=0;$result=[ordered]@{}
    foreach($period in 'JUNE','AUG'){
        $m=$batch.months[$period];$a=$m.control;$b=$m.candidate;$p=$m.pair
        if($a.entry_ticks -ne 2 -or $b.entry_ticks -ne 4 -or $a.id -cne "T8_R6_S4_$period" -or
           $b.id -cne "T8_R7_S4_$period" -or $a.equal_to_r4_counts.Count -ne 7 -or
           $a.equal_to_r4_counts.c7_combo -ne $p.matched -or $b.equal_to_r4_counts.c7_combo -ne $p.matched -or
           $a.quality.reported_ticks -ne $b.quality.reported_ticks -or
           !$a.protection.consistent -or !$b.protection.consistent -or $a.protection.new_risk_events_during_locks -or
           $b.protection.new_risk_events_during_locks){throw 'Unverified entry comparison'}
        $delta=$p.four_minus_two
        $diff=[math]::Round(($b.net_usd-$a.net_usd),2)
        if([math]::Abs($delta.net_usd-$diff) -gt 0.000001 -or
           $delta.overruns -ne $b.entry.overruns-$a.entry.overruns -or
           $p.common_trades -gt [math]::Min($a.trades,$b.trades)){throw 'Reserve result inconsistent'}
        $n+=$p.matched
        $old+=$a.entry.overruns;$new+=$b.entry.overruns
        $unconfirmed+=$b.protection.closed_without_modification_confirmation
        if($delta.overruns -gt 0 -or $diff -lt 0 -or $delta.native_pf -lt 0 -or
           $delta.equity_dd_usd -gt 0 -or $delta.equity_relative_pct -gt 0 -or $b.protection.emergency_locks){$more++}
        $result[$period]=[ordered]@{common=$p.common_trades;only_control=$a.trades-$p.common_trades
            only_candidate=$b.trades-$p.common_trades;retimed=$p.changed_time;resized=$p.changed_lots;delta=$delta}
    }
    if(($more -or $unconfirmed -or $new -ge $old) -and $batch.decision -cne 'RETAIN_R4_HOLD_R7'){throw 'No promotion'}
    $todo=[Collections.Generic.List[string]]::new()
    if($unconfirmed){$todo.Add('TRACE_POSITION_CLOSURE_DURING_PROTECTION_REQUEST')}
    if($new -gt 0){$todo.Add('RECONCILE_RESIDUAL_FILL_OVERRUNS_AT_FIXED_RISK')}
    if($more){$todo.Add('ATTRIBUTE_ENTRY_TIMING_AND_BUDGET_PATH_BEFORE_NEW_ARM')}
    $todo.Add('RETAIN_R4_NO_PARAMETER_ROLLOUT')
    [ordered]@{status=$batch.decision;runs=4;matched=$n;control_overruns=$old;candidate_overruns=$new
        months=$result;next=$todo.ToArray();promotion=$false}
}
