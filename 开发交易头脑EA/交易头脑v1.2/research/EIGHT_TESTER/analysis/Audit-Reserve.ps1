#requires -Version 7.5
# Diagnostic only, no native launches. Validation requires the four fixed runs and the R4 controls.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Lab)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$Lab=(Resolve-Path -LiteralPath $Lab).Path
$base="$PSScriptRoot/.."
function Require-Audit($Pass,[string]$Reason){if(!$Pass){throw "Reserve audit failed: $Reason"}}
function Read-ObjectFile([string]$p){Get-Content -LiteralPath $p -Raw|ConvertFrom-Json -AsHashtable}
function Sha([string]$p){(Get-FileHash -LiteralPath $p).Hash.ToLowerInvariant()}
$policy="$base/reserve-policy.json"
Require-Audit ((Sha $policy) -ceq '304134634aab739ec5d581f665dae74e9f920ae0db7d1ac9baaff8914bff59b0') 'plan'
$plan=Read-ObjectFile $policy
$r4=Read-ObjectFile "$base/evidence/R4-regression.json"
$locked=Read-ObjectFile "$base/evidence/reserve-inputs.json"
. "$PSScriptRoot/Match-Vfi.ps1" -FunctionsOnly -EntryRisk
. "$PSScriptRoot/Measure-Entry.ps1"
. "$PSScriptRoot/Check-Protection.ps1"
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
    $v=Read-ObjectFile "$root/verified.json"
    $receipt=Sha "$root/native_result.json"
    Require-Audit ($v.queue_id -ceq $id -and $receipt -ieq $locked[$id].native -and
        $v.native_result_sha256 -ieq $receipt -and (Sha "$old/native_result.json") -ieq $r4.runs[$ref].receipt) "control $id"
    $r=Read-ObjectFile "$root/native_result.json"
    $o=Read-ObjectFile "$old/native_result.json"
    $manifest=Read-ObjectFile "$root/source_manifest.json"
    $orig=Read-ObjectFile "$old/source_manifest.json"
    Require-Audit ((Sha "$old/source_manifest.json") -ieq $o.evidence_sha256['source_manifest.json'] -and
        $manifest.files.Count -eq 7 -and $orig.files.Count -eq 7) 'source manifest'
    foreach($f in $orig.files.Keys){
        $expected=if($f -ceq 'TB500_S4S8_V12_Core.mqh'){$spec.core}else{$orig.files[$f]}
        Require-Audit ($manifest.files[$f] -ieq $expected -and (Sha "$Lab/eight/$rev/$f") -ieq $expected) "source $id"
    }
    $registration=Read-ObjectFile "$Lab/eight_native/ids/$id.json"
    $state=Read-ObjectFile "$root/state_evidence/manifest.json"
    Require-Audit ((Sha "$root/state_evidence/manifest.json") -ieq $locked[$id].state -and
        $state.native_receipt_sha256 -ieq $receipt -and $state.source_commit -ceq $spec.local_source -and
        $state.run_id -ceq $r.run_id -and $state.end_summary.run_end_state_ok -eq '1' -and
        $state.init_summary.init_state_ok -eq '1' -and $state.ex5_sha256 -ieq $v.ex5_sha256 -and
        $registration.input_sha256 -ieq $spec.set -and $registration.build.source_commit -ceq $spec.local_source -and
        (Sha "$base/native/eight_inputs/S4_ENTRY_$ticks.set") -ieq $spec.set -and
        (Sha "$root/state_evidence/state.journal") -ieq $state.state_sha256['state.journal']) 'state and registration'
    $audit=(& "$PSScriptRoot/Measure-Eight.ps1" -RunDir $root)|ConvertFrom-Json -AsHashtable
    $params=$audit.scenario.parameters
    Require-Audit ($audit.status -ceq 'RECONCILED' -and $audit.quality.journal_real_tick_mode -and
        $audit.quality.report_and_journal_counts_match -and $audit.quality.no_reported_tick_fallback -and
        $audit.scenario.leverage -eq 1000 -and $audit.scenario.initial_usd -eq 500 -and
        $audit.scenario.symbol -ceq 'GOLD' -and $audit.scenario.period -ceq 'M5' -and
        $params.InpS4 -ceq 'true' -and $params.InpC7Mode -eq '2' -and
        $params.InpBETriggerR -eq '1.25' -and $params.InpPortfolioRiskPct -eq '2.0' -and $params.InpRiskS4 -eq '2.0') "native $id"
    $set=Get-Content -LiteralPath "$root/effective.set"
    $html=Get-Content -LiteralPath (Get-ChildItem "$root/report/*.html").FullName -Raw -Encoding Unicode
    foreach($item in Get-Content -LiteralPath "$base/native/eight_inputs/S4_ENTRY_$ticks.set"){
        Require-Audit ($item -cin $set -and $html.Contains($item)) "effective input $item"
    }
    $streams=[ordered]@{}
    $names=@('c7_combo')
    if($rev -ceq 'R6'){$names+=$plan.control_streams}
    foreach($field in $names){
        $a=@(Read-Stream $old $o $field)
        $b=@(Read-Stream $root $r $field)
        Require-Audit ($a.Count -gt 0 -and $a.Count -eq $b.Count -and ($a -join [char]10) -ceq ($b -join [char]10)) "drift $id $field"
        $streams[$field]=$a.Count
    }
    $link=Read-Evidence $id @{dir=$root;digest=$receipt;binary=$v.ex5_sha256}
    $risk=Measure-Entry $link.rows $ticks
    $health=Get-ProtectionReview $root
    Require-Audit ($health.consistent -and $health.overrun_closes -eq $risk.overruns -and $risk.trades -eq $audit.trades -and
        $link.result.net -eq (To-Decimal ([string]$audit.net_usd))) "risk and closures $id"
    $summary=[ordered]@{id=$id;entry_ticks=$ticks;equal_to_r4_counts=$streams;entry=$risk;protection=$health}
    foreach($field in 'net_usd','equity_dd_usd','equity_relative_pct','native_pf','matched_net_pf','trades','matched_lots','win_pct','max_loss_streak','net_payoff_ratio','net_expectancy','explicit_net_cost_usd','explicit_net_cost_usd_per_lot','native_sharpe_html','native_recovery','equity_recovery','quality','evidence'){
        $summary[$field]=$audit[$field]
    }
    return @{summary=$summary;rows=$link.rows}
}
function Compare-ReserveRows($two,$four){
    $counts=[ordered]@{}
    $changed=[Collections.Generic.List[object]]::new()
    $cash=0D;$timing=0;$lots=0;$repriced=0;$overlap=0
    $overlapRisk=[ordered]@{both=0;only_2=0;only_4=0;neither=0;retimed_new_overrun=0;retimed_removed_overrun=0}
    Require-Audit ($two.rows.Count -eq $four.rows.Count) 'setup count'
    foreach($key in $two.rows.Keys){
        $a=$two.rows[$key];$b=$four.rows[$key]
        Require-Audit ($b -and $a.clock -ceq $b.clock -and $a.expiry -ceq $b.expiry -and
            $a.permit -eq $b.permit -and $a.armed -ceq $b.armed) 'mismatched setup'
        $tag=if($a.trade -and $b.trade){'BOTH'}elseif($a.trade){'ONLY_2'}elseif($b.trade){'ONLY_4'}elseif(!$a.permit){'VFI_BLOCK'}else{'NEITHER'}
        if(!$counts.Contains($tag)){
            $counts[$tag]=[ordered]@{opportunities=0;net_change_usd=0D;net2=0D;net4=0D;reject2=[ordered]@{};reject4=[ordered]@{}}
        }
        $g=$counts[$tag];$g.opportunities++
        $change=0D;$different=$false
        $info=[ordered]@{group=$tag}
        foreach($label in '2','4'){
            $s=if($label -eq '2'){$a}else{$b}
            $x=$s.trade
            if(!$x){
                Add-Event $g["reject$label"] $s.last
                $info["arm$label"]=[ordered]@{last_logged_reason=$s.last}
                if($tag -in 'ONLY_2','ONLY_4'){$different=$true}
                continue
            }
            $g["net$label"]+=$x.net
            $sign=if($label -eq '2'){-1}else{1}
            $change+=$sign*$x.net
            $info["arm$label"]=[ordered]@{
                stop_ticks=[int]([math]::Abs((To-Decimal $s.plan.planned_price)-(To-Decimal $s.plan.sl))*100D)
                adverse_ticks=[int](((To-Decimal $x.price)-(To-Decimal $s.plan.planned_price))*100D*[int]$key.Split('|')[2])
                remaining_usd=(To-Decimal $s.plan.budget)-(To-Decimal $s.plan.risk)
                lots=$x.lots;prior_reason=$s.prior;overrun=$x.over;net_usd=$x.net
            }
        }
        $cash+=$change;$g.net_change_usd+=$change
        if($tag -ceq 'BOTH'){
            $overlap++
            $p=$a.trade;$q=$b.trade
            $bucket=if($p.over -and $q.over){'both'}elseif($p.over){'only_2'}elseif($q.over){'only_4'}else{'neither'}
            $overlapRisk[$bucket]++
            if($p.entry -ne $q.entry -and $bucket -ceq 'only_4'){$overlapRisk.retimed_new_overrun++}
            if($p.entry -ne $q.entry -and $bucket -ceq 'only_2'){$overlapRisk.retimed_removed_overrun++}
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
        $delta[$f]=[decimal]::Round((To-Decimal ([string]$four.summary[$f]))-(To-Decimal ([string]$two.summary[$f])),8)
    }
    $delta.overruns=$four.summary.entry.overruns-$two.summary.entry.overruns
    Require-Audit ($cash -eq $delta.net_usd) 'unexplained cash difference'
    [ordered]@{matched=$two.rows.Count;common_trades=$overlap;changed_time=$timing;changed_lots=$lots;changed_fill_price=$repriced
        groups=$counts;common_overrun_status=$overlapRisk;four_minus_two=$delta;changed_or_one_sided=$changed.ToArray()}
}
$result=[ordered]@{id=$plan.id;scope=$plan.scope;policy=Sha $policy;status='RECONCILED';baseline='R4'
    months=[ordered]@{};score=$null;score_status='SCORE_TARGETS_UNSET';approved=$false;new_oos=$false;live=$false}
$overruns=0;$fails=[Collections.Generic.List[string]]::new()
foreach($m in 'JUNE','AUG'){
    $two=Read-Arm 'R6' $m
    $four=Read-Arm 'R7' $m
    $paired=Compare-ReserveRows $two $four
    $d=$paired.four_minus_two
    $overruns+=$d.overruns
    if($d.overruns -gt 0){$fails.Add($m+'_MORE_OVERRUNS')}
    if($d.net_usd -lt 0){$fails.Add($m+'_LOWER_NET')}
    if($d.equity_dd_usd -gt 0 -or $d.equity_relative_pct -gt 0){$fails.Add($m+'_WORSE_EQUITY_DD')}
    if($d.native_pf -lt 0){$fails.Add($m+'_LOWER_PF')}
    if($four.summary.protection.emergency_locks -or $two.summary.protection.emergency_locks){$fails.Add($m+'_EMERGENCY')}
    if($four.summary.protection.closed_without_modification_confirmation -or $two.summary.protection.closed_without_modification_confirmation){
        $fails.Add($m+'_REVIEW_UNCONFIRMED_PROTECTION')
    }
    $result.months[$m]=[ordered]@{control=$two.summary;candidate=$four.summary;pair=$paired}
}
if($overruns -ge 0){$fails.Add('NO_OVERALL_OVERRUN_REDUCTION')}
$result.flags=$fails.ToArray()
$result.decision=if($fails.Count){'RETAIN_R4_HOLD_R7'}else{'RETAIN_R4_REVIEW_R7'}
$result|ConvertTo-Json -Depth 15
