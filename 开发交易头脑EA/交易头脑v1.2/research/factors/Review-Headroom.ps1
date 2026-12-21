#requires -Version 7.5
# A sizing study is separate from alpha attribution. Reconcile the independently
# frozen execution and protection datasets before generating follow-up work.
function Get-HeadroomDecision($batch,$clock){
    if($batch.id -cne 'S4_HEADROOM_01' -or $batch.status -cne 'RECONCILED' -or $batch.live -or $batch.approved -or
        $batch.new_oos -or $null -ne $batch.score -or $batch.score_status -cne 'SCORE_TARGETS_UNSET' -or
        $batch.months.Count -ne 2 -or $clock.months.Count -ne 4 -or $null -ne $clock.server_effective_ms){throw 'Headroom study outside scope'}
    $out=[ordered]@{}
    $before=0;$after=0;$n=0;$closed=0;$weaker=$false;$delayed=0
    foreach($month in 'JUNE','AUG'){
        $m=$batch.months[$month]
        $a=$m.control;$b=$m.candidate;$p=$m.pair;$d=$p.ten_minus_zero
        if($a.id -cne "T8_R9_S4_$month" -or $b.id -cne "T8_R10_S4_$month" -or
            $a.headroom_pct -ne 0 -or $b.headroom_pct -ne 10 -or $b.sizing.max_planned_pct_of_logged_hard -gt 90.000001 -or
            $a.quality.reported_ticks -ne $b.quality.reported_ticks -or $p.matched -lt 1 -or $a.sizing.headroom_distinct_setups -or
            $p.common_trades -gt [math]::Min($a.trades,$b.trades) -or $d.overruns -ne $b.entry.overruns-$a.entry.overruns -or
            $b.sizing.later_filled+$b.sizing.unfilled_after_any_refusal -ne $b.sizing.headroom_distinct_setups){throw 'Unverified headroom comparison'}
        foreach($f in 'net_usd','equity_dd_usd','equity_relative_pct','native_pf','trades','matched_lots','explicit_net_cost_usd','explicit_net_cost_usd_per_lot'){
            if([math]::Abs(($b[$f]-$a[$f])-$d[$f]) -gt 0.000001){throw "Headroom delta mismatch $f"}
        }
        foreach($x in $a,$b){
            $t=$clock.months[$x.id]
            if(!$x.protection.consistent -or $x.protection.new_risk_events_during_locks -or $x.entry_ticks -ne 2 -or
               $t.requests -ne $x.protection.protection_requests -or $t.confirmed_same_ticket_and_sl -ne $x.protection.protection_confirmed -or
               $t.closed_instead.Count -ne $x.protection.closed_without_modification_confirmation){throw 'Protection check mismatch'}
            foreach($case in $t.closed_instead){
                if($case.modification_confirmed -or $case.exit_minus_before_ms -lt 0 -or $case.after_minus_exit_ms -lt 0 -or
                    $case.exit_msc-$case.quote_before_msc -ne $case.exit_minus_before_ms -or
                    $case.quote_after_msc-$case.exit_msc -ne $case.after_minus_exit_ms){throw 'Closed request timing mismatch'}
                $closed++
            }
        }
        $n+=$p.matched;$before+=$a.entry.overruns;$after+=$b.entry.overruns;$delayed+=$b.sizing.later_filled
        if($d.overruns -gt 0 -or $d.net_usd -lt 0 -or $d.equity_dd_usd -gt 0 -or $d.equity_relative_pct -gt 0 -or
           $d.native_pf -lt 0 -or $b.sizing.overlap_fills_above_initial_bound -or $b.protection.emergency_locks -or $a.protection.emergency_locks){$weaker=$true}
        $out[$month]=[ordered]@{matched=$p.matched;both_traded=$p.common_trades;blocked_at_least_once=$b.sizing.headroom_distinct_setups
            eventually_traded=$b.sizing.later_filled;never_traded_after_holdback=$b.sizing.unfilled_after_any_refusal
            changed_entry_time=$p.changed_time;changed_volume=$p.changed_lots;delta=$d}
    }
    $decision=if($weaker -or $after -ge $before){'RETAIN_R4_HOLD_R10'}else{'RETAIN_R4_REVIEW_R10'}
    if($decision -cne $batch.decision){throw 'Headroom policy mismatch'}
    $todo=[Collections.Generic.List[string]]::new()
    if($delayed){$todo.Add('ACCOUNT_FOR_LATER_FILLS_AFTER_HEADROOM_REFUSAL')}
    if($after){$todo.Add('CHECK_REMAINING_SLIPPAGE_AND_BUDGET_AT_SHARED_EXPOSURE')}
    if($weaker){$todo.Add('ISOLATE_VOLUME_AND_LOST_OPPORTUNITIES_BEFORE_REVISING_SIZING')}
    if($closed){$todo.Add('TEST_OPEN_POSITION_UNCONFIRMED_MODIFICATION_SEPARATELY')}
    $todo.Add('VERIFY_EQUITY_MARKS_AT_RESERVATION_BEFORE_PROMOTION')
    [ordered]@{status=$decision;matched=$n;runs=4;control_overruns=$before;candidate_overruns=$after
        closed_during_request_across_runs=$closed;months=$out;next=$todo.ToArray();promotion=$false;changes_live_config=$false}
}
