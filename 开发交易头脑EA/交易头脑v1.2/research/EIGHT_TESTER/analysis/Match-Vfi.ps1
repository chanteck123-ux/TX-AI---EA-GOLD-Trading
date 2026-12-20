#requires -Version 7.5
# Offline only. Explicitly pinned to four single-entry/single-exit S4 replays.
[CmdletBinding()]
param([string]$RunsRoot=(Join-Path $PSScriptRoot '../native/VFI_PAIR_01/PRODUCTION/TB500_S4_RE28/runs'),
      [switch]$EntryRisk,[switch]$FunctionsOnly)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$code='READ_ERROR'
$refs=[ordered]@{
 VF1_ON_JUNE='16b3ad53e6f6209fe9bb9d5357afb345589b048337f83b2958eeb5c424d8e21e'
 VF1_OFF_JUNE='cd78fe99b27525416df70cfc87970c22f43ee44a1dcd078d4dc6a57aa635d130'
 VF1_ON_AUG='1ae6b70f55c6fde516715bdac8b1c296cdc539bf06e527efbfdad515313345b2'
 VF1_OFF_AUG='302696dc71eb46a3cbae63d560dfc07e46bfd64f0490f233236d464ed5d96ce4'
}
function Confirm-Match($test,[string]$why){if(!$test){$script:code=$why;throw 'Mismatch'}}
function Read-Fields($record){
 $d=@{}
 foreach($item in $record.detail.Split(';')){
  $p=$item.Split('=',2)
  if($p.Count -eq 2){Confirm-Match (!$d.Contains($p[0])) 'DUPLICATE_FIELD';$d[$p[0]]=$p[1]}
 }
 return $d
}
function To-Decimal([string]$val){ [decimal]::Parse($val,[cultureinfo]::InvariantCulture) }
function Add-Event($bag,$key){if(!$bag.Contains($key)){$bag[$key]=0};$bag[$key]++}
function Read-Evidence($id,$StudyRun=$null){
 $dir=if($StudyRun){$StudyRun.dir}else{Join-Path $RunsRoot $id}
 $digest=if($StudyRun){$StudyRun.digest}else{$refs[$id]}
 $binary=if($StudyRun){$StudyRun.binary}else{'d97baf6c44948da10d5ba57ca0d9cb9f9d46dba83ab1c5230b378c5e4df5c148'}
 $file=Join-Path $dir 'native_result.json'
 Confirm-Match ((Get-FileHash -LiteralPath $file).Hash -ieq $digest) 'NATIVE_DIGEST'
 $r=Get-Content -LiteralPath $file -Raw|ConvertFrom-Json -AsHashtable
 Confirm-Match ($r.status -ceq 'COMPLETE' -and $r.configs_restored -and $r.data_quality_verified -and
  $r.model -eq 4 -and $r.scenario.execution_delay_ms -eq 250 -and $r.scenario.deposit -eq 500 -and
  $r.ex5_sha256 -ieq $binary) 'BATCH_DRIFT'
 $tab=@{}
 foreach($n in 'c7_combo','signals','complete_trades','decision_log','orders_audit','deals','deal_times','tester_statistics','execution_errors'){
  $name="audit/$($r.run_id)_$n.csv"
  $path=Join-Path $dir $name
  Confirm-Match ((Get-FileHash -LiteralPath $path).Hash -ieq $r.evidence_sha256[$name]) 'AUDIT_DIGEST'
  $tab[$n]=@(Import-Csv -LiteralPath $path)
  Confirm-Match (@($tab[$n]|Where-Object run_id -CNE $r.run_id).Count -eq 0) 'AUDIT_ID'
 }
 $on=$null -ne $StudyRun -or $id -like 'VF1_ON_*'
 $all=[ordered]@{}
 foreach($x in $tab.c7_combo|Where-Object event -CEQ C7_SETUP){
  $d=Read-Fields $x
  $k=$x.key
  $src=[long]$d.trigger-300
  $direction=$d.direction
  Confirm-Match (!$all.Contains($k) -and $x.strategy_id -ceq 'S4' -and $direction -cin '-1','1' -and
   $k -ceq "S4|GOLD|$direction|S4_MOMENTUM_$($src)_$direction|$($d.trigger)" -and $d.ready -ceq '1' -and
   $d.pass -ceq $d.allow -and $d.allow -cin '0','1' -and [long]$x.time_msc -ge [long]$d.trigger*1000 -and
   [long]$x.time_msc -lt [long]$d.expires*1000 -and $d.snapshot_policy -ceq 'FIRST_EMIT_IMMUTABLE') 'OPPORTUNITY_KEY'
  if($on){
   Confirm-Match ($d.mode -ceq '2' -and $d.policy -ceq 'VFI_SIGNAL_DELTA' -and [long]$d.source_bar -eq $src -and
    $d.available_at -ceq $d.trigger -and $d.volume_mode -ceq 'TICK' -and
    (($d.allow -ceq '1') -eq ((To-Decimal $direction)*((To-Decimal $d.vfi)-(To-Decimal $d.signal)) -gt 0))) 'VFI_GATE'
  }else{
   Confirm-Match ($d.mode -ceq '0' -and $d.policy -ceq 'ORIGINAL' -and $d.allow -ceq '1' -and $d.why -ceq 'GATE_OFF') 'OFF_GATE'
  }
  $all[$k]=@{clock=$x.time_msc;expiry=$d.expires;permit=($d.allow -ceq '1');armed=$null;reserved=$null;sent=$null;last='VFI_BLOCK';prior=$null;trade=$null}
 }
 foreach($x in $tab.signals|Where-Object event -CEQ ARMED){
  $s=$all[$x.key]
  Confirm-Match ($s -and $s.permit -and !$s.armed -and $x.time_msc -ceq $s.clock -and $x.strategy_id -ceq 'S4') 'ARMED_LINK'
  $s.armed=$x.detail;$s.last='MISSING_DECISION'
 }
 foreach($x in $tab.decision_log){
  $s=$all[$x.key]
  Confirm-Match ($s -and $s.armed -and $x.strategy_id -ceq 'S4') 'DECISION_LINK'
  $s.last=$x.event
 }
 foreach($x in $tab.orders_audit){
  $s=$all[$x.key]
  Confirm-Match ($s -and $s.armed -and $x.strategy_id -ceq 'S4') 'ORDER_LINK'
  if($x.event -ceq 'RESERVED'){
   Confirm-Match (!$s.reserved) 'DUPLICATE_ORDER'
   $s.reserved=$x.time_msc
   if($EntryRisk){$s.plan=Read-Fields $x}
   if($s.last -ne 'MISSING_DECISION'){$s.prior=$s.last}
  }
  if($x.event -ceq 'ORDER_SENT'){
   $f=Read-Fields $x
   Confirm-Match (!$s.sent -and $s.reserved -and $f.retcode -ceq '10009') 'SEND_LINK'
   $s.sent=$f
  }
 }
 $times=@{};$deals=@{};$over=@{}
 foreach($x in $tab.execution_errors|Where-Object event -CEQ ENTRY_RISK_OVERRUN){
  Confirm-Match (!$over.Contains($x.key)) 'REPEATED_OVERRUN'
  $over[$x.key]=Read-Fields $x
 }
 foreach($x in $tab.deal_times){
  $d=Read-Fields $x
  Confirm-Match (!$times.Contains($d.deal_ticket) -and $d.position_match -ceq '1' -and $d.deal_time_msc_status -ceq 'OK') 'CLOCK_LINK'
  $times[$d.deal_ticket]=$d
 }
 foreach($x in $tab.deals){
  $d=Read-Fields $x;$clock=$times[$d.deal_ticket]
  Confirm-Match ($clock -and $clock.position_id -ceq $d.position_id -and $clock.entry -ceq $d.entry -and $d.entry -cin '0','1') 'DEAL_LINK'
  $d.msc=[long]$clock.deal_time_msc
  $z=$d.position_id+'_'+$d.entry
  Confirm-Match (!$deals.Contains($z)) 'SPLIT_FILL'
  $deals[$z]=$d
 }
 $total=0D;$cost=0D;$lots=0D
 foreach($x in $tab.complete_trades){
  $d=Read-Fields $x;$s=$all[$d.setup];$pos=$d.position_id
  $a=$deals[$pos+'_0'];$b=$deals[$pos+'_1']
  Confirm-Match ($x.event -ceq 'CLOSED' -and $x.strategy_id -ceq 'S4' -and $d.currency -ceq 'USD' -and $s -and !$s.trade -and
   $s.sent -and $a -and $b -and $a.deal_ticket -ceq $s.sent.deal_ticket -and $a.msc-[long]$s.reserved -eq 250 -and
   $a.msc -le $b.msc -and $a.volume -ceq $b.volume -and $d.volume -ceq $a.volume) 'CLOSE_LINK'
  foreach($field in 'commission','fee','swap','net','profit'){
   Confirm-Match (((To-Decimal $a[$field])+(To-Decimal $b[$field])) -eq (To-Decimal $d[$field])) 'DEAL_AMOUNT'
  }
  $fee=-((To-Decimal $d.commission)+(To-Decimal $d.fee)+(To-Decimal $d.swap))
  Confirm-Match ((To-Decimal $d.profit)-$fee -eq (To-Decimal $d.net)) 'NET'
  $s.trade=@{net=(To-Decimal $d.net);cost=$fee;lots=(To-Decimal $d.volume);entry=$a.msc;exit=$b.msc;price=$s.sent.price;over=[int]$over.Contains($pos)}
  if($EntryRisk){
   $s.trade.initial=To-Decimal $d.initial_r
   $s.trade.breach=$over[$pos]
  }
  $total+=$s.trade.net;$cost+=$fee;$lots+=$s.trade.lots
  $over.Remove($pos)
  $deals.Remove($pos+'_0');$deals.Remove($pos+'_1')
 }
 $stat=Read-Fields $tab.tester_statistics[0]
 Confirm-Match (!$over.Count -and !$deals.Count -and $times.Count -eq $tab.deals.Count -and (To-Decimal $stat.net_profit) -eq $total -and
  [int](To-Decimal $stat.trades) -eq $tab.complete_trades.Count) 'TOTALS'
 $blocked=[ordered]@{}
 foreach($s in $all.Values){
  Confirm-Match (($s.permit -eq [bool]$s.armed) -and ([bool]$s.reserved -eq [bool]$s.trade)) 'FUNNEL'
  if(!$s.trade){Confirm-Match ($s.last -ne 'MISSING_DECISION') 'NO_DECISION';Add-Event $blocked $s.last}
 }
 return @{rows=$all;result=[ordered]@{trades=$tab.complete_trades.Count;net=$total;explicit_cost=$cost;matched_lots=$lots;last_unfilled=$blocked}}
}
function Compare-Period($m){
 $on=Read-Evidence "VF1_ON_$m";$off=Read-Evidence "VF1_OFF_$m"
 Confirm-Match ($on.rows.Count -eq $off.rows.Count) 'ROW_COUNT'
 $groups=[ordered]@{};$delta=0D;$different=[ordered]@{entry_msc=0;entry_price=0;volume=0;exit_msc=0;net=0;later_on=[ordered]@{};later_off=[ordered]@{}}
 foreach($k in $on.rows.Keys){
  $u=$on.rows[$k];$v=$off.rows[$k]
  Confirm-Match ($v -and $u.clock -ceq $v.clock -and $u.expiry -ceq $v.expiry -and (!$u.armed -or $u.armed -ceq $v.armed)) 'NONCOMPARABLE_SETUP'
  $p=$u.trade;$q=$v.trade
  $label=if($p -and $q){'BOTH'}elseif($p){'ON_ONLY'}elseif($q){if(!$u.permit){'OFF_ONLY_VFI_BLOCK'}else{'OFF_ONLY_AFTER_PASS'}}elseif(!$u.permit){'NEITHER_VFI_BLOCK'}else{'NEITHER_AFTER_PASS'}
  if(!$groups.Contains($label)){
   $groups[$label]=[ordered]@{n=0;off_minus_on=0D}
   foreach($leg in 'ON','OFF'){$groups[$label][$leg]=[ordered]@{filled=0;net=0D;cost=0D;lots=0D;overruns=0;last_unfilled=[ordered]@{}}}
  }
  $g=$groups[$label];$g.n++
  foreach($leg in 'ON','OFF'){
   $r=if($leg -eq 'ON'){$u}else{$v}
   $t=$r.trade;$bag=$g[$leg]
   if(!$t){Add-Event $bag.last_unfilled $r.last;continue}
   $bag.filled++;$bag.net+=$t.net;$bag.cost+=$t.cost;$bag.lots+=$t.lots;$bag.overruns+=$t.over
   $sign=if($leg -eq 'ON'){-1}else{1}
   $g.off_minus_on+=$sign*$t.net;$delta+=$sign*$t.net
  }
  if($p -and $q){
   if($p.entry -ne $q.entry){
    $different.entry_msc++
    $lagging=if($p.entry -gt $q.entry){$u}else{$v}
    $reason=if($lagging.prior){$lagging.prior}else{'NO_LOGGED_REASON'}
    if($p.entry -gt $q.entry){Add-Event $different.later_on $reason}else{Add-Event $different.later_off $reason}
   }
   if($p.price -cne $q.price){$different.entry_price++}
   if($p.lots -ne $q.lots){$different.volume++}
   if($p.exit -ne $q.exit){$different.exit_msc++}
   if($p.net -ne $q.net){$different.net++}
  }
 }
 Confirm-Match ($delta -eq ($off.result.net-$on.result.net)) 'ATTRIBUTION_TOTAL'
 return [ordered]@{matched_setups=$on.rows.Count;on=$on.result;off=$off.result;delta_net_usd=$delta;both_differences=$different;groups=$groups}
}
if($FunctionsOnly){return}
try{
 if($EntryRisk){
  . "$PSScriptRoot/Measure-Entry.ps1"
  $byRun=[ordered]@{}
  foreach($id in $refs.Keys){
   $linked=Read-Evidence $id
   $byRun[$id]=Measure-Entry $linked.rows
  }
  [ordered]@{status='RECONCILED_S4';scope='VF1_DEVELOPMENT_ONLY';native_sha256=$refs
    tick_size=0.01D;contract=100;entry_reserve_ticks=2;stop_reserve_ticks=2;other_reserve_usd_per_lot=15
    percentile='nearest_rank_signed_ticks';runs=$byRun;promotion=$false}|ConvertTo-Json -Depth 10
  return
 }
 $result=[ordered]@{status='RECONCILED';family='S4_GOLD_M5_VFI';scope='VF1_DEVELOPMENT_ONLY';native_sha256=$refs
 interpretation='Realized contributions to OFF minus ON. Unfilled means no booked contribution and unknown counterfactual. Last unfilled reason is last logged transition.'
 score=$null;score_status='SCORE_TARGETS_UNSET';automatic_promotion=$false;months=[ordered]@{}}
 foreach($m in 'JUNE','AUG'){$result.months[$m]=Compare-Period $m}
 $result|ConvertTo-Json -Depth 12
}catch{
 [ordered]@{status='REJECTED';code=$code;line=$_.InvocationInfo.ScriptLineNumber}|ConvertTo-Json -Compress
 exit 1
}
