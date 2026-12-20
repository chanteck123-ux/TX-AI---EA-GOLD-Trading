#requires -Version 7.5
# Frozen GOLD S4 development replays, one matched entry/exit per position.
# The lock clock is time_msc. Native fill clocks are deal_time_msc, not callback timestamps.
function Get-ProtectionReview([string]$Dir){
    Set-StrictMode -Version Latest
    $ErrorActionPreference='Stop'
    function Check-ProtectionFact([bool]$ok,[string]$tag){if(!$ok){throw "Protection reconciliation failed: $tag"}}
    function Read-ProtectionDetail($row){
        $fields=@{}
        foreach($item in $row.detail.Split(';')){
            $pair=$item.Split('=',2)
            if($pair.Length -eq 2){$fields.Add($pair[0],$pair[1])}
        }
        return $fields
    }
    function Read-ProtectionAmount([string]$value){[decimal]::Parse($value,[cultureinfo]::InvariantCulture)}
    $meta=Get-Content -LiteralPath "$Dir/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
    $rid=$meta.run_id
    Check-ProtectionFact ($rid -cmatch '^[a-zA-Z0-9_-]{1,80}$' -and $meta.status -ceq 'COMPLETE' -and
        $meta.configs_restored -and $meta.data_quality_verified -and $meta.model -eq 4 -and
        $meta.scenario.execution_delay_ms -eq 250) 'study'
    $tables=@{}
    foreach($name in 'execution_errors','position_events','orders_audit','deal_times','deals','complete_trades','tester_statistics'){
        $rel="audit/$($rid)_$name.csv"
        Check-ProtectionFact ((Get-FileHash -LiteralPath "$Dir/$rel").Hash -ieq $meta.evidence_sha256[$rel]) 'file hash'
        $tables[$name]=@(Import-Csv -LiteralPath "$Dir/$rel")
        foreach($row in $tables[$name]){
            Check-ProtectionFact ($row.run_id -ceq $rid -and $row.strategy_id -cin 'S4','Combined' -and [long]$row.time_msc -gt 0) 'row identity'
        }
    }
    $stats=$tables.tester_statistics
    Check-ProtectionFact ($stats.Count -eq 1 -and $stats[0].event -ceq 'NATIVE_STATISTICS') 'statistics'
    $end=[long]$stats[0].time_msc
    $n=Read-ProtectionAmount (Read-ProtectionDetail $stats[0]).trades
    $entryTimes=[Collections.Generic.List[long]]::new()
    $starts=[Collections.Generic.List[long]]::new()
    $serverClock=@{};$days=@{};$lastDay=-1
    foreach($table in 'position_events','execution_errors'){
        foreach($event in $tables[$table]){
            if($event.event -cnotin 'RISK_DAY_START','DAILY_EQUITY_STOP','EMERGENCY_EQUITY_STOP'){continue}
            $msc=[long]$event.time_msc
            $utc=[datetime]::ParseExact($event.utc_time,'yyyy.MM.dd HH:mm:ss',[cultureinfo]::InvariantCulture)
            $server=[DateTimeOffset]::FromUnixTimeMilliseconds($msc).UtcDateTime
            $serverClock[$msc]=$event.server_time
            $days[$msc]=[long][math]::Floor(($utc-[datetime]::UnixEpoch).TotalDays)
            Check-ProtectionFact ($server.ToString('yyyy.MM.dd HH:mm:ss',[cultureinfo]::InvariantCulture) -ceq $event.server_time -and
                $event.key -ceq 'ACCOUNT' -and $msc -le $end) 'account clock'
            $v=Read-ProtectionDetail $event
            switch -CaseSensitive ($event.event){
                RISK_DAY_START {
                    Check-ProtectionFact ([long]$v.utc_day -eq $days[$msc] -and $days[$msc] -gt $lastDay -and
                        (Read-ProtectionAmount $v.baseline) -gt 0) 'risk day'
                    $lastDay=$days[$msc]
                }
                DAILY_EQUITY_STOP {Check-ProtectionFact ((Read-ProtectionAmount $v.day_dd_pct) -ge 3D) 'daily trigger'}
                EMERGENCY_EQUITY_STOP {Check-ProtectionFact ((Read-ProtectionAmount $v.dd_pct) -ge 10D) 'emergency trigger'}
            }
        }
    }
    $fills=@{};$deals=@{};$closed=@{};$reserves=@{};$sent=@{};$reported=@{};$booked=@{}
    $requests=@{};$receipts=@{};$overruns=@{}
    foreach($row in $tables.deals){
        $detail=Read-ProtectionDetail $row
        Check-ProtectionFact ($row.event -ceq 'DEAL' -and $row.key -ceq $detail.deal_ticket) 'deal'
        $deals.Add($detail.deal_ticket,$detail)
    }
    foreach($row in $tables.deal_times){
        $detail=Read-ProtectionDetail $row
        $deal=$deals[$detail.deal_ticket]
        Check-ProtectionFact ($row.event -ceq 'DEAL_TIME' -and $row.key -ceq $detail.deal_ticket -and
            $detail.position_match -ceq '1' -and $detail.deal_time_msc_status -ceq 'OK' -and
            $detail.entry -cin '0','1' -and $deal.entry -ceq $detail.entry -and $deal.position_id -ceq $detail.position_id) 'fill'
        $deal.msc=[long]$detail.deal_time_msc
        $fills.Add($detail.position_id+'_'+$detail.entry,$deal)
        if($detail.entry -ceq '0'){$entryTimes.Add($deal.msc)}
    }
    foreach($row in $tables.orders_audit){
        switch -CaseSensitive ($row.event){
            RESERVED {$reserves.Add($row.key,[long]$row.time_msc)}
            ORDER_SENT {$sent.Add($row.key,$row)}
            REQUEST_RECONCILED {$reported.Add($row.key,$row)}
            default {throw 'Unhandled entry order status'}
        }
    }
    foreach($row in $tables.position_events){
        switch -CaseSensitive ($row.event){
            CASH_BOOTSTRAP_READY {}
            RISK_DAY_START {$starts.Add([long]$row.time_msc)}
            POSITION_CLOSED {$closed.Add($row.key,(Read-ProtectionDetail $row).net)}
            {$_ -cin 'PROTECTION_REQUESTED','ENTRY_RISK_OVERRUN_REQUESTED','EMERGENCY_REQUESTED'} {
                $requests.Add($row.key+'_'+$(if($_ -ceq 'PROTECTION_REQUESTED'){'1'}else{'2'}),$row)
            }
            {$_ -cin 'MANAGEMENT_CONFIRMED','MANAGEMENT_ENDED_POSITION_CLOSED'} {
                $receipts.Add($row.key+'_'+(Read-ProtectionDetail $row).kind,$row)
            }
            default {throw 'Unexpected position event'}
        }
    }
    $daily=@();$emergency=@()
    foreach($row in $tables.execution_errors){
        switch -CaseSensitive ($row.event){
            DAILY_EQUITY_STOP {$daily+=[long]$row.time_msc}
            EMERGENCY_EQUITY_STOP {$emergency+=[long]$row.time_msc}
            ENTRY_RISK_OVERRUN {$overruns.Add($row.key,$row)}
            default {throw 'Unclassified execution error'}
        }
    }
    foreach($row in $tables.complete_trades){
        $d=Read-ProtectionDetail $row
        $k=$d.position_id
        $a=$fills[$k+'_0'];$b=$fills[$k+'_1']
        $ord=Read-ProtectionDetail $sent[$d.setup]
        $reply=Read-ProtectionDetail $reported[$d.setup]
        Check-ProtectionFact ($row.event -ceq 'CLOSED' -and $row.key -ceq $k -and $d.setup.StartsWith('S4|GOLD|') -and
            $a.msc -le $b.msc -and $a.msc-$reserves[$d.setup] -eq 250 -and
            $ord.deal_ticket -ceq $a.deal_ticket -and $ord.order_ticket -ceq $reply.order_ticket -and
            $a.volume -ceq $b.volume -and $a.volume -ceq $d.volume -and $reply.filled -ceq $a.volume -and
            $closed[$k] -ceq $d.net -and
            (Read-ProtectionAmount $a.net)+(Read-ProtectionAmount $b.net) -eq (Read-ProtectionAmount $d.net)) 'matched close'
        $booked.Add($k,$d)
    }
    Check-ProtectionFact ($n -gt 0 -and $booked.Count -eq $n -and $closed.Count -eq $n -and
        $entryTimes.Count -eq $n -and $reserves.Count -eq $n -and $sent.Count -eq $n -and $reported.Count -eq $n -and
        $fills.Count -eq 2*$n -and $deals.Count -eq 2*$n -and $requests.Count -eq $receipts.Count) 'coverage'
    $confirmed=0;$unconfirmed=0;$over=0;$emergencyClosed=0
    foreach($key in $requests.Keys){
        $req=$requests[$key];$reply=$receipts[$key]
        $k=$req.key
        $fields=Read-ProtectionDetail $req
        $details=Read-ProtectionDetail $reply
        $exitFill=$fills[$k+'_1']
        Check-ProtectionFact ($booked.Contains($k) -and $fields.ticket -ceq $k -and
            [long]$reply.time_msc -ge [long]$req.time_msc -and
            [long]$req.time_msc -ge $fills[$k+'_0'].msc -and [long]$req.time_msc -le $exitFill.msc) 'management clock'
        if($reply.event -ceq 'MANAGEMENT_ENDED_POSITION_CLOSED'){
            Check-ProtectionFact ($req.event -ceq 'PROTECTION_REQUESTED' -and $details.modification_confirmed -ceq '0' -and
                $details.reason -ceq 'RECONCILED_HISTORY_CLOSED' -and $fields.sl -ceq $details.requested_sl -and
                $fields.retcode -ceq '3' -and $fields.send_return -ceq '0') 'closed without modification'
            $unconfirmed++
            continue
        }
        Check-ProtectionFact ($reply.event -ceq 'MANAGEMENT_CONFIRMED' -and $fields.retcode -ceq '10009' -and $fields.send_return -ceq '1') 'acknowledgement'
        if($req.event -ceq 'PROTECTION_REQUESTED'){
            Check-ProtectionFact ((Read-ProtectionAmount $fields.sl) -gt 0) 'requested stop'
            $confirmed++
            continue
        }
        Check-ProtectionFact ($fields.volume -ceq $exitFill.volume -and $exitFill.msc-[long]$req.time_msc -eq 250) 'forced exit'
        if($req.event -ceq 'ENTRY_RISK_OVERRUN_REQUESTED'){
            $alert=$overruns[$k]
            $risk=Read-ProtectionDetail $alert
            Check-ProtectionFact ($alert.time_msc -ceq $req.time_msc -and $risk.actual_risk -ceq $booked[$k].initial_r -and
                (Read-ProtectionAmount $risk.actual_risk) -gt (Read-ProtectionAmount $risk.budget)) 'overrun'
            $over++
        }else{
            Check-ProtectionFact ($emergency.Count -eq 1 -and [long]$req.time_msc -ge $emergency[0]) 'emergency'
            $emergencyClosed++
        }
    }
    Check-ProtectionFact ($over -eq $overruns.Count -and $starts.Count -gt 0 -and $emergency.Count -le 1) 'alert coverage'
    $resets=0;$resumed=0;$lastReset=0L
    $newRisk=@($reserves.Values)+@($sent.Values|ForEach-Object {[long]$_.time_msc})+@($entryTimes)
    Check-ProtectionFact (@($newRisk|Where-Object {$_ -gt $end}).Count -eq 0) 'entry past horizon'
    foreach($kind in 'day','emergency'){
        $locks=if($kind -eq 'day'){$daily}else{$emergency}
        foreach($lock in $locks){
            $until=$end+1
            Check-ProtectionFact ($lock -le $end -and $lock -ge $lastReset) 'lock clock'
            if($kind -eq 'day'){
                $later=@($starts|Where-Object {$_ -gt $lock}|Sort-Object)
                if($later.Count){
                    $until=$later[0];$resets++
                    Check-ProtectionFact ($days[$until] -gt $days[$lock]) 'reset within UTC risk day'
                    if(@($entryTimes|Where-Object {$_ -ge $until}).Count){$resumed++}
                }
                $lastReset=$until
            }
            Check-ProtectionFact (@($newRisk|Where-Object {$_ -ge $lock -and $_ -lt $until}).Count -eq 0) 'new exposure during lock'
        }
        $lastReset=0L
    }
    [ordered]@{
        consistent=$true;daily_locks=$daily.Count;daily_resets=$resets;resets_with_later_entry=$resumed
        day_locked_at_end=($resets -lt $daily.Count);emergency_locks=$emergency.Count
        emergency_censored_at_end=($emergency.Count -gt 0);emergency_closes=$emergencyClosed
        emergency_trigger_server=if($emergency.Count){$serverClock[$emergency[0]]}else{$null}
        new_risk_events_during_locks=0;overrun_closes=$over;protection_requests=$confirmed+$unconfirmed
        protection_confirmed=$confirmed;closed_without_modification_confirmation=$unconfirmed
        matched_closes=$booked.Count
    }
}
