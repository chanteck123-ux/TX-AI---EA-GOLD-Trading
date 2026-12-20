#requires -Version 7.5
# Offline conflict inventory for the fixed I18 and R1 archives. No orders, fills or P&L inferred.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Package,
    [Parameter(Mandatory)][string]$RunsRoot,
    [string]$StudyRoot=(Join-Path $PSScriptRoot '..')
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$stage='BINDINGS'
$line=0
function Assert-Parallel([bool]$Ok) {
    if(!$Ok){$script:line=$MyInvocation.ScriptLineNumber; throw 'Parallel evidence mismatch'}
}
function Get-ParallelHash([string]$File) {
    (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Resolve-I18File([string]$Relative) {
    $path=Join-Path $Package $Relative
    Assert-Parallel ($index.Contains($Relative) -and (Get-ParallelHash $path) -ceq $index[$Relative])
    $path
}
function Read-I18File([string]$Relative) {
    Get-Content -LiteralPath (Resolve-I18File $Relative) -Raw|ConvertFrom-Json -AsHashtable
}
function Get-ArchiveSecond([string]$Date) {
    # Encode a server wall-clock string on the same numerical scale as recorded MT5 datetimes.
    [DateTimeOffset]::ParseExact($Date,'yyyy.MM.dd HH:mm:ss',[cultureinfo]::InvariantCulture,
       [Globalization.DateTimeStyles]::AssumeUniversal).ToUnixTimeSeconds()
}
function Read-BoundRows([string]$Stream) {
    $rel="audit/$($receipt.run_id)_$Stream.csv"
    $path=Join-Path $directory $rel
    if(!$receipt.evidence_sha256.Contains($rel)){
        Assert-Parallel ($sid -ceq 'S8' -and !(Test-Path -LiteralPath $path))
        return
    }
    Assert-Parallel ((Get-ParallelHash $path) -ieq $receipt.evidence_sha256[$rel])
    foreach($row in Import-Csv -LiteralPath $path){
        Assert-Parallel ($row.run_id -ceq $receipt.run_id)
        $row
    }
}
function Convert-Invariant([string]$Value) {
    [decimal]::Parse($Value,[cultureinfo]::InvariantCulture)
}
function Get-AuditField([string]$Detail,[string]$Key) {
    # The I18 signals field may repeat an attribute in appended qualifiers.
    $values=@([regex]::Matches($Detail,"(?:^|;)$Key=([^;]*)")|ForEach-Object {$_.Groups[1].Value}|Sort-Object -Unique)
    Assert-Parallel ($values.Count -eq 1 -and $values[0].Length -gt 0)
    $values[0]
}
function New-Marker([int]$Dir,[long]$Msc) {
    $second=[long][math]::Floor($Msc/1000)
    Assert-Parallel ($Dir -in -1,1 -and $second -ge $start -and $second -lt $end)
    [pscustomobject]@{sid=$sid;dir=$Dir;msc=$Msc;sec=$second;planned=0D;outcome='NO_RESERVATION'}
}
function New-ArchivedPosition([int]$Dir,[long]$Open,[long]$Close,[decimal]$Lots,[decimal]$Price,[decimal]$Stop) {
    Assert-Parallel ($Dir -in -1,1 -and $Open -ge $start -and $Open -le $Close -and $Close -lt $end -and
                     $Lots -ge 0.01D -and ($Lots%0.01D) -eq 0 -and ($Price-$Stop)*$Dir -gt 0)
    [pscustomobject]@{sid=$sid;dir=$Dir;sec=$Open;exit=$Close;lots=$Lots;gross=($Price-$Stop)*$Dir*100D*$Lots}
}
function Add-EngineRows($Book) {
    Assert-Parallel ($receipt.status -ceq 'COMPLETE' -and $receipt.data_quality_verified -and
        (Get-ParallelHash "$directory/data_quality.json") -ieq $receipt.evidence_sha256['data_quality.json'])
    $quality=Get-Content "$directory/data_quality.json" -Raw|ConvertFrom-Json
    Assert-Parallel ($quality.report_ticks -eq $ticks)
    $contract=@(Read-BoundRows 'contract_snapshot')
    Assert-Parallel ($contract.Count -eq 1 -and (Get-AuditField $contract[0].detail 'enabled_strategies') -ceq $sid -and
        (Get-AuditField $contract[0].detail 'symbol') -ceq 'GOLD' -and (Convert-Invariant (Get-AuditField $contract[0].detail 'contract_size')) -eq 100D -and
        (Convert-Invariant (Get-AuditField $contract[0].detail 'tick_size')) -eq 0.01D)
    $arms=@{}
    foreach($a in Read-BoundRows 'signals'){
        if($a.event -cne 'ARMED'){continue}
        $key=$a.key.Split('|')
        $dir=[int](Get-AuditField $a.detail 'direction')
        $trigger=[long](Get-AuditField $a.detail 'trigger')
        Assert-Parallel ($a.strategy_id -ceq $sid -and $key[0] -ceq $sid -and $key[1] -ceq 'GOLD' -and
            [int]$key[2] -eq $dir -and [long]$key[-1] -eq $trigger -and [long]$a.time_msc -ge $trigger*1000)
        $marker=New-Marker $dir $a.time_msc
        $arms.Add($a.key,$marker)
        $Book.mark.Add($marker)
    }
    if($sid -ceq 'S8'){
        foreach($row in Read-BoundRows 'decision_log'){
            Assert-Parallel ($arms.Contains($row.key) -and $row.event -cin 'MIN_LOT_OVER_RISK','SPREAD_TOO_HIGH_ABSOLUTE','SPREAD_TOO_HIGH_RELATIVE')
            $arms[$row.key].outcome=$row.event
        }
    }
    $orders=@{}
    foreach($o in Read-BoundRows 'orders_audit'){
        Assert-Parallel ($o.strategy_id -ceq $sid -and $arms.Contains($o.key))
        if(!$orders.Contains($o.key)){$orders.Add($o.key,@{})}
        $orders[$o.key].Add($o.event,$o)
    }
    $entryDeals=@{}
    foreach($d in Read-BoundRows 'deals'){
        if((Get-AuditField $d.detail 'entry') -ceq '0'){
            $entryDeals.Add((Get-AuditField $d.detail 'position_id'),(Get-AuditField $d.detail 'deal_ticket'))
        }
    }
    foreach($c in Read-BoundRows 'complete_trades'){
        $key=Get-AuditField $c.detail 'setup'
        $id=Get-AuditField $c.detail 'position_id'
        $ord=$orders[$key]
        $arm=$arms[$key]
        Assert-Parallel ($ord.Count -eq 3 -and $ord.Contains('REQUEST_RECONCILED') -and $c.strategy_id -ceq $sid -and
            $c.event -ceq 'CLOSED' -and (Get-AuditField $ord.ORDER_SENT.detail 'retcode') -ceq '10009' -and
            (Get-AuditField $ord.ORDER_SENT.detail 'deal_ticket') -ceq $entryDeals[$id])
        $reserved=New-Marker $arm.dir $ord.RESERVED.time_msc
        $open=[long](Get-AuditField $c.detail 'entry_time')
        $close=[long](Get-AuditField $c.detail 'exit_time')
        $price=(Convert-Invariant (Get-AuditField $ord.ORDER_SENT.detail 'price'))
        $stop=(Convert-Invariant (Get-AuditField $ord.RESERVED.detail 'sl'))
        $lots=(Convert-Invariant (Get-AuditField $c.detail 'volume'))
        $pos=New-ArchivedPosition $arm.dir $open $close $lots $price $stop
        Assert-Parallel ($reserved.msc -ge $arm.msc -and $reserved.sec -le $pos.sec -and
            $lots -eq (Convert-Invariant (Get-AuditField $ord.RESERVED.detail 'volume')) -and
            $lots -eq (Convert-Invariant (Get-AuditField $ord.ORDER_SENT.detail 'volume')) -and
            ($pos.gross+17D*$lots) -eq (Convert-Invariant (Get-AuditField $c.detail 'initial_r')))
        $reserved.planned=Convert-Invariant (Get-AuditField $ord.RESERVED.detail 'risk')
        $plannedPrice=Convert-Invariant (Get-AuditField $ord.RESERVED.detail 'planned_price')
        Assert-Parallel ($reserved.planned -eq (($plannedPrice-$stop)*$arm.dir*100D+19D)*$lots)
        $arm.outcome='RESERVED_THEN_CLOSED'
        $Book.reserve.Add($reserved)
        $Book.pos.Add($pos)
        $orders.Remove($key)
        $entryDeals.Remove($id)
    }
    Assert-Parallel ($orders.Count -eq 0 -and $entryDeals.Count -eq 0)
}
function Add-ScalpRows($Book) {
    $sub='candidates/Scalping_TB500_Scalping_SPREAD20_I18/runs/'+$month
    $run=Read-I18File "$sub/RUN.json"
    $label=if($month -eq 'JUNE'){'JUNE'}else{'AUGUST'}
    $job=(Read-I18File "evidence_retained/verifications/Scalping/VERIFICATION_S20_$($label)_DELAY250.json").jobs[0]
    Assert-Parallel ($job.run_id -ceq $run.run_id -and $job.native.ticks -eq $ticks)
    $risk=@{};$positions=@{};$accepted=@{};$confirmed=@{};$clamp=@{}
    foreach($mod in $job.protection_confirmations){$confirmed.Add([string]$mod.position_id,$mod)}
    foreach($fix in $job.prevented_loosenings){$clamp.Add([string]$fix.position_id,$fix)}
    foreach($r in $job.initial_risk_evidence){$risk.Add([string]$r.position_id,$r)}
    foreach($p in $job.positions){$positions.Add([string]$p.position_id,$p)}
    # One pinned journal only. Other copies capture the same tester pass.
    $journal=Resolve-I18File "$sub/journal_2.log"
    Assert-Parallel ((Get-ParallelHash $journal) -ieq $job.run_evidence_sha256['journal_2.log'])
    $events=@{INITIAL_RISK=@{};PROTECTION_ALREADY_EFFECTIVE=@{};PROTECTION_CONFIRMED=@{};SL_LOOSEN_PREVENTED=@{}}
    foreach($match in [regex]::Matches((Get-Content $journal -Raw),'SCALP_R2_(PROTECTION_[A-Z_]+|INITIAL_RISK|SL_LOOSEN_PREVENTED)\|([^\r\n]+)')){
        $fields=@{}
        foreach($part in $match.Groups[2].Value.Split('|')){
            $kv=$part.Split('=',2)
            $fields.Add($kv[0],$kv[1].Trim())
        }
        $events[$match.Groups[1].Value].Add($fields.PositionID,$fields)
    }
    Assert-Parallel ($events.INITIAL_RISK.Count -eq $risk.Count -and $events.PROTECTION_CONFIRMED.Count -eq $confirmed.Count -and
        $events.PROTECTION_ALREADY_EFFECTIVE.Count+$confirmed.Count -eq $positions.Count -and $events.SL_LOOSEN_PREVENTED.Count -eq $clamp.Count)
    foreach($stream in 'SIGNAL_AUDIT','TRADE_REVIEW'){
        $name="$($run.run_id)_$stream.csv"
        $file=Resolve-I18File "$sub/$name"
        Assert-Parallel ((Get-ParallelHash $file) -ieq $job.run_evidence_sha256[$name])
        foreach($row in Import-Csv -LiteralPath $file){
            Assert-Parallel ($row.Run -ceq $run.run_id -and $row.Magic -ceq '26082152' -and $row.SOP -ceq 'Scalping M5' -and
                $row.Direction -cin 'BUY','SELL')
            $dir=if($row.Direction -ceq 'BUY'){1}else{-1}
            if($stream -ceq 'SIGNAL_AUDIT'){
                if($row.Accepted -cne 'YES'){continue}
                Assert-Parallel ($row.GatePassed -ceq 'YES' -and $row.RawCore -ceq 'YES')
                $accepted.Add($row.Time,$row)
                # Second resolution only. Never include this marker in millisecond comparisons.
                $Book.mark.Add((New-Marker $dir ((Get-ArchiveSecond $row.Time)*1000)))
            }else{
                $p=$positions[$row.PositionID]; $r=$risk[$row.PositionID]; $a=$accepted[$row.EntryTime]
                Assert-Parallel ($p.entry -ceq $row.EntryTime -and $p.exit -ceq $row.ExitTime -and $p.dir -ceq $row.Direction -and
                    $a.Direction -ceq $row.Direction -and $a.ZoneID -ceq $row.ZoneID -and (Convert-Invariant $p.volume) -eq (Convert-Invariant $row.Volume) -and
                    $r.source -ceq 'ENTRY_DEAL_SL' -and (Convert-Invariant $p.price) -eq (Convert-Invariant $r.entry) -and
                    (Convert-Invariant $r.perLot) -eq ((Convert-Invariant $r.entry)-(Convert-Invariant $r.sl))*$dir*100D)
                $difference=((Convert-Invariant $row.InitialSL)-(Convert-Invariant $r.sl))*$dir
                Assert-Parallel ($difference -ge 0 -and (Convert-Invariant $row.InitialSL) -eq (Convert-Invariant $p.sl))
                # In I18 OnTradeTransaction, RecenterFixedStopsAfterFill precedes StartTradeAuditFromDeal.
                # The review's "InitialSL" can describe the adjusted position, not the entry deal.
                $review=Convert-Invariant $row.InitialSL
                $exec=Convert-Invariant $r.entry
                $lots=Convert-Invariant $p.volume
                $raw=$events.INITIAL_RISK[$row.PositionID]
                Assert-Parallel ($raw.Source -ceq 'ENTRY_DEAL_SL' -and (Convert-Invariant $raw.Entry) -eq $exec -and
                    (Convert-Invariant $raw.InitialSL) -eq (Convert-Invariant $r.sl) -and
                    (Convert-Invariant $raw.InitialRiskPerLot) -eq (Convert-Invariant $r.perLot) -and
                    (Convert-Invariant $row.ActualSLRiskMoney) -eq ($exec-$review)*$dir*$lots*100D)
                if($confirmed.Contains($row.PositionID)){
                    $mod=$confirmed[$row.PositionID]
                    $event=$events.PROTECTION_CONFIRMED[$row.PositionID]
                    Assert-Parallel ($event.Retcode -ceq '10009' -and (Convert-Invariant $event.OldSL) -eq (Convert-Invariant $r.sl) -and
                        (Convert-Invariant $event.ActualSL) -eq $review -and (Convert-Invariant $event.ActualTP) -eq (Convert-Invariant $row.InitialTP))
                    Assert-Parallel ($mod.direction -ceq $row.Direction -and $mod.retcode -eq 10009 -and $mod.sl_changed -eq [int]($difference -gt 0) -and
                        $mod.tp_changed -eq 1 -and !$mod.deferred_sl -and !$mod.deferred_tp -and
                        (Convert-Invariant $mod.old_sl) -eq (Convert-Invariant $r.sl) -and (Convert-Invariant $mod.sl) -eq $review)
                    if($difference -gt 0){
                        Assert-Parallel (($exec-$review)*$dir -eq 5D)
                        $Book.recenter.tighter_sl_and_tp_changed++
                        $Book.recenter.max_original_minus_review_usd=[Math]::Max($Book.recenter.max_original_minus_review_usd,$difference*$lots*100D)
                    }else{
                        $fix=$clamp[$row.PositionID]
                        Assert-Parallel ($fix.direction -ceq $row.Direction -and (Convert-Invariant $fix.old_sl) -eq $review -and
                            (Convert-Invariant $events.SL_LOOSEN_PREVENTED[$row.PositionID].RetainedSL) -eq $review -and
                            (Convert-Invariant $fix.retained_sl) -eq $review -and ($review-(Convert-Invariant $fix.desired_sl))*$dir -gt 0)
                        $clamp.Remove($row.PositionID)
                        $Book.recenter.loosening_prevented_tp_only++
                    }
                    $confirmed.Remove($row.PositionID)
                }else{
                    $event=$events.PROTECTION_ALREADY_EFFECTIVE[$row.PositionID]
                    Assert-Parallel ($difference -eq 0D -and $event.DeferredSL -ceq '0' -and $event.DeferredTP -ceq '0' -and
                        (Convert-Invariant $event.SL) -eq $review -and (Convert-Invariant $event.TP) -eq (Convert-Invariant $row.InitialTP))
                    $Book.recenter.already_effective++
                }
                $Book.pos.Add((New-ArchivedPosition $dir (Get-ArchiveSecond $p.entry) (Get-ArchiveSecond $p.exit) (Convert-Invariant $p.volume) (Convert-Invariant $r.entry) (Convert-Invariant $r.sl)))
                $accepted.Remove($row.EntryTime)
                $positions.Remove($row.PositionID)
                $risk.Remove($row.PositionID)
            }
        }
    }
    Assert-Parallel (!$positions.Count -and !$risk.Count -and !$accepted.Count -and !$confirmed.Count -and !$clamp.Count)
}
function New-ParallelBook {
    @{mark=[Collections.Generic.List[object]]::new(); reserve=[Collections.Generic.List[object]]::new(); pos=[Collections.Generic.List[object]]::new()
      recenter=[ordered]@{tighter_sl_and_tp_changed=0;loosening_prevented_tp_only=0;already_effective=0;max_original_minus_review_usd=0D}}
}
function Measure-Collision($Events,[string]$Clock,[string]$StageName=''){
    $groups=0; $mixed=0; $peak=0; $pairings=[ordered]@{}
    $over=0; $maxPlanned=0D; $maxByPair=[ordered]@{}; $progress=[ordered]@{none=0;some=0;all=0}
    foreach($g in ($Events|Group-Object -Property $Clock|Sort-Object {[long]$_.Name})){
        if($g.Count -lt 2){continue}
        $sids=@($g.Group.sid|Sort-Object -Unique)
        if($sids.Count -lt 2){continue}
        $groups++
        if(@($g.Group.dir|Sort-Object -Unique).Count -gt 1){$mixed++}
        $peak=[math]::Max($peak,$sids.Count)
        $key=$sids -join '+'
        if(!$pairings.Contains($key)){$pairings[$key]=0}
        $pairings[$key]++
        if($StageName -eq 'ARMED'){
            $passed=@($g.Group|Where-Object outcome -ceq 'RESERVED_THEN_CLOSED').Count
            if(!$passed){$progress.none++}elseif($passed -eq $g.Count){$progress.all++}else{$progress.some++}
        }elseif($StageName -eq 'RESERVED'){
            $planned=0D
            foreach($item in $g.Group){$planned+=$item.planned}
            if($planned -gt $benchmark){$over++}
            $maxPlanned=[Math]::Max($maxPlanned,[Math]::Round($planned,2))
            $maxByPair[$key]=[Math]::Max([decimal]$maxByPair[$key],[Math]::Round($planned,2))
        }
    }
    $result=[ordered]@{groups=$groups;mixed_direction=$mixed;peak_routes_in_group=$peak;by_route_set=$pairings}
    if($StageName -eq 'ARMED'){$result.later_reserved_in_own_replay=$progress}
    if($StageName -eq 'RESERVED'){
        $result.static_planned_sum_over_reference=$over
        $result.peak_static_planned_sum_usd=if($groups){$maxPlanned}else{$null}
        $result.peak_static_planned_sum_usd_by_route_set=$maxByPair
    }
    $result
}
function Measure-PairTimeline($Book){
    $positions=@($Book.pos|Sort-Object sec,sid,exit)
    $pairs=[ordered]@{}; $strict=0; $opposite=0; $edge=0; $same=0
    for($i=0;$i -lt $positions.Count;$i++){
        $a=$positions[$i]
        for($j=$i+1;$j -lt $positions.Count;$j++){
            $b=$positions[$j]
            if($b.sec -gt $a.exit){break}
            $positive=$b.sec -lt $a.exit -and $b.sec -lt $b.exit
            if($a.sid -ceq $b.sid){if($positive){$same++};continue}
            $key=(@($a.sid,$b.sid)|Sort-Object) -join '+'
            if(!$pairs.Contains($key)){$pairs[$key]=[ordered]@{overlap=0;opposite=0;edge_only=0}}
            if(!$positive){$pairs[$key].edge_only++;$edge++;continue}
            $pairs[$key].overlap++; $strict++
            if($a.dir -ne $b.dir){$opposite++; $pairs[$key].opposite++}
        }
    }
    $active=@()
    $peak=0;$routePeak=0;$lotPeak=0D;$gapPeak=0D;$above=0;$shared=0;$mixed=0;$s4double=0;$oneSec=0
    foreach($group in ($positions|Group-Object sec|Sort-Object {[long]$_.Name})){
        $time=[long]$group.Name
        $active=@(@($active+$group.Group)|Where-Object exit -gt $time)
        $oneSec+=@($group.Group|Where-Object exit -eq $time).Count
        if(!$active.Count){continue}
        $routes=@($active.sid|Sort-Object -Unique)
        foreach($s in $routes){Assert-Parallel (@($active|Where-Object sid -ceq $s).Count -le $slots[$s])}
        $peak=[Math]::Max($peak,$active.Count); $routePeak=[Math]::Max($routePeak,$routes.Count)
        if($routes.Count -lt 2){continue}
        $shared++
        if(@($active.dir|Sort-Object -Unique).Count -gt 1){$mixed++}
        if(@($active|Where-Object sid -ceq 'S4').Count -eq 2){$s4double++}
        $lots=0D; $gap=0D
        foreach($p in $active){$lots+=$p.lots; $gap+=$p.gross}
        $lotPeak=[Math]::Max($lotPeak,$lots); $gapPeak=[Math]::Max($gapPeak,$gap)
        if($gap -gt $benchmark){$above++}
    }
    [ordered]@{
        cross_route_pairs=$strict;opposite_pairs=$opposite;edge_only_cross_pairs=$edge;within_route_pairs=$same
        by_pair=$pairs;positions_opened_and_closed_same_second=$oneSec
        peak_positions=$peak;peak_routes=$routePeak;entry_seconds_shared=$shared
        shared_seconds_mixed_direction=$mixed;shared_seconds_with_both_S4_slots=$s4double
        shared_peak_gross_lots=[Math]::Round($lotPeak,2);shared_peak_original_stop_gap_usd=[Math]::Round($gapPeak,2)
        shared_seconds_over_static_reference=$above
    }
}
function Measure-Overlay($History,$Extra) {
    # Compare one S8 arm only with other routes, never against another HSS cell.
    $sameSecond=0;$sameMsc=0;$active=0;$mixed=0;$boundary=0;$reserves=0;$opened=0;$pairs=0;$against=0;$edge=0
    $activeRoutes=[Collections.Generic.HashSet[string]]::new()
    $hits=[ordered]@{}
    foreach($event in $Extra.mark){
        $same=@($History.mark|Where-Object sec -eq $event.sec)
        if($same.Count){$sameSecond++}
        $exact=@($same|Where-Object {$_.sid -cne 'S7' -and $_.msc -eq $event.msc})
        if($exact.Count){$sameMsc++}
        foreach($arm in $exact){
            $relation=if($arm.dir -eq $event.dir){'same'}else{'opposing'}
            $key=@($arm.sid,$relation,$arm.outcome,$event.outcome) -join '/'
            if(!$hits.Contains($key)){$hits[$key]=0}
            $hits[$key]++
        }
        $live=@($History.pos|Where-Object {$_.sec -lt $event.sec -and $_.exit -gt $event.sec})
        if($live.Count){
            $active++
            if(@($live|Where-Object dir -ne $event.dir).Count){$mixed++}
            foreach($s in $live.sid){[void]$activeRoutes.Add($s)}
        }
        if(@($History.pos|Where-Object {$_.sec -eq $event.sec -or $_.exit -eq $event.sec}).Count){$boundary++}
    }
    foreach($r in $Extra.reserve){
        if(@($History.reserve|Where-Object msc -eq $r.msc).Count){$reserves++}
    }
    foreach($q in $Extra.pos){
        if(@($History.pos|Where-Object sec -eq $q.sec).Count){$opened++}
        foreach($p in $History.pos){
            $lo=[math]::Max($p.sec,$q.sec);$hi=[math]::Min($p.exit,$q.exit)
            if($lo -eq $hi){$edge++}
            if($lo -ge $hi){continue}
            $pairs++
            if($q.dir -ne $p.dir){$against++}
        }
    }
    [ordered]@{
        s8_arms=$Extra.mark.Count;s8_closed=$Extra.pos.Count;arms_same_marker_sec=$sameSecond
        arms_same_armed_msc_s1_s6=$sameMsc;arms_inside_position=$active;inside_opposing_position=$mixed
        simultaneous_by_route_direction_i18_outcome_s8_outcome=$hits
        active_routes=@($activeRoutes|Sort-Object);arms_touching_entry_or_exit_sec=$boundary
        reserved_same_msc_s1_s6=$reserves;entry_same_sec=$opened;overlapping_pairs=$pairs;opposite_pairs=$against;edge_only_pairs=$edge
    }
}
try {
    $Package=(Resolve-Path -LiteralPath $Package).Path
    $RunsRoot=(Resolve-Path -LiteralPath $RunsRoot).Path
    $StudyRoot=(Resolve-Path -LiteralPath $StudyRoot).Path
    $study="$StudyRoot/study.json"
    $auditI="$StudyRoot/analysis/Audit-I18.ps1"
    $auditH="$StudyRoot/analysis/Audit-Executions.ps1"
    Assert-Parallel ((Get-ParallelHash $auditI) -ceq 'ffed0ba6406dabe5bbb544d520ca005517f91242e9a0c168dd4afcebc8d5a81d' -and
        (Get-ParallelHash $auditH) -ceq 'aacc4a638d6abe2f9c94716a92ef575ab711f303d938abb274ac8dd922d80a50')
    $i18=(& "$PSHOME/pwsh" -NoProfile -File $auditI -Package $Package -Study $study)|ConvertFrom-Json -AsHashtable
    Assert-Parallel ($LASTEXITCODE -eq 0 -and $i18.status -ceq 'MATCHED_STATIC_ROUTES_AND_ARCHIVED_ROWS')
    $hss=(& "$PSHOME/pwsh" -NoProfile -File $auditH -RunsRoot $RunsRoot)|ConvertFrom-Json -AsHashtable
    Assert-Parallel ($LASTEXITCODE -eq 0 -and $hss.status -ceq 'RECONCILED_R1_ONLY')
    $plan=Get-Content $study -Raw|ConvertFrom-Json -AsHashtable
    $benchmark=[decimal]$plan.mt5.deposit*$plan.mt5.portfolio_pct/100D
    $slots=@{};foreach($n in 1..8){$slots["S$n"]=$plan.slots[$n-1]}
    $index=@{}
    $manifest=Join-Path $Package 'SHA256SUMS_I18.txt'
    Assert-Parallel ((Get-ParallelHash $manifest) -ceq $i18.manifest_sha256)
    foreach($raw in [IO.File]::ReadLines($manifest)){
        Assert-Parallel ($raw -cmatch '^([a-f0-9]{64})  (.+)$')
        $index.Add($Matches[2],$Matches[1])
    }
    $months=[ordered]@{}
    foreach($month in 'JUNE','AUG'){
        $june=$month -ceq 'JUNE'
        $start=Get-ArchiveSecond $(if($june){'2026.06.01 00:00:00'}else{'2026.08.01 00:00:00'})
        $end=Get-ArchiveSecond $(if($june){'2026.07.01 00:00:00'}else{'2026.09.01 00:00:00'})
        $ticks=if($june){23679824}else{20513403}
        $history=New-ParallelBook
        $routes=[ordered]@{}
        foreach($n in 1..7){
            $sid="S$n";$stage="I18_$($month)_$sid"
            $pre=$history.pos.Count;$prior=$history.mark.Count
            if($n -lt 7){
                $directory=Join-Path $Package "baseline_runs/$sid/$month"
                $receipt=Read-I18File "baseline_runs/$sid/$month/native_result.json"
                Add-EngineRows $history
            }else{ Add-ScalpRows $history }
            $count=$history.pos.Count-$pre
            Assert-Parallel ($count -eq ($i18.routes[$n-1].runs|Where-Object month -ceq $month).positions)
            $routes[$sid]=[ordered]@{marker=$(if($n -eq 7){'ACCEPTED'}else{'ARMED'});observations=($history.mark.Count-$prior);completed=$count}
        }
        $stage="SWEEP_$month"
        $base=[ordered]@{
            report_ticks_per_replay=$ticks;routes=$routes;positions=$history.pos.Count
            s7_review_InitialSL_vs_ENTRY_DEAL_SL=$history.recenter
            same_server_second_markers=Measure-Collision $history.mark 'sec'
            same_quote_msc_armed_s1_s6=Measure-Collision @($history.mark|Where-Object sid -cne 'S7') 'msc' 'ARMED'
            same_quote_msc_reserved_s1_s6=Measure-Collision $history.reserve 'msc' 'RESERVED'
            same_entry_second=Measure-Collision $history.pos 'sec'
            occupancy=Measure-PairTimeline $history
        }
        $overlays=[ordered]@{}
        $sid='S8'
        foreach($tf in 5,15){
            foreach($n in 1..3){
                $cell="M$($tf)_N$n";$id="T8_R1_$($cell)_$month";$stage=$id
                $directory=Join-Path $RunsRoot $id
                $receipt=Get-Content "$directory/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
                $extra=New-ParallelBook
                Add-EngineRows $extra
                Assert-Parallel ($extra.mark.Count -eq $hss.cells[$id].triggers -and $extra.pos.Count -eq $hss.cells[$id].closed)
                $overlays[$cell]=Measure-Overlay $history $extra
            }
        }
        $months[$month]=[ordered]@{i18=$base;s8_separate_overlays=$overlays}
    }
    [ordered]@{
        scope='ARCHIVED_SEPARATE_RUNS_TEMPORAL_OVERLAY_ONLY'; status='RECONCILED_OFFLINE'
        i18_manifest_sha256=$i18.manifest_sha256;r1_batch_sha256=$hss.batch_digest;study_sha256=Get-ParallelHash $study
        timing='Server seconds. Marker = logged ARMED for S1-S6/S8, Accepted=YES for S7 only. Quote timestamps are not fill times.'
        pair_definition='Different-route pairs sharing an end-of-second snapshot [entry_sec,exit_sec). Boundary contact only is reported separately.'
        snapshot='At the end of each distinct entry second. Shared means at least two routes. No inference of intrasecond order.'
        gross_gap='Sum of absolute fill-to-original-stop differences times lots times 100. No netting, cost reserve, later stops or shared equity.'
        risk_crosscheck='I18 S1-S6 and R1 S8 use planned unstressed stop gap plus 19 USD per lot and fill-to-original-stop gap plus 17 USD per lot. S7 uses ENTRY_DEAL_SL before recentering.'
        reference_use='500 USD times 2% fixed stress screen. Planned sum at tied reservations only. Gross initial gap at shared entry-second snapshots only. Neither demonstrates a real breach.'
        static_reference_usd=$benchmark
        comparison='S8 M5 and M15 with N=1,2,3 separately over the matching I18 month. Replays are not independent. No aggregate performance.'
        missing=@('shared account equity and margin','live risk at each decision','order of events within one second','unresolved orders, partial fills, pending releases and restart handling','S7 pre-trade millisecond and durable setup identity')
        months=$months;new_backtests=0;combined_runtime_verified=$false;admission_decisions_inferred=$false
        score=$null;score_status='SCORE_TARGETS_UNSET'
    }|ConvertTo-Json -Depth 13
}catch{
    [ordered]@{status='REJECTED';stage=$stage;line=$(if($script:line){$script:line}else{$_.InvocationInfo.ScriptLineNumber});failure=$_.Exception.GetType().Name}|ConvertTo-Json -Compress
    exit 1
}
