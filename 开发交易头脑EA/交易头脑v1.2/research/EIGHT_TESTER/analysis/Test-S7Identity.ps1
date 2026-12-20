#requires -Version 7.5
# Independent, offline I18 evidence audit. No ordering or ID-equality shortcut for signal identity.
# Pair count, direction, original report and net ledger are prerequisite checks from R38.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$LedgerAudit=(Join-Path $PSScriptRoot 'Audit-S7Ledger.ps1')
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$inv=[cultureinfo]::InvariantCulture
$stage='INPUT'
function Require-Identity([bool]$ok){
    if(!$ok){throw "Invalid I18 identity evidence at $((Get-PSCallStack)[1].ScriptLineNumber)"}
}
function Digest([byte[]]$b){ [Convert]::ToHexStringLower([Security.Cryptography.SHA256]::HashData($b)) }
function Text-Digest([string]$s){ Digest ([Text.Encoding]::UTF8.GetBytes($s.Replace([string][char]13,''))) }
function Read-Input([string]$role,[string]$pattern){
    $paths=@($manifest.Keys|Where-Object {$_.StartsWith($root,[StringComparison]::Ordinal) -and $_.Substring($root.Length) -cmatch $pattern})
    Require-Identity ($paths.Count -eq 1)
    $bytes=[IO.File]::ReadAllBytes((Join-Path $Package $paths[0]))
    $digest=Digest $bytes
    Require-Identity ($digest -ceq $manifest[$paths[0]])
    $hashes.Add($role,$digest)
    if($role -ceq 'report'){
        Require-Identity ($bytes[0] -eq 255 -and $bytes[1] -eq 254)
        return [Text.Encoding]::Unicode.GetString($bytes,2,$bytes.Length-2)
    }
    [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff)
}
function Server-Second([string]$s){
    $time=[datetime]::ParseExact($s,'yyyy.MM.dd HH:mm:ss',$inv)
    [long](($time.Ticks-[datetime]::UnixEpoch.Ticks)/[timespan]::TicksPerSecond)
}
function Amount([string]$s){[decimal]::Parse($s,[Globalization.NumberStyles]::Float,$inv)}
function Parse-Fields([string]$row){
    $parts=$row.Split('|')
    $fields=@{kind=$parts[0]}
    for($i=1;$i -lt $parts.Length;$i++){
        $kv=$parts[$i].Split('=',2)
        Require-Identity ($kv.Count -eq 2 -and $kv[0].Length -gt 0)
        $fields.Add($kv[0],$kv[1])
    }
    $fields
}
function Read-Stream([string]$journal){
    $pattern='(?:I15_ORDER_PREPARED\||I15_ORDER_OUTCOME\||TRADE_ENTRY\||TRADE_OUTCOME\||服务器成交确认：Strategy=|deal #\d+ (?:buy|sell) |I9_SCALP_COMPLETE_NET\|)[^\r\n]+'
    foreach($m in [regex]::Matches($journal,$pattern)){$m.Value.TrimEnd()}
}
function New-Index($rows,[string]$key){
    $idx=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach($row in $rows){
        $id=[string]$row.$key
        Require-Identity ($id.Length -gt 0)
        $idx.Add($id,$row)
    }
    return $idx
}
try{
    $Package=(Resolve-Path -LiteralPath $Package).Path
    $LedgerAudit=(Resolve-Path -LiteralPath $LedgerAudit).Path
    $auditHash=Text-Digest ([IO.File]::ReadAllText($LedgerAudit))
    Require-Identity ($auditHash -ceq '417255ae5dbe26e19d4a539e83b7a3831af8fe5637a4e86bb154336e566dbe42')
    $previous=(& $LedgerAudit -Package $Package)|ConvertFrom-Json -AsHashtable
    Require-Identity ($previous.status -ceq 'RECONCILED_I18_S7_SINGLE_PAIR_ONLY')
    $bytes=[IO.File]::ReadAllBytes((Join-Path $Package 'SHA256SUMS_I18.txt'))
    Require-Identity ((Digest $bytes) -ceq $previous.manifest_sha256)
    $manifest=@{}
    foreach($line in ([Text.Encoding]::UTF8.GetString($bytes) -split '\r?\n')){
        if(!$line){continue}
        Require-Identity ($line -cmatch '^([a-f0-9]{64})  (.+)$')
        $manifest.Add($Matches[2],$Matches[1])
    }
    $root='MT5_Current_Research/Scalping/'
    $hashes=[ordered]@{}
    $null=Read-Input 'source' '^TB500_Scalping_SPREAD20_I18\.mq5$'
    Require-Identity ($hashes.source -ceq '41f443dd4ee26c495354f3955d7931be92e3b09c1e70458fbbf1a446baef4f2f')
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $summary=[ordered]@{
        status='RECONSTRUCTED_I18_S7_SINGLE_PAIR_ONLY';role='USED_DEVELOPMENT';source_sha256=$hashes.source
        manifest_sha256=$previous.manifest_sha256;required_ledger_audit_lf_sha256=$auditHash
        identity_format='S7|GOLD|BUY_or_SELL|ZoneID|M5_bar_open_server_seconds'
        identity_origin='RECONSTRUCTED_FROM_CLOSED_BAR_AND_ACCEPTED_SIGNAL';magic_source='SIGNAL_AND_TRADE_REVIEW'
        order_or_deal_comment_used=$false;server_deal_magic_verified=$false;formal_setup_identity_persisted=$false
        independent_fee_field_verified=$false;restart_tested=$false;native_lock_tested=$false;promotion=$false
        months=[ordered]@{}
    }
    foreach($month in 'JUNE','AUG'){
        $stage="$month INPUTS"
        $root="candidates/Scalping_TB500_Scalping_SPREAD20_I18/runs/$month/"
        $hashes=[ordered]@{}
        $r38=$previous.months[$month]
        $n=$r38.completed
        $signals=@((Read-Input 'signals' '^[^/]+_SIGNAL_AUDIT\.csv$')|ConvertFrom-Csv)
        $reviews=@((Read-Input 'review' '^[^/]+_TRADE_REVIEW\.csv$')|ConvertFrom-Csv)
        $html=Read-Input 'report' '^[^/]+\.html$'
        $a=@(Read-Stream (Read-Input 'journal_2' '^journal_2\.log$'))
        $b=@(Read-Stream (Read-Input 'journal_3' '^journal_3\.log$'))
        foreach($role in 'review','report','journal_2','journal_3'){
            Require-Identity ($hashes[$role] -ceq $r38.source_sha256[$role])
        }
        Require-Identity ($a.Count -eq 9*$n -and ($a -join [char]10) -ceq ($b -join [char]10))
        $stage="$month JOURNAL"
        $byType=@{}
        foreach($tag in 'I15_ORDER_PREPARED','I15_ORDER_OUTCOME','TRADE_ENTRY','TRADE_OUTCOME','I9_SCALP_COMPLETE_NET'){
            $byType[$tag]=[Collections.Generic.List[object]]::new()
        }
        $native=@{};$cash=@{}
        foreach($event in $a){
            if($event -cmatch '^deal #(\d+) (buy|sell) ([0-9.]+) GOLD at ([0-9.]+) done \(based on order #(\d+)\)$'){
                $native.Add($Matches[1],@{side=$Matches[2];lots=$Matches[3];price=$Matches[4];order=$Matches[5]})
            }elseif($event -cmatch '^服务器成交确认：Strategy=Scalping M5 Deal=(\d+) Entry=([01]) Price=([0-9.]+) Volume=([0-9.]+) Profit=([-0-9.]+) Retcode=\d+$'){
                $cash.Add($Matches[1],@{leg=$Matches[2];price=$Matches[3];lots=$Matches[4];amount=$Matches[5]})
            }else{
                $fields=Parse-Fields $event
                $byType[$fields.kind].Add($fields)
            }
        }
        foreach($tag in $byType.Keys){Require-Identity ($byType[$tag].Count -eq $n)}
        Require-Identity ($native.Count -eq 2*$n -and $cash.Count -eq 2*$n)
        $prep=New-Index $byType.I15_ORDER_PREPARED 'ZoneID'
        $outcome=New-Index $byType.I15_ORDER_OUTCOME 'ZoneID'
        $entry=New-Index $byType.TRADE_ENTRY 'ZoneID'
        $exit=New-Index $byType.TRADE_OUTCOME 'PositionID'
        $complete=New-Index $byType.I9_SCALP_COMPLETE_NET 'entry_order'
        $signal=New-Index $signals 'ZoneID'
        $review=New-Index $reviews 'PositionID'
        $stage="$month REPORT"
        $inByOrder=@{};$outByDeal=@{}
        foreach($line in $html -split '\r?\n'){
            if(!$line.Contains('<td>GOLD</td>')){continue}
            $c=@([regex]::Matches($line,'<td[^>]*>([^<]*)</td>')|ForEach-Object {$_.Groups[1].Value})
            if($c.Count -eq 11){continue}
            Require-Identity ($c.Count -eq 13 -and $c[4] -cin 'in','out')
            $dealId=$c[1];$d=$native[$dealId];$f=$cash[$dealId]
            $net=(Amount $c[8])+(Amount $c[9])+(Amount $c[10])
            Require-Identity ($d.order -ceq $c[7] -and $d.side -ceq $c[3] -and $d.lots -ceq $c[5] -and
                $d.price -ceq $c[6] -and $f.lots -ceq $c[5] -and $f.price -ceq $c[6] -and (Amount $f.amount) -eq $net)
            $leg=@{order=$c[7];deal=$dealId;time=$c[0];side=$c[3];lots=$c[5];net=$net;commission=(Amount $c[8])}
            if($c[4] -ceq 'in'){
                Require-Identity ($f.leg -ceq '0')
                $inByOrder.Add($c[7],$leg)
            }else{
                Require-Identity ($f.leg -ceq '1')
                $outByDeal.Add($dealId,$leg)
            }
        }
        Require-Identity ($inByOrder.Count -eq $n -and $outByDeal.Count -eq $n)
        # For these archived single-pair runs, entry timestamps are unique within a month.
        # Require this, then check side, size, price, the recorded exit deal and review position.
        # The observed equality of position and entry order numbers is never a setup key.
        $inByTime=New-Index $inByOrder.Values 'time'
        $stage="$month CLOSED_BARS"
        $ids=[Collections.Generic.List[string]]::new()
        $links=[Collections.Generic.List[string]]::new()
        $positions=[Collections.Generic.HashSet[string]]::new()
        $usedEntries=[Collections.Generic.HashSet[string]]::new()
        $usedExits=[Collections.Generic.HashSet[string]]::new()
        $tot=0D;$openFees=0D;$closeFees=0D;$exitOnly=0D
        $flips=0;$positiveToLoss=0;$positiveToZero=0;$crossDay=0;$matchedPositionOrder=0
        $wins=0;$losses=0;$zeros=0;$callbackDifferent=0;$maxCallbackGap=0L
        foreach($s in $signals){
            Require-Identity ($s.Run -ceq $reviews[0].Run -and $s.Magic -ceq '26082152' -and $s.SOP -ceq 'Scalping M5' -and
                $s.Direction -cin 'BUY','SELL' -and $s.Accepted -cin 'YES','NO')
            $zone=$s.ZoneID
            if($s.Accepted -ceq 'NO'){
                Require-Identity (!$prep.ContainsKey($zone) -and !$outcome.ContainsKey($zone) -and !$entry.ContainsKey($zone))
                continue
            }
            $p=$prep[$zone];$o=$outcome[$zone];$e=$entry[$zone]
            $sign=if($s.Direction -ceq 'BUY'){1}else{-1}
            Require-Identity ($zone -cmatch '^SCALP_GOLD_(-?1)_(\d+)$')
            $created=[long]$Matches[2]
            Require-Identity ([int]$Matches[1] -eq $sign)
            $bar=Server-Second $p.ClosedM5Bar
            $decision=Server-Second $p.DecisionTime
            Require-Identity ($created -le $bar -and $bar%300 -eq 0 -and $decision -eq $bar+300 -and
                [long]$p.DecisionMsc -ge 1000*$decision -and [long]$p.DecisionMsc -lt 1000*($decision+1))
            Require-Identity ($s.RawCore -ceq 'YES' -and $s.GatePassed -ceq 'YES' -and $s.Time -ceq $p.DecisionTime -and
                $s.Direction -ceq $p.Direction -and $p.I18_ScalpSpreadCap -ceq '20' -and $s.SpreadPoints -ceq $p.I18_DecisionSpreadPoints -and
                [int]$s.SpreadPoints -le 20 -and (Amount $s.MarketEntry) -eq (Amount $p.RequestedEntry) -and
                (Amount $s.PlannedSLDistance) -eq $sign*((Amount $p.RequestedEntry)-(Amount $p.RequestedSL)) -and
                (Amount $s.PlannedTPDistance) -eq $sign*((Amount $p.RequestedTP)-(Amount $p.RequestedEntry)))
            Require-Identity ($o.RequestAccepted -ceq '1' -and $o.Mode -ceq $p.Mode -and $o.ClosedM5Bar -ceq $p.ClosedM5Bar)
            $key="S7|GOLD|$($s.Direction)|$zone|$bar"
            Require-Identity ($seen.Add($key))
            $ids.Add($key)
            $pos=$e.PositionID
            $r=$review[$pos];$x=$exit[$pos]
            Require-Identity ($positions.Add($pos) -and $e.SOP -ceq $s.SOP -and $x.SOP -ceq $s.SOP -and
                $r.Run -ceq $s.Run -and $e.Run -ceq $s.Run -and $x.Run -ceq $s.Run -and $r.Magic -ceq $s.Magic -and
                $r.ZoneID -ceq $zone -and $r.Direction -ceq $s.Direction -and $r.Volume -ceq $e.FinalLot -and
                $r.ExitTime -ceq $x.Time -and $r.ExitDeal -ceq $x.ExitDeal -and
                $r.EntryTime -ceq $p.DecisionTime)
            # I18 9265-67 logs callback TimeCurrent(), not the entry deal time.
            # Compare displayed seconds as an observation, never infer a millisecond fill delay.
            $clockGap=(Server-Second $e.Time)-(Server-Second $r.EntryTime)
            Require-Identity ($clockGap -ge 0 -and (Server-Second $e.Time) -le (Server-Second $r.ExitTime))
            if($clockGap -gt 0){$callbackDifferent++;$maxCallbackGap=[math]::Max($maxCallbackGap,$clockGap)}
            $inLeg=$inByTime[$r.EntryTime];$outLeg=$outByDeal[$x.ExitDeal]
            Require-Identity ($usedEntries.Add($inLeg.deal) -and $usedExits.Add($outLeg.deal) -and
                $inLeg.side.ToUpperInvariant() -ceq $s.Direction -and $inLeg.lots -ceq $r.Volume -and
                $native[$inLeg.deal].price -ceq $r.Entry -and $outLeg.time -ceq $r.ExitTime -and
                $outLeg.side -cne $inLeg.side -and $outLeg.lots -ceq $r.Volume -and $outLeg.net -eq (Amount $x.Profit))
            if($inLeg.order -ceq $pos){$matchedPositionOrder++}
            $net=$inLeg.net+$outLeg.net
            $last=Server-Second $r.ExitTime
            $c=$complete[$inLeg.order]
            Require-Identity ($c.complete_volume -ceq '1' -and [long]$c.final_close_server -eq $last -and
                (Amount $c.net) -eq $net -and (Amount $r.Profit) -eq $net -and [int]$c.class -eq [math]::Sign($net))
            if($r.EntryTime.Substring(0,10) -cne $r.ExitTime.Substring(0,10)){$crossDay++}
            if([math]::Sign($outLeg.net) -ne [math]::Sign($net)){$flips++}
            if($outLeg.net -gt 0 -and $net -lt 0){$positiveToLoss++}
            if($outLeg.net -gt 0 -and $net -eq 0){$positiveToZero++}
            if($net -gt 0){$wins++}elseif($net -lt 0){$losses++}else{$zeros++}
            $tot+=$net;$openFees+=$inLeg.commission;$closeFees+=$outLeg.commission;$exitOnly+=$outLeg.net
            $links.Add((@($key,$inLeg.order,$inLeg.deal,$pos,$outLeg.order,$outLeg.deal,$last,$net.ToString('F2',$inv)) -join '|'))
        }
        $stage="$month TOTALS"
        Require-Identity ($ids.Count -eq $n -and $positions.Count -eq $n -and $usedEntries.Count -eq $n -and $usedExits.Count -eq $n -and
            $crossDay -eq $r38.overnight_positions -and $wins -eq $r38.wins -and $losses -eq $r38.losses -and
            $zeros -eq $r38.zero -and $tot -eq (Amount $r38.net_usd) -and $openFees+$closeFees -eq (Amount $r38.commission_signed_usd))
        $ids.Sort([StringComparer]::Ordinal)
        $links.Sort([StringComparer]::Ordinal)
        $summary.months[$month]=[ordered]@{
            source_sha256=$hashes
            distinct_signal_zones=$signal.Count;rejected_zones_without_preparation=$signal.Count-$n
            closed_m5_trigger_keys=$ids.Count;accepted_requests=$outcome.Count
            distinct_linked_positions=$positions.Count;linked_entry_deals=$usedEntries.Count;linked_exit_deals=$usedExits.Count
            observed_position_number_equal_entry_order=$matchedPositionOrder
            callback_different_from_entry_second=$callbackDifferent;max_displayed_entry_second_gap=$maxCallbackGap
            overnight_positions=$crossDay;partial_fills_observed=0
            signal_keys_sha256=(Text-Digest ($ids -join [char]10))
            linked_chain_sha256=(Text-Digest ($links -join [char]10))
            entry_commission_usd=$openFees;exit_commission_usd=$closeFees;complete_net_usd=$tot
            wins=$wins;losses=$losses;zero=$zeros
            counterfactual_exit_leg_only=[ordered]@{
                sum_usd=$exitOnly;wrong_classes=$flips;positive_to_net_loss=$positiveToLoss;positive_to_net_zero=$positiveToZero
            }
        }
    }
    ($summary|ConvertTo-Json -Depth 7).Replace([string][char]13,'')
}catch{
    $why=if($_.Exception.Message -cmatch '^Invalid I18 identity evidence at \d+$'){$_.Exception.Message}else{'Malformed, duplicate, or missing evidence'}
    throw "I18 S7 $stage rejected at line $($_.InvocationInfo.ScriptLineNumber). $why"
}
