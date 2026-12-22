#requires -Version 7.5
# Offline comparison only. The registered R9 and R10 records remain read-only.
[CmdletBinding(DefaultParameterSetName='Study')]
param(
    [Parameter(Mandatory)][string]$Lab,
    [string]$EvidenceRoot="$PSScriptRoot/..",
    [Parameter(Mandatory,ParameterSetName='Study')][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$PolicySha,
    [Parameter(Mandatory,ParameterSetName='Reference')][switch]$ControlsOnly,
    [Parameter(ParameterSetName='Study')][switch]$JuneOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$Lab=(Resolve-Path -LiteralPath $Lab).Path
$base=(Resolve-Path -LiteralPath $EvidenceRoot).Path
$tools="$base/analysis"
function Assert-Midpoint([bool]$ok,[string]$why){if(!$ok){throw "Midpoint audit failed: $why"}}
function Read-PinnedText([string]$path,[string]$sha){
    $bytes=[IO.File]::ReadAllBytes($path)
    Assert-Midpoint ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -ieq $sha) "digest $([IO.Path]::GetFileName($path))"
    [Text.Encoding]::UTF8.GetString($bytes).Replace([string][char]13,'')
}
function Get-Canonical($obj){
    # The frozen JSON preserves decimal formatting. Compare parsed numeric content.
    $copy=$obj|ConvertTo-Json -Depth 24 -Compress|ConvertFrom-Json -AsHashtable -DateKind String
    $copy|ConvertTo-Json -Depth 24 -Compress
}
$pins=[ordered]@{
    'Test-Headroom.ps1'='DF981B5AAF608E63505701C3AE5A5A5D8EC695A43E14665826652DF08849DAAE'
    'Test-ProtectionClock.ps1'='F3623CA634CBE4306AF5839F0D83D6259E5CC827FE3B8C999C4CBFBBA3589B7C'
    'Check-Protection.ps1'='752FA7CEE6822D4B7BF7EC78988443A339033F2D33C6426D2D2E6D1C6D31A29D'
    'Measure-Entry.ps1'='D757520B48F0DE24B9D223A56F15779115D0A91AE340D4A3C280A0A5CF11F255'
    'Match-Vfi.ps1'='C7507CF8511417B912E2C598F234D9029DFA75E0B1D59E6BCDA221FAC8249C60'
    'Measure-Eight.ps1'='758B111C636D62D2D610B574FDDAA3F600EC145DB376D9819BF3ADBFC12A1EC8'
}
$src=@{}
foreach($name in $pins.Keys){$src[$name]=Read-PinnedText "$tools/$name" $pins[$name]}
$oldReceipt='048afe782bdb922dad1137fccd82d8c3b9cef0254dccf0ef55c5eea92eddc9fa'
$oldClock='141e08567d192071d7869fd4723922b820957699057e937dab7f1dbee3c702be'
$frozen=Read-PinnedText "$base/evidence/headroom.json" $oldReceipt|ConvertFrom-Json -AsHashtable -DateKind String
$confirmed=Read-PinnedText "$base/evidence/clock.json" $oldClock|ConvertFrom-Json -AsHashtable -DateKind String

# Reuse the sealed R4 controls, native quality checks, latest exposure and cost
# reconciliation. Load only the helper section. Neither input script is edited.
$head=$src['Test-Headroom.ps1']
$start=$head.IndexOf('function Require-Audit(')
$end=$head.IndexOf('$result=[ordered]@{id=$plan.id;')
Assert-Midpoint ($start -gt 0 -and $end -gt $start) 'helper boundaries'
$helpers=$head.Substring($start,$end-$start)
$helpers=$helpers.Replace('$pct -eq 10 -and $d.headroom_pct -ceq ''10''','$pct -in 5,10 -and $d.headroom_pct -ceq [string]$pct')
$helpers=$helpers.Replace('$use=$available*0.9D','$use=$available*(100-$pct)/100D')
. ([scriptblock]::Create($helpers))
$historical=$plan
$oldPolicy=$policy
$clockText=$src['Test-ProtectionClock.ps1']
$clockStart=$clockText.IndexOf('function Confirm-ClockFact(')
Assert-Midpoint ($clockStart -gt 0) 'clock helper boundary'
$clockBody=$clockText.Substring($clockStart).Replace('$study=Get-Content "$PSScriptRoot/../headroom-policy.json" -Raw|ConvertFrom-Json','$study=$plan')
$clockBlock=[scriptblock]::Create($clockBody)
$months=if($JuneOnly){@('JUNE')}else{@('JUNE','AUG')}
$months=@($months)
$revs=@('R9','R10')
if(!$ControlsOnly){
    $newPolicy="$base/midpoint-policy.json"
    $mid=Read-PinnedText $newPolicy $PolicySha|ConvertFrom-Json -AsHashtable
    Assert-Midpoint ($mid.id -ceq 'S4_MIDPOINT_01' -and $mid.scope -ceq 'TESTER_ONLY_USED_DEVELOPMENT' -and
        $mid.reference_sha256 -ceq $oldReceipt -and $mid.budget.scheduled_runs -eq 2 -and $mid.budget.optimizations -eq 0) 'study identity'
    foreach($k in 'usd_per_month','leverage','model','delay_ms','risk_pct','total_pct','stop_reserve_ticks','break_even_trigger_R','InpResetEmergencyLock','only'){
        Assert-Midpoint ($historical[$k] -ceq $mid[$k]) "fixed policy $k"
    }
    $arm=$mid.builds.R11
    Assert-Midpoint ($arm.entry_ticks -eq 2 -and $arm.headroom_pct -eq 5 -and $mid.live -eq $false -and
        $arm.local_source -cmatch '^[a-f0-9]{40}$' -and $mid.score_status -ceq 'SCORE_TARGETS_UNSET' -and $null -eq $mid.score) 'policy'
    $revs+='R11'
    $f='TB500_S4S8_V12_Core.mqh'
    $before=(Read-PinnedText "$Lab/eight/R10/$f" $historical.builds.R10.core).Split([char]10)
    $after=(Read-PinnedText "$Lab/eight/R11/$f" $arm.core).Split([char]10)
    Assert-Midpoint ($before.Count -eq $after.Count) 'unexpected source insertions'
    $defaults=0;$guards=0
    for($i=0;$i -lt $before.Count;$i++){
        if($before[$i] -ceq $after[$i]){continue}
        $x=$before[$i].Split('//',2)[0].Trim()
        $y=$after[$i].Split('//',2)[0].Trim()
        if($x -ceq 'input int InpS4HeadroomPct=10;' -and $y -ceq 'input int InpS4HeadroomPct=5;'){$defaults++;continue}
        if($x -ceq 'if(InpS4HeadroomPct!=0&&InpS4HeadroomPct!=10)return INIT_PARAMETERS_INCORRECT;' -and
          $y -cmatch '^if\(InpS4HeadroomPct!=0&&InpS4HeadroomPct!=(5&&InpS4HeadroomPct!=10|10&&InpS4HeadroomPct!=5)\)return INIT_PARAMETERS_INCORRECT;$'){$guards++;continue}
        throw "Unexpected R11 edit at $($i+1)"
    }
    Assert-Midpoint ($defaults -eq 1 -and $guards -eq 1) 'source scope'
    $set10=Read-PinnedText "$base/native/eight_inputs/S4_HEADROOM_10.set" $historical.builds.R10.set
    $set5=Read-PinnedText "$base/native/eight_inputs/S4_HEADROOM_5.set" $arm.set
    Assert-Midpoint ($set10.Replace('InpS4HeadroomPct=10','InpS4HeadroomPct=5') -ceq $set5) 'SET scope'
}
$batch=@{};$timing=[ordered]@{};$usedBinaries=@{}
foreach($rev in $revs){
    if($rev -ceq 'R11'){$policy=$newPolicy;$plan=$mid}else{$policy=$oldPolicy;$plan=$historical}
    $Build=@($rev)
    $clock=& $clockBlock |ConvertFrom-Json -AsHashtable
    Assert-Midpoint ($null -eq $clock.server_effective_ms -and $clock.months.Count -eq $months.Count) "clock $rev"
    $binary=$null
    foreach($m in $months){
        $obj=Read-Arm $rev $m
        $s=$obj.summary
        $tm=$clock.months[$s.id]
        if($batch.Count){Assert-Midpoint ($obj.registered -gt $lastEnd) 'run order'}
        $lastEnd=$obj.completed
        if(!$binary){$binary=$s.evidence.ex5_sha256;$usedBinaries.Add($binary,$rev)}
        Assert-Midpoint ($binary -ieq $s.evidence.ex5_sha256 -and $s.entry_ticks -eq 2 -and
            $s.sizing.max_planned_pct_of_logged_hard -le (100-$s.headroom_pct+0.000001)) "sizing $rev $m"
        Assert-Midpoint ($tm.requests -eq $s.protection.protection_requests -and
            $tm.confirmed_same_ticket_and_sl -eq $s.protection.protection_confirmed -and
            $tm.closed_instead.Count -eq $s.protection.closed_without_modification_confirmation -and
            $tm.requests -eq $tm.confirmed_same_ticket_and_sl+$tm.closed_instead.Count -and !$s.protection.new_risk_events_during_locks) 'protection evidence'
        foreach($case in $tm.closed_instead){
            Assert-Midpoint (!$case.modification_confirmed -and $case.exit_minus_before_ms -ge 0 -and
               $case.after_minus_exit_ms -ge 0) 'exit outside quote snapshots'
        }
        if($rev -ceq 'R11'){
            # The existing helper names the 10% allowance explicitly. Relabel for 5%.
            foreach($suffix in 'sizing','within_hard'){
                $s.sizing["fills_above_95pct_$suffix"]=$s.sizing["fills_above_90pct_$suffix"]
                $s.sizing.Remove("fills_above_90pct_$suffix")
            }
        }else{
            $name=if($rev -ceq 'R9'){'control'}else{'candidate'}
            Assert-Midpoint ((Get-Canonical $s) -ceq (Get-Canonical $frozen.months[$m][$name])) "sealed metrics $rev $m"
            Assert-Midpoint ((Get-Canonical $tm) -ceq (Get-Canonical $confirmed.months[$s.id])) "sealed clock $rev $m"
        }
        $batch.Add("$rev-$m",$obj)
        $timing[$s.id]=$tm
    }
}

function Compare-Midpoint($reference,$challenger){
    $groups=[ordered]@{}
    $changes=[Collections.Generic.List[object]]::new()
    $n=0;$common=0;$retimed=0;$repriced=0;$resized=0;$rerisk=0
    $lotGross=0D;$totalGross=0D;$bothCosts=0D;$singleNet=0D
    $totals=@{}
    foreach($side in 'base','test'){$totals[$side]=[ordered]@{count=0;overruns=0;net=0D;fees=0D;lots=0D}}
    $x=$reference.summary;$y=$challenger.summary
    Assert-Midpoint ($reference.rows.Count -eq $challenger.rows.Count -and
        $x.quality.reported_ticks -eq $y.quality.reported_ticks -and $x.cost_scope -ceq $y.cost_scope) 'pair scope'
    foreach($key in $reference.rows.Keys){
        $n++
        $a=$reference.rows[$key];$b=$challenger.rows[$key]
        Assert-Midpoint ($b -and $a.clock -ceq $b.clock -and $a.expiry -ceq $b.expiry -and
            $a.permit -eq $b.permit -and $a.armed -ceq $b.armed) 'pre-order opportunity'
        $p=$a.trade;$q=$b.trade
        $group=if($p -and $q){'BOTH'}elseif($p){'BASE_ONLY'}elseif($q){'TEST_ONLY'}elseif($a.permit){'NEITHER'}else{'VFI_BLOCK'}
        if(!$groups.Contains($group)){
            $groups[$group]=[ordered]@{opportunities=0;base_net=0D;test_net=0D;base_fees=0D;test_fees=0D
                base_lots=0D;test_lots=0D;base_rejections=[ordered]@{};test_rejections=[ordered]@{}}
        }
        $g=$groups[$group];$g.opportunities++
        $row=[ordered]@{opportunity_number=$n;group=$group}
        foreach($side in 'base','test'){
            $s=if($side -ceq 'base'){$a}else{$b}
            if(!$s.trade){
                Add-Event $g[$side+'_rejections'] $s.last
                $row[$side]=[ordered]@{last_reason=$s.last}
                continue
            }
            $t=$s.trade;$bucket=$totals[$side]
            $bucket.count++;$bucket.overruns+=$t.over;$bucket.net+=$t.net;$bucket.fees+=$t.cost;$bucket.lots+=$t.lots
            $g[$side+'_net']+=$t.net;$g[$side+'_fees']+=$t.cost;$g[$side+'_lots']+=$t.lots
            $planned=To-Decimal $s.plan.planned_price
            $row[$side]=[ordered]@{lots=$t.lots;stop_ticks=[int]([math]::Abs($planned-(To-Decimal $s.plan.sl))*100D)
                adverse_entry_ticks=[int](((To-Decimal $t.price)-$planned)*100D*[int]$key.Split('|')[2])
                hard_usd=To-Decimal $s.plan.budget;reserved_usd=To-Decimal $s.plan.risk;initial_usd=$t.initial
                overrun=[bool]$t.over;explicit_cost_usd=$t.cost;net_usd=$t.net}
        }
        if($p -and $q){
            $common++
            $row.entry_shift_ms=$q.entry-$p.entry
            $row.fill_delta_ticks=[int](((To-Decimal $q.price)-(To-Decimal $p.price))*100D)
            if($row.entry_shift_ms){$retimed++}
            if($row.fill_delta_ticks){$repriced++}
            if($p.lots -ne $q.lots){$resized++}
            if($p.initial -ne $q.initial){$rerisk++}
            $gross0=$p.net+$p.cost;$gross1=$q.net+$q.cost
            # An accounting split, not a claim that changing lots alone caused a result.
            $lotGross+=($q.lots-$p.lots)*$gross0/$p.lots
            $totalGross+=$gross1-$gross0
            $bothCosts+=$q.cost-$p.cost
            if($row.entry_shift_ms -or $row.fill_delta_ticks -or $p.lots -ne $q.lots -or
               $p.initial -ne $q.initial -or $p.net -ne $q.net -or $p.cost -ne $q.cost -or $p.over -ne $q.over){
                $changes.Add($row)
            }
        }elseif($p -or $q){
            $singleNet+=if($q){$q.net}else{-$p.net}
            $changes.Add($row)
        }
    }
    foreach($side in 'base','test'){
        $s=if($side -ceq 'base'){$x}else{$y}
        $t=$totals[$side]
        Assert-Midpoint ($t.count -eq $s.trades -and $t.overruns -eq $s.entry.overruns -and
            $t.net -eq (To-Decimal ([string]$s.net_usd)) -and $t.fees -eq (To-Decimal ([string]$s.explicit_net_cost_usd)) -and
            $t.lots -eq (To-Decimal ([string]$s.matched_lots)) -and $t.lots -gt 0D -and
            [math]::Abs($t.fees/$t.lots-(To-Decimal ([string]$s.explicit_net_cost_usd_per_lot))) -lt 0.00000001D) 'cash and volume'
    }
    $d=[ordered]@{}
    foreach($f in 'net_usd','equity_dd_usd','equity_relative_pct','native_pf','trades','matched_lots','explicit_net_cost_usd','explicit_net_cost_usd_per_lot'){
        $d[$f]=[decimal]::Round((To-Decimal ([string]$y[$f]))-(To-Decimal ([string]$x[$f])),8)
    }
    $d.overruns=$y.entry.overruns-$x.entry.overruns
    Assert-Midpoint ($totalGross-$bothCosts+$singleNet -eq $d.net_usd) 'unexplained net delta'
    $lotGross=[decimal]::Round($lotGross,8)
    [ordered]@{base_id=$x.id;test_id=$y.id;matched=$n;common_trades=$common;changed_time=$retimed
        changed_fill_price=$repriced;changed_lots=$resized;changed_initial_risk=$rerisk;test_minus_base=$d
        attribution_usd=[ordered]@{common_volume_at_base_gross_per_lot=$lotGross
            common_gross_per_lot_change_at_test_volume=$totalGross-$lotGross
            common_explicit_cost_effect=-$bothCosts;one_sided_net_effect=$singleNet}
        groups=$groups;changed_or_one_sided=$changes.ToArray()}
}
$report=[ordered]@{id=if($ControlsOnly){'CONTROLS_ONLY'}else{$mid.id}
    diagnostic='USED_DEVELOPMENT_ONLY';baseline='R4';headroom_sha256=$oldReceipt;clock_sha256=$oldClock
    midpoint_policy_sha256=if(!$ControlsOnly){$PolicySha.ToLowerInvariant()}else{$null}
    reader_sha256=$pins;reason='Costs are matched commission, fee and swap. No additional spread or slippage charge.'
    attribution='Gross decomposition is arithmetic only. Fill delta is test minus base in 0.01 price ticks.'
    months=[ordered]@{};server_effective_ms=$null;protection=$timing;live=$false;approved=$false
    new_oos=$false;promotion=$false;score=$null;score_status='SCORE_TARGETS_UNSET'}
$fails=[Collections.Generic.List[string]]::new()
$reviews=[Collections.Generic.List[string]]::new()
$overDelta=0
foreach($m in $months){
    $ref=$batch["R9-$m"];$high=$batch["R10-$m"]
    $oldPair=Compare-HeadroomRows $ref $high
    Assert-Midpoint ((Get-Canonical $oldPair) -ceq (Get-Canonical $frozen.months[$m].pair)) "sealed pairs $m"
    $check=Compare-Midpoint $ref $high
    Assert-Midpoint ($check.matched -eq $oldPair.matched -and $check.common_trades -eq $oldPair.common_trades -and
        $check.changed_time -eq $oldPair.changed_time -and $check.changed_lots -eq $oldPair.changed_lots -and
        $check.changed_fill_price -eq $oldPair.changed_fill_price -and
        (Get-Canonical $check.test_minus_base) -ceq (Get-Canonical $oldPair.ten_minus_zero)) "paired control $m"
    if($ControlsOnly){$report.months[$m]=$check;continue}
    $v=$batch["R11-$m"];$c=$v.summary
    $zero=Compare-Midpoint $ref $v
    $ten=Compare-Midpoint $high $v
    $d=$zero.test_minus_base
    $overDelta+=$d.overruns
    $issues=[Collections.Generic.List[string]]::new()
    if($ten.test_minus_base.overruns -gt 0){$issues.Add('MORE_OVERRUNS_THAN_R10')}
    if($d.net_usd -lt 0){$issues.Add('LOWER_NET_THAN_R9')}
    if($d.native_pf -lt 0){$issues.Add('LOWER_PF_THAN_R9')}
    if($d.equity_dd_usd -gt 0){$issues.Add('HIGHER_EQUITY_DD_USD_THAN_R9')}
    if($d.equity_relative_pct -gt 0){$issues.Add('HIGHER_RELATIVE_EQUITY_DD_THAN_R9')}
    if($c.protection.emergency_locks){$issues.Add('EMERGENCY_HALT')}
    if($c.sizing.overlap_fills_above_initial_bound){$issues.Add('OVERLAP_ABOVE_INITIAL_BOUND')}
    if($c.sizing.first_refusal_at_rounding_boundary){$reviews.Add($m+'_CHECK_ROUNDING_BOUNDARY')}
    foreach($case in $timing[$c.id].closed_instead){
        if($case.exit_reason -notin 4,5){$issues.Add('REVIEW_UNEXPECTED_EXIT_DURING_MODIFICATION')}
        $reviews.Add($m+'_CLOSED_WITHOUT_MODIFICATION_CONFIRMATION')
    }
    foreach($msg in $issues){$fails.Add($m+'_'+$msg)}
    $report.months[$m]=[ordered]@{R9=$ref.summary;R10=$high.summary;R11=$c
        versus_R9=$zero;versus_R10=$ten;flags=$issues.ToArray()
        month_checks=if($issues.Count){'HOLD'}else{'NO_MONTHLY_VETO'}}
}
if(!$ControlsOnly -and !$JuneOnly -and $overDelta -ge 0){$fails.Add('NO_COMBINED_OVERRUN_REDUCTION_VS_R9')}
$report.flags=$fails.ToArray()
$report.separate_review=$reviews.ToArray()
$report.status=if($ControlsOnly){'CONTROLS_VERIFIED'}elseif($JuneOnly){'PARTIAL_JUNE_ONLY'}else{'RECONCILED'}
$report.decision=if($ControlsOnly -or $JuneOnly){'NO_DECISION'}elseif($fails.Count){'RETAIN_R4_HOLD_R11'}else{'RETAIN_R4_REVIEW_R11'}
$report|ConvertTo-Json -Depth 15
