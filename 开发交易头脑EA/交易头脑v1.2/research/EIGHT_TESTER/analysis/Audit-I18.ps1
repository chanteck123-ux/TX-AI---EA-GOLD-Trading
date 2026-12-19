#requires -Version 7.5
# Offline compatibility only. Reads the extracted I18 package and the TB8 study.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Package,
      [string]$Study='')
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$where=0
$phase='BINDING'
$sid='-'
$month='-'
function Check([bool]$valid){if(!$valid){$script:where=(Get-PSCallStack)[1].ScriptLineNumber;throw 'Archive mismatch'}}
function Sha([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function Verified([string]$rel){
    $p=Join-Path $Package $rel
    Check ($index.ContainsKey($rel) -and (Sha $p) -ceq $index[$rel])
    $p
}
function Json([string]$rel){Get-Content -LiteralPath (Verified $rel) -Raw|ConvertFrom-Json -AsHashtable}
function Detail($row){
    $d=@{}
    foreach($kv in $row.detail.Split(';')){
        $parts=$kv.Split('=',2)
        if ($parts.Length -eq 2){Check (!$d.ContainsKey($parts[0]));$d[$parts[0]]=$parts[1]}
    }
    $d
}
function Money([string]$raw){[decimal]::Parse($raw,[cultureinfo]::InvariantCulture)}
function Epoch([string]$s){
    [DateTimeOffset]::ParseExact($s,'yyyy.MM.dd HH:mm:ss',[cultureinfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal).ToUnixTimeSeconds()
}
function Record([string]$id,[long]$enter,[long]$exit){
    Check ($id -cmatch '^[1-9][0-9]*$' -and !$closed.ContainsKey($id) -and $enter -le $exit)
    $closed[$id]=$true
    $events.Add(@{time=$enter;delta=1})
    $events.Add(@{time=$exit;delta=-1})
}
try{
    if(!$Study){$Study=Join-Path $PSScriptRoot '../study.json'; if(!(Test-Path -LiteralPath $Study)){$Study=Join-Path $PSScriptRoot '../eight-policy.json'}}
    $manifest=Join-Path $Package 'SHA256SUMS_I18.txt'
    $fingerprint=Sha $manifest
    Check ($fingerprint -ceq 'a86b891e2a468f192cb9c1bf416e5e5a1c1c6646cb91c45e9861f8a53e8fa1dd')
    Check ((Sha $Study) -ceq '784632eec52efb7e268f1c13b2ca03bda0d46f7c828b5e6b4ea051ad317ccaf5')
    $plan=Get-Content -LiteralPath $Study -Raw|ConvertFrom-Json -AsHashtable
    $index=@{}
    foreach($line in [IO.File]::ReadLines($manifest)){
        Check ($line -cmatch '^([a-f0-9]{64})  (.+)$')
        $index.Add($Matches[2],$Matches[1])
    }
    $economics=Import-Csv -LiteralPath (Verified 'results/CODEX_RAW_COMPARISON_I18.csv')
    $selected=Json 'CURRENT_RESEARCH_SELECTION_I18.json'
    Check ($selected.Count -eq 7)
    $router=@{}
    foreach($n in 1..8){$router.Add([long]$plan.magic_map["S$n"],"S$n")}
    $routes=foreach($n in 1..7){
        $phase='SOURCE'
        $sid="S$n"
        $month='-'
        $sel=$selected[$n-1]
        $base=$sel.relative_directory
        $name=$sel.candidate_id
        $mq=Verified "$base/$name.mq5"
        $ex=Verified "$base/$name.ex5"
        $log=Verified "$base/compile.log"
        Check ((Sha $mq) -ceq $sel.source_sha256 -and (Sha $ex) -ceq $sel.ex5_sha256 -and (Sha $log) -ceq $sel.compile_log_sha256)
        $code=Get-Content -LiteralPath $mq -Raw
        $be=$null
        if($n -lt 7){
            Check ($sel.sid -ceq $sid -and $sel.role -ceq 'BASELINE_RETAINED')
            Check ($code -cmatch 'long g_magics\[6\]=\{([\d,]+)\};')
            $magic=[long]$Matches[1].Split(',')[$n-1]
            Check ($code -cmatch 'int g_slots\[6\]=\{([\d,]+)\};')
            $slots=[int]$Matches[1].Split(',')[$n-1]
            Check ($code.Contains('req.magic=g_magics[s.sid]') -and $code.Contains('g_active[s.sid]>=g_slots[s.sid]'))
            Check ($code.Contains("input bool Inp$sid=true;") -and $code -cmatch "input double InpRisk$sid=([0-9.]+);")
            Check ((Money $Matches[1]) -eq $sel.risk_pct)
            if ($code.Contains('input bool InpUseBreakEven=true;')){
                Check ($code.Contains("input int InpManagedEngine=$n;") -and $code -cmatch 'input double InpBETriggerR=([0-9.]+);')
                $be=Money $Matches[1]
            }
            $basis='STRATEGY_ID_WITH_SOURCE_AND_SET'
        }else{
            Check ($sel.sid -ceq 'Scalping' -and $sel.role -ceq 'DEVELOPMENT_BEST_CANDIDATE_ONLY')
            Check ($code -cmatch 'input long\s+InpScalpMagic\s*=\s*(\d+);')
            $magic=[long]$Matches[1]
            Check ($code -cmatch 'input int\s+InpScalpMaxOpenPositions\s*=\s*(\d+);')
            $slots=[int]$Matches[1]
            Check ($code -cmatch 'InpTotalMaxOpenPositions\s*=\s*1;' -and $code -cmatch 'InpEnableScalpingM5\s*=\s*true;' -and
                $code -cmatch 'InpEnableIntradayM30\s*=\s*false;' -and $code -cmatch 'InpEnableSwingD1\s*=\s*false;' -and
                $code.Contains('return wins>=6 || losses>=6;'))
            Check ($code -cmatch 'input double\s+InpScalpRiskPercent\s*=\s*([0-9.]+);')
            Check ((Money $Matches[1]) -eq $sel.risk_pct -and $code -cmatch 'InpScalpMaxSpreadPoints\s*=\s*20;')
            $basis='TRADE_REVIEW_MAGIC_AND_VERIFIED_POSITION'
        }
        Check ($router[$magic] -ceq $sid -and $slots -eq $plan.slots[$n-1])
        $runs=foreach($month in 'JUNE','AUG'){
            $phase='RECEIPT'
            $sub=if($n -eq 7){"candidates/Scalping_$name/runs/$month"}else{"baseline_runs/$sid/$month"}
            $receipt=if($n -eq 7){"$sub/RUN.json"}else{"$sub/native_result.json"}
            $r=Json $receipt
            $set=Verified "$sub/effective.set"
            $sc=$r.scenario
            $dates=if($month -eq 'JUNE'){'2026.06.01/2026.07.01'}else{'2026.08.01/2026.09.01'}
            Check (("$($sc.from_date)/$($sc.to_date)" -ceq $dates) -and $sc.execution_delay_ms -eq 250 -and $sc.model -eq 4 -and
                   $sc.symbol -ceq 'GOLD' -and $sc.currency -ceq 'USD' -and $sc.deposit -eq 500 -and $sc.leverage -eq 1000 -and
                   $r.configs_restored -eq $true -and $r.ex5_sha256 -ceq $sel.ex5_sha256 -and $r.set_sha256 -ceq (Sha $set))
            $config=Get-Content -LiteralPath $set
            $net=[decimal]0
            $closed=@{}
            $events=[Collections.Generic.List[object]]::new()
            $lockDays=$null
            $dealCount=$null
            if($n -lt 7){
                $phase='ENGINE_BINDING'
                $src=Json "$sub/source_manifest.json"
                Check ($r.status -ceq 'COMPLETE' -and $src.sha256 -ceq $r.source_sha256 -and $src.files["$name.mq5"] -ceq $sel.source_sha256)
                foreach($k in 1..6){
                    $flag=($k -eq $n).ToString().ToLowerInvariant()
                    Check (@($config|Where-Object {$_ -cmatch "^InpS$k="}).Count -eq 1 -and "InpS$k=$flag" -cin $config)
                }
                Check (@($config|Where-Object {$_ -match '^Inp(UseBreakEven|ManagedEngine|RiskS[1-6]|BETriggerR)='}).Count -eq 0)
                $phase='DEALS'
                $book=@{}
                $tickets=@{}
                foreach($which in 'deals','complete_trades'){
                    $f="audit/$($r.run_id)_$which.csv"
                    $file=Verified "$sub/$f"
                    Check ((Sha $file) -ceq $r.evidence_sha256[$f])
                    foreach($row in (Import-Csv -LiteralPath $file)){
                        Check ($row.run_id -ceq $r.run_id -and $row.strategy_id -ceq $router[$magic])
                        $d=Detail $row
                        $id=$d.position_id
                        if($which -ceq 'deals'){
                            Check ($row.event -ceq 'DEAL' -and $d.entry -cin '0','1' -and [decimal]$d.volume -gt 0)
                            $tickets.Add($d.deal_ticket,$true)
                            if(!$book.ContainsKey($id)){$book[$id]=@{}}
                            $book[$id].Add($d.entry,$d)
                        }else{
                            Check ($row.event -ceq 'CLOSED' -and $book[$id].Count -eq 2)
                            $inDeal=$book[$id]['0']
                            $outDeal=$book[$id]['1']
                            Check ([decimal]$inDeal.volume -eq [decimal]$outDeal.volume -and [decimal]$d.volume -eq [decimal]$inDeal.volume -and
                                 (Money $d.net) -eq ((Money $inDeal.net)+(Money $outDeal.net)))
                            $net+=Money $d.net
                            Record $id $d.entry_time $d.exit_time
                        }
                    }
                }
                $dealCount=$tickets.Count
                Check ($closed.Count -eq $book.Count -and $closed.Count*2 -eq $dealCount)
            }else{
                $phase='S7_BINDING'
                Check ($r.source_sha256["$name.mq5"] -ceq $sel.source_sha256 -and $r.candidate_id -ceq $name)
                Check (@($config|Where-Object {$_ -notmatch '^Inp(AuditRunLabel|SignalAuditFileName|SignalFunnelFileName|TradeReviewFileName)='}).Count -eq 0)
                $m=if($month -eq 'AUG'){'AUGUST'}else{'JUNE'}
                $v=Json "evidence_retained/verifications/Scalping/VERIFICATION_S20_$($m)_DELAY250.json"
                $j=$v.jobs[0]
                Check ($v.status.StartsWith('PASS_') -and $j.status -ceq 'NATIVE_SOURCE_DEFAULTS_AND_ACCOUNTING_VERIFIED' -and
                     $j.run_id -ceq $r.run_id -and $j.daily_control.status -ceq 'PASS_OBSERVED_NATIVE_DAILY_NET6_6')
                $phase='S7_REVIEW'
                $fileName="$($r.run_id)_TRADE_REVIEW.csv"
                $file=Verified "$sub/$fileName"
                Check ((Sha $file) -ceq $j.run_evidence_sha256[$fileName])
                $verified=@{}
                foreach($p in $j.positions){$verified.Add([string]$p.position_id,$p)}
                $days=@{}
                foreach($row in (Import-Csv -LiteralPath $file)){
                    $p=$verified[$row.PositionID]
                    Check ($row.Run -ceq $r.run_id -and $router[[long]$row.Magic] -ceq $sid -and $row.SOP -ceq 'Scalping M5' -and
                        $row.EntryTime -ceq $p.entry -and $row.ExitTime -ceq $p.exit -and [decimal]$row.Volume -eq [decimal]$p.volume -and
                        [math]::Abs([double]$row.Profit-[double]$p.net) -lt 1e-7)
                    $net+=Money $row.Profit
                    Record $row.PositionID (Epoch $p.entry) (Epoch $p.exit)
                    $date=$p.exit.Substring(0,10)
                    if(!$days.ContainsKey($date)){$days[$date]=@{wins=0;losses=0;zero=0}}
                    if($p.net -gt 1e-7){$days[$date].wins++}elseif($p.net -lt -1e-7){$days[$date].losses++}else{$days[$date].zero++}
                }
                Check ($closed.Count -eq $verified.Count -and $closed.Count -eq $j.daily_control.complete_events)
                $phase='S7_DAY'
                $lockDays=0
                foreach($day in $days.Keys){
                    $observed=$j.daily_control.server_days[[string](Epoch "$day 00:00:00")]
                    foreach($k in 'wins','losses','zero'){Check ($days[$day][$k] -eq $observed[$k])}
                    if($observed.wins -ge 6 -or $observed.losses -ge 6){$lockDays++}
                }
            }
            $phase='HISTORICAL_TOTALS'
            $old=@($economics|Where-Object {$_.strategy -ceq $sel.sid -and $_.month -ceq $month})
            $prefix=if($n -eq 7){'candidate'}else{'base'}
            Check ($old.Count -eq 1 -and $closed.Count -eq [int]$old[0]."${prefix}_complete_positions" -and
                [math]::Abs((Money $old[0]."${prefix}_net_usd")-$net) -lt 0.0000001)
            $phase='SLOTS'
            $active=0;$peak=0;$ambiguous=0
            foreach($group in ($events|Group-Object time|Sort-Object {[long]$_.Name})){
                $opens=@($group.Group|Where-Object delta -eq 1).Count
                if($opens -gt 0 -and $opens -lt $group.Count){$ambiguous++}
                $active+=2*$opens-$group.Count
                Check ($active -ge 0)
                $peak=[math]::Max($active,$peak)
            }
            Check ($active -eq 0 -and $peak -le $slots -and $closed.Count -gt 0)
            [ordered]@{month=$month;receipt_sha256=$index[$receipt];positions=$closed.Count;deal_rows=$dealCount
                historical_net_usd=$net;end_of_second_peak=$peak;mixed_seconds=$ambiguous;s7_threshold_days=$lockDays}
        }
        [ordered]@{sid=$sid;candidate=$name;magic=$magic;slots=$slots;basis=$basis;source_sha256=$sel.source_sha256
            ex5_sha256=$sel.ex5_sha256;original_risk_pct=$sel.risk_pct;s1_to_s6_be_trigger_r=$be;runs=$runs}
    }
    [ordered]@{scope='I18_ARCHIVE_ONLY';status='MATCHED_STATIC_ROUTES_AND_ARCHIVED_ROWS';manifest_sha256=$fingerprint
        frozen_map_v2=$plan.map_sha256;routes=$routes;new_backtests=0;integrated_runtime_verified=$false;restart_verified=$false
        partial_fill_verified=$false;score=$null;score_status='SCORE_TARGETS_UNSET'}|ConvertTo-Json -Depth 9
}catch{
    [ordered]@{status='REJECTED';sid=$sid;month=$month;phase=$phase;line=$_.InvocationInfo.ScriptLineNumber;test=$where}|ConvertTo-Json -Compress
    exit 1
}
