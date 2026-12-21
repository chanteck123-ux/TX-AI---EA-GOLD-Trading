#requires -Version 7.5
# Offline only. Compare I18 (6230), unchanged source on 6410 and a separately registered 6410 study.
# Single-entry, single-exit research samples only. Never treats a ticket or a comment as a Setup.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Package,
    [string]$AuditDir=$PSScriptRoot,
    [string]$Control,[string]$ControlPolicySha,
    [string]$Study,[string]$PolicySha,
    [ValidateSet('JUNE','AUG')][string[]]$Month=@('JUNE','AUG'),
    [switch]$BaselineOnly
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$inv=[cultureinfo]::InvariantCulture
$stage='PRECHECK'
function Confirm-Evidence([bool]$ok,[string]$why='Evidence mismatch'){
    if(!$ok){throw "$why (line $((Get-PSCallStack)[1].ScriptLineNumber))"}
}
function Hash-Bytes([byte[]]$b){[Convert]::ToHexStringLower([Security.Cryptography.SHA256]::HashData($b))}
function Hash-Text([string]$s){Hash-Bytes ([Text.Encoding]::UTF8.GetBytes($s.Replace([string][char]13,'')))}
function Hash-File([string]$path){(Get-FileHash -LiteralPath $path).Hash.ToLowerInvariant()}
function Ordered-Hash($rows){Hash-Text ($rows -join [char]10)}
function Read-Json([string]$s){$s|ConvertFrom-Json -AsHashtable -DateKind String}
function Parse-Amount([string]$s){
    [decimal]::Parse($s.Replace(' ',''),[Globalization.NumberStyles]::Float,$inv)
}
function Server-Second([string]$s){
    $dt=[datetime]::ParseExact($s,'yyyy.MM.dd HH:mm:ss',$inv)
    [long](($dt.Ticks-[datetime]::UnixEpoch.Ticks)/[timespan]::TicksPerSecond)
}
function Read-RecordFile([string]$file,[string]$role,[string]$expected=''){
    Confirm-Evidence ($file -cmatch '^[a-zA-Z0-9_.-]+$')
    $bytes=[IO.File]::ReadAllBytes((Join-Path $folder $file))
    $hash=Hash-Bytes $bytes
    if($arm -ceq 'I18'){Confirm-Evidence ($hash -ceq $manifest[$relative+$file]) 'I18 manifest'}
    if($expected){Confirm-Evidence ($hash -ieq $expected) 'Receipt hash'}
    $hashes.Add($role,$hash)
    if($bytes.Length -gt 2 -and $bytes[0] -eq 255 -and $bytes[1] -eq 254){
        return [Text.Encoding]::Unicode.GetString($bytes,2,$bytes.Length-2)
    }
    [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff)
}
function Read-Build([string]$root,[string]$sha,[string]$label){
    Confirm-Evidence ($sha -match '^[a-fA-F0-9]{64}$' -and (Hash-File "$root/policy.json") -ieq $sha) 'Registration'
    $policy=Read-Json ([IO.File]::ReadAllText("$root/policy.json"))
    $name=$policy.candidate.expert
    Confirm-Evidence ($policy.scope -ceq 'S7_TESTER_ONLY' -and $policy.live -eq $false -and $name -cmatch '^TB_S7_R41[A-Z0-9_]*$' -and
        $policy.runner -ieq (Hash-File "$root/Run-S7Study.ps1")) 'Runner scope'
    $dir="$root/native/build"
    $proof=Read-Json ([IO.File]::ReadAllText("$dir/BUILD.json"))
    $req=Read-Json ([IO.File]::ReadAllText("$root/native/Compile.requested.json"))
    Confirm-Evidence ($req.sha -ieq $sha -and $req.step -ieq 'Compile' -and $proof.status -ceq 'COMPILE_PASS' -and
        $proof.compiler_sha256 -ieq $policy.compiler -and $proof.compiler_version -match '\.6410$' -and
        $proof.compile_log_sha256 -ieq (Hash-File "$dir/compile.log") -and
        ([IO.File]::ReadAllText("$dir/compile.log")).Contains('Result: 0 errors, 0 warnings') -and
        $proof.source_sha256 -ieq $policy.candidate.source_sha256 -and $proof.source_sha256 -ieq (Hash-File "$dir/$name.mq5") -and
        $proof.ex5_sha256 -ieq (Hash-File "$dir/$name.ex5")) 'Build evidence'
    if($label -ceq 'CONTROL'){
        Confirm-Evidence ($proof.source_sha256 -ieq $identity.source_sha256 -and $policy.id -ceq 'R41_BASE') 'I18 source changed'
    }else{
        $allowed=@{
            R41='8A492FCD1D284F1F7C0DD1B33A2A8A05D1AEA5F5507C3225192E9121F08ECA88'
            R43='F686C33DF56BBE7609D89728115CDA90BC89A8A5B1E5124D8FA11D931FAB3996'
        }
        Confirm-Evidence ($allowed.ContainsKey($policy.id) -and $sha -ieq $allowed[$policy.id] -and $proof.source_sha256 -ine $identity.source_sha256 -and
            $policy.control_policy -ieq '6EF8AB8F18E3D5B93CEF1D5E86E1E6AF81840B6FFC1B9432F630D3AFCA4EADC0' -and
            (!$Control -or $policy.control_policy -ieq $ControlPolicySha)) 'R41 policy and control'
    }
    [ordered]@{label=$label;root=$root;expert=$name;policy=$policy;proof=$proof;sha=$sha.ToLowerInvariant()}
}
function Read-Tag([string]$label){
    $rx='<td[^>]*>'+[regex]::Escape($label)+':</td>\s*<td[^>]*><b>([^<]+)</b></td>'
    $all=[regex]::Matches($html,$rx)
    Confirm-Evidence ($all.Count -eq 1) "Missing or duplicate $label"
    $all[0].Groups[1].Value
}
function Read-Fields([string]$s){
    $v=$s.Split('|');$obj=@{event=$v[0]}
    for($i=1;$i -lt $v.Length;$i++){
        $pair=$v[$i].Split('=',2)
        Confirm-Evidence ($pair.Count -eq 2)
        $obj.Add($pair[0],$pair[1])
    }
    $obj
}
function Filter-Events([string]$s,[string]$pattern){
    foreach($m in [regex]::Matches($s,"(?:$pattern)\|[^\r\n]+")){$m.Value.TrimEnd()}
}
function Read-Run($spec,[string]$m){
    $arm=$spec.label
    $script:stage="$m $arm RECEIPTS"
    $hashes=[ordered]@{}
    $relative="candidates/Scalping_TB500_Scalping_SPREAD20_I18/runs/$m/"
    $folder=if($arm -ceq 'I18'){Join-Path $Package $relative}else{Join-Path $spec.root "native/runs/$m"}
    $start=if($m -ceq 'JUNE'){'2026.06.01'}else{'2026.08.01'}
    $end=if($m -ceq 'JUNE'){'2026.07.01'}else{'2026.09.01'}
    $run=Read-Json (Read-RecordFile 'RUN.json' 'run')
    $id=$run.run_id
    $build=$run.terminal_version.Split('.')[-1]
    Confirm-Evidence ($run.status -ceq 'NATIVE_REPORT_CREATED_PENDING_AUDIT' -and $run.configs_restored -eq $true -and
        $run.log_capture_complete -eq $true -and $run.log_capture_anomalies.Count -eq 0 -and $run.log_rotation_events -eq 0 -and
        $run.scenario.from_date -ceq $start -and $run.scenario.to_date -ceq $end -and $run.scenario.execution_delay_ms -eq 250 -and
        $run.scenario.deposit -eq 500 -and $id -cmatch '^[a-zA-Z0-9_]+$') 'Run receipt'
    $expert=$spec.expert
    if($arm -ceq 'I18'){
        Confirm-Evidence ($build -ceq '6230' -and $run.source_sha256["$expert.mq5"] -ceq $identity.source_sha256) 'Reference source'
        $sourceSha=$identity.source_sha256
    }else{
        $sourceSha=$run.source_sha256
        $request=Read-Json ([IO.File]::ReadAllText("$($spec.root)/native/$m.requested.json"))
        $reg=Read-Json (Read-RecordFile 'REGISTRATION.json' 'registration')
        $scenario=Read-Json (Read-RecordFile 'scenario.json' 'scenario')
        Confirm-Evidence ($request.step -ceq $m -and $request.sha -ieq $spec.sha -and
            ($reg|ConvertTo-Json -Depth 25 -Compress) -ceq ($spec.policy|ConvertTo-Json -Depth 25 -Compress) -and
            ($scenario|ConvertTo-Json -Depth 25 -Compress) -ceq ($reg.months[$m]|ConvertTo-Json -Depth 25 -Compress) -and
            ($scenario|ConvertTo-Json -Depth 25 -Compress) -ceq ($run.scenario|ConvertTo-Json -Depth 25 -Compress) -and
            $run.candidate_id -ceq $expert -and $run.case -ceq $m -and $build -ceq '6410' -and
            $run.terminal_sha256 -ieq $reg.terminal -and $run.ex5_sha256 -ieq $spec.proof.ex5_sha256 -and
            $sourceSha -ieq $spec.proof.source_sha256 -and $id -cmatch "^S7R41_S7_$($m)_[0-9a-f]{8}$") 'Study receipt'
    }
    $ini=Read-RecordFile 'tester.ini' 'ini' $run.ini_sha256
    $set=Read-RecordFile 'effective.set' 'set' $run.set_sha256
    $html=Read-RecordFile "$id.html" 'report' $run.report_sha256
    $parts=$ini.Trim().Split('[Tester]')
    Confirm-Evidence ($parts.Count -eq 2 -and $run.expert.EndsWith("\$expert.ex5",[StringComparison]::Ordinal)) 'INI'
    $tester=@{}
    foreach($line in $parts[1].Trim() -split '\r?\n'){$kv=$line.Split('=',2);$tester.Add($kv[0],$kv[1])}
    $required=@{Expert=$run.expert;ExpertParameters="$id.set";Symbol='GOLD';Period='M5';Model='4';ExecutionMode='250';Optimization='0'
        FromDate=$start;ToDate=$end;ForwardMode='0';Deposit='500';Currency='USD';Leverage='1:1000';UseLocal='1';UseRemote='0';UseCloud='0';Visual='0';ShutdownTerminal='1'}
    foreach($k in $required.Keys){Confirm-Evidence ($tester[$k] -ceq $required[$k]) 'Tester parameter'}
    foreach($line in 'Enabled=0','AllowLiveTrading=0','AllowDllImport=0'){Confirm-Evidence ($line -cin ($parts[0] -split '\r?\n')) 'Safety'}
    $setLines=$set.Trim() -split '\r?\n'
    Confirm-Evidence ($setLines.Count -eq 4 -and "InpAuditRunLabel=$id" -cin $setLines -and
        "InpTradeReviewFileName=$($id)_TRADE_REVIEW.csv" -cin $setLines -and
        "InpSignalAuditFileName=$($id)_SIGNAL_AUDIT.csv" -cin $setLines -and
        "InpSignalFunnelFileName=$($id)_SIGNAL_FUNNEL.csv" -cin $setLines) 'Study SET'
    $script:stage="$m $arm LOGS"
    $capture=Read-Json (Read-RecordFile 'LOG_CAPTURE.json' 'log_capture')
    Confirm-Evidence ($capture.complete -eq $true -and $capture.run_id -ceq $id -and $capture.anomalies.Count -eq 0 -and
        $capture.rotation_events.Count -eq 0) 'Log capture'
    $logs=@{}
    foreach($f in $capture.files){
        if($f.action -ceq 'UNCHANGED'){continue}
        Confirm-Evidence ($f.captured_as -cmatch '^journal_\d+\.log$' -and $f.captured_chars -gt 0 -and $f.action -cin 'NEW','GREW') 'Log boundary'
        $s=Read-RecordFile $f.captured_as $f.role $f.sha256
        Confirm-Evidence ($s.Length -eq $f.captured_chars -or $s.Length+1 -eq $f.captured_chars) 'Log length'
        $logs.Add($f.role,$s)
    }
    $tickLines=@()
    foreach($role in 'agent','tester'){
        $journal=$logs[$role]
        Confirm-Evidence ($journal.Contains("InpAuditRunLabel=$id") -and
            $journal.Contains("GOLD,M5: testing of Experts\$($run.expert) from $start 00:00 to $end 00:00 started with inputs:") -and
            $journal.Contains('GOLD,M5 (FxPro-MT5 Demo): generating based on real ticks') -and
            $journal.Contains('initial deposit 500.00 USD, leverage 1:1000')) 'Journal scope'
        $matched=[regex]::Matches($journal,'GOLD,M5: (\d+) ticks, (\d+) bars generated\.[^\r\n]+Test passed')
        Confirm-Evidence ($matched.Count -eq 1) 'Native completion'
        $tickLines+=$matched[0].Groups[1].Value+':'+$matched[0].Groups[2].Value
    }
    $delay=[regex]::Matches($logs.agent,'testing with execution delay (\d+) milliseconds')
    $tickStart=[regex]::Matches($logs.agent,'GOLD\s*:\s*real ticks begin from (\d{4}\.\d{2}\.\d{2} \d\d:\d\d:\d\d)')
    $sync=[regex]::Matches($logs.agent,'GOLD: history ticks synchronized from (\d{4}\.\d{2}\.\d{2}) to (\d{4}\.\d{2}\.\d{2})')
    $fallback='(?im)(absent|missing|mismatch|discarded|not enough|not available|inconsistent|discrepanc|generated instead|substitut|skipped)[^\r\n]{0,65}\bticks?\b|\bticks?\b[^\r\n]{0,65}(absent|missing|mismatch|discarded|not available|inconsistent|discrepanc|generated instead|substitut|skipped)'
    $tickOk=($tickStart.Count -eq 1 -and $tickStart[0].Groups[1].Value -cle "$start 00:00:00" -and
        $sync.Count -eq 1 -and $sync[0].Groups[1].Value -cle $start -and $sync[0].Groups[2].Value -cge [datetime]::ParseExact($end,'yyyy.MM.dd',$inv).AddDays(-1).ToString('yyyy.MM.dd',$inv) -and
        $logs.agent -notmatch $fallback -and $logs.tester -notmatch $fallback)
    $script:stage="$m $arm REPORT"
    $quality=Read-Tag '质量历史';$ticks=[long](Read-Tag '报价');$bars=[int](Read-Tag '柱')
    Confirm-Evidence ($html.Contains("FxPro-MT5 Demo (Build $build)") -and $html.Contains("InpAuditRunLabel=$id") -and
        (Read-Tag '专家') -ceq $expert -and (Read-Tag '期间') -ceq "M5 ($start - $end)" -and
        (Read-Tag '货币') -ceq 'USD' -and (Read-Tag '杠杆') -ceq '1:1000' -and (Read-Tag '初始入金') -ceq '500.00' -and
        $tickLines[0] -ceq "$($ticks):$bars" -and $tickLines[0] -ceq $tickLines[1]) 'Report inputs'
    $eq=Read-Tag '最大净值亏损';$relativeEq=Read-Tag '相对净值亏损'
    Confirm-Evidence ($eq -cmatch '^([0-9. ]+) \([0-9.]+%\)$')
    $eqUsd=Parse-Amount $Matches[1]
    Confirm-Evidence ($relativeEq -cmatch '^([0-9.]+)% \([0-9. ]+\)$')
    $eqPct=Parse-Amount $Matches[1]
    $script:stage="$m $arm CHAINS"
    $orders=@{};$deals=[Collections.Generic.List[object]]::new();$cash=500D;$depositRows=0
    $orderList=[Collections.Generic.List[string]]::new()
    $dealList=[Collections.Generic.List[string]]::new()
    $seen=@{}
    foreach($line in ($html -split '\r?\n')){
        if($line -cnotmatch '<td>\d{4}\.\d\d\.\d\d \d\d:\d\d:\d\d</td><td>\d+</td>'){continue}
        $c=@([regex]::Matches($line,'<td[^>]*>([^<]*)</td>')|ForEach-Object {$_.Groups[1].Value})
        if($c[3] -ceq 'balance'){
            Confirm-Evidence ($c.Count -eq 13 -and $c[10] -ceq '500.00' -and $c[11] -ceq '500.00')
            $depositRows++;continue
        }
        Confirm-Evidence ($c[2] -ceq 'GOLD' -and $c[3] -cin 'buy','sell')
        if($c.Count -eq 11){
            Confirm-Evidence ($c[9] -ceq 'filled')
            $orders.Add($c[1],$c);$orderList.Add(($c[0..9] -join '|'))
        }else{
            Confirm-Evidence ($c.Count -eq 13 -and $c[4] -cin 'in','out')
            $cash+=(Parse-Amount $c[8])+(Parse-Amount $c[9])+(Parse-Amount $c[10])
            Confirm-Evidence ($cash -eq (Parse-Amount $c[11])) 'Deal balance'
            $seen.Add($c[1],$true);$deals.Add($c);$dealList.Add(($c[0..11] -join '|'))
        }
    }
    $review=Read-RecordFile "$($id)_TRADE_REVIEW.csv" 'trade_review'
    $signals=Read-RecordFile "$($id)_SIGNAL_AUDIT.csv" 'signal_audit'
    $funnel=Read-RecordFile "$($id)_SIGNAL_FUNNEL.csv" 'funnel'
    $rows=@($review|ConvertFrom-Csv);$n=$rows.Count
    $signalsByZone=@{};$accepted=0
    foreach($s in ($signals|ConvertFrom-Csv)){
        Confirm-Evidence ($s.Run -ceq $id -and $s.Magic -ceq '26082152' -and $s.SOP -ceq 'Scalping M5')
        if($s.Accepted -ceq 'YES'){$accepted++}
        $signalsByZone.Add($s.ZoneID,$s)
    }
    Confirm-Evidence ($n -gt 0 -and $depositRows -eq 1 -and $n -eq [int](Read-Tag '交易总计') -and
        2*$n -eq $deals.Count -and 2*$n -eq $orders.Count -and $deals.Count -eq [int](Read-Tag '总成交')) 'Single pairs'
    $eventPattern='I15_ORDER_PREPARED|I15_ORDER_OUTCOME|TRADE_ENTRY|TRADE_OUTCOME|R41_[A-Z0-9_]+'
    $agentEvents=@(Filter-Events $logs.agent $eventPattern)
    $testerEvents=@(Filter-Events $logs.tester $eventPattern)
    Confirm-Evidence (($agentEvents -join [char]10) -ceq ($testerEvents -join [char]10)) 'Two native journal streams diverge'
    $dailyPattern='I9_SCALP_COMPLETE_NET|I9_SCALP_DAILY'
    $oldLedger=@(Filter-Events $logs.agent $dailyPattern)
    Confirm-Evidence (($oldLedger -join [char]10) -ceq (@(Filter-Events $logs.tester $dailyPattern) -join [char]10)) 'I18 ledger transport'
    $prep=@{};$outcome=@{};$entries=@{};$exits=@{};$r41=[Collections.Generic.List[string]]::new()
    foreach($ev in $agentEvents){
        if($ev.StartsWith('R41_')){$r41.Add($ev);continue}
        $obj=Read-Fields $ev
        switch -CaseSensitive ($obj.event){
            'I15_ORDER_PREPARED' {$prep.Add($obj.ZoneID,$obj)}
            'I15_ORDER_OUTCOME' {$outcome.Add($obj.ZoneID,$obj)}
            'TRADE_ENTRY' {$entries.Add($obj.ZoneID,$obj)}
            'TRADE_OUTCOME' {$exits.Add($obj.PositionID,$obj)}
        }
    }
    Confirm-Evidence ($prep.Count -eq $accepted -and $outcome.Count -eq $accepted -and $entries.Count -eq $n -and $exits.Count -eq $n) 'Joined counts'
    $byDate=@{};$chains=[Collections.Generic.List[object]]::new()
    $keys=[Collections.Generic.List[string]]::new();$links=[Collections.Generic.List[string]]::new()
    $gross=0D;$commission=0D;$swap=0D;$lots=0D;$net=0D;$plus=0D;$minus=0D
    $wins=0;$losses=0;$zero=0;$sideErrors=0;$callbackDifferent=0;$lastClose=0L
    $positions=@{}
    for($i=0;$i -lt $n;$i++){
        $r=$rows[$i];$a=$deals[2*$i];$b=$deals[2*$i+1]
        $qty=Parse-Amount $r.Volume
        Confirm-Evidence ($r.Run -ceq $id -and $r.Magic -ceq '26082152' -and $r.SOP -ceq 'Scalping M5' -and
            $a[4] -ceq 'in' -and $b[4] -ceq 'out' -and $a[3] -cne $b[3] -and $a[3].ToUpperInvariant() -ceq $r.Direction -and
            $a[0] -ceq $r.EntryTime -and $b[0] -ceq $r.ExitTime -and $b[1] -ceq $r.ExitDeal -and $qty -gt 0 -and
            (Parse-Amount $r.Entry) -eq (Parse-Amount $a[6])) 'Review to deals'
        foreach($v in @($a,$b)){
            $o=$orders[$v[7]]
            Confirm-Evidence ($o[8] -ceq $v[0] -and $o[3] -ceq $v[3] -and $o[4] -ceq ($v[5]+' / '+$v[5]) -and
                (Parse-Amount $v[5]) -eq $qty) 'Order to deal'
            $orders.Remove($v[7])
        }
        $zone=$r.ZoneID;$s=$signalsByZone[$zone];$p=$prep[$zone];$o=$outcome[$zone];$e=$entries[$zone];$x=$exits[$r.PositionID]
        $positions.Add($r.PositionID,$zone)
        $bar=Server-Second $p.ClosedM5Bar
        $first=Server-Second $a[0];$last=Server-Second $b[0]
        $day=$last-($last%86400)
        Confirm-Evidence ($first -ge $lastClose -and $last -ge $first -and $s.Accepted -ceq 'YES' -and
            $s.Direction -ceq $r.Direction -and $s.Time -ceq $p.DecisionTime -and $p.Direction -ceq $r.Direction -and
            $bar%300 -eq 0 -and (Server-Second $p.DecisionTime) -ge $bar+300 -and $first -ge (Server-Second $p.DecisionTime) -and
            $p.ClosedM5Bar -ceq $o.ClosedM5Bar -and $o.RequestAccepted -ceq '1' -and
            $e.Run -ceq $id -and $e.PositionID -ceq $r.PositionID -and $e.FinalLot -ceq $r.Volume -and
            $x.Run -ceq $id -and $x.ExitDeal -ceq $b[1]) 'Signal to position'
        $lastClose=$last
        if($e.Time -cne $r.EntryTime){$callbackDifferent++}
        $key="S7|GOLD|$($r.Direction)|$zone|$bar"
        $keys.Add($key)
        $g=(Parse-Amount $a[10])+(Parse-Amount $b[10])
        $c=(Parse-Amount $a[8])+(Parse-Amount $b[8])
        $sw=(Parse-Amount $a[9])+(Parse-Amount $b[9])
        $money=$g+$c+$sw
        $side=(Parse-Amount $b[8])+(Parse-Amount $b[9])+(Parse-Amount $b[10])
        Confirm-Evidence ($money -eq (Parse-Amount $r.Profit) -and $side -eq (Parse-Amount $x.Profit)) 'Net of both legs'
        if([math]::Sign($side) -ne [math]::Sign($money)){$sideErrors++}
        $gross+=$g;$commission+=$c;$swap+=$sw;$lots+=$qty;$net+=$money
        $ds=[string]$day
        if(!$byDate.ContainsKey($ds)){$byDate.Add($ds,@{w=0;l=0;z=0;usd=0D})}
        $d=$byDate[$ds];$d.usd+=$money
        if($money -gt 0){$d.w++;$wins++;$plus+=$money}elseif($money -lt 0){$d.l++;$losses++;$minus-=$money}else{$d.z++;$zero++}
        $links.Add((@($key,$a[7],$a[1],$r.PositionID,$b[7],$b[1],$last,$money.ToString('F2',$inv)) -join '|'))
        $chains.Add(@{setup=$key;zone=$zone;direction=$r.Direction;bar=$bar;order=$a[7];entryDeal=$a[1];position=$r.PositionID
            exitOrder=$b[7];exitDeal=$b[1];first=$first;last=$last;day=$day;lots=$qty;usd=$money;commission=$c;swap=$sw
            w=$d.w;l=$d.l;z=$d.z;gross=$g})
    }
    $script:stage="$m $arm PROTECTION"
    $allInputs=@([regex]::Matches($html,'<b>(Inp[^<]+)</b>')|ForEach-Object {$_.Groups[1].Value.Replace($id,'<run>')})
    Confirm-Evidence ($allInputs.Count -gt 0)
    $requests=@{};$confirmed=0;$sum=$null
    $protectionPattern='\d{4}\.\d\d\.\d\d \d\d:\d\d:\d\d +(?:I15_EXIT_(?:REQUEST|CONFIRMED|FAILED|UNCONFIRMED|SUMMARY)\||position modified \[|stop loss triggered #|take profit triggered #)[^\r\n]+'
    $protect=@([regex]::Matches($logs.agent,$protectionPattern)|ForEach-Object {$_.Value.TrimEnd()})
    $copy=@([regex]::Matches($logs.tester,$protectionPattern)|ForEach-Object {$_.Value.TrimEnd()})
    # The I18 tester copy cuts long requests at 511 characters, including the 22-character server clock.
    # Use the complete agent line for details, require an exact prefix and count each truncated tester copy.
    Confirm-Evidence ($copy.Count -eq $protect.Count) 'Protection journals'
    $truncated=0
    for($i=0;$i -lt $copy.Count;$i++){
        if($copy[$i] -ceq $protect[$i]){continue}
        Confirm-Evidence ($copy[$i].Length -eq 511 -and $protect[$i].Length -gt 511 -and
            $copy[$i].Contains('I15_EXIT_REQUEST|') -and $protect[$i].StartsWith($copy[$i],[StringComparison]::Ordinal)) 'Protection tester prefix'
        $truncated++
    }
    foreach($line in $protect){
        $event=$line.Substring(19).TrimStart()
        if(!$event.StartsWith('I15_EXIT_')){continue}
        $kv=Read-Fields $event
        if($kv.event -ceq 'I15_EXIT_SUMMARY'){Confirm-Evidence (!$sum);$sum=$kv;continue}
        $requestKey=$kv.PositionID+'|'+$kv.DecisionMsc
        if($kv.event -ceq 'I15_EXIT_REQUEST'){
            Confirm-Evidence ($positions.ContainsKey($kv.PositionID))
            $requests.Add($requestKey,$kv)
        }elseif($kv.event -ceq 'I15_EXIT_CONFIRMED'){
            $q=$requests[$requestKey]
            $tighter=if($q.Direction -ceq 'BUY'){(Parse-Amount $kv.ActualSL) -gt (Parse-Amount $q.OldSL)}else{(Parse-Amount $kv.ActualSL) -lt (Parse-Amount $q.OldSL)}
            Confirm-Evidence ($tighter -and $kv.Retcode -ceq '10009' -and $q.Kind -ceq $kv.Kind -and $kv.Direction -ceq $q.Direction -and
                $kv.OldSL -ceq $q.OldSL -and $kv.ActualSL -ceq $q.RequestedSL -and $kv.ActualTP -ceq $q.TP) 'Protective stop confirmation'
            $requests.Remove($requestKey);$confirmed++
        }
    }
    Confirm-Evidence ($null -ne $sum -and [int]$sum.Confirmed -eq $confirmed -and [int]$sum.Requests -eq $confirmed+$requests.Count) 'Protection summary'
    $protection=[ordered]@{requests=[int]$sum.Requests;confirmed=$confirmed;failed=[int]$sum.Failed;unconfirmed=[int]$sum.Unconfirmed
        tester_prefix_only_requests=$truncated;callback_is_server_effect_time=$false}
    $script:stage="$m $arm TOTALS"
    $keys.Sort([StringComparer]::Ordinal);$links.Sort([StringComparer]::Ordinal)
    $keyHash=Ordered-Hash $keys;$linkHash=Ordered-Hash $links
    if($arm -ceq 'I18'){
        Confirm-Evidence ($keyHash -ceq $identity.months[$m].signal_keys_sha256 -and
            $linkHash -ceq $identity.months[$m].linked_chain_sha256) 'I18 reconstructed link digest'
    }
    Confirm-Evidence ($orders.Count -eq 0 -and $cash -eq 500D+$net -and $net -eq (Parse-Amount (Read-Tag '总净盈利')) -and
        $logs.agent.Contains("final balance $($cash.ToString('F2',$inv)) USD")) 'Net balance'
    $daily=@();$daysLocked=0;$maxWin=0;$maxLoss=0
    foreach($date in ($byDate.Keys|Sort-Object)){
        $d=$byDate[$date]
        $daily+=@($date,$d.w,$d.l,$d.z,$d.usd.ToString('F2',$inv)) -join '|'
        if($d.w -ge 6 -or $d.l -ge 6){$daysLocked++}
        $maxWin=[Math]::Max($maxWin,$d.w);$maxLoss=[Math]::Max($maxLoss,$d.l)
    }
    $account=[ordered]@{initial_usd=500;ending_usd=$cash;net_usd=$net;max_equity_dd_usd=$eqUsd;max_relative_equity_dd_pct=$eqPct
        native_pf=(Read-Tag '盈利因子');net_pf=if($minus -gt 0){[math]::Round($plus/$minus,9)}else{$null}
        complete_positions=$n;wins=$wins;losses=$losses;zero=$zero;gross_usd=$gross;commission_signed_usd=$commission;swap_signed_usd=$swap
        matched_lots=$lots;reported_net_cost_per_round_trip_lot_usd=[math]::Round((-$commission-$swap)/$lots,9)}
    $digests=[ordered]@{
        all_reported_inputs=(Ordered-Hash $allInputs);protection_and_exit_events=(Ordered-Hash $protect)
        signal_audit=(Hash-Text $signals.Replace($id,'<run>'));funnel=(Hash-Text $funnel.Replace($id,'<run>'))
        full_trade_review=(Hash-Text $review.Replace($id,'<run>'));orders_excluding_comment=(Ordered-Hash $orderList)
        deals_excluding_comment=(Ordered-Hash $dealList);signal_keys=$keyHash;linked_chain=$linkHash
        final_server_day_counts_and_net=(Ordered-Hash $daily);original_ledger_events=(Ordered-Hash $oldLedger)
        prepared_and_outcomes=(Ordered-Hash @($agentEvents|Where-Object {$_ -cmatch '^I15_ORDER_'}))
    }
    $observations=[ordered]@{mode=4;bars=$bars;ticks=$ticks;history_quality=$quality;real_tick_mode_logged=$true
        sync_and_start_cover_window_no_fallback_message=$tickOk;tick_by_tick_external_proof=$false
        request_delay_ms=250;agent_250ms_line=($delay.Count -eq 1 -and $delay[0].Groups[1].Value -ceq '250')
        independent_fill_latency_proof=$false;configs_restored=$true}
    Confirm-ExistingLedger $oldLedger $chains
    if($arm -cne 'STUDY'){Confirm-Evidence (!$r41.Count) 'R41 evidence in a reference arm'}
    $ledger=if($arm -ceq 'STUDY'){Read-Ledger $r41 $chains $byDate}else{$null}
    [ordered]@{build=$build;source_sha256=$sourceSha;ex5_sha256=$run.ex5_sha256;terminal_sha256=$run.terminal_sha256
        policy_sha256=if($arm -ceq 'I18'){$null}else{$spec.sha};evidence_sha256=$hashes;native_checks=$observations;account=$account
        protection=$protection;signals=$signalsByZone.Count;accepted=$accepted;days_with_closes=$daily.Count;max_daily_wins=$maxWin;max_daily_losses=$maxLoss
        days_reaching_six=$daysLocked;different_entry_callback_second=$callbackDifferent;wrong_class_if_exit_leg_only=$sideErrors
        comparison_sha256=$digests;ledger=$ledger}
}
function Confirm-ExistingLedger($records,$chains){
    $k=0;$snapshot=$false;$lastDay=-1L
    foreach($line in $records){
        $v=Read-Fields $line
        if($v.event -ceq 'I9_SCALP_COMPLETE_NET'){
            Confirm-Evidence (!$snapshot -and $k -lt $chains.Count) 'I9 duplicate or missing ledger row'
            $t=$chains[$k];$k++
            Confirm-Evidence ($v.entry_order -ceq $t.order -and [long]$v.final_close_server -eq $t.last -and
                (Parse-Amount $v.net) -eq $t.usd -and [int]$v.class -eq [Math]::Sign($t.usd) -and
                $v.basis -ceq 'entry_exit_commission_swap_fee' -and $v.complete_volume -ceq '1') 'I9 full close'
            $snapshot=$true
        }else{
            Confirm-Evidence ($v.event -ceq 'I9_SCALP_DAILY' -and $v.basis -ceq 'complete_entry_order_net_all_deal_fees' -and
                $v.server_reset -ceq '00:00' -and [long]$v.day -ge $lastDay -and [long]$v.day%86400 -eq 0 -and
                [int]$v.locked -eq [int]([int]$v.wins -ge 6 -or [int]$v.losses -ge 6)) 'I9 day gate'
            if($snapshot){
                Confirm-Evidence ([long]$v.day -eq $t.day -and [int]$v.wins -eq $t.w -and
                    [int]$v.losses -eq $t.l -and [int]$v.zero -eq $t.z) 'I9 day snapshot'
            }else{
                Confirm-Evidence ([long]$v.day -gt $lastDay -and $v.wins -ceq '0' -and $v.losses -ceq '0' -and $v.zero -ceq '0') 'I9 reset'
            }
            $lastDay=[long]$v.day;$snapshot=$false
        }
    }
    Confirm-Evidence (!$snapshot -and $k -eq $chains.Count) 'I9 close count'
}
function Read-Ledger($events,$chains,$byDate){
    # Exact event matching preserves the literal pipe separators inside key. No
    # lookup by an order number or comment alone can satisfy this check.
    $script:stage="$m $arm R41_HISTORY"
    $count=$chains.Count
    Confirm-Evidence ($events.Count -ge 2 -and $events[0] -ceq 'R41_INIT|ok=1|magic=26082152|selftest=PASS|bad=NONE' -and
        $events[-1].StartsWith('R41_FINAL|',[StringComparison]::Ordinal)) 'R41 startup or finalization'
    $i=0;$binding=$false;$w=0;$l=0;$z=0;$netCents=0L;$overnight=0
    $known=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $alerts=[Collections.Generic.List[string]]::new()
    $rejections=0;$dailyBlocks=0
    for($j=1;$j -lt $events.Count-1;$j++){
        $line=$events[$j]
        if($line.StartsWith('R41_BLOCK|',[StringComparison]::Ordinal)){
            $action=Read-Fields $line
            if($action.reason -ceq 'STRATEGY_DAILY_LOCK'){
                Confirm-Evidence ($action.detail -ceq 'NONE' -and ([int]$action.day_w -ge 6 -or [int]$action.day_l -ge 6)) 'R41 premature gate'
                $dailyBlocks++
            }else{
                Confirm-Evidence ($action.reason -ceq 'DAILY_LEDGER_UNRESOLVED' -and $action.detail -cne 'NONE') 'R41 unclassified gate'
                $rejections++
            }
            $alerts.Add($line)
            continue
        }
        if($line.StartsWith('R41_STATE|',[StringComparison]::Ordinal)){$alerts.Add($line);continue}
        Confirm-Evidence ($i -lt $count) 'R41 unexpected event'
        $t=$chains[$i]
        $sign=if($t.direction -ceq 'BUY'){1}else{-1}
        $key="S7|GOLD|$sign|$($t.zone)|$($t.bar)"
        if(!$binding){
            $expected="R41_BIND|key=$key|order=$($t.order)|deal=$($t.entryDeal)|ok=1|filled=1|rc=10009|status=BOUND"
            Confirm-Evidence ($line -ceq $expected -and $known.Add($key)) 'R41 full key, order and entry deal'
            $binding=$true
            continue
        }
        $date=[datetime]::UnixEpoch.AddSeconds($t.day).ToString('yyyy.MM.dd',$inv)
        if($t.first -lt $t.day){$overnight++}
        $c=$t.usd*100D
        Confirm-Evidence ($c -eq [long]$c -and $t.usd -eq $t.gross+$t.commission+$t.swap) 'R41 net amount basis'
        $netCents+=[long]$c
        $class=if($c -gt 0){$w++;'WIN'}elseif($c -lt 0){$l++;'LOSS'}else{$z++;'ZERO'}
        $i++
        $expected="R41_CLOSED|key=$key|orders=$($t.order)|day=$date|net_cents=$([long]$c)|class=$class|day_w=$($t.w)|day_l=$($t.l)|day_z=$($t.z)|setups=$i"
        Confirm-Evidence ($line -ceq $expected) 'R41 closed setup, classification and daily counters'
        $binding=$false
    }
    $locked=@($byDate.Values|Where-Object {$_.w -ge 6 -or $_.l -ge 6}).Count
    $final=Read-Fields $events[-1]
    $u=$final.block_unresolved_calls;$b=$final.block_lock_calls
    $expected="R41_FINAL|bound=$count|setups=$count|win=$w|loss=$l|zero=$z|net_cents=$netCents|open_bindings=0|lock_days=$locked|unresolved=NONE|block_unresolved_calls=$u|block_lock_calls=$b"
    Confirm-Evidence ($events[-1] -ceq $expected -and !$binding -and $i -eq $count -and
        $u -cmatch '^\d+$' -and $b -cmatch '^\d+$' -and [long]$u -ge $rejections -and [long]$b -ge $dailyBlocks -and
        ([bool][long]$u -eq [bool]$rejections) -and ([bool][long]$b -eq [bool]$dailyBlocks) -and
        (!$dailyBlocks -or $locked -gt 0)) 'R41 final counters or unresolved state'
    [ordered]@{status=if($alerts.Count){'REVIEW_STATE_TRANSITIONS'}else{'MATCHED_SINGLE_PAIR_HISTORY'}
        selftest_marker=$true;bound=$count;unique_keys=$known.Count;closed=$i;wins=$w;losses=$l;zero=$z;net_cents=$netCents
        daily_snapshots=$i;days_with_closes=$byDate.Count;lock_days=$locked;cross_day_positions=$overnight
        unresolved_block_calls=[long]$u;daily_lock_block_calls=[long]$b;state_or_block_log_rows=$alerts.Count
        open_bindings=0;unresolved_at_end=$false;events_sha256=(Ordered-Hash $events)
        setup_format='S7|GOLD|1_or_-1|ZoneID|M5_bar_open_server_seconds'
        money_check='Per close, both reported deal legs including commission and swap reconciled to trade review, I9 and R41. No independent fee column.'
        independent_deal_magic_or_fee_field_verified=$false
        partial_fills_tested=$false;restart_recovery_tested=$false;pending_order_cancellation_tested=$false}
}
$Package=(Resolve-Path -LiteralPath $Package).Path
$baseline=Join-Path $AuditDir 'Test-S7Identity.ps1'
Confirm-Evidence ((Hash-Text ([IO.File]::ReadAllText($baseline))) -ceq 'c605655511ccfae64623ee8e307774794ccb60b4c7d5e8813633a23c7ab42da9') 'Prerequisite audit'
$identity=Read-Json (& $baseline -Package $Package)
Confirm-Evidence ($identity.status -ceq 'RECONSTRUCTED_I18_S7_SINGLE_PAIR_ONLY')
$manifest=@{}
$inputBytes=[IO.File]::ReadAllBytes((Join-Path $Package 'SHA256SUMS_I18.txt'))
Confirm-Evidence ((Hash-Bytes $inputBytes) -ceq $identity.manifest_sha256)
foreach($line in [Text.Encoding]::UTF8.GetString($inputBytes) -split '\r?\n'){
    if(!$line){continue}
    Confirm-Evidence ($line -cmatch '^([a-f0-9]{64})  (.+)$')
    $manifest.Add($Matches[2],$Matches[1])
}
$specs=@([ordered]@{label='I18';expert='TB500_Scalping_SPREAD20_I18'})
if($Control){$specs+=Read-Build ((Resolve-Path -LiteralPath $Control).Path) $ControlPolicySha 'CONTROL'}
if($Study){$specs+=Read-Build ((Resolve-Path -LiteralPath $Study).Path) $PolicySha 'STUDY'}
Confirm-Evidence (($specs.Count -eq 1) -eq [bool]$BaselineOnly) 'Supply a registered study, control or -BaselineOnly'
function Compare-Arms($before,$after){
    $checks=[ordered]@{}
    foreach($k in $before.comparison_sha256.Keys){
        $checks[$k]=($before.comparison_sha256[$k] -ceq $after.comparison_sha256[$k])
    }
    $checks.tick_and_bar_counts=($before.native_checks.ticks -eq $after.native_checks.ticks -and $before.native_checks.bars -eq $after.native_checks.bars)
    $checks.native_and_recomputed_metrics=(($before.account|ConvertTo-Json -Compress) -ceq ($after.account|ConvertTo-Json -Compress))
    $delta=[ordered]@{}
    foreach($k in 'net_usd','max_equity_dd_usd','max_relative_equity_dd_pct','complete_positions','matched_lots','commission_signed_usd','swap_signed_usd','reported_net_cost_per_round_trip_lot_usd'){
        $delta[$k]=$after.account[$k]-$before.account[$k]
    }
    [ordered]@{same_build=($before.build -ceq $after.build);all_comparisons_equal=($false -notin $checks.Values)
        equal=$checks;after_minus_before=$delta}
}
$result=[ordered]@{status='DIAGNOSTIC';sample='USED_DEVELOPMENT';formal_acceptance=$false;deployment=$false
    score_status='SCORE_TARGETS_UNSET';score=$null;side='S7_SINGLE_ONLY';model=4;period='M5';symbol='GOLD';currency='USD';leverage=1000
    setup_format=$identity.identity_format;manifest_sha256=$identity.manifest_sha256;months=[ordered]@{}}
$allMatched=$true;$allTickChecks=$true;$stateReview=$false
foreach($m in $Month){
    $runs=[ordered]@{};$comparison=[ordered]@{}
    foreach($spec in $specs){
        $answer=Read-Run $spec $m
        $runs.Add($spec.label,$answer)
        if($answer.ledger -and $answer.ledger.state_or_block_log_rows){$stateReview=$true}
        $c=$answer.native_checks
        if(!$c.sync_and_start_cover_window_no_fallback_message -or !$c.agent_250ms_line -or $c.history_quality -cne '100%真实报价'){
            $allTickChecks=$false
        }
    }
    if($Control){$comparison.original_to_control=Compare-Arms $runs.I18 $runs.CONTROL}
    if($Study -and $Control){$comparison.control_to_study=Compare-Arms $runs.CONTROL $runs.STUDY}
    if($Study -and !$Control){$comparison.original_to_study=Compare-Arms $runs.I18 $runs.STUDY}
    foreach($pair in $comparison.Values){if(!$pair.all_comparisons_equal){$allMatched=$false}}
    $result.months.Add($m,[ordered]@{runs=$runs;comparisons=$comparison})
}
$result.status=if($BaselineOnly){'I18_PARSER_SELF_CHECK'}elseif(!$allTickChecks){'REVIEW_NATIVE_EVIDENCE'}elseif($stateReview){'REVIEW_LEDGER_TRANSITIONS'}elseif(!$allMatched){'OBSERVED_DIFFERENCE'}else{'MATCHED_SINGLE_PAIR_DIAGNOSTIC'}
($result|ConvertTo-Json -Depth 16).Replace([string][char]13,'')
