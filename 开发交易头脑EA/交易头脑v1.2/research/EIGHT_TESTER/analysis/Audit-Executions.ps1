#requires -Version 7.5
# Offline, read-only. Narrow audit for TB8 R1 with one complete fill per side.
# Replays, timestamps, broker details and raw account fields never enter JSON.
[CmdletBinding()]
param([string]$RunsRoot=(Join-Path $PSScriptRoot '../eight_native/R1/PRODUCTION/TB500_S4S8_V12/runs'))

$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$script:reason='UNREADABLE_INPUT'
$script:badLine=0
$stage='RECEIPTS'
function Confirm-Evidence([bool]$Ok,[string]$Code) {
    if (!$Ok) { $script:reason=$Code; $script:badLine=$MyInvocation.ScriptLineNumber; throw 'Evidence rejected' }
}
function Read-Money([string]$Value) {
    [decimal]::Parse($Value,[Globalization.NumberStyles]::AllowLeadingSign -bor [Globalization.NumberStyles]::AllowDecimalPoint,[cultureinfo]::InvariantCulture)
}
function Read-Detail([string]$Text,[string]$Delimiter=';') {
    $parts=@{}
    foreach ($item in $Text.Split($Delimiter)) {
        $pair=$item.Split('=',2)
        Confirm-Evidence ($pair.Count -eq 2 -and !$parts.Contains($pair[0])) 'BAD_DETAIL'
        $parts[$pair[0]]=$pair[1]
    }
    return $parts
}
function Read-Rows([string]$Tag) {
    $rel="audit/$($manifest.run_id)_$Tag.csv"
    $file=Join-Path $dir $rel
    if (!$manifest.evidence_sha256.Contains($rel)) {
        Confirm-Evidence (!(Test-Path -LiteralPath $file)) 'UNTRACKED_ROWS'
        return
    }
    Confirm-Evidence ((Get-FileHash -LiteralPath $file).Hash -ieq $manifest.evidence_sha256[$rel]) 'CSV_DIGEST'
    foreach ($row in (Import-Csv -LiteralPath $file)) {
        Confirm-Evidence ($row.run_id -ceq $manifest.run_id -and $row.strategy_id -ceq $(if ($Tag -in 'contract_snapshot','tester_statistics') {'Combined'} else {'S8'})) 'ROW_SCOPE'
        $row
    }
}
function Get-Unix([string]$Text) {
    [DateTimeOffset]::ParseExact($Text,'yyyyMMddTHHmmss',[cultureinfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal).ToUnixTimeSeconds()
}
function Get-Funnel([object[]]$Items) {
    [ordered]@{
        triggers=$Items.Count
        longs=@($Items|Where-Object side -eq 1).Count
        shorts=@($Items|Where-Object side -eq -1).Count
        min_lot=@($Items|Where-Object outcome -eq 'MIN_LOT_OVER_RISK').Count
        spread_relative=@($Items|Where-Object outcome -eq 'SPREAD_TOO_HIGH_RELATIVE').Count
        spread_absolute=@($Items|Where-Object outcome -eq 'SPREAD_TOO_HIGH_ABSOLUTE').Count
        closed=@($Items|Where-Object outcome -eq 'CLOSED').Count
    }
}
try {
    $dirs=[ordered]@{}
    $pins=foreach($tf in 5,15) {
        foreach($month in 'JUNE','AUG') {
            foreach($n in 1..3) {
                $id="T8_R1_M$($tf)_N$($n)_$month"
                $dir=Join-Path $RunsRoot $id
                $dirs[$id]=$dir
                (Get-FileHash -LiteralPath "$dir/native_result.json").Hash.ToLowerInvariant()
            }
        }
    }
    $pin=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::ASCII.GetBytes(($pins -join '')))).ToLowerInvariant()
    Confirm-Evidence ($pin -ceq '235f130a28c917baa6faa6f618510a477405eb200ee5b0bd328322d8704920e8') 'R1_BATCH_DIGEST'
    $events=[Collections.Generic.List[object]]::new()
    $cells=[ordered]@{}
    foreach($id in $dirs.Keys) {
        $stage='IDENTITY'
        $dir=$dirs[$id]
        $manifest=Get-Content -LiteralPath "$dir/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
        $sc=$manifest.scenario
        $tf=[int]$id.Split('_')[2].Substring(1)
        $n=[int]$id.Split('_')[3].Substring(1)
        $june=$id.EndsWith('_JUNE')
        $from=if($june){'2026.06.01'}else{'2026.08.01'}
        $to=if($june){'2026.07.01'}else{'2026.09.01'}
        Confirm-Evidence ($manifest.status -ceq 'COMPLETE' -and $manifest.configs_restored -and $manifest.data_quality_verified -and
            $manifest.ex5_sha256 -ieq '071d1e1e1c7282cd6155f9842c600a1bbcbead8e1e07c3a857b26c263a321d74' -and
            $sc.model -eq 4 -and $sc.execution_delay_ms -eq 250 -and $sc.deposit -eq 500 -and $sc.symbol -ceq 'GOLD' -and
            $sc.currency -ceq 'USD' -and $sc.leverage -eq 1000 -and $sc.from_date -ceq $from -and $sc.to_date -ceq $to) 'SCENARIO'
        Confirm-Evidence ((Get-FileHash -LiteralPath "$dir/effective.set").Hash -ieq $manifest.evidence_sha256['effective.set']) 'SET_DIGEST'
        $cfg=ConvertFrom-StringData (Get-Content -LiteralPath "$dir/effective.set" -Raw)
        Confirm-Evidence ($cfg.InpS8Minutes -ceq "$tf" -and $cfg.InpS8Lookback -ceq "$n" -and $cfg.InpS8 -ceq 'true' -and
            (Read-Money $cfg.InpRiskS8) -eq 1 -and $cfg.InpS8Month -ceq $(if($june){'1780272000'}else{'1785542400'})) 'VARIANT'
        $contract=Read-Detail (Read-Rows 'contract_snapshot').detail
        Confirm-Evidence ($contract.enabled_strategies -ceq 'S8' -and $contract.re28_gate -ceq 'OPEN' -and $contract.re28_magic_collision -ceq '0' -and
            (Read-Money $contract.tick_size) -eq 0.01D -and (Read-Money $contract.volume_min) -eq 0.01D -and (Read-Money $contract.contract_size) -eq 100 -and
            $contract.cost_model -ceq 'UNCALIBRATED') 'CONTRACT'
        $stage='FUNNEL'
        $hss=@(Read-Rows 'hss8')
        $h=@($hss | Where-Object event -ceq 'HSS_MATCH')
        $summary=@($hss|Where-Object event -ceq 'HSS_SUMMARY')
        Confirm-Evidence ($summary.Count -eq 1 -and $hss.Count -eq ($h.Count+1)) 'INCOMPLETE_HSS'
        $arms=@(Read-Rows 'signals')
        $decisions=@(Read-Rows 'decision_log')
        $minRows=@(Read-Rows 'opportunity_audit')
        $orders=@(Read-Rows 'orders_audit')
        $trades=@(Read-Rows 'complete_trades')
        $deals=@(Read-Rows 'deals')
        $times=@(Read-Rows 'deal_times')
        $stat=Read-Detail (Read-Rows 'tester_statistics').detail
        Confirm-Evidence ($h.Count -eq $arms.Count -and $arms.Count -eq ($decisions.Count+$trades.Count) -and
            $trades.Count -le 1 -and $trades.Count -eq (Read-Money $stat.trades) -and $orders.Count -eq 3*$trades.Count -and
            $deals.Count -eq 2*$trades.Count -and $times.Count -eq $deals.Count -and
            $minRows.Count -eq @($decisions | Where-Object event -ceq 'MIN_LOT_OVER_RISK').Count) 'COUNT_MISMATCH'
        $capital=500D
        foreach($row in $h) {
            $stage='CLOCK'
            $dt=Read-Detail $row.detail '|'
            $trigger=Get-Unix $dt.trig
            $side=[int]$dt.dir
            $expected="S8|GOLD|$side|HSS8|$($row.key)|$trigger"
            $a=@($arms|Where-Object key -ceq $expected)
            Confirm-Evidence ($a.Count -eq 1 -and $a[0].event -ceq 'ARMED' -and $a[0].time_msc -ceq $row.time_msc -and
                $side -in -1,1 -and $row.key.StartsWith("S8|M$tf|N$n|") -and (Get-Unix $row.key.Split('|')[-1])+$tf*60 -eq $trigger -and
                [long]$row.time_msc -eq $trigger*1000+[long]$dt.lag_ms -and [long]$dt.lag_ms -ge 0) 'SIGNAL_CLOCK'
            $v=[ordered]@{
                group="$tf/$trigger/$side"; cell=$id; tf=$tf; n=$n; side=$side; msc=[long]$row.time_msc
                sl=(Read-Money $dt.sl); ref=(Read-Money $dt.ref); outcome=''; budget=$null; minimum=$null; trade=$null
            }
            $reject=@($decisions|Where-Object key -ceq $expected)
            $queue=@($orders|Where-Object key -ceq $expected)
            $min=@($minRows|Where-Object key -ceq $expected)
            if($reject.Count) {
                $stage='REJECT'
                Confirm-Evidence ($reject.Count -eq 1 -and !$queue.Count -and $reject[0].time_msc -ceq $row.time_msc -and
                    $reject[0].event -cin 'MIN_LOT_OVER_RISK','SPREAD_TOO_HIGH_ABSOLUTE','SPREAD_TOO_HIGH_RELATIVE') 'REJECTION'
                $v.outcome=$reject[0].event
                $equity=Read-Money (Read-Detail $reject[0].detail).equity
                Confirm-Evidence ($equity -eq $capital) 'CAPITAL_PATH'
                if ($v.outcome -ceq 'MIN_LOT_OVER_RISK') {
                    Confirm-Evidence ($min.Count -eq 1 -and $min[0].event -ceq 'MINIMUM_CAPITAL' -and $min[0].time_msc -ceq $row.time_msc) 'MINIMUM_RECORD'
                    $cost=Read-Detail $min[0].detail
                    $v.budget=(Read-Money $cost.budget)
                    $v.minimum=(Read-Money $cost.minimum_lot_risk)
                    Confirm-Evidence ($v.minimum -gt $v.budget -and $v.budget -eq $capital/100D -and
                        (Read-Money $cost.minimum_equity) -eq $v.minimum*100D) 'MINIMUM_BUDGET'
                } else { Confirm-Evidence (!$min.Count) 'SPREAD_ORDER' }
            } else {
                $stage='TRADE'
                Confirm-Evidence ($queue.Count -eq 3 -and $queue[0].time_msc -ceq $row.time_msc -and
                    ($queue.event -join ',') -ceq 'RESERVED,ORDER_SENT,REQUEST_RECONCILED' -and $trades.Count -eq 1 -and
                    $trades[0].event -ceq 'CLOSED' -and !$min.Count) 'ORDER_CHAIN'
                $r=Read-Detail $queue[0].detail
                $sent=Read-Detail $queue[1].detail
                $close=Read-Detail $trades[0].detail
                $v.budget=(Read-Money $r.budget)
                $entry=(Read-Money $sent.price)
                $sl=(Read-Money $r.sl)
                $planned=(Read-Money $r.planned_price)
                $tp=(Read-Money $r.tp)
                $lots=(Read-Money $r.volume)
                # GOLD in this build only. 2 ticks on each stressed side, USD 15/lot in model reserves.
                $plannedRisk=(($planned-$sl)*$side+0.04D)*100D*$lots+15D*$lots
                $entryRisk=(($entry-$sl)*$side+0.02D)*100D*$lots+15D*$lots
                Confirm-Evidence ($close.setup -ceq $expected -and $sent.retcode -ceq '10009' -and $lots -eq 0.01D -and
                    (Read-Money $sent.volume) -eq $lots -and (Read-Money $close.volume) -eq $lots -and $v.budget -eq $capital/100D -and
                    $sl -eq $v.sl -and ($tp-$planned) -eq ($planned-$sl) -and $side*($entry-$sl) -gt 0 -and
                    $plannedRisk -eq (Read-Money $r.risk) -and $entryRisk -eq (Read-Money $close.initial_r) -and
                    $plannedRisk -le $v.budget -and $entryRisk -le $v.budget) 'RISK_NOT_RECONCILED'
                $net=0D; $commission=0D; $fee=0D; $swap=0D; $gross=0D
                $fill=0L; $exit=0L
                foreach ($leg in 0,1) {
                    $deal=Read-Detail $deals[$leg].detail
                    $time=Read-Detail $times[$leg].detail
                    Confirm-Evidence ($deal.position_id -ceq $close.position_id -and $deal.entry -ceq "$leg" -and (Read-Money $deal.volume) -eq $lots -and
                        $time.deal_ticket -ceq $deal.deal_ticket -and $time.position_id -ceq $deal.position_id -and $time.deal_time_msc_status -ceq 'OK' -and
                        $time.entry -ceq "$leg" -and $time.position_match -ceq '1' -and $time.msc_second_match -ceq '1') 'DEAL_IDENTITY'
                    if (!$leg) {
                        Confirm-Evidence ($sent.deal_ticket -ceq $deal.deal_ticket -and $sent.order_ticket -ceq $time.deal_order) 'FILL_IDENTITY'
                        $fill=[long]$time.deal_time_msc
                    } else { $exit=[long]$time.deal_time_msc }
                    $net += (Read-Money $deal.net)
                    $gross += (Read-Money $deal.profit)
                    $commission += (Read-Money $deal.commission)
                    $swap += (Read-Money $deal.swap)
                    $fee += (Read-Money $deal.fee)
                }
                $delay=$fill-[long]$queue[0].time_msc
                Confirm-Evidence ($delay -ge 0 -and $exit -ge $fill -and $net -eq $gross+$commission+$swap+$fee -and
                    $net -eq (Read-Money $close.net) -and $commission -eq (Read-Money $close.commission) -and
                    $swap -eq (Read-Money $close.swap) -and $fee -eq (Read-Money $close.fee)) 'FILL_NET'
                $capital+=$net
                $v.outcome='CLOSED'
                $v.trade=[ordered]@{
                    lots=$lots; budget_usd=$v.budget; planned_risk_usd=$plannedRisk; initial_risk_usd=$entryRisk
                    first_quote_lag_ms=[long]$dt.lag_ms; reserve_to_fill_ms=$delay; close_bar_to_fill_ms=($fill-$trigger*1000)
                    adverse_entry_ticks=(($entry-$planned)*$side/0.01D)
                    gross_reward_risk_at_fill=[Math]::Round(($tp-$entry)/($entry-$sl),6)
                    gross_usd=$gross; commission_usd=$commission; fees_usd=$fee; swap_usd=$swap; net_usd=$net
                    explicit_cost_usd_per_matched_lot=-(($commission+$fee+$swap)/$lots)
                }
                $v.fill=$fill; $v.exit=$exit
            }
            $events.Add([pscustomobject]$v)
        }
        Confirm-Evidence (($capital-500D) -eq (Read-Money $stat.net_profit)) 'NATIVE_NET'
        $cells[$id]=Get-Funnel @($events | Where-Object cell -ceq $id)
    }
    $stage='DEDUPLICATE'
    $unique=[Collections.Generic.List[object]]::new()
    $replays=[Collections.Generic.List[object]]::new()
    foreach($g in ($events|Group-Object group)) {
        $variants=@($g.Group|Sort-Object n)
        $base=$variants[0]
        Confirm-Evidence (($variants.n -join ',') -cin '1','1,2','1,2,3') 'NON_NESTED_VOLUME'
        foreach($v in $variants) {
            Confirm-Evidence ($v.msc -eq $base.msc -and $v.sl -eq $base.sl -and $v.ref -eq $base.ref -and
                $v.outcome -ceq $base.outcome -and $v.minimum -eq $base.minimum) 'PATH_DIVERGENCE'
            if($v.outcome -ceq 'CLOSED') {
                Confirm-Evidence ($v.fill -eq $base.fill -and $v.exit -eq $base.exit -and
                    ($v.trade |ConvertTo-Json -Compress) -ceq ($base.trade|ConvertTo-Json -Compress)) 'TRADE_DIVERGENCE'
            }
        }
        $unique.Add($base)
        if($base.outcome -ceq 'CLOSED') {
            $replays.Add([ordered]@{cells=@($variants.cell); trade=$base.trade})
        }
    }
    $byTimeframe=[ordered]@{}
    foreach($tf in 5,15) {
        $filtered=@($unique|Where-Object tf -eq $tf)
        $risks=@($filtered|Where-Object outcome -eq 'MIN_LOT_OVER_RISK'|Sort-Object minimum|ForEach-Object minimum)
        $byTimeframe["M$tf"]=[ordered]@{
            unique=Get-Funnel $filtered; rejected_min_lot_risks_usd=$risks
            capital_at_one_percent_usd=@($risks|ForEach-Object {$_*100D})
        }
    }
    [ordered]@{
        status='RECONCILED_R1_ONLY'; batch_digest=$pin; runs=$cells.Count; counted_with_replays=Get-Funnel $events.ToArray()
        distinct_by_period_trigger_direction=Get-Funnel $unique.ToArray(); unique_by_timeframe=$byTimeframe
        rejected_budgets_usd=@($events|Where-Object outcome -eq 'MIN_LOT_OVER_RISK'|ForEach-Object budget|Sort-Object -Unique)
        same_execution_groups=$replays.ToArray(); cells=$cells; score=$null; score_reason='SCORE_TARGETS_UNSET'
    } | ConvertTo-Json -Depth 9
} catch {
    [ordered]@{status='REJECTED';stage=$stage;code=$script:reason;line=$(if($script:badLine){$script:badLine}else{$_.InvocationInfo.ScriptLineNumber})}|ConvertTo-Json -Compress
    exit 1
}
