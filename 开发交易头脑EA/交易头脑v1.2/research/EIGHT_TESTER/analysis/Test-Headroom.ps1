#requires -Version 7.5
# Diagnostic only, no native launches. Validation requires the four fixed runs and the R4 controls.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Lab,[string]$EvidenceRoot="$PSScriptRoot/..")
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$Lab=(Resolve-Path -LiteralPath $Lab).Path
$base=(Resolve-Path -LiteralPath $EvidenceRoot).Path
function Require-Audit($Pass,[string]$Reason){if(!$Pass){throw "Headroom audit failed: $Reason"}}
function Read-ObjectFile([string]$p){Get-Content -LiteralPath $p -Raw|ConvertFrom-Json -AsHashtable}
function Sha([string]$p){(Get-FileHash -LiteralPath $p).Hash.ToLowerInvariant()}
$policy="$base/headroom-policy.json"
Require-Audit ((Sha $policy) -ceq 'd791e72c6c903f9f45a35004b16ea7af58ff3bba1a749eaa733b4e6c82b8d2cf') 'plan'
$plan=Read-ObjectFile $policy
Require-Audit ((Sha "$base/evidence/R4-regression.json") -ceq 'd20ae2395272c64ce583a9b50c22165eba402db3e0b0e70e49637b3390284c4f') 'R4 anchor'
$r4=Read-ObjectFile "$base/evidence/R4-regression.json"
. "$base/analysis/Match-Vfi.ps1" -FunctionsOnly -EntryRisk
. "$base/analysis/Measure-Entry.ps1"
. "$base/analysis/Check-Protection.ps1"
function Get-PathOfRun($rev,$name){"$Lab/eight_native/$rev/PRODUCTION/TB500_S4S8_V12/runs/$name"}
function Read-Stream($root,$run,$kind){
    $name='audit/'+$run.run_id+'_'+$kind+'.csv'
    Require-Audit ((Sha "$root/$name") -ieq $run.evidence_sha256[$name]) "stream $kind"
    foreach($x in Import-Csv -LiteralPath "$root/$name"){
        Require-Audit ($x.run_id -ceq $run.run_id) 'stream identity'
        if($kind -ceq 'c7_combo' -and $x.event -cne 'C7_SETUP'){continue}
        @($x.strategy_id,$x.time_msc,$x.event,$x.key,$x.detail) -join [char]9
    }
}
function Read-Arm($rev,$month){
    $id="T8_$($rev)_S4_$month"
    $ref="T8_R4_S4_$month"
    $old=Get-PathOfRun 'R4' $ref
    $root=Get-PathOfRun $rev $id
    $spec=$plan.builds[$rev]
    $ticks=$spec.entry_ticks
    $pct=$spec.headroom_pct
    $setName="S4_HEADROOM_$pct.set"
    $setup="$base/native/eight_inputs/$setName"
    $v=Read-ObjectFile "$root/verified.json"
    $receipt=Sha "$root/native_result.json"
    Require-Audit ($v.queue_id -ceq $id -and ($v.configs_restored -and $v.data_quality_verified) -and
        $v.native_result_sha256 -ieq $receipt -and (Sha "$old/native_result.json") -ieq $r4.runs[$ref].receipt) "control $id"
    $r=Read-ObjectFile "$root/native_result.json"
    $o=Read-ObjectFile "$old/native_result.json"
    $manifest=Read-ObjectFile "$root/source_manifest.json"
    $orig=Read-ObjectFile "$old/source_manifest.json"
    Require-Audit ((Sha "$old/source_manifest.json") -ieq $o.evidence_sha256['source_manifest.json'] -and
        (Sha "$root/source_manifest.json") -ieq $r.evidence_sha256['source_manifest.json'] -and
        $manifest.files.Count -eq 7 -and $orig.files.Count -eq 7) 'source manifest'
    foreach($f in $orig.files.Keys){
        $expected=if($f -ceq 'TB500_S4S8_V12_Core.mqh'){$spec.core}else{$orig.files[$f]}
        Require-Audit ($manifest.files[$f] -ieq $expected -and (Sha "$Lab/eight/$rev/$f") -ieq $expected) "source $id"
    }
    $regPath="$Lab/eight_native/ids/$id.json"
    $registration=Read-ObjectFile $regPath
    $state=Read-ObjectFile "$root/state_evidence/manifest.json"
    Require-Audit ($state.queue_id -ceq $id -and $state.configs_restored -and $state.report_sha256 -ieq $v.report_sha256 -and
        $v.build_type -ceq 'PRODUCTION' -and $v.ea_run_id -ceq $r.run_id -and $v.run_label -ceq $r.run_label -and
        $registration.registered_utc -lt $r.completed_utc) 'run identity'
    Require-Audit ($registration.queue_id -ceq $id -and $registration.period -ceq $month -and
        $registration.policy_sha256 -ieq (Sha $policy) -and $registration.scenario_sha256 -ieq (Sha "$root/scenario.json") -and
        $registration.build.ex5_sha256 -ieq $v.ex5_sha256 -and $registration.build.compile_log_sha256 -ieq $r.compile_log_sha256 -and
        $registration.build.source_sha256 -ieq $r.source_sha256 -and $registration.build.build_type -ceq 'PRODUCTION' -and
        (Sha "$Lab/eight_inputs/$setName") -ieq $spec.set -and
        $state.native_receipt_sha256 -ieq $receipt -and $state.source_commit -ceq $spec.local_source -and
        $state.run_id -ceq $r.run_id -and $state.end_summary.run_end_state_ok -eq '1' -and
        $state.init_summary.init_state_ok -eq '1' -and $state.ex5_sha256 -ieq $v.ex5_sha256 -and
        $registration.input_sha256 -ieq $spec.set -and $registration.build.source_commit -ceq $spec.local_source -and
        (Sha $setup) -ieq $spec.set -and
        (Sha "$root/state_evidence/state.journal") -ieq $state.state_sha256['state.journal']) 'state and registration'
    $audit=(& "$base/analysis/Measure-Eight.ps1" -RunDir $root)|ConvertFrom-Json -AsHashtable
    $params=$audit.scenario.parameters
    $dates=if($month -ceq 'JUNE'){'2026.06.01','2026.07.01'}else{'2026.08.01','2026.09.01'}
    Require-Audit ($audit.status -ceq 'RECONCILED' -and $audit.quality.journal_real_tick_mode -and
        $audit.quality.report_and_journal_counts_match -and $audit.quality.no_reported_tick_fallback -and
        $audit.quality.build -eq 6410 -and $audit.scenario.from -ceq $dates[0] -and $audit.scenario.to_exclusive -ceq $dates[1] -and
        $audit.scenario.delay_request_ms -eq 250 -and $params.InpUseBreakEven -ceq 'true' -and $params.InpManagedEngine -ceq '4' -and
        $params.InpUseATRTrail -ceq 'false' -and $params.InpUsePartial -ceq 'false' -and
        $audit.scenario.leverage -eq 1000 -and $audit.scenario.initial_usd -eq 500 -and
        $audit.scenario.symbol -ceq 'GOLD' -and $audit.scenario.period -ceq 'M5' -and
        $params.InpS4 -ceq 'true' -and $params.InpC7Mode -eq '2' -and
        $params.InpBETriggerR -eq '1.25' -and $params.InpPortfolioRiskPct -eq '2.0' -and $params.InpRiskS4 -eq '2.0') "native $id"
    $set=Get-Content -LiteralPath "$root/effective.set"
    $html=Get-Content -LiteralPath (Get-ChildItem "$root/report/*.html").FullName -Raw -Encoding Unicode
    foreach($item in Get-Content -LiteralPath $setup){
        Require-Audit (@($set|Where-Object {$_.StartsWith($item.Split('=')[0]+'=')}).Count -eq 1 -and $item -cin $set -and $html.Contains(">$item<")) "effective input $item"
    }
    foreach($param in 'InpEquityRiskPct=3.0','InpLotMode=0','InpSlippageReserveTicks=2','InpRoundTurnCostPerLot=10.0','InpHoldCostPerLot=5.0'){
        Require-Audit ($html.Contains(">$param<")) "risk parameters $id"
    }
    $streams=[ordered]@{}
    $names=@('c7_combo')
    if($rev -ceq 'R9'){$names+=$plan.control_streams}
    foreach($field in $names){
        $a=@(Read-Stream $old $o $field)
        $b=@(Read-Stream $root $r $field)
        Require-Audit ($a.Count -gt 0 -and $a.Count -eq $b.Count -and ($a -join [char]10) -ceq ($b -join [char]10)) "drift $id $field"
        $streams[$field]=$a.Count
    }
    $link=Read-Evidence $id @{dir=$root;digest=$receipt;binary=$v.ex5_sha256}
    $risk=Measure-Entry $link.rows $ticks
    $health=Get-ProtectionReview $root
    $sizing=Test-Reservations $root $r $link.rows $pct
    Require-Audit ($health.consistent -and $health.overrun_closes -eq $risk.overruns -and $risk.trades -eq $audit.trades -and
        $link.result.net -eq (To-Decimal ([string]$audit.net_usd))) "risk and closures $id"
    $summary=[ordered]@{id=$id;entry_ticks=$ticks;headroom_pct=$pct;sizing=$sizing;equal_to_r4_counts=$streams;entry=$risk;protection=$health}
    foreach($field in 'wins','losses','flat','mean_net_win','mean_net_loss','cost_scope','cost_model','net_usd','equity_dd_usd','equity_relative_pct','native_pf','matched_net_pf','trades','matched_lots','win_pct','max_loss_streak','net_payoff_ratio','net_expectancy','explicit_net_cost_usd','explicit_net_cost_usd_per_lot','native_sharpe_html','native_recovery','equity_recovery','quality','evidence'){
        $summary[$field]=$audit[$field]
    }
    $summary.evidence.registration_sha256=Sha $regPath
    $summary.evidence.state_manifest_sha256=Sha "$root/state_evidence/manifest.json"
    $summary.evidence.policy_set_sha256=$spec.set
    return @{summary=$summary;rows=$link.rows;registered=$registration.registered_utc;completed=$r.completed_utc}
}
# The reservation contains only the risk and hard budget. At a flat account both
# ceilings are independently reconstructible. With open inventory, cash plus the
# prior stop yields a 2% upper bound. No mark-to-market quote is interpolated.
function Test-Reservations($root,$meta,$rows,$pct){
    $eps=0.00000001D
    $tab=@{}
    foreach($name in 'opportunity_audit','decision_log','orders_audit','deals','deal_times','position_events','contract_snapshot'){
        $file="audit/$($meta.run_id)_$name.csv"
        Require-Audit ((Sha "$root/$file") -ieq $meta.evidence_sha256[$file]) "file $name"
        $tab[$name]=@(Import-Csv -LiteralPath "$root/$file")
        foreach($row in $tab[$name]){Require-Audit ($row.run_id -ceq $meta.run_id) 'identity'}
    }
    Require-Audit ($tab.contract_snapshot.Count -eq 1) 'contract count'
    $contract=Read-Fields $tab.contract_snapshot[0]
    Require-Audit ($contract.symbol -ceq 'GOLD' -and $contract.tester -ceq '1' -and $contract.currency -ceq 'USD' -and
        $contract.enabled_strategies -ceq 'S4' -and (To-Decimal $contract.initial_balance) -eq 500D -and
        (To-Decimal $contract.tick_size) -eq 0.01D -and (To-Decimal $contract.volume_min) -eq 0.01D -and
        (To-Decimal $contract.volume_step) -eq 0.01D -and (To-Decimal $contract.contract_size) -eq 100D) 'contract'
    $times=@{};$entryCost=@{};$requested=@{};$confirmed=@{}
    foreach($x in $tab.deal_times){$d=Read-Fields $x;$times.Add($d.deal_ticket,$d)}
    foreach($x in $tab.deals){
        $d=Read-Fields $x
        if($d.entry -ceq '0'){$entryCost.Add($d.deal_ticket,(To-Decimal $d.net))}
    }
    foreach($x in $tab.position_events){
        if($x.event -ceq 'PROTECTION_REQUESTED'){$requested.Add($x.key,(Read-Fields $x))}
        if($x.event -ceq 'MANAGEMENT_CONFIRMED' -and (Read-Fields $x).kind -ceq '1'){$confirmed.Add($x.key,[long]$x.time_msc)}
    }
    $orders=@($tab.orders_audit|Where-Object event -CEQ 'RESERVED')
    $lots=@(foreach($x in $orders){
        $s=$rows[$x.key];$ticket=$s.sent.deal_ticket
        Require-Audit ($s.trade -and $entryCost.Contains($ticket)) 'opening cash'
        @{t=$s.trade;dir=[int]$x.key.Split('|')[2];pos=$times[$ticket].position_id;cash=$entryCost[$ticket]}
    })
    function Get-ExposureAt([long]$msc){
        $bal=500D;$used=0D;$open=0
        foreach($prev in $lots){
            if($prev.t.entry -gt $msc){continue}
            if($prev.t.exit -le $msc){$bal+=$prev.t.net;continue}
            $bal+=$prev.cash;$open++
            $risk=$prev.t.initial
            if($confirmed.Contains($prev.pos) -and $confirmed[$prev.pos] -lt $msc){
                $distance=((To-Decimal $prev.t.price)-(To-Decimal $requested[$prev.pos].sl))*100D*$prev.dir
                $risk=([math]::Max(0D,$distance+2D)+15D)*$prev.t.lots
                Require-Audit ($risk -le $prev.t.initial) 'widened confirmed stop'
            }
            $used+=$risk
        }
        @{balance=$bal;initial=$used;open=$open}
    }
    $seen=@{};$first=@{};$transitions=0;$atBoundary=0;$laterFilled=0;$last=0
    foreach($x in $tab.decision_log){
        if($x.event -cne 'ENTRY_HEADROOM'){continue}
        $transitions++
        if(!$first.Contains($x.key)){$first.Add($x.key,$x)}
    }
    foreach($x in $tab.opportunity_audit){
        if($x.event -cne 'ENTRY_HEADROOM'){continue}
        $s=$rows[$x.key];$d=Read-Fields $x;$decision=$first[$x.key]
        Require-Audit ($pct -eq 10 -and $d.headroom_pct -ceq '10' -and $x.strategy_id -ceq 'S4' -and
            $s.permit -and $decision -and $decision.time_msc -ceq $x.time_msc) 'headroom refusal link'
        $seen.Add($x.key,$true)
        $book=Get-ExposureAt ([long]$x.time_msc)
        $snapshot=Read-Fields $decision
        $eq=To-Decimal $snapshot.equity
        $cap=[math]::Min($book.balance,$eq)*0.02D
        $available=[math]::Min($cap-$book.initial,$eq*0.03D-(To-Decimal $snapshot.equity_risk))
        $use=$available*0.9D
        $unit=To-Decimal $d.minimum_lot_risk
        Require-Audit ([math]::Abs($cap-(To-Decimal $d.budget)) -le $eps -and
            [math]::Abs($book.initial-(To-Decimal $snapshot.initial_risk)) -le $eps -and
            [math]::Abs((To-Decimal $d.available)-$available) -le $eps -and
            [math]::Abs((To-Decimal $d.usable)-$use) -le $eps -and
            $unit -gt 0D -and $unit -le $available+$eps -and $unit -ge $use-$eps) 'headroom refusal math'
        if([math]::Abs($unit-$use) -le $eps){$atBoundary++}
        if($s.trade){
            Require-Audit ([long]$s.reserved -ge [long]$x.time_msc) 'headroom after reservation'
            $laterFilled++
        }elseif($s.last -ceq 'ENTRY_HEADROOM'){$last++}
    }
    Require-Audit ($first.Count -eq $seen.Count) 'missing headroom refusal details'
    $overlap=0;$bound=0;$floor=0;$above=0;$inside=0;$after=0;$min=$null;$peak=0D
    foreach($x in $orders){
        $s=$rows[$x.key]
        $book=Get-ExposureAt ([long]$x.time_msc)
        $hard=To-Decimal $s.plan.budget
        $risk=To-Decimal $s.plan.risk
        $unit=$risk*0.01D/$s.trade.lots
        $cashCap=$book.balance*0.02D
        $initialCap=if($pct){$cashCap-$book.initial}else{$hard-$book.initial}
        if($book.open){
            $overlap++
            if($pct -and $hard -lt $initialCap-$eps){$bound++}
        }else{Require-Audit ([math]::Abs($hard-$cashCap) -le $eps) 'flat budget mismatch'}
        Require-Audit ($hard -gt 0D -and $hard -le $cashCap+$eps -and $risk -le $initialCap+$eps -and
            (!$pct -or $hard -le $initialCap+$eps)) 'available initial risk'
        $usable=$hard*(100-$pct)/100D
        Require-Audit ($risk -le $usable+$eps) 'headroom sizing'
        if($pct -or !$book.open){
            Require-Audit ($risk+$unit -gt $usable-$eps) 'unexpected under-sizing'
            $floor++
        }
        if($pct -and $s.trade.initial -gt $usable+$eps){
            $above++
            if(!$s.trade.over){$inside++}
        }
        if($book.open -and $s.trade.initial -gt $initialCap+$eps){$after++}
        if($null -eq $min -or ($hard-$risk) -lt $min){$min=$hard-$risk}
        $peak=[math]::Max($peak,$risk*100D/$hard)
    }
    [ordered]@{
        reservations=$orders.Count;flat_budget_rebuilt=$orders.Count-$overlap;overlapping=$overlap
        hard_budget_basis=if($pct){'LOGGED_MIN_OF_HARD_LIMITS'}else{'LOGGED_SINGLE_CAP'}
        cash_and_prior_stop_bound_checked=$orders.Count;overlap_below_cash_stop_bound=$bound
        overlap_equity_limit_independently_verified=$false
        open_book_note='Reservation has no equity mark. Upper bounds use prior fills, fees and acknowledged SL. First headroom refusals also have equity and risk fields.'
        lots_floor_checked=$floor;max_planned_pct_of_logged_hard=[decimal]::Round($peak,8)
        min_reserved_gap_to_hard_usd=$min;fills_above_90pct_sizing=if($pct){$above}else{$null}
        fills_above_90pct_within_hard=if($pct){$inside}else{$null}
        overlap_fills_above_initial_bound=$after
        headroom_reason_transitions=$transitions;headroom_distinct_setups=$seen.Count
        first_refusal_at_rounding_boundary=$atBoundary
        later_filled=$laterFilled;unfilled_after_any_refusal=$seen.Count-$laterFilled
        unfilled_last_reason_headroom=$last
    }
}
function Compare-HeadroomRows($control,$candidate){
    $counts=[ordered]@{}
    $changed=[Collections.Generic.List[object]]::new()
    $cash=0D;$timing=0;$lots=0;$repriced=0;$overlap=0
    $overlapRisk=[ordered]@{both=0;only_0=0;only_10=0;neither=0;retimed_new_overrun=0;retimed_removed_overrun=0}
    Require-Audit ($control.rows.Count -eq $candidate.rows.Count) 'setup count'
    foreach($key in $control.rows.Keys){
        $a=$control.rows[$key];$b=$candidate.rows[$key]
        Require-Audit ($b -and $a.clock -ceq $b.clock -and $a.expiry -ceq $b.expiry -and
            $a.permit -eq $b.permit -and $a.armed -ceq $b.armed) 'mismatched setup'
        $tag=if($a.trade -and $b.trade){'BOTH'}elseif($a.trade){'ONLY_0'}elseif($b.trade){'ONLY_10'}elseif(!$a.permit){'VFI_BLOCK'}else{'NEITHER'}
        if(!$counts.Contains($tag)){
            $counts[$tag]=[ordered]@{opportunities=0;net_change_usd=0D;net0=0D;net10=0D;reject0=[ordered]@{};reject10=[ordered]@{}}
        }
        $g=$counts[$tag];$g.opportunities++
        $change=0D;$different=$false
        $info=[ordered]@{group=$tag}
        foreach($label in '0','10'){
            $s=if($label -eq '0'){$a}else{$b}
            $x=$s.trade
            if(!$x){
                Add-Event $g["reject$label"] $s.last
                $info["arm$label"]=[ordered]@{last_logged_reason=$s.last}
                if($tag -in 'ONLY_0','ONLY_10'){$different=$true}
                continue
            }
            $g["net$label"]+=$x.net
            $sign=if($label -eq '0'){-1}else{1}
            $change+=$sign*$x.net
            $info["arm$label"]=[ordered]@{
                stop_ticks=[int]([math]::Abs((To-Decimal $s.plan.planned_price)-(To-Decimal $s.plan.sl))*100D)
                adverse_ticks=[int](((To-Decimal $x.price)-(To-Decimal $s.plan.planned_price))*100D*[int]$key.Split('|')[2])
                hard_usd=To-Decimal $s.plan.budget;reserved_usd=To-Decimal $s.plan.risk;fill_risk_usd=$x.initial
                remaining_usd=(To-Decimal $s.plan.budget)-(To-Decimal $s.plan.risk)
                lots=$x.lots;prior_reason=$s.prior;overrun=$x.over;net_usd=$x.net
            }
        }
        $cash+=$change;$g.net_change_usd+=$change
        if($tag -ceq 'BOTH'){
            $overlap++
            $p=$a.trade;$q=$b.trade
            $bucket=if($p.over -and $q.over){'both'}elseif($p.over){'only_0'}elseif($q.over){'only_10'}else{'neither'}
            $overlapRisk[$bucket]++
            if($p.entry -ne $q.entry -and $bucket -ceq 'only_10'){$overlapRisk.retimed_new_overrun++}
            if($p.entry -ne $q.entry -and $bucket -ceq 'only_0'){$overlapRisk.retimed_removed_overrun++}
            if($p.entry -ne $q.entry){$timing++;$different=$true}
            if($p.lots -ne $q.lots){$lots++;$different=$true}
            if($p.price -cne $q.price){$repriced++;$different=$true}
            if($p.over -ne $q.over -or $p.net -ne $q.net){$different=$true}
            $info.entry_shift_ms=$q.entry-$p.entry
        }
        if($different){$info.delta_net_usd=$change;$changed.Add($info)}
    }
    $delta=[ordered]@{}
    foreach($f in 'net_usd','equity_dd_usd','equity_relative_pct','native_pf','trades','matched_lots','explicit_net_cost_usd','explicit_net_cost_usd_per_lot'){
        $delta[$f]=[decimal]::Round((To-Decimal ([string]$candidate.summary[$f]))-(To-Decimal ([string]$control.summary[$f])),8)
    }
    $delta.overruns=$candidate.summary.entry.overruns-$control.summary.entry.overruns
    Require-Audit ($cash -eq $delta.net_usd) 'unexplained cash difference'
    [ordered]@{matched=$control.rows.Count;common_trades=$overlap;changed_time=$timing;changed_lots=$lots;changed_fill_price=$repriced
        groups=$counts;common_overrun_status=$overlapRisk;ten_minus_zero=$delta;changed_or_one_sided=$changed.ToArray()}
}
$result=[ordered]@{id=$plan.id;scope=$plan.scope;policy=Sha $policy;status='RECONCILED';baseline='R4'
    months=[ordered]@{};score=$null;score_status='SCORE_TARGETS_UNSET';approved=$false;new_oos=$false;live=$false}
$reviews=[Collections.Generic.List[string]]::new()
$overruns=0;$fails=[Collections.Generic.List[string]]::new()
$batch=@{}
foreach($rev in 'R9','R10'){
    foreach($m in 'JUNE','AUG'){
        $arm=Read-Arm $rev $m
        if($batch.Count){Require-Audit ($arm.registered -gt $previousEnd) 'run order'}
        $previousEnd=$arm.completed
        $batch["$rev-$m"]=$arm
    }
    Require-Audit ($batch["$rev-JUNE"].summary.evidence.ex5_sha256 -ieq $batch["$rev-AUG"].summary.evidence.ex5_sha256) 'EX5 changed'
}
foreach($m in 'JUNE','AUG'){
    $control=$batch["R9-$m"]
    $candidate=$batch["R10-$m"]
    Require-Audit ($control.summary.evidence.ex5_sha256 -ine $candidate.summary.evidence.ex5_sha256) 'control and candidate EX5 same'
    Require-Audit ($control.summary.quality.reported_ticks -eq $candidate.summary.quality.reported_ticks) "tick count $m"
    $paired=Compare-HeadroomRows $control $candidate
    $d=$paired.ten_minus_zero
    $overruns+=$d.overruns
    if($d.overruns -gt 0){$fails.Add($m+'_MORE_OVERRUNS')}
    if($d.net_usd -lt 0){$fails.Add($m+'_LOWER_NET')}
    if($d.equity_dd_usd -gt 0 -or $d.equity_relative_pct -gt 0){$fails.Add($m+'_WORSE_EQUITY_DD')}
    if($d.native_pf -lt 0){$fails.Add($m+'_LOWER_PF')}
    if($candidate.summary.protection.emergency_locks -or $control.summary.protection.emergency_locks){$fails.Add($m+'_EMERGENCY')}
    if($candidate.summary.protection.closed_without_modification_confirmation -or $control.summary.protection.closed_without_modification_confirmation){
        $reviews.Add($m+'_REVIEW_CLOSED_BEFORE_PROTECTION_CONFIRMED')
    }
    if($candidate.summary.sizing.first_refusal_at_rounding_boundary){$reviews.Add($m+'_CHECK_ROUNDING_BOUNDARY')}
    if($candidate.summary.sizing.overlap_fills_above_initial_bound){$fails.Add($m+'_OVERLAP_ABOVE_INITIAL_BOUND')}
    $result.months[$m]=[ordered]@{control=$control.summary;candidate=$candidate.summary;pair=$paired}
}
if($overruns -ge 0){$fails.Add('NO_OVERALL_OVERRUN_REDUCTION')}
$result.flags=$fails.ToArray()
$result.separate_review=$reviews.ToArray()
$result.decision=if($fails.Count){'RETAIN_R4_HOLD_R10'}else{'RETAIN_R4_REVIEW_R10'}
$result|ConvertTo-Json -Depth 15
