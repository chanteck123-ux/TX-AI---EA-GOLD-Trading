#requires -Version 7.5
# Dot-sourced by Match-Vfi only after selecting the frozen four-run study.
# Input is per-setup order, fill, close and overrun data. No alternative fills are simulated.
function Measure-Entry($rows,[ValidateSet(2,4)][int]$EntryTicks=2){
    $ticks=[Collections.Generic.List[int]]::new()
    $capacity=[Collections.Generic.List[int]]::new()
    $above=0;$count=0;$short=0;$closeNet=0D;$excess=0D;$allMin=0;$thin=0
    $bins=[ordered]@{}
    foreach($name in 'favourable','flat','one_to_two','three_to_ten','over_ten'){
        $bins[$name]=[ordered]@{fills=0;overruns=0}
    }
    foreach($k in $rows.Keys){
        $s=$rows[$k]
        if(!$s.trade){continue}
        $p=$s.plan;$t=$s.trade
        $side=[int]$k.Split('|')[2]
        $lots=$t.lots
        $quote=To-Decimal $p.planned_price
        $entry=To-Decimal $t.price
        $stop=To-Decimal $p.sl
        $budget=To-Decimal $p.budget
        $planned=To-Decimal $p.risk
        $delta=($entry-$quote)*100D*$side
        $distance=($quote-$stop)*100D*$side
        Confirm-Match ($side -in -1,1 -and $distance -gt 0 -and ($distance+$delta) -gt 0 -and
            $lots -ge 0.01D -and $lots%0.01D -eq 0 -and $lots -eq (To-Decimal $p.volume) -and
            $lots -eq (To-Decimal $s.sent.volume) -and $delta%1D -eq 0 -and $distance%1D -eq 0) 'RISK_PRICE_LOTS'
        $actual=($distance+$delta+17D)*$lots
        Confirm-Match ($budget -ge $planned -and $planned -eq ($distance+17D+$EntryTicks)*$lots -and
            $t.initial -eq $actual -and $actual -eq $planned+($delta-$EntryTicks)*$lots) 'RISK_AMOUNT'
        # Largest whole adverse tick still inside budget, at unchanged lot size.
        $room=[int][decimal]::Floor(($budget-$planned)/$lots)+$EntryTicks
        Confirm-Match (($delta -gt $room) -eq ($t.over -eq 1) -and
                       ($actual -gt $budget) -eq ($t.over -eq 1)) 'RISK_BREACH'
        $group=if($delta -lt 0){'favourable'}elseif(!$delta){'flat'}elseif($delta -le 2){'one_to_two'}elseif($delta -le 10){'three_to_ten'}else{'over_ten'}
        $bins[$group].fills++
        $ticks.Add([int]$delta);$capacity.Add($room)
        if($room -eq $EntryTicks){$thin++}
        if($side -lt 0){$short++}
        if($delta -gt $EntryTicks){$above++}
        if($t.over){
            Confirm-Match ((To-Decimal $t.breach.actual_risk) -eq $actual -and
                           (To-Decimal $t.breach.budget) -eq $budget) 'RISK_EVENT'
            $bins[$group].overruns++;$count++
            $excess+=$actual-$budget
            $closeNet+=$t.net
            if($lots -eq 0.01D){$allMin++}
        }
    }
    Confirm-Match ($ticks.Count -gt 0) 'NO_ENTRIES'
    $ticks.Sort();$capacity.Sort()
    $q=[ordered]@{};$c=[ordered]@{}
    foreach($percent in 10,50,90,95,100){
        $rank=[int][math]::Ceiling($percent*$ticks.Count/100.0)-1
        $q["p$percent"]=$ticks[$rank]
        $c["p$percent"]=$capacity[$rank]
    }
    [ordered]@{
        trades=$ticks.Count;buys=$ticks.Count-$short;sells=$short;adverse_ticks=$q
        affordable_adverse_ticks=$c;no_extra_whole_tick=$thin;above_reserve=$above
        above_but_covered=$above-$count;overruns=$count;overruns_at_min_lot=$allMin
        estimated_excess_sum_usd=$excess;net_on_overrun_trades_usd=$closeNet;bins=$bins
    }
}
