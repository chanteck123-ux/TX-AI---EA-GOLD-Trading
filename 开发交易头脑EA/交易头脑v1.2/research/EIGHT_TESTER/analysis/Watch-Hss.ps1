#requires -Version 7.5
# Reads TB8_TESTER_01 R1 development artifacts only. Never launches MT5 or writes into a run.
# Each pass uses fresh child PowerShell processes for the two pinned offline verifiers.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RunsRoot,
    [Parameter(Mandatory)][string]$ArchiveRoot,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$IdsRoot,
    [ValidateRange(1,10000)][int]$Passes=1,
    [ValidateRange(1,3600)][int]$PollSeconds=30,
    [ValidateRange(1,6)][int]$Workers=3
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
function Digest-Hss([byte[]]$Bytes) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}
function Save-Hss($Payload) {
    $json=($Payload|ConvertTo-Json -Depth 15).Replace([string][char]13,'')+[char]10
    $bytes=[Text.Encoding]::UTF8.GetBytes($json)
    $key=Digest-Hss $bytes
    $path=Join-Path $OutDir "$key.json"
    if (!(Test-Path -LiteralPath $path)) {
        $tmp=Join-Path $OutDir ([guid]::NewGuid().ToString('N')+'.partial')
        [IO.File]::WriteAllBytes($tmp,$bytes)
        try { [IO.File]::Move($tmp,$path) } catch [IO.IOException] {
            if (!(Test-Path -LiteralPath $path)) {throw}
            [IO.File]::Delete($tmp)
        }
    }
    if ((Get-FileHash -LiteralPath $path).Hash -ine $key) {throw 'SNAPSHOT_HASH_MISMATCH'}
    [ordered]@{snapshot=$key;state=$Payload.state;completed=$Payload.completed;missing=$Payload.missing.Count;
        invalid=$Payload.invalid.Count;pairs=$Payload.pairs.Count}|ConvertTo-Json -Compress
}
function Compare-HssPair($Ref,$Alt) {
    $d=[ordered]@{}
    foreach($key in 'net_usd','equity_dd_usd','equity_relative_pct','native_pf','trades','explicit_net_cost_usd',
        'explicit_net_cost_usd_per_lot','hits','armed','reserved') {
        $d[$key]=if($null -ne $Ref[$key] -and $null -ne $Alt[$key]) {
            [Math]::Round(([decimal]$Alt[$key]-[decimal]$Ref[$key]),10)
        } else { $null }
    }
    $reasons=[ordered]@{}
    foreach($r in @(($Ref.rejections.Keys+$Alt.rejections.Keys)|Sort-Object -Unique)) {
        $reasons[$r]=[int]$Alt.rejections[$r]-[int]$Ref.rejections[$r]
    }
    $d.rejections=$reasons
    $flag=if(!$Ref.trades -or !$Alt.trades){'NO_TRADE_IN_ONE_OR_BOTH'}else{'OVERLAPPING_DEVELOPMENT_ONLY'}
    [ordered]@{control=$Ref.id;variant=$Alt.id;assessment=$flag;variant_minus_control=$d}
}
if ([Environment]::Version.Major -lt 10) { throw 'DOTNET10_REQUIRED' }
$RunsRoot=(Resolve-Path -LiteralPath $RunsRoot).Path
$ArchiveRoot=(Resolve-Path -LiteralPath $ArchiveRoot).Path
if(!$IdsRoot){ $IdsRoot=[IO.Path]::GetFullPath("$RunsRoot/../../../../ids") }
$OutDir=[IO.Path]::GetFullPath($OutDir,$PWD.Path)
foreach($root in $RunsRoot,$ArchiveRoot,$IdsRoot) {
    if (($OutDir+'/').Replace('\','/').StartsWith(($root+'/').Replace('\','/'),[StringComparison]::OrdinalIgnoreCase)) {
        throw 'SEPARATE_OUTPUT_REQUIRED'
    }
}
[void][IO.Directory]::CreateDirectory($OutDir)
$pin=[ordered]@{
    policy='784632eec52efb7e268f1c13b2ca03bda0d46f7c828b5e6b4ea051ad317ccaf5'
    source='db2ee682125d72b3be435f408c4e76f78cdf6710f46e523c490cab1feb579c0f'
    ex5='071d1e1e1c7282cd6155f9842c600a1bbcbead8e1e07c3a857b26c263a321d74'
    compile='5f47ae97334b932d5fa228b742c52c20fe19d808fa8ae6137d4995af63a6959f'
    map='e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd'
    measure='758b111c636d62d2d610b574fddaa3f600ec145db376d9819bf3adbfc12a1ec8'
    compare='a1c87b7a3339ac1a84f05d4445c255e5e5f32283fd3c22072a7aca1003abc587'
}
$workerDir=$PSScriptRoot
$manifest=foreach($tf in 5,15){foreach($mo in 'JUNE','AUG'){foreach($n in 1..3){
    [ordered]@{id="T8_R1_M$($tf)_N$($n)_$mo";tf=$tf;mo=$mo;n=$n}
}}}
for($pass=1;$pass -le $Passes;$pass++) {
    $rows=@($manifest|ForEach-Object -ThrottleLimit $Workers -Parallel {
        $ErrorActionPreference='Stop'
        Set-StrictMode -Version Latest
        $case=$_; $id=$case.id; $dir="$using:RunsRoot/$id"; $pins=$using:pin
        $tools=$using:workerDir; $archive=$using:ArchiveRoot
        $stage='RECEIPT'
        function Check-Cell($Ok){ if(!$Ok){throw 'REJECTED'} }
        function Check-Digest($path,$hash) {
            Check-Cell ((Get-FileHash -LiteralPath $path).Hash -ieq $hash)
        }
        try {
            if(!(Test-Path -LiteralPath "$dir/verified.json")) {
                if(Test-Path -LiteralPath "$dir/native_result.json"){
                    $finished=Get-Content "$dir/native_result.json" -Raw|ConvertFrom-Json
                    Check-Cell ($finished.status -ceq 'COMPLETE')
                }
                return [ordered]@{id=$id;state='WAIT'}
            }
            $v=Get-Content -LiteralPath "$dir/verified.json" -Raw |ConvertFrom-Json
            Check-Cell ($v.queue_id -ceq $id -and $v.configs_restored -and $v.data_quality_verified -and
                $v.build_type -ceq 'PRODUCTION' -and $v.ex5_sha256 -ieq $pins.ex5)
            Check-Digest "$dir/native_result.json" $v.native_result_sha256
            $stage='REGISTRATION'
            $reg=Get-Content -LiteralPath "$using:IdsRoot/$id.json" -Raw|ConvertFrom-Json
            Check-Cell ($reg.queue_id -ceq $id -and $reg.period -ceq $case.mo -and $reg.policy_sha256 -ieq $pins.policy -and
                $reg.build.expert -ceq 'TB500_S4S8_V12' -and $reg.build.source_sha256 -ieq $pins.source -and
                $reg.build.ex5_sha256 -ieq $pins.ex5 -and $reg.build.compile_log_sha256 -ieq $pins.compile)
            $june=$case.mo -ceq 'JUNE'
            $scenario=if($june){'3DBF236A7DA4572CFADF82650CBE9EA2138160A3AF2F8224518B95F703A831C6'}else{'56E7CEF0B4479F70A2F85D026E201A40087010018375D0F27E279FA668C92631'}
            Check-Cell ($reg.scenario_sha256 -ieq $scenario)
            Check-Digest "$dir/scenario.json" $scenario
            $stage='SETTINGS'
            $epoch=if($june){1780272000}else{1785542400}
            $inputs=@('InpAllowRealTrading=false','InpAudit=true','InpPanel=false')
            foreach($i in 1..7){$inputs+="InpS$i=false"}
            $inputs+=@('InpS8=true',"InpS8Minutes=$($case.tf)","InpS8Lookback=$($case.n)","InpS8Month=$epoch",'InpRiskS8=1.0','InpC7Mode=2')
            # The registered source .set has LF separators and the writer appends a final CRLF.
            $bytes=[Text.Encoding]::UTF8.GetBytes(($inputs -join [char]10)+[char]13+[char]10)
            Check-Cell ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -ieq $reg.input_sha256)
            $actual=Get-Content -LiteralPath "$dir/effective.set"
            Check-Cell (!(Compare-Object -CaseSensitive ($inputs+@("InpRunLabel=$($v.run_label)")) $actual))
            $stage='VERIFIER_IDENTITY'
            Check-Digest "$tools/Measure-Eight.ps1" $pins.measure
            Check-Digest "$tools/Compare-S8.ps1" $pins.compare
            $stage='NATIVE'
            $a=(& "$PSHOME/pwsh" -NoProfile -NonInteractive -File "$tools/Measure-Eight.ps1" -RunDir $dir)|ConvertFrom-Json -AsHashtable
            Check-Cell ($LASTEXITCODE -eq 0 -and $a.status -cin 'RECONCILED','NO_TRADES' -and $a.quality.verified -and
                $a.evidence.receipt -ceq 'VERIFIED_RECEIPT_MATCH' -and $a.evidence.manifest_sha256 -ieq $v.native_result_sha256 -and
                $a.evidence.source_sha256 -ieq $pins.source -and $a.evidence.ex5_sha256 -ieq $pins.ex5 -and
                $a.evidence.compile_log_sha256 -ieq $pins.compile)
            $stage='CONDITIONS'
            $ticks=if($june){23679824}else{20513403}
            $s=$a.scenario; $p=$s.parameters; $f=$a.funnel.S8
            Check-Cell ($s.symbol -ceq 'GOLD' -and $s.period -ceq 'M5' -and $s.initial_usd -eq 500 -and $s.leverage -eq 1000 -and
                $s.delay_request_ms -eq 250 -and $p.InpS8Minutes -ceq [string]$case.tf -and $p.InpS8Lookback -ceq [string]$case.n -and
                [decimal]$p.InpRiskS8 -eq 1 -and [decimal]$p.InpPortfolioRiskPct -eq 2 -and $p.InpC7Mode -ceq '2' -and
                $a.quality.build -eq 6410 -and $a.quality.model -eq 4 -and $a.quality.reported_ticks -eq $ticks -and
                $a.quality.no_reported_tick_fallback -and $a.quality.journal_real_tick_mode)
            $journal=Get-Content -LiteralPath "$dir/tester_journal.log" -Raw
            Check-Cell ($journal.Contains("TB8_INIT_OK RE_V1.2_TESTER_ONLY_S8 map=$($pins.map) ") -and
                $journal.Contains('E8_MAP_TEST 50/50') -and $journal.Contains('RE28_SUMMARY gate=OPEN reason=RE28_OPEN'))
            $stage='PARITY'
            $c=(& "$PSHOME/pwsh" -NoProfile -NonInteractive -File "$tools/Compare-S8.ps1" -RunDir $dir -ArchiveRoot $archive)|ConvertFrom-Json -AsHashtable
            Check-Cell ($LASTEXITCODE -eq 0 -and $c.status -cin 'SELECTED_CLOSED_SIGNALS_MATCH','NO_SIGNAL_IN_BOTH' -and
                $c.native_sha256 -ceq $a.evidence.manifest_sha256 -and $c.scan_counts_match -and $c.all_N_counts_match -and
                $c.selected.matched -eq $f.hss.matches -and $f.hss.matches -eq $f.armed)
            $stage='RECONCILIATION'
            $reject=[ordered]@{}; $refused=0
            foreach($key in @($f.last_seen_reason_on_unreserved.Keys|Sort-Object)){
                Check-Cell ($key -cmatch '^[A-Z][A-Z0-9_]{1,60}$')
                $reject[$key]=$f.last_seen_reason_on_unreserved[$key]
                $refused+=$reject[$key]
            }
            Check-Cell ($f.reserved+$refused -eq $f.armed -and $f.closed -eq $a.trades -and $f.reserved -eq $f.closed -and
                $a.execution_errors.Count -eq 0)
            Check-Digest "$dir/native_result.json" $v.native_result_sha256
            # Remove the lookback only. The month, period, direction and closed candle
            # stay in the key so a repeated reservation never creates new evidence.
            $keys=@()
            if($f.reserved){
                $file="audit/$($v.ea_run_id)_orders_audit.csv"
                $receipt=Get-Content -LiteralPath "$dir/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
                Check-Cell ($receipt.evidence_sha256.Contains($file))
                Check-Digest "$dir/$file" $receipt.evidence_sha256[$file]
                foreach($ev in (Import-Csv -LiteralPath "$dir/$file")){
                    if($ev.event -cne 'RESERVED'){continue}
                    Check-Cell ($ev.strategy_id -ceq 'S8' -and
                        $ev.key -cmatch "^S8\|GOLD\|-?1\|HSS8\|S8\|M$($case.tf)\|N$($case.n)\|\d{8}T\d{6}\|\d+$")
                    $keys+=($ev.key -creplace '\|N[123]\|','|')
                }
                Check-Cell ($keys.Count -eq $f.reserved -and @($keys|Sort-Object -Unique).Count -eq $keys.Count)
            }
            $record=[ordered]@{id=$id;state=$a.status;parity=$c.status;reported_ticks=$ticks;
                evaluated=$f.hss.summary.evaluated;copy_failures=$f.hss.summary.copy_failures;hits=$f.hss.matches;armed=$f.armed;
                reserved=$f.reserved;rejections=$reject;reference_sha256=$c.reference.input_sha256;signal_digest=$c.reference.event_digest;
                proof=$a.evidence}
            foreach($key in 'net_usd','equity_dd_usd','equity_relative_pct','native_pf','native_pf_status','trades',
                'explicit_net_cost_usd','explicit_net_cost_usd_per_lot','matched_lots') { $record[$key]=$a[$key] }
            $record.private_keys=$keys
            $record
        } catch { [ordered]@{id=$id;state='INVALID';code=$stage} }
    })
    $ready=[ordered]@{}; $wait=@(); $invalid=[ordered]@{}; $pairs=@()
    $book=@{}; $resCount=0
    $review=@(); $total=0; $unique=0
    if($rows.Count -ne 12){throw 'INCOMPLETE_WORKER_RESULTS'}
    foreach($case in $manifest){
        $r=@($rows|Where-Object {$_.id -ceq $case.id})
        if($r.Count -ne 1){throw 'NONUNIQUE_WORKER_RESULT'}
        $r=$r[0]
        if($r.state -eq 'WAIT'){$wait+=$r.id;continue}
        if($r.state -eq 'INVALID'){$invalid[$r.id]=$r.code;continue}
        foreach($key in $r.private_keys){
            $book[$key]=1; $resCount++
        }
        $r.Remove('private_keys')
        $ready[$r.id]=$r
        $total+=$r.hits
        if($case.n -eq 1){$unique+=$r.hits}
        if($r.copy_failures){$review+='CHECK_MONTH_START_COPY_FAILURES'}
        if(!$r.trades){$review+='SEPARATE_NO_SIGNAL_FROM_RISK_REJECTION'}
        if($r.rejections.Contains('MIN_LOT_OVER_RISK')){$review+='MEASURE_MIN_LOT_BUDGET_WITHOUT_ROUNDING_UP'}
        if(@($r.rejections.Keys|Where-Object {$_ -like 'SPREAD_*'}).Count){$review+='CHECK_SPREAD_AT_TRIGGER'}
    }
    if(!$invalid.Count){
        foreach($case in $manifest){
            if($case.n -eq 1 -or !$ready.Contains($case.id)){continue}
            $baseline=$case.id.Replace("_N$($case.n)_",'_N1_')
            if(!$ready.Contains($baseline)){continue}
            $b=$ready[$baseline]; $r=$ready[$case.id]
            if($b.reference_sha256 -cne $r.reference_sha256 -or $b.signal_digest -cne $r.signal_digest -or $r.hits -gt $b.hits){
                $invalid[$r.id]='INCONSISTENT_PAIR';$pairs=@();break
            }
            $pairs+=Compare-HssPair $b $r
        }
    }
    $state=if($invalid.Count){'INVALID_EVIDENCE'}elseif($wait.Count){'WAIT_FOR_MATCHED_RUNS'}else{'COMPLETE_HOLD_FOR_REVIEW'}
    $complete=$state -eq 'COMPLETE_HOLD_FOR_REVIEW'
    if($complete -and ($pairs.Count -ne 8 -or $unique -ne 11 -or $total -ne 24)){throw 'REFERENCE_TOTALS_DRIFT'}
    $result=[ordered]@{
        family='S8_HSS_TICK_VOLUME_LOOKBACK';study='TB8_TESTER_01';revision='R1';identity_sha256=$pin
        scope='USED_DEVELOPMENT_ONLY';state=$state;completed=$ready.Count;missing=$wait;invalid=$invalid
        conditions='GOLD M5 chart / model 4 / 500 USD / leverage 1:1000 / requested 250 ms / S8 1% / independent months'
        tick_coverage_independently_verified=$false;cost_scope='MATCHED_COMMISSION_FEE_SWAP_ONLY'
        differential='N2 or N3 minus N1 in the same month and timeframe. Relative DD in percentage points.'
        unique_trigger_count=$(if($complete){$unique});variant_hit_count=$(if($complete){$total})
        unique_reserved_setups=$(if($complete){$book.Count});variant_reservations=$(if($complete){$resCount})
        counting='One trigger per timeframe and closed bar in N1. Higher lookbacks form subsets. Reservation keys ignore N. No independence claim.'
        review=@(($review+@('RECONCILE_OVERLAPPING_TRADES','KEEP_ENTRY_AND_RISK_FROZEN','REVIEW_SAMPLE_SIZE_BEFORE_RANKING'))|Sort-Object -Unique)
        score=$null;score_status='SCORE_TARGETS_UNSET';ranking=$null;automatic_promotion=$false;active_trading=$false
        pairs=$pairs;runs=$ready
    }
    Save-Hss $result
    if(!$wait.Count -or $invalid.Count -or $pass -eq $Passes){break}
    Start-Sleep -Seconds $PollSeconds
}
