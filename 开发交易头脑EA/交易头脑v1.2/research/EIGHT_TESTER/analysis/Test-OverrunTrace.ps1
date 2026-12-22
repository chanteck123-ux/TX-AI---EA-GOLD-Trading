#requires -Version 7.5
# Offline incident reconstruction. Receipts are restricted to the August 6410 runs.
param([Parameter(Mandatory)][string]$Lab)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
function Require-Fact([bool]$ok,[string]$what){if(!$ok){throw "Evidence mismatch $what"}}
function Get-D([string]$v){[decimal]::Parse($v,[cultureinfo]::InvariantCulture)}
function Read-Fields($row){
    $f=@{}
    foreach($pair in $row.detail.Split(';')){
        $kv=$pair.Split('=',2)
        if($kv.Count -eq 2){$f.Add($kv[0],$kv[1])}
    }
    $f
}
function Read-Stream([string]$kind){
    $rel="audit/$($v.ea_run_id)_$kind.csv"
    Require-Fact ((Get-FileHash "$dir/$rel").Hash -ieq $meta.evidence_sha256[$rel]) $kind
    foreach($r in (Import-Csv "$dir/$rel")){
        Require-Fact ($r.run_id -ceq $meta.run_id) 'row identity'
        $r
    }
}
function One-Event($rows,$name){
    $list=@($rows|Where-Object event -CEQ $name)
    Require-Fact ($list.Count -eq 1) $name
    $list[0]
}
function Time-Text([long]$ms){
    # Encode MT5 server calendar without workstation timezone conversion.
    [datetimeoffset]::FromUnixTimeMilliseconds($ms).ToString('yyyy.MM.dd HH:mm:ss.fff',[cultureinfo]::InvariantCulture)
}
$pin=[ordered]@{
    R9='03B09490AC49D17159EC0C74D6FE95ABBE5FFDB120AA67C211B834291DC9657C'
    R10='B4F875D6E114C3E110AC5AEB4684D99F1A6ED6104F31A9E076E0616CBAB49476'
    R11='13B3C08BC3CEB88A33AC9357B2FC1AA0F37C4E51EA4230F7997A3B29991FC3B5'
}
$key='S4|GOLD|1|S4_MOMENTUM_1787154900_1|1787155200'
$arms=[ordered]@{}
foreach($rev in $pin.Keys){
    $pct=@{R9=0;R10=10;R11=5}[$rev]
    $id="T8_$($rev)_S4_AUG"
    $dir="$Lab/eight_native/$rev/PRODUCTION/TB500_S4S8_V12/runs/$id"
    $v=Get-Content "$dir/verified.json" -Raw|ConvertFrom-Json
    Require-Fact ($v.queue_id -ceq $id -and $v.configs_restored -and $v.data_quality_verified -and
        $v.native_result_sha256 -ceq $pin[$rev] -and (Get-FileHash "$dir/native_result.json").Hash -ceq $pin[$rev]) 'receipt'
    $meta=Get-Content "$dir/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
    Require-Fact ($meta.status -ceq 'COMPLETE' -and $meta.model -eq 4 -and $meta.scenario.execution_delay_ms -eq 250 -and $meta.run_id -ceq $v.ea_run_id) 'run'
    $path=@($meta.evidence_sha256.Keys|Where-Object {$_ -cmatch '^report/[a-f0-9]+\.html$'})
    Require-Fact ($path.Count -eq 1 -and (Get-FileHash "$dir/$($path[0])").Hash -ieq $meta.evidence_sha256[$path[0]]) 'report'
    $html=Get-Content "$dir/$($path[0])" -Raw -Encoding Unicode
    foreach($item in 'InpRiskS4=2.0','InpSlippageReserveTicks=2','InpRoundTurnCostPerLot=10.0','InpHoldCostPerLot=5.0',"InpS4HeadroomPct=$pct"){
        Require-Fact ($html.Contains(">$item<")) 'inputs'
    }
    $contract=Read-Fields (@(Read-Stream contract_snapshot)[0])
    $tick=Get-D $contract.tick_size
    $mult=Get-D $contract.contract_size
    Require-Fact ($tick -eq 0.01D -and $mult -eq 100 -and $contract.symbol -ceq 'GOLD' -and $contract.currency -ceq 'USD') 'contract'
    $signal=One-Event (Read-Stream c7_combo|Where-Object key -CEQ $key) 'C7_SETUP'
    if($rev -eq 'R9'){$reference=$signal.detail}
    Require-Fact ($signal.detail -ceq $reference -and $signal.time_msc -ceq '1787155200070' -and (Read-Fields $signal).allow -ceq '1') 'shared trigger'
    $orders=@(Read-Stream orders_audit|Where-Object key -CEQ $key)
    $res=One-Event $orders 'RESERVED'
    $a=Read-Fields $res
    $b=Read-Fields (One-Event $orders 'ORDER_SENT')
    $c=Read-Fields (One-Event $orders 'REQUEST_RECONCILED')
    $book=One-Event (Read-Stream complete_trades|Where-Object {$_.detail.Contains("setup=$key;")}) 'CLOSED'
    $closed=Read-Fields $book
    $vol=Get-D $a.volume
    $sl=Get-D $a.sl
    $ask=Get-D $a.planned_price
    $fill=Get-D $b.price
    $usdPerTick=$tick*$vol*$mult
    $hard=Get-D $a.budget
    $usable=$hard*(100-$pct)/100D
    $risk=Get-D $a.risk
    $actual=Get-D $closed.initial_r
    $slip=($fill-$ask)/$tick
    $net=Get-D $closed.net
    Require-Fact ($vol -eq 0.01D -and $sl -eq 4424.55D -and $vol -eq (Get-D $contract.volume_min) -and
        $c.order_ticket -ceq $b.order_ticket -and $b.retcode -ceq '10009' -and $vol -eq (Get-D $c.filled) -and
        $vol -eq (Get-D $closed.volume) -and $book.key -ceq $closed.position_id -and $closed.setup -ceq $key) 'order'
    Require-Fact ($risk -eq ($ask-$sl)*$vol*$mult+4D*$usdPerTick+15D*$vol -and $actual -eq $risk+($slip-2D)*$usdPerTick -and $risk -le $usable) 'risk'
    $rej=@(Read-Stream decision_log|Where-Object key -CEQ $key)
    $opps=@(Read-Stream opportunity_audit|Where-Object key -CEQ $key)
    $minimum=Read-Fields (One-Event $opps 'MINIMUM_CAPITAL')
    Require-Fact ($rej[0].event -ceq 'MIN_LOT_OVER_RISK' -and (Get-D $minimum.minimum_lot_risk) -gt $hard) 'initial refusal'
    $reasons=foreach($r in $rej){
        $f=Read-Fields $r
        Require-Fact ($r.event -cin 'MIN_LOT_OVER_RISK','ENTRY_HEADROOM' -and
            [long]$r.time_msc -lt [long]$res.time_msc -and (Get-D $f.equity)*0.02D -eq $hard -and
            (Get-D $f.initial_risk) -eq 0 -and (Get-D $f.equity_risk) -eq 0) 'risk gate'
        [ordered]@{ms_after_signal=([long]$r.time_msc-[long]$signal.time_msc);reason=$r.event}
    }
    if($pct){
        $hold=Read-Fields (One-Event $opps 'ENTRY_HEADROOM')
        Require-Fact ((Get-D $hold.headroom_pct) -eq $pct -and (Get-D $hold.usable) -eq $usable -and (Get-D $hold.minimum_lot_risk) -gt $usable) 'holdback'
    }
    $times=@(Read-Stream deal_times|Where-Object {$_.detail.Contains(";position_id=$($book.key);")})
    $deals=@(Read-Stream deals|Where-Object {$_.detail.Contains(";position_id=$($book.key);")})
    Require-Fact ($times.Count -eq 2 -and $deals.Count -eq 2) 'single matched pair'
    $legs=@{};$stamps=@{}
    foreach($t in $times){
        $f=Read-Fields $t
        $deal=Read-Fields (One-Event ($deals|Where-Object key -CEQ $t.key) 'DEAL')
        Require-Fact ($f.entry -ceq $deal.entry -and $f.position_match -ceq '1' -and $f.deal_ticket -ceq $deal.deal_ticket -and
            (Get-D $deal.volume) -eq $vol -and $f.deal_time_msc_server_text -ceq (Time-Text $f.deal_time_msc)) 'fill identity'
        $stamps.Add($f.entry,$f)
        $legs.Add($f.entry,$deal)
    }
    $start=[long]$stamps['0'].deal_time_msc
    $end=[long]$stamps['1'].deal_time_msc
    Require-Fact ($stamps['0'].deal_ticket -ceq $b.deal_ticket -and $stamps['0'].deal_order -ceq $b.order_ticket -and
        $start-[long]$res.time_msc -eq 250 -and $end -gt $start -and
        (Get-D $legs['0'].net)+(Get-D $legs['1'].net) -eq $net) 'deal clock and net'
    $gross=Get-D $closed.profit
    $out=$fill+$gross/($vol*$mult)
    foreach($n in '0','1'){
        $leg=$legs[$n];$clock=$stamps[$n]
        $side=if($n -eq '0'){'buy','in',$fill}else{'sell','out',$out}
        $line=@($html.Split([char]10)|Where-Object {$_.Contains('>'+$clock.deal_time_msc_server_text.Substring(0,19)+'<') -and $_.Contains('>'+$side[1]+'<')})
        Require-Fact ($line.Count -eq 1) 'native row'
        $cells=@([regex]::Matches($line[0],'<td[^>]*>([^<]*)</td>')|ForEach-Object {$_.Groups[1].Value})
        Require-Fact ($cells[1] -ceq $leg.deal_ticket -and $cells[2] -ceq 'GOLD' -and $cells[3] -ceq $side[0] -and
            (Get-D $cells[5]) -eq $vol -and (Get-D $cells[6]) -eq $side[2] -and $cells[7] -ceq $clock.deal_order -and
            (Get-D $cells[8]) -eq (Get-D $leg.commission) -and (Get-D $cells[10]) -eq (Get-D $leg.profit)) 'native price'
    }
    $alerts=@(Read-Stream execution_errors|Where-Object event -CEQ 'ENTRY_RISK_OVERRUN')
    $action=$null
    if($rev -ceq 'R11'){
        $notice=One-Event $alerts 'ENTRY_RISK_OVERRUN'
        $err=Read-Fields $notice
        $management=@(Read-Stream position_events|Where-Object key -CEQ $book.key)
        $request=One-Event $management 'ENTRY_RISK_OVERRUN_REQUESTED'
        $req=Read-Fields $request
        $conf=Read-Fields (One-Event $management 'MANAGEMENT_CONFIRMED')
        Require-Fact ($actual -gt $hard -and $book.key -ceq '64' -and $notice.key -ceq $book.key -and
            $actual -eq (Get-D $err.actual_risk) -and $hard -eq (Get-D $err.budget) -and $request.time_msc -ceq $notice.time_msc -and
            $req.kind -ceq '2' -and $conf.kind -ceq '2' -and $req.send_return -ceq '1' -and $req.retcode -ceq '10009' -and
            (Get-D $req.old_sl) -eq $sl -and [long]$req.t_before_msc -ge $start -and $end-[long]$req.t_before_msc -eq 250 -and $closed.exit_reason -ceq '3') 'overrun closure'
        $action=[ordered]@{risk_above_hard_usd=($actual-$hard);before_close_quote=Time-Text $req.t_before_msc
            before_close_quote_minus_fill_ms=([long]$req.t_before_msc-$start);exit_minus_before_close_quote_ms=250;confirmed=$true}
    }else{Require-Fact (!$alerts.Count -and $actual -le $hard -and $closed.exit_reason -ceq '4') 'comparison exit'}
    $arms[$rev]=[ordered]@{receipt=$pin[$rev];holdback_pct=$pct;denial_transitions=@($reasons)
        hard_usd=$hard;usable_usd=$usable;reservation_quote=Time-Text $res.time_msc;planned_price=$ask;reserved_usd=$risk
        filled=Time-Text $start;deal_price=$fill;adverse_ticks=$slip;initial_risk_usd=$actual;overrun_close=$action
        exit=Time-Text $end;exit_reason=[int]$closed.exit_reason;exit_price=$out;gross_usd=$gross;commission_usd=(Get-D $closed.commission);net_usd=$net}
}
[ordered]@{status='MATCHED_AUGUST_INCIDENT';scope='USED_DEVELOPMENT_SINGLE_SETUP_ONLY';strategy='S4';side='BUY'
    signal_server=Time-Text $signal.time_msc;tick_size=$tick;lots=$vol;sl=$sl;usd_per_tick=$usdPerTick
    entry_reserve_ticks=2;stop_reserve_ticks=2;other_reserve_usd_per_lot=15;cost_calibrated=$false
    nominal_delay_ms=250;arms=$arms}|ConvertTo-Json -Depth 9
