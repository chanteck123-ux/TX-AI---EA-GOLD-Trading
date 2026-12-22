#requires -Version 7.5
# Offline one-shot fault witness. June 2026 only. The reference is a separate R41 tester run.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Lab,[Parameter(Mandatory)][ValidatePattern('^[a-fA-F0-9]{64}$')][string]$PolicySha)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$Lab=(Resolve-Path -LiteralPath $Lab).Path
function Assert-Record([bool]$ok,[string]$msg){if(!$ok){throw "$msg at line $((Get-PSCallStack)[1].ScriptLineNumber)"}}
function Digest([string]$file){(Get-FileHash -LiteralPath $file).Hash.ToLowerInvariant()}
function Record([string]$file){Get-Content -LiteralPath $file -Raw | ConvertFrom-Json -AsHashtable -DateKind String}
function Canonical($obj){$obj|ConvertTo-Json -Depth 25 -Compress}
function Read-Money([string]$v){
    Assert-Record ($v -cmatch '^-?\d+\.\d{2}$') 'Cash precision'
    [decimal]::Parse($v,[cultureinfo]::InvariantCulture)
}
function Value-Of([string]$tag){
    $rows=[regex]::Matches($html,'<td[^>]*>'+[regex]::Escape($tag)+':</td>\s*<td[^>]*><b>([^<]+)</b></td>')
    Assert-Record ($rows.Count -eq 1) "Report $tag"
    $rows[0].Groups[1].Value
}
function Read-June([string]$rev,[string]$name,[string]$sha){
    $base="$Lab/$rev";$root="$base/native";$dir="$root/runs/JUNE";$build="$root/build"
    $p=Record "$base/policy.json"
    $b=Record "$build/BUILD.json"
    $r=Record "$dir/RUN.json"
    $id=$r.run_id
    $fault=$rev -ceq 'R44'
    $n=if($fault){1}else{38}
    Assert-Record ((Digest "$base/policy.json") -ieq $sha -and $p.id -ceq $rev -and $p.live -eq $false -and
        $p.scope -ceq 'S7_TESTER_ONLY' -and $p.candidate.expert -ceq $name -and
        (Canonical (Record "$dir/REGISTRATION.json")) -ceq (Canonical $p) -and
        (Digest "$base/Run-S7Study.ps1") -ieq $p.runner -and
        $p.runner -ieq 'CCD95A9AFCCB9D509D1DE851B18CBCABA1628F058208DCAD15D682D468672293') 'Policy or registered driver'
    foreach($step in 'Compile','JUNE'){
        $mark=Record "$root/$step.requested.json"
        Assert-Record ($mark.sha -ieq $sha -and $mark.step -ceq $step) 'Attempt binding'
    }
    if($fault){
        Assert-Record ($p.budget.native -eq 1 -and $p.months.Count -eq 1 -and
            !(Test-Path -LiteralPath "$root/AUG.requested.json")) 'Single study cell'
    }
    Assert-Record ($b.status -ceq 'COMPILE_PASS' -and $b.compiler_version -match '\.6410$' -and
        $b.compiler_sha256 -ieq $p.compiler -and $b.compile_log_sha256 -ieq (Digest "$build/compile.log") -and
        (Get-Content "$build/compile.log" -Raw).Contains('Result: 0 errors, 0 warnings') -and
        $b.source_sha256 -ieq $p.candidate.source_sha256 -and $b.source_sha256 -ieq (Digest "$build/$name.mq5") -and
        $b.ex5_sha256 -ieq (Digest "$build/$name.ex5") -and $r.source_sha256 -ieq $b.source_sha256 -and
        $r.ex5_sha256 -ieq $b.ex5_sha256 -and $r.terminal_sha256 -ieq $p.terminal -and
        $r.terminal_version -match '\.6410$' -and $r.candidate_id -ceq $name -and $r.case -ceq 'JUNE' -and
        $id -cmatch '^S7R41_S7_JUNE_[0-9a-f]{8}$') 'Build or executable binding'
    Assert-Record ($r.status -ceq 'NATIVE_REPORT_CREATED_PENDING_AUDIT' -and $r.configs_restored -eq $true -and
        $r.log_capture_complete -eq $true -and !$r.log_capture_anomalies.Count -and !$r.log_rotation_events -and
        $r.scenario.deposit -eq 500 -and $r.scenario.execution_delay_ms -eq 250 -and
        $r.scenario.from_date -ceq '2026.06.01' -and $r.scenario.to_date -ceq '2026.07.01' -and
        (Canonical $r.scenario) -ceq (Canonical $p.months.JUNE) -and
        (Canonical $r.scenario) -ceq (Canonical (Record "$dir/scenario.json"))) 'Scenario or incomplete run'
    $evidence=[ordered]@{policy=$sha.ToLowerInvariant();source=$b.source_sha256;ex5=$b.ex5_sha256;compile_log=$b.compile_log_sha256
        receipt=(Digest "$dir/RUN.json");capture=(Digest "$dir/LOG_CAPTURE.json");ini=(Digest "$dir/tester.ini")
        set=(Digest "$dir/effective.set");report=(Digest "$dir/$id.html")}
    Assert-Record ($evidence.ini -ieq $r.ini_sha256 -and $evidence.set -ieq $r.set_sha256 -and $evidence.report -ieq $r.report_sha256) 'INI, SET or report binding'
    $ini=Get-Content "$dir/tester.ini"
    foreach($required in @('Enabled=0','AllowLiveTrading=0','AllowDllImport=0',"Expert=$($r.expert)","ExpertParameters=$id.set",
            'Symbol=GOLD','Period=M5','Model=4','ExecutionMode=250','Optimization=0','ForwardMode=0','FromDate=2026.06.01',
            'ToDate=2026.07.01','Deposit=500','Currency=USD','Leverage=1:1000','UseLocal=1','UseRemote=0','UseCloud=0','ShutdownTerminal=1')){
        Assert-Record ($required -cin $ini) 'Native settings'
    }
    $set=Get-Content "$dir/effective.set"
    Assert-Record ($set.Count -eq 4 -and "InpAuditRunLabel=$id" -cin $set -and
        "InpSignalAuditFileName=$($id)_SIGNAL_AUDIT.csv" -cin $set -and "InpSignalFunnelFileName=$($id)_SIGNAL_FUNNEL.csv" -cin $set -and
        "InpTradeReviewFileName=$($id)_TRADE_REVIEW.csv" -cin $set) 'Audit-only SET'
    $html=Get-Content "$dir/$id.html" -Raw -Encoding Unicode
    Assert-Record ((Value-Of '专家') -ceq $name -and (Value-Of '交易总计') -eq [string]$n -and (Value-Of '总成交') -eq [string](2*$n) -and
        (Value-Of '期间') -ceq 'M5 (2026.06.01 - 2026.07.01)' -and (Value-Of '初始入金') -ceq '500.00' -and
        (Value-Of '货币') -ceq 'USD' -and (Value-Of '杠杆') -ceq '1:1000' -and (Value-Of '柱') -ceq '6023' -and
        (Value-Of '报价') -ceq '23679824' -and (Value-Of '质量历史') -ceq '100%真实报价' -and $html.Contains("InpAuditRunLabel=$id") -and
        $html.Contains('FxPro-MT5 Demo (Build 6410)') -and $r.expert.EndsWith("\$name.ex5",[StringComparison]::Ordinal)) 'HTML report coverage'
    $inputs=@([regex]::Matches($html,'<b>(Inp[^<]+)</b>')|ForEach-Object {$_.Groups[1].Value.Replace($id,'<run>')})
    $orders=@();$deals=@();$money=0D;$cashIn=0
    foreach($line in ($html -split '\r?\n')){
        if($line -cnotmatch '<td>\d{4}\.\d\d\.\d\d \d\d:\d\d:\d\d</td><td>\d+</td>'){continue}
        $cols=@([regex]::Matches($line,'<td[^>]*>([^<]*)</td>')|ForEach-Object {$_.Groups[1].Value})
        if($cols[3] -ceq 'balance'){Assert-Record ($cols[10] -ceq '500.00') 'Starting deposit';$cashIn++;continue}
        Assert-Record ($cols[2] -ceq 'GOLD' -and $cols[3] -cin 'buy','sell') 'Additional trade or cash flow'
        if($cols.Count -eq 11){
            Assert-Record ($cols[9] -ceq 'filled') 'Pending or rejected order'
            $orders+=($cols[0..9] -join '|')
        }else{
            Assert-Record ($cols.Count -eq 13 -and $cols[4] -cin 'in','out') 'Unexpected deal'
            $money+=(Read-Money $cols[8])+(Read-Money $cols[9])+(Read-Money $cols[10])
            Assert-Record (500D+$money -eq (Read-Money $cols[11])) 'Account balance'
            $deals+=($cols[0..11] -join '|')
        }
    }
    Assert-Record ($cashIn -eq 1 -and $orders.Count -eq 2*$n -and $deals.Count -eq 2*$n -and
        $money -eq (Read-Money (Value-Of '总净盈利')) -and ($fault -eq ($money -eq 0.02D))) 'Single completed trade versus reference'
    $trades=@(Import-Csv "$dir/$($id)_TRADE_REVIEW.csv")
    $signals=@(Import-Csv "$dir/$($id)_SIGNAL_AUDIT.csv")
    $passed=@($signals|Where-Object Accepted -CEQ 'YES')
    $allFunnels=@(Import-Csv "$dir/$($id)_SIGNAL_FUNNEL.csv")
    $funnel=@($allFunnels|Where-Object Magic -CEQ '26082152')
    Assert-Record (($allFunnels.Magic -join ',') -ceq '26082152,26082102,26082303' -and
        $funnel[0].SOP -ceq 'Scalping M5' -and
        !@($allFunnels|Where-Object {$_.Run -cne $id -or $_.EndTime -cne $funnel[0].EndTime -or
             ($_.Magic -cne '26082152' -and ($_.OrdersRequested -cne '0' -or $_.OrdersFilled -cne '0' -or $_.OrdersRejected -cne '0'))}).Count) 'Disabled strategies'
    foreach($label in 'SIGNAL_AUDIT','SIGNAL_FUNNEL','TRADE_REVIEW'){$evidence[$label]=Digest "$dir/$($id)_$label.csv"}
    Assert-Record ($trades.Count -eq $n -and $trades[0].Run -ceq $id -and $trades[0].PositionID -ceq '2' -and
        $trades[0].ExitDeal -ceq '3' -and $trades[0].Profit -ceq '0.02' -and $trades[0].Magic -ceq '26082152' -and
        $passed.Count -eq $n -and $passed[0].ZoneID -ceq $trades[0].ZoneID -and $passed[0].Run -ceq $id -and
        $funnel.Count -eq 1 -and $funnel[0].Run -ceq $id -and [int]$funnel[0].OrdersRequested -eq $n -and
        [int]$funnel[0].OrdersFilled -eq $n -and $funnel[0].OrdersRejected -ceq '0' -and $funnel[0].EndTime.StartsWith('2026.06.30')) 'Signal and trade chain'
    $capture=Record "$dir/LOG_CAPTURE.json";$streams=@{}
    Assert-Record ($capture.complete -eq $true -and !$capture.anomalies.Count -and !$capture.rotation_events.Count -and $capture.run_id -ceq $id) 'Log receipt'
    foreach($file in $capture.files){
        if($file.action -ceq 'UNCHANGED'){continue}
        Assert-Record ($file.captured_as -cmatch '^journal_\d+\.log$' -and $file.action -cin 'NEW','GREW' -and
            (Digest "$dir/$($file.captured_as)") -ieq $file.sha256) 'Captured log integrity'
        $journal=[IO.File]::ReadAllText("$dir/$($file.captured_as)")
        Assert-Record ($journal.Length -eq $file.captured_chars -or $journal.Length+1 -eq $file.captured_chars) 'Log byte order'
        $streams.Add($file.role,$journal)
        $evidence.Add($file.role,$file.sha256)
    }
    $events=@{}
    foreach($role in 'agent','tester'){
        $log=$streams[$role]
        Assert-Record ($log.Contains("InpAuditRunLabel=$id") -and $log.Contains("GOLD,M5: testing of Experts\$($r.expert) from 2026.06.01 00:00 to 2026.07.01 00:00 started with inputs:") -and
            $log.Contains('GOLD,M5 (FxPro-MT5 Demo): generating based on real ticks') -and $log.Contains('initial deposit 500.00 USD, leverage 1:1000') -and
            [regex]::Matches($log,'GOLD,M5: 23679824 ticks, 6023 bars generated\.[^\r\n]*Test passed').Count -eq 1 -and
            $log -notmatch '(?im)(absent|missing|discarded|discrepanc|generated instead|substitut|skipped)[^\r\n]{0,65}\bticks?\b|\bticks?\b[^\r\n]{0,65}(absent|missing|discarded|discrepanc|generated instead|substitut|skipped)') 'Real tick diagnostics'
        # A numeric run suffix may make the embedded S7R41_S7_JUNE_* look like a ledger event.
        $events[$role]=@([regex]::Matches($log,'(?<![A-Za-z0-9_])(?:R4[14]_[A-Z0-9_]+|I15_ORDER_PREPARED|I15_ORDER_OUTCOME|I15_EXIT_CONFIRMED|TRADE_ENTRY|TRADE_OUTCOME|I9_SCALP_COMPLETE_NET)\|[^\r\n]+')|ForEach-Object {$_.Value.TrimEnd().Replace($id,'<run>')})
    }
    Assert-Record (($events.agent -join [char]10) -ceq ($events.tester -join [char]10) -and
        $streams.agent.Contains('testing with execution delay 250 milliseconds') -and
        $streams.agent -match 'GOLD: history ticks synchronized from (\d{4}\.\d\d\.\d\d) to (\d{4}\.\d\d\.\d\d)' -and
        $Matches[1] -cle '2026.06.01' -and $Matches[2] -cge '2026.06.30' -and
        $streams.agent -match 'GOLD\s*:\s*real ticks begin from (\d{4}\.\d\d\.\d\d \d\d:\d\d:\d\d)' -and
        $Matches[1] -cle '2026.06.01 00:00:00') 'Agent and tester logs or price coverage'
    $first=[ordered]@{inputs=$inputs;orders=$orders[0..1];deals=$deals[0..1]
        trade=(Canonical $trades[0]).Replace($id,'<run>');accepted=(Canonical $passed[0]).Replace($id,'<run>')}
    foreach($tag in 'R41_INIT','R41_BIND','R41_CLOSED','I15_ORDER_PREPARED','I15_ORDER_OUTCOME','I15_EXIT_CONFIRMED','TRADE_ENTRY','TRADE_OUTCOME','I9_SCALP_COMPLETE_NET'){
        $rows=@($events.agent|Where-Object {$_.StartsWith($tag+'|',[StringComparison]::Ordinal)})
        Assert-Record ($rows.Count -gt 0 -and (!$fault -or $rows.Count -eq 1)) "Unexpected count $tag"
        $first[$tag]=$rows[0]
    }
    Assert-Record ($first.R41_INIT -ceq 'R41_INIT|ok=1|magic=26082152|selftest=PASS|bad=NONE' -and
        $first.R41_BIND -ceq 'R41_BIND|key=S7|GOLD|-1|SCALP_GOLD_-1_1780310400|1780311600|order=2|deal=2|ok=1|filled=1|rc=10009|status=BOUND' -and
        $first.R41_CLOSED -ceq 'R41_CLOSED|key=S7|GOLD|-1|SCALP_GOLD_-1_1780310400|1780311600|orders=2|day=2026.06.01|net_cents=2|class=WIN|day_w=1|day_l=0|day_z=0|setups=1' -and
        $first.deals[0] -ceq '2026.06.01 11:05:00|2|GOLD|sell|in|0.01|4495.70|2|-0.04|0.00|0.00|499.96' -and
        $first.deals[1] -ceq '2026.06.01 11:21:26|3|GOLD|buy|out|0.01|4495.60|3|-0.04|0.00|0.10|500.02') 'First completed key and net'
    $locked=@($signals|Where-Object {$_.Run -ceq $id -and $_.Time -cgt '2026.06.01 11:21:26' -and $_.Accepted -ceq 'NO' -and $_.RejectReason.Contains('DAILY_LEDGER_UNRESOLVED')})
    [ordered]@{first=$first;events=@($events.agent|Where-Object {$_ -cmatch '^R4[14]_'})
        denied=$locked.Count;denial_days=@($locked|ForEach-Object {$_.Time.Substring(0,10)}|Sort-Object -Unique)
        end_time=$funnel[0].EndTime;signals=$signals.Count;net=$money;evidence=$evidence}
}
$reference=Read-June 'R41' 'TB_S7_R41' '8A492FCD1D284F1F7C0DD1B33A2A8A05D1AEA5F5507C3225192E9121F08ECA88'
function Test-Chain($normal,$trial){
    Assert-Record ((Canonical $normal.first) -ceq (Canonical $trial.first)) 'Control vs fault first trade'
    Assert-Record ($normal.events.Count -eq 78 -and $normal.events[-1] -ceq 'R41_FINAL|bound=38|setups=38|win=14|loss=24|zero=0|net_cents=-2260|open_bindings=0|lock_days=0|unresolved=NONE|block_unresolved_calls=0|block_lock_calls=0' -and
        !$normal.denied -and $normal.net -eq -22.60D -and $trial.net -eq 0.02D -and $normal.end_time -ceq $trial.end_time) 'Normal case or coverage'
    $ev=$trial.events
    Assert-Record ($ev.Count -ge 8 -and $ev[0] -ceq $normal.first.R41_INIT -and $ev[1] -ceq $normal.first.R41_BIND -and
        $ev[2] -ceq $normal.first.R41_CLOSED) 'Initial setup'
    Assert-Record ($ev[3] -ceq 'R41_CHANGED|order=2|was=TEST_CORRUPT|now=2/0.01000000/0.01000000/0.01000000/2/1780312886/4T') 'Expected single changed signature'
    Assert-Record ($ev[4] -cmatch '^R41_STATE\|bad=DONE_CHANGED\|time=(2026\.06\.01 \d\d:\d\d:\d\d)$') 'Latched state'
    $at=$Matches[1]
    Assert-Record ($at -cge '2026.06.01 11:21:26' -and $ev[5] -ceq 'R41_BLOCK|reason=DAILY_LEDGER_UNRESOLVED|detail=DONE_CHANGED|day=2026.06.01|day_w=1|day_l=0') 'First denial'
    Assert-Record ($ev[6] -ceq "R44_INJECTION|ok=1|time=$at|pre_clean=1|order=2|allow1=0|reason1=DAILY_LEDGER_UNRESOLVED|allow2=0|reason2=DAILY_LEDGER_UNRESOLVED|stick=DONE_CHANGED|setups_before=1|setups_after=1|net_before=2|net_after=2|block_calls=2") 'Two denials, original count and cents'
    $day='2026.06.01';$days=@($day)
    for($i=7;$i -lt $ev.Count-1;$i++){
        Assert-Record ($ev[$i] -cmatch '^R41_BLOCK\|reason=DAILY_LEDGER_UNRESOLVED\|detail=DONE_CHANGED\|day=(2026\.06\.\d\d)\|day_w=0\|day_l=0$') 'Unexpected post-fault event'
        $next=$Matches[1]
        Assert-Record ($next -cgt $day -and $next -cle '2026.06.30') 'Day latch ordering'
        $day=$next;$days+=$day
    }
    Assert-Record ($ev[-1] -cmatch '^R41_FINAL\|bound=1\|setups=1\|win=1\|loss=0\|zero=0\|net_cents=2\|open_bindings=0\|lock_days=0\|unresolved=DONE_CHANGED\|block_unresolved_calls=(\d+)\|block_lock_calls=0$') 'End of month unresolved state'
    $total=[long]$Matches[1]
    Assert-Record ($total -gt 2 -and $total-2 -eq $trial.denied -and $day -ceq '2026.06.30' -and
        ($trial.denial_days -join ',') -ceq ($days -join ',')) 'Missing or inconsistent natural denials'
    [ordered]@{
        status='VERIFIED_ISOLATED_STICKY_HISTORY_FAULT';scope='S7_STANDALONE_TESTER_ONLY';version=6410
        symbol='GOLD';period='M5';month='2026-06';model=4;configured_delay_ms=250;initial_usd=500;leverage=1000
        ticks=23679824;bars=6023;real_ticks_reported=$true;coverage_independently_proved=$false
        actual_broker_history_mutated=$false;injected_field='FROZEN_IN_MEMORY_SIGNATURE'
        control_setups=38;first_complete_trade_identical=$true;first_net_cents=2;signature_changes=1;injections=1
        rejection='DAILY_LEDGER_UNRESOLVED';blocked_while_corrupt=$true;blocked_after_restore=$true
        final_reason='DONE_CHANGED';final_unresolved_calls=$total;injected_admission_calls=2
        subsequent_admission_calls=($total-2);signal_audit_denials=$trial.denied
        distinct_block_log_days=($ev.Count-7);last_block_log_day=$day;end_server=$trial.end_time
        later_orders=0;later_deals=0;later_bindings=0;later_settlements=0;final_setups=1;end_net_cents=2
        lock_threshold_exercised=$false;restart_tested=$false;formal_acceptance=$false;live=$false;score=$null;score_status='SCORE_TARGETS_UNSET'
        control_sha256=$normal.evidence;fault_sha256=$trial.evidence
    }
}
Assert-Record ($PolicySha -ieq '15C4F4309DFA7B0979DB1A56A9414CB64BBBA4C694AD173742C5137C9FFA4AE3') 'Unregistered policy'
$study=Read-June 'R44' 'TB_S7_R41_FAULT' $PolicySha
Test-Chain $reference $study|ConvertTo-Json -Depth 8
