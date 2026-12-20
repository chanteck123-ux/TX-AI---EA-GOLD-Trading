#requires -Version 7.5
# Reconcile independent price snapshots and trade events. No order functions.
param([Parameter(Mandatory)][string]$Lab,[ValidateSet('R9','R10')][string[]]$Build=@('R9','R10'),
      [ValidateSet('JUNE','AUG')][string[]]$Months=@('JUNE','AUG'))
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
. "$PSScriptRoot/Check-Protection.ps1"
function Confirm-ClockFact([bool]$ok,[string]$fact){if(!$ok){throw "Clock audit: $fact"}}
function Read-Keys($row){
    $map=@{}
    foreach($part in $row.detail.Split(';')){
        $v=$part.Split('=',2)
        if($v.Length -eq 2){$map.Add($v[0],$v[1])}
    }
    $map
}
$study=Get-Content "$PSScriptRoot/../headroom-policy.json" -Raw|ConvertFrom-Json
$out=[ordered]@{clock='Quote snapshots and DEAL_TIME_MSC';server_effective_ms=$null;months=[ordered]@{}}
foreach($rev in $Build){foreach($m in $Months){
    $id="T8_$($rev)_S4_$m"
    $dir="$Lab/eight_native/$rev/PRODUCTION/TB500_S4S8_V12/runs/$id"
    $r=Get-Content "$dir/verified.json" -Raw|ConvertFrom-Json
    $reg=Get-Content "$Lab/eight_native/ids/$id.json" -Raw|ConvertFrom-Json
    Confirm-ClockFact ($reg.build.source_commit -ceq $study.builds.$rev.local_source -and
        $reg.input_sha256 -ieq $study.builds.$rev.set -and $reg.queue_id -ceq $id -and
        $r.native_result_sha256 -ieq (Get-FileHash "$dir/native_result.json").Hash) 'identity'
    $p=Get-ProtectionReview $dir
    $meta=Get-Content "$dir/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
    $data=@{}
    foreach($stream in 'position_events','deal_times','complete_trades'){
        $name="audit/$($r.ea_run_id)_$stream.csv"
        Confirm-ClockFact ((Get-FileHash "$dir/$name").Hash -ieq $meta.evidence_sha256[$name]) $stream
        $data[$stream]=@(Import-Csv "$dir/$name")
    }
    $exits=@{};$closes=@{};$states=@{}
    foreach($t in $data.deal_times){$d=Read-Keys $t;if($d.entry -eq '1'){$exits.Add($d.position_id,$d)}}
    foreach($t in $data.complete_trades){$closes.Add($t.key,(Read-Keys $t))}
    $gaps=@();$local=@();$cases=@();$seen=0;$stale=0
    foreach($t in $data.position_events){
        $k=$t.key
        if($t.event -eq 'PROTECTION_REQUESTED'){
            $d=Read-Keys $t
            Confirm-ClockFact ($d.position_id -ceq $k -and $d.kind -eq '1' -and $d.quote_before_ok -eq '1' -and
                $d.quote_after_ok -eq '1' -and $d.time_basis -ceq 'TICK_MSC_LOCAL_MS_NOT_SERVER_EFFECT' -and
                $d.dir -cin '1','-1' -and $d.dir -ceq ($closes[$k].setup.Split('|')[2]) -and
                [decimal]::Parse($d.old_sl,[cultureinfo]::InvariantCulture) -gt 0 -and [decimal]::Parse($d.old_tp,[cultureinfo]::InvariantCulture) -gt 0 -and
                ([decimal]::Parse($d.sl,[cultureinfo]::InvariantCulture)-[decimal]::Parse($d.old_sl,[cultureinfo]::InvariantCulture))*[int]$d.dir -gt 0 -and
                [decimal]::Parse($d.bid_after,[cultureinfo]::InvariantCulture) -gt 0 -and [decimal]::Parse($d.ask_after,[cultureinfo]::InvariantCulture) -ge [decimal]::Parse($d.bid_after,[cultureinfo]::InvariantCulture) -and
                [decimal]::Parse($d.bid_before,[cultureinfo]::InvariantCulture) -gt 0 -and [decimal]::Parse($d.ask_before,[cultureinfo]::InvariantCulture) -ge [decimal]::Parse($d.bid_before,[cultureinfo]::InvariantCulture)) 'identity, prices and tightening'
            $gap=[long]$d.t_after_msc-[long]$d.t_before_msc
            Confirm-ClockFact ($gap -ge 0 -and [long]$d.send_local_ms -ge 0 -and [long]$d.t_before_msc -gt 0) 'quote timeline'
            $gaps+=$gap;$local+=[long]$d.send_local_ms
            if([long]$t.time_msc -ne [long]$d.t_before_msc){$stale++}
            $states.Add($k,$d)
        }elseif($t.event -in 'MANAGEMENT_CONFIRMED','MANAGEMENT_ENDED_POSITION_CLOSED' -and $states.ContainsKey($k)){
            $d=$states[$k]
            $states.Remove($k)
            if($t.event -eq 'MANAGEMENT_CONFIRMED'){
                Confirm-ClockFact ($d.same_position_after -eq '1' -and $d.sl_after -ceq $d.sl -and $d.retcode -eq '10009') 'observed position'
                $seen++
            }else{
                $e=$exits[$k];$c=$closes[$k]
                Confirm-ClockFact ($d.same_position_after -eq '0' -and $d.sl_after -ceq 'NA' -and
                    $d.send_return -eq '0' -and $d.retcode -eq '3' -and $e.position_match -eq '1' -and
                    [long]$e.deal_time_msc -ge [long]$d.t_before_msc) 'closed reconciliation'
                $cases+=[ordered]@{position=[int]$k;direction=[int]$d.dir;retcode=[int]$d.retcode;last_error=[int]$d.send_last_error
                    old_sl=[decimal]::Parse($d.old_sl,[cultureinfo]::InvariantCulture);old_tp=[decimal]::Parse($d.old_tp,[cultureinfo]::InvariantCulture);requested_sl=[decimal]::Parse($d.sl,[cultureinfo]::InvariantCulture)
                    quote_before_msc=[long]$d.t_before_msc;quote_after_msc=[long]$d.t_after_msc
                    exit_msc=[long]$e.deal_time_msc;exit_server=$e.deal_time_msc_server_text
                    exit_minus_before_ms=([long]$e.deal_time_msc-[long]$d.t_before_msc)
                    after_minus_exit_ms=([long]$d.t_after_msc-[long]$e.deal_time_msc)
                    exit_reason=[int]$c.exit_reason;net_usd=[decimal]::Parse($c.net,[cultureinfo]::InvariantCulture);modification_confirmed=$false}
            }
        }
    }
    Confirm-ClockFact (!$states.Count -and $gaps.Count -eq $p.protection_requests -and $seen -eq $p.protection_confirmed -and
        $cases.Count -eq $p.closed_without_modification_confirmation) 'coverage'
    $out.months[$id]=[ordered]@{requests=$gaps.Count;confirmed_same_ticket_and_sl=$seen;closed_instead=$cases
        pre_quote_differs_from_cache=$stale;quote_gap_ms=@(($gaps|Measure-Object -Minimum).Minimum,($gaps|Measure-Object -Maximum).Maximum)
        machine_elapsed_ms=@(($local|Measure-Object -Minimum).Minimum,($local|Measure-Object -Maximum).Maximum)}
}}
$out|ConvertTo-Json -Depth 8
