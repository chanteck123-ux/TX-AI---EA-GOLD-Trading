#requires -Version 7.5
# Offline reconciliation of the two frozen single-entry, single-exit S7 I18 research replays.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Package)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$inv=[cultureinfo]::InvariantCulture
$pin='a86b891e2a468f192cb9c1bf416e5e5a1c1c6646cb91c45e9861f8a53e8fa1dd'
$phase='MANIFEST'
function Require-Match([bool]$ok){if(!$ok){throw 'Mismatch'}}
function Fingerprint([byte[]]$b){[Convert]::ToHexStringLower([Security.Cryptography.SHA256]::HashData($b))}
function Decimal-Value($text){
    if($text -is [double]){$text=$text.ToString('R',$inv)}
    [decimal]::Parse([string]$text,[Globalization.NumberStyles]::Float,$inv)
}
function Check-Rounded($actual,[decimal]$expected){
    # Original JSON has small binary floating point residuals. Only allow sub-nanodollar drift.
    Require-Match ([math]::Abs((Decimal-Value $actual)-$expected) -lt 0.000000001D)
}
function Server-Seconds([string]$stamp){
    # Encode MT5 server wall-clock fields directly, with no conversion through the local zone.
    $clock=[datetime]::ParseExact($stamp,'yyyy.MM.dd HH:mm:ss',$inv)
    [long](($clock.Ticks-[datetime]::UnixEpoch.Ticks)/[timespan]::TicksPerSecond)
}
function Read-Pinned([string]$role,[string]$pattern){
    $paths=@($index.Keys|Where-Object {$_.StartsWith($prefix,[StringComparison]::Ordinal) -and $_.Substring($prefix.Length) -cmatch $pattern})
    Require-Match ($paths.Count -eq 1)
    $path=$paths[0]
    $bytes=[IO.File]::ReadAllBytes((Join-Path $Package $path))
    $digest=Fingerprint $bytes
    Require-Match ($digest -ceq $index[$path])
    $hashes[$role]=$digest
    if($role -ceq 'report'){
        Require-Match ($bytes[0] -eq 255 -and $bytes[1] -eq 254)
        return [Text.Encoding]::Unicode.GetString($bytes,2,$bytes.Length-2)
    }
    [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff)
}
function Daily-Lines([string]$log){
    foreach($match in [regex]::Matches($log,'I9_SCALP_(?:COMPLETE_NET|DAILY)\|[^\r\n]+')){$match.Value}
}
try {
    $Package=(Resolve-Path -LiteralPath $Package).Path
    $manifest=[IO.File]::ReadAllBytes((Join-Path $Package 'SHA256SUMS_I18.txt'))
    Require-Match ((Fingerprint $manifest) -ceq $pin)
    $index=@{}
    foreach($line in ([Text.Encoding]::UTF8.GetString($manifest) -split '\r?\n')){
        if(!$line){continue}
        Require-Match ($line -cmatch '^([a-f0-9]{64})  (.+)$')
        $index.Add($Matches[2],$Matches[1])
    }
    $result=[ordered]@{status='RECONCILED_I18_S7_SINGLE_PAIR_ONLY';manifest_sha256=$pin
        source='I18_SPREAD20_ONLY';role='USED_DEVELOPMENT';initial_usd=500;model=4;delay_ms=250
        samples_independent_of_development=$false;formal_setup_identity_verified=$false
        threshold_reached=$false;new_engine_verified=$false;promotion=$false;months=[ordered]@{}}
    foreach($month in 'JUNE','AUG'){
        $phase='INPUTS'
        $prefix="candidates/Scalping_TB500_Scalping_SPREAD20_I18/runs/$month/"
        $hashes=[ordered]@{}
        $html=Read-Pinned 'report' '^[^/]+\.html$'
        $review=@((Read-Pinned 'review' '^[^/]+_TRADE_REVIEW\.csv$')|ConvertFrom-Csv)
        $j2=@(Daily-Lines (Read-Pinned 'journal_2' '^journal_2\.log$'))
        $j3=@(Daily-Lines (Read-Pinned 'journal_3' '^journal_3\.log$'))
        $v=(Read-Pinned 'verification' '^verification/VERIFICATION[^/]+\.json$')|ConvertFrom-Json -AsHashtable -DateKind String
        Require-Match ($v.jobs.Count -eq 1 -and $v.status -ceq 'PASS_I18_SCALP_NATIVE_ACCOUNTING_DAILY6_EXIT_RULE_AND_SPREAD_GATE_CHECKS')
        $job=$v.jobs[0];$daily=$job.daily_control;$stat=$job.account;$native=$job.native
        $start=if($month -ceq 'JUNE'){'2026.06.01'}else{'2026.08.01'}
        $end=if($month -ceq 'JUNE'){'2026.07.01'}else{'2026.09.01'}
        Require-Match ($native.from_date -ceq $start -and $native.to_date -ceq $end -and
            $native.model -eq 4 -and $native.actual_leverage -eq 1000 -and $native.execution_delay_ms -eq 250 -and
            $stat.initial_capital_usd -eq 500 -and $native.configs_restored -and $daily.run_id -ceq $job.run_id)
        $n=$review.Count
        Require-Match ($n -eq 38 -and $n -eq $job.positions.Count -and $n -eq $stat.complete_positions -and
            $n -eq $daily.entry_checks.Count -and $n -eq $daily.complete_events -and !$daily.duplicate_events -and
            $daily.observed_locked_days.Count -eq 0 -and $daily.status -ceq 'PASS_OBSERVED_NATIVE_DAILY_NET6_6' -and
            $j2.Count -eq $n+$daily.snapshots -and ($j2 -join '|') -ceq ($j3 -join '|'))
        $phase='HTML'
        $orders=@{};$deals=[Collections.Generic.List[object]]::new();$seen=@{}
        foreach($line in ($html -split '\r?\n')){
            if(!$line.Contains('<td>GOLD</td>')){continue}
            $c=@([regex]::Matches($line,'<td[^>]*>([^<]*)</td>')|ForEach-Object {$_.Groups[1].Value})
            Require-Match ($c[2] -ceq 'GOLD' -and $c[3] -cin 'buy','sell')
            if($c.Count -eq 11){
                Require-Match ($c[9] -ceq 'filled' -and $c[0] -ceq $c[8])
                $orders.Add($c[1],$c)
            }elseif($c.Count -eq 13){
                $seen.Add($c[1],$true)
                $deals.Add($c)
            }else{throw 'HTML row'}
        }
        Require-Match ($orders.Count -eq 2*$n -and $deals.Count -eq 2*$n)
        $phase='JOURNAL'
        $events=[Collections.Generic.List[object]]::new()
        $lastDay=-1L;$counts=@(0,0,0);$snapshotDue=$false
        foreach($record in $j2){
            if($record -cmatch '^I9_SCALP_COMPLETE_NET\|event_id=ENTRY_ORDER_(\d+)\|entry_order=\1\|final_close_server=(\d+)\|net=(-?\d+\.\d+)\|class=(-?1|0)\|basis=entry_exit_commission_swap_fee\|complete_volume=1$'){
                Require-Match (!$snapshotDue)
                $event=@{order=$Matches[1];stamp=[long]$Matches[2];net=(Decimal-Value $Matches[3]);class=[int]$Matches[4]}
                $day=$event.stamp-($event.stamp%86400)
                $events.Add($event);$snapshotDue=$true
            }else{
                Require-Match ($record -cmatch '^I9_SCALP_DAILY\|day=(\d+)\|wins=(\d+)\|losses=(\d+)\|zero=(\d+)\|locked=0\|inflight=0\|basis=complete_entry_order_net_all_deal_fees\|server_reset=00:00$')
                $day=[long]$Matches[1]
            }
            Require-Match ($day -ge $lastDay -and $day%86400 -eq 0)
            if($day -gt $lastDay){$counts=@(0,0,0);$lastDay=$day}
            if($record.StartsWith('I9_SCALP_COMPLETE_NET')){
                $counts[$event.class+1]++
            }else{
                Require-Match ($counts[2] -eq [int]$Matches[2] -and $counts[0] -eq [int]$Matches[3] -and $counts[1] -eq [int]$Matches[4])
                $snapshotDue=$false
            }
        }
        Require-Match (!$snapshotDue -and $events.Count -eq $n)
        $phase='PAIR'
        $days=@{};$wins=0;$losses=0;$zeros=0;$lastClose=0L
        $gross=0D;$commission=0D;$swap=0D;$net=0D;$lots=0D
        for($i=0;$i -lt $n;$i++){
            $row=$review[$i];$p=$job.positions[$i];$check=$daily.entry_checks[$i];$event=$events[$i]
            $a=$deals[2*$i];$b=$deals[2*$i+1]
            $qty=Decimal-Value $row.Volume
            Require-Match ($row.Run -ceq $job.run_id -and $row.Magic -ceq '26082152' -and $row.SOP -ceq 'Scalping M5' -and
                $row.PositionID -ceq [string]$p.position_id -and $row.PositionID -ceq $a[7] -and $row.ExitDeal -ceq $b[1] -and
                $a[7] -ceq $event.order -and $event.order -ceq [string]$check.entry_order -and $check.entry -ceq $a[0] -and
                $a[4] -ceq 'in' -and $b[4] -ceq 'out' -and $a[3] -cne $b[3] -and $a[3] -eq $row.Direction -and
                $p.dir -ceq $row.Direction -and $a[0] -ceq $row.EntryTime -and $b[0] -ceq $row.ExitTime -and
                $p.entry -ceq $a[0] -and $p.exit -ceq $b[0] -and $qty -gt 0 -and (Decimal-Value $row.Entry) -eq (Decimal-Value $a[6]))
            Check-Rounded $p.volume $qty
            Check-Rounded $p.price (Decimal-Value $row.Entry)
            Check-Rounded $p.sl (Decimal-Value $row.InitialSL)
            Check-Rounded $p.tp (Decimal-Value $row.InitialTP)
            foreach($leg in @($a,$b)){
                $o=$orders[$leg[7]]
                Require-Match ($o[8] -ceq $leg[0] -and $o[3] -ceq $leg[3] -and $o[4] -ceq ($leg[5]+' / '+$leg[5]) -and (Decimal-Value $leg[5]) -eq $qty)
                $orders.Remove($leg[7])
            }
            $pre=Server-Seconds $row.EntryTime;$post=Server-Seconds $row.ExitTime
            $day=$post-($post%86400);$key=[string]$day
            Require-Match ($pre -ge $lastClose -and $post -ge $pre -and $event.stamp -eq $post -and
                $day -eq $pre-($pre%86400) -and $row.EntryTime.Substring(0,7) -ceq $start.Substring(0,7))
            $lastClose=$post
            if(!$days.ContainsKey($key)){$days[$key]=@{wins=0;losses=0;zero=0;net=0D}}
            $d=$days[$key]
            Require-Match ($check.wins_before -eq $d.wins -and $check.losses_before -eq $d.losses -and $d.wins -lt 6 -and $d.losses -lt 6)
            $g=(Decimal-Value $a[10])+(Decimal-Value $b[10])
            $cost=(Decimal-Value $a[8])+(Decimal-Value $b[8])
            $carry=(Decimal-Value $a[9])+(Decimal-Value $b[9])
            $amount=$g+$cost+$carry
            Check-Rounded $p.gross $g
            Check-Rounded $p.commission $cost
            Check-Rounded $p.swap $carry
            Check-Rounded $p.net $amount
            Require-Match ($amount -eq (Decimal-Value $row.Profit) -and $amount -eq $event.net -and [math]::Sign($amount) -eq $event.class)
            if($amount -gt 0){$wins++;$d.wins++}elseif($amount -lt 0){$losses++;$d.losses++}else{$zeros++;$d.zero++}
            $d.net+=$amount
            $gross+=$g;$commission+=$cost;$swap+=$carry;$net+=$amount;$lots+=$qty
        }
        $phase='TOTALS'
        Require-Match ($orders.Count -eq 0 -and $days.Count -eq $daily.server_days.Count -and $wins -eq $stat.wins -and $losses -eq $stat.losses)
        $winMax=0;$lossMax=0
        foreach($key in $days.Keys){
            $day=$days[$key];$ref=$daily.server_days[$key]
            Require-Match ($day.wins -eq $ref.wins -and $day.losses -eq $ref.losses -and $day.zero -eq $ref.zero -and $day.wins -lt 6 -and $day.losses -lt 6)
            Check-Rounded $ref.net_usd $day.net
            $winMax=[math]::Max($winMax,$day.wins);$lossMax=[math]::Max($lossMax,$day.losses)
        }
        Check-Rounded $stat.gross_usd $gross
        Check-Rounded $stat.commission_usd (-$commission)
        Check-Rounded $stat.swap_usd $swap
        Check-Rounded $stat.net_usd $net
        Check-Rounded $stat.ending_balance_usd (500D+$net)
        Check-Rounded $stat.round_trip_lots $lots
        $result.months[$month]=[ordered]@{
            source_sha256=$hashes;orders=2*$n;deals=$deals.Count;completed=$n;matched_lots=$lots
            wins=$wins;losses=$losses;zero=$zeros;server_days_with_closes=$days.Count
            max_daily_wins=$winMax;max_daily_losses=$lossMax;days_locked=0;overnight_positions=0
            identical_event_sequences=$true;daily_snapshots=$daily.snapshots;before_entry_counts_checked=$n
            gross_usd=$gross;commission_signed_usd=$commission;swap_usd=$swap;net_usd=$net
        }
    }
    ($result|ConvertTo-Json -Depth 6).Replace([string][char]13,'')
}catch{
    throw "I18 S7 evidence rejected ($phase, line $($_.InvocationInfo.ScriptLineNumber))"
}
