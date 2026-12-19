#requires -Version 7.0
# Read a single GOLD native_c7 development run. Emit only aggregate fields and digests.
# No terminal access. Manifest hashes are integrity checks, not independent signatures.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$RunDir)

Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$script:stage='INPUT'
$script:fault='INVALID_RECORD'
function Assert-Record($Condition, [string]$Code) {
    if (!$Condition) { $script:fault=$Code; throw 'Record rejected' }
}
function Get-Digest([string]$File) {
    (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant()
}
function Get-RunPath([string]$Relative) {
    Assert-Record ($Relative -cmatch '^(?:(?:audit|report|compiled)/)?[a-zA-Z0-9_.-]+$' -and $Relative -notmatch '\.\.') 'UNSAFE_NAME'
    $file=Join-Path $base $Relative
    Assert-Record ((Test-Path -LiteralPath $file -PathType Leaf) -and
        !((Get-Item -LiteralPath $file).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'MISSING_OR_LINKED_EVIDENCE'
    $file
}
function Read-Record([string]$Relative) {
    Get-Content -Raw -LiteralPath (Get-RunPath $Relative) -Encoding utf8 | ConvertFrom-Json -AsHashtable
}
function Convert-Number($Value) {
    # Avoid implicit binary floating point conversion when reading price or money text.
    [decimal]::Parse([string]$Value,[Globalization.NumberStyles]::Float,[cultureinfo]::InvariantCulture)
}
function Get-Ratio([decimal]$Numerator,[decimal]$Denominator) {
    if ($Denominator -ne 0) { [decimal]::Round($Numerator/$Denominator,8) }
}
function Read-Pairs([string]$Text) {
    $fields=@{}
    foreach ($pair in $Text.Split(';')) {
        $at=$pair.IndexOf('=')
        if ($at -gt 0) { $fields[$pair.Substring(0,$at)]=$pair.Substring($at+1) }
    }
    $fields
}
function Read-Audit([string]$Kind,[string]$Event='', [switch]$Optional) {
    $name="audit/$($manifest.run_id)_$Kind.csv"
    if (!$hashes.Contains($name)) {
        Assert-Record $Optional.IsPresent 'MISSING_REQUIRED_AUDIT'
        return
    }
    foreach ($row in (Import-Csv -LiteralPath (Get-RunPath $name) -Encoding utf8)) {
        Assert-Record ($row.run_id -ceq $manifest.run_id) 'CROSS_RUN_AUDIT'
        if (!$Event -or $row.event -ceq $Event) { $row }
    }
}
function Get-HtmlField([string]$Label) {
    foreach ($key in $Label.Split('|')) {
        $idx=[array]::IndexOf($cells,($key+':'))
        if ($idx -ge 0) { return $cells[$idx+1] }
    }
    Assert-Record $false 'NATIVE_HTML_FIELD_UNAVAILABLE'
}
function Get-HtmlNumber([string]$Label) {
    $text=(Get-HtmlField $Label) -replace '[\s,]',''
    $token=[regex]::Match($text,'^[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[Ee][-+]?\d+)?')
    Assert-Record $token.Success 'NATIVE_HTML_NUMERIC_FIELD_UNAVAILABLE'
    Convert-Number $token.Value
}
function Get-EventCounts($Rows) {
    $counts=[ordered]@{}
    foreach ($group in @($Rows | Group-Object event | Sort-Object Name)) {
        $name=$group.Name
        if ($name -cnotmatch '^[A-Z][A-Z_0-9]{0,70}$') { $name='OTHER' }
        $counts[$name]=[int]$counts[$name]+$group.Count
    }
    $counts
}
function Read-Input([string]$Name) {
    $v=@($cells | Where-Object { $_.StartsWith("$Name=",[StringComparison]::Ordinal) })
    if ($v.Count -eq 1) { $v[0].Substring($Name.Length+1) }
}
# HSS is not a C7 gate. S8|M5|N1|YYYYMMDDTHHMMSS identifies the server-time bar OPEN.
function Convert-HssStamp([string]$Label) {
    [DateTimeOffset]::ParseExact($Label,'yyyyMMddTHHmmss',[cultureinfo]::InvariantCulture,
        [Globalization.DateTimeStyles]::AssumeUniversal).ToUnixTimeSeconds()
}
function Get-HssMonth([string]$RawDate) {
    if ($RawDate -cmatch '^2026\.(06|08)\.01(?: 00:00(?::00)?)?$') { return $RawDate.Substring(0,10) }
    if ($RawDate -ceq '1780272000') {return '2026.06.01'}
    if ($RawDate -ceq '1785542400') {return '2026.08.01'}
    Assert-Record $false 'UNREGISTERED_MONTH_INPUT'
}
function Get-HssEvidence($Rows, $Valid, $SetupKeys, [bool]$FileFound) {
    $matchClock=@{}
    $dropReasons=[Collections.Generic.List[object]]::new()
    $tf=[int]$strategyInputs.InpS8Minutes
    $look=[int]$strategyInputs.InpS8Lookback
    $start=Convert-HssStamp ($sc.from_date.Replace('.','')+'T000000')
    $end=Convert-HssStamp ($sc.to_date.Replace('.','')+'T000000')
    $prefix="S8|M$tf|N$look|"
    $summary=$null
    $late=0
    foreach ($row in $Rows) {
        Assert-Record ($row.strategy_id -ceq 'S8') 'HSS_STRATEGY_ID'
        $v=Read-Pairs $row.detail.Replace('|',';')
        if ($row.event -ceq 'HSS_SUMMARY') {
            Assert-Record ($null -eq $summary -and $row.detail.StartsWith('S8SUM|') -and
                $v.tf -ceq "M$tf" -and [int]$v.N -eq $look -and $v.month -ceq $strategyInputs.InpS8Month -and
                $v.hit -cmatch '^\d+/\d+/\d+$' -and $v.long -cmatch '^\d+/\d+/\d+$') 'HSS_SUMMARY_VARIANT'
            $hits=[int[]]$v.hit.Split('/')
            $longs=[int[]]$v.long.Split('/')
            foreach ($i in 0..2) {
                Assert-Record ($longs[$i] -le $hits[$i] -and (!$i -or ($hits[$i] -le $hits[$i-1] -and
                    $longs[$i] -le $longs[$i-1] -and ($hits[$i]-$longs[$i]) -le ($hits[$i-1]-$longs[$i-1])))) 'HSS_NESTED_COUNTS'
            }
            $summary=[ordered]@{evaluated=[int]$v.eval;short=[int]$v.short;gaps=[int]$v.gap;rejected=[int]$v.rej;none=[int]$v.none;
                hits=$hits;longs=$longs;emitted=[int]$v.emit;stale=[int]$v.stale;duplicates=[int]$v.dup;late=[int]$v.late;
                copy_failures=[int]$v.copyfail;out_of_month=[int]$v.outmonth}
            foreach ($field in 'eval','short','gap','rej','none','emit','stale','dup','late','copyfail','outmonth') {
                Assert-Record ($v[$field] -cmatch '^[0-9]+$') 'HSS_INVALID_COUNTER'
            }
            Assert-Record ($summary.evaluated -eq $summary.short+$summary.gaps+$summary.rejected+$summary.none+$hits[0] -and
                $hits[$look-1] -eq $summary.emitted+$summary.stale+$summary.duplicates) 'HSS_SUMMARY_TOTALS'
            continue
        }
        Assert-Record ($row.event -cin 'HSS_MATCH','HSS_DROP' -and $row.key.StartsWith($prefix,[StringComparison]::Ordinal)) 'HSS_EVENT_OR_VARIANT'
        $open=Convert-HssStamp $row.key.Substring($prefix.Length)
        $trigger=Convert-HssStamp $v.trig
        $lag=[long]$row.time_msc-1000L*$trigger
        Assert-Record ($open -ge $start -and $open -lt $end -and $open % (60*$tf) -eq 0 -and
            $trigger -eq $open+60*$tf -and $lag -ge 0 -and $v.dir -cin '1','-1' -and
            $v.sl -cmatch '^[0-9]+\.\d{2}$' -and $v.ref -cmatch '^[0-9]+\.\d{2}$' -and
            (Convert-Number $v.sl) -gt 0 -and (Convert-Number $v.ref) -gt 0 -and
            ((Convert-Number $v.ref)-(Convert-Number $v.sl))*[int]$v.dir -gt 0) 'HSS_TRIGGER_OR_PRICE'
        if ($row.event -ceq 'HSS_DROP') {
            Assert-Record ($v.drop -cin 'STALE_AFTER_GAP','DUPLICATE') 'HSS_DROP_REASON'
            $dropReasons.Add([pscustomobject]@{event=$v.drop})
            continue
        }
        Assert-Record (!$matchClock.ContainsKey($trigger) -and $lag -lt 60000L*$tf -and
            [long]$v.lag_ms -eq $lag -and $v.exp -ceq $(if ($lag -ge 1000){'NOW+1'}else{'TRIG+1'})) 'HSS_MATCH_TIME'
        if ($lag -ge 1000) {$late++}
        $matchClock[$trigger]=@{side=[int]$v.dir;sl=(Convert-Number $v.sl);ref=(Convert-Number $v.ref);time=[long]$row.time_msc}
    }
    if ($null -ne $summary) {
        Assert-Record ($summary.emitted -eq $matchClock.Count -and $summary.late -eq $late -and
            $summary.duplicates -eq @($dropReasons|Where-Object event -ceq 'DUPLICATE').Count -and
            $summary.stale -eq @($dropReasons|Where-Object event -ceq 'STALE_AFTER_GAP').Count -and
            $summary.longs[$look-1] -eq @($matchClock.Values|Where-Object side -eq 1).Count+
                @($Rows | Where-Object { $_.event -ceq 'HSS_DROP' -and $_.detail -cmatch '^dir=1\|' }).Count) 'HSS_SUMMARY_CLOCKS'
    }
    $linked=@{}
    foreach ($event in $Valid) {
        $v=Read-Pairs $event.detail
        $trigger=[long]$v.trigger
        Assert-Record ($matchClock.ContainsKey($trigger) -and !$linked.ContainsKey($trigger)) 'UNMATCHED_OR_DUPLICATE_ARMED'
        $expected=$matchClock[$trigger]
        Assert-Record ([int]$v.direction -eq $expected.side -and [long]$event.time_msc -eq $expected.time -and
            (Convert-Number $v.sl) -eq $expected.sl -and (Convert-Number $v.ref) -eq $expected.ref -and
            [long]$v.expires -eq [math]::Floor($expected.time/1000)+1) 'HSS_SIGNAL_DRIFT'
        $linked[$trigger]=$true
    }
    $ok=$FileFound -and $null -ne $summary -and $summary.evaluated -gt 0 -and $linked.Count -eq $Valid.Count -and
        $linked.Count -eq $SetupKeys.Count -and $linked.Count -eq $matchClock.Count
    [ordered]@{
        linkage=$(if (!$FileFound) {'MISSING_HSS_AUDIT'} elseif ($ok) {'MATCH_TO_ARMED_VERIFIED'} else {'MATCH_TO_ARMED_UNVERIFIED'})
        matches=$(if ($FileFound) {$matchClock.Count}); drop_events=$(if ($FileFound) {$dropReasons.Count})
        drops_by_reason=(Get-EventCounts $dropReasons); matched_to_armed=$linked.Count; match_clocks_verified=$matchClock.Count
        summary=$summary
    }
}
try {
    $base=(Resolve-Path -LiteralPath $RunDir).Path
    foreach ($path in @($base,(Join-Path $base audit),(Join-Path $base report),(Join-Path $base compiled))) {
        Assert-Record (!((Get-Item -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint)) 'LINKED_DIRECTORY'
    }
    $script:stage='MANIFEST'
    $digest=Get-Digest (Get-RunPath 'native_result.json')
    $manifest=Read-Record 'native_result.json'
    Assert-Record ($manifest.status -ceq 'COMPLETE' -and $manifest.configs_restored -eq $true -and
        $manifest.run_id -cmatch '^[a-zA-Z0-9_-]{1,80}$') 'INCOMPLETE_OR_UNRESTORED'
    $hashes=$manifest.evidence_sha256
    foreach ($name in $hashes.Keys) {
        Assert-Record ((Get-Digest (Get-RunPath $name)) -eq $hashes[$name]) 'EVIDENCE_DIGEST_MISMATCH'
    }
    foreach ($required in 'effective.set','scenario.json','tester.ini','source_manifest.json','data_quality.json','tester_journal.log') {
        Assert-Record ($hashes.Contains($required)) 'MISSING_DIGEST'
    }
    $htmlFiles=@($hashes.Keys | Where-Object { $_ -match '^report/[^/]+\.html$' })
    Assert-Record ($htmlFiles.Count -eq 1) 'REPORT_COUNT'
    $htmlName=$htmlFiles[0]
    $receipt='MANIFEST_ONLY'
    if (Test-Path -LiteralPath (Join-Path $base verified.json)) {
        $proof=Read-Record 'verified.json'
        Assert-Record ($proof.native_result_sha256 -eq $digest -and $proof.report_sha256 -eq $hashes[$htmlName] -and
            $proof.ex5_sha256 -eq $manifest.ex5_sha256 -and $proof.ea_run_id -ceq $manifest.run_id) 'RECEIPT_MISMATCH'
        $receipt='VERIFIED_RECEIPT_MATCH'
    }
    $build=Read-Record 'compiled/build.json'
    $src=Read-Record 'source_manifest.json'
    $ex5=@(Get-ChildItem -LiteralPath (Join-Path $base compiled) -File -Filter '*.ex5')
    Assert-Record ($ex5.Count -eq 1 -and $build.errors -eq 0 -and $build.warnings -eq 0 -and
        $build.source_sha256 -eq $manifest.source_sha256 -and $src.sha256 -eq $manifest.source_sha256 -and
        (Get-Digest (Get-RunPath "compiled/$($ex5[0].Name)")) -eq $manifest.ex5_sha256 -and
        (Get-Digest (Get-RunPath 'compiled/compile.log')) -eq $manifest.compile_log_sha256 -and
        $build.ex5_sha256 -eq $manifest.ex5_sha256 -and $build.compile_log_sha256 -eq $manifest.compile_log_sha256 -and
        $hashes['effective.set'] -eq $manifest.set_sha256) 'BUILD_INPUT_MISMATCH'
    $script:stage='SCENARIO'
    $sc=Read-Record 'scenario.json'
    $quality=Read-Record 'data_quality.json'
    $ini=Get-Content -LiteralPath (Get-RunPath 'tester.ini')
    $settings=Get-Content -LiteralPath (Get-RunPath 'effective.set')
    $journal=Get-Content -Raw -LiteralPath (Get-RunPath 'tester_journal.log')
    foreach ($name in 'model','symbol','currency','deposit','leverage','execution_delay_ms','from_date','to_date') {
        Assert-Record ($sc[$name] -ceq $manifest.scenario[$name]) 'SCENARIO_MISMATCH'
    }
    Assert-Record ($sc.symbol -ceq 'GOLD' -and $sc.currency -ceq 'USD' -and $sc.model -eq 4 -and
        $manifest.model -eq 4 -and $sc.from_date -cmatch '^\d{4}\.\d{2}\.\d{2}$' -and $sc.to_date -cmatch '^\d{4}\.\d{2}\.\d{2}$') 'UNEXPECTED_MARKET_OR_MODEL'
    foreach ($setting in 'Model=4','Symbol=GOLD','Period=M5','Currency=USD','Enabled=0','AllowLiveTrading=0','AllowDllImport=0',
        'UseLocal=1','UseRemote=0','UseCloud=0','Optimization=0','ForwardMode=0','ShutdownTerminal=1',
        "Deposit=$($sc.deposit)","Leverage=1:$($sc.leverage)","ExecutionMode=$($sc.execution_delay_ms)",
        "FromDate=$($sc.from_date)","ToDate=$($sc.to_date)") {
        Assert-Record ($setting -cin $ini) 'INI_MISMATCH'
    }
    Assert-Record ('InpAllowRealTrading=false' -cin $settings -and "InpRunLabel=$($manifest.run_label)" -cin $settings) 'SET_MISMATCH'
    $script:stage='HTML'
    $raw=Get-Content -LiteralPath (Get-RunPath $htmlName) -Encoding Unicode -Raw
    $cells=@(foreach ($m in [regex]::Matches($raw,'(?is)<td\b[^>]*>(.*?)</td>')) {
        $cell=[Net.WebUtility]::HtmlDecode([regex]::Replace($m.Groups[1].Value,'<[^>]*>','')).Trim()
        if ($cell) { $cell }
    })
    Assert-Record ("InpRunLabel=$($manifest.run_label)" -cin $cells -and
        (Get-HtmlField '交易品种|Symbol') -ceq $sc.symbol -and (Get-HtmlField '期间|Period') -ceq "M5 ($($sc.from_date) - $($sc.to_date))" -and
        (Get-HtmlField '杠杆|Leverage') -ceq "1:$($sc.leverage)" -and (Get-HtmlNumber '初始入金|Initial Deposit') -eq $sc.deposit) 'HTML_IDENTITY_MISMATCH'
    # Prefer the actual HTML inputs. Compare every supplied strategy flag and HSS
    # parameter to the effective set, without exporting unrelated inputs.
    $selected=[Collections.Generic.List[string]]::new()
    $strategyInputs=[ordered]@{}
    foreach ($i in 1..8) {
        $key="InpS$i"
        $flag=Read-Input $key
        $supplied=@($settings | Where-Object { $_.StartsWith("$key=",[StringComparison]::Ordinal) })
        if ($null -eq $flag -and !$supplied.Count -and $i -ge 7) { continue }
        Assert-Record ($flag -cin 'true','false' -and $supplied.Count -eq 1 -and $supplied[0] -ceq "$key=$flag") 'STRATEGY_PARAMETER_MISMATCH'
        $strategyInputs[$key]=$flag
        if ($flag -ceq 'true') { $selected.Add("S$i") }
    }
    Assert-Record ($selected.Count -ge 1) 'NO_STRATEGY_SELECTED'
    $isHss='S8' -cin $selected
    if ($isHss) {
        Assert-Record ($strategyInputs.Count -eq 8 -and $selected.Count -le 2 -and
            ($selected.Count -eq 1 -or 'S4' -cin $selected)) 'UNREGISTERED_S8_COMBINATION'
        foreach ($key in 'InpS8Minutes','InpS8Lookback','InpS8Month') {
            $value=Read-Input $key
            $supplied=@($settings | Where-Object { $_.StartsWith("$key=",[StringComparison]::Ordinal) })
            Assert-Record ($supplied.Count -eq 1 -and $null -ne $value) 'MISSING_HSS_PARAMETER'
            $setValue=$supplied[0].Substring($key.Length+1)
            if ($key -ceq 'InpS8Month') {
                $value=Get-HssMonth $value
                Assert-Record ((Get-HssMonth $setValue) -ceq $value -and $value -ceq $sc.from_date) 'HSS_MONTH_MISMATCH'
            } else {
                Assert-Record ($value -ceq $setValue) 'HSS_PARAMETER_MISMATCH'
            }
            $strategyInputs[$key]=$value
        }
        Assert-Record ($strategyInputs.InpS8Minutes -cin '5','15' -and $strategyInputs.InpS8Lookback -cin '1','2','3') 'UNREGISTERED_HSS_VARIANT'
        $risk=Read-Input 'InpRiskS8'
        $setRisk=@($settings | Where-Object { $_.StartsWith('InpRiskS8=',[StringComparison]::Ordinal) })
        Assert-Record ($risk -cmatch '^[0-9]+(?:\.[0-9]+)?$' -and (Convert-Number $risk) -gt 0 -and
            (Convert-Number $risk) -le 1 -and $setRisk.Count -le 1 -and (!$setRisk.Count -or
                (Convert-Number $setRisk[0].Substring('InpRiskS8='.Length)) -eq (Convert-Number $risk))) 'HSS_RISK_MISMATCH'
    }
    $script:stage='TICKS'
    $metaRows=@(Read-Audit 'run_metadata' 'RUN_METADATA')
    $contractRows=@(Read-Audit 'contract_snapshot' 'CONTRACT_SNAPSHOT' | Where-Object key -ceq 'ACCOUNT')
    Assert-Record ($metaRows.Count -eq 1 -and $contractRows.Count -eq 1) 'METADATA_COUNT'
    $meta=Read-Pairs $metaRows[0].detail
    $contract=Read-Pairs $contractRows[0].detail
    foreach ($record in $meta,$contract) {
        Assert-Record ($record.run_kind -ceq $manifest.run_label -and $record.tester -eq '1' -and $record.symbol -ceq 'GOLD' -and
            $record.currency -ceq 'USD' -and (Convert-Number $record.initial_balance) -eq $sc.deposit) 'METADATA_MISMATCH'
    }
    $tickCount=Get-HtmlNumber '报价|Ticks'
    $finishes=[regex]::Matches($journal,'(?im)GOLD,M5:\s*(\d+) ticks,\s*(\d+) bars generated\.[^\r\n]*Test passed')
    $ticksAgree=$tickCount -gt 0 -and $finishes.Count -gt 0 -and $tickCount -eq $quality.report_ticks
    foreach ($finish in $finishes) { if ([long]$finish.Groups[1].Value -ne $tickCount) { $ticksAgree=$false } }
    $unverified=@(foreach ($key in 'requested_real_tick_model','report_100_percent_real_ticks','report_matches_run_label',
        'journal_matches_run_label','journal_matches_expert_dates_symbol','broker_real_tick_mode_matches_report',
        'report_and_journal_tick_counts_match','contract_build_symbol_currency_match','no_reported_tick_fallback','journal_offsets_intact') {
        if ($quality.checks[$key] -ne $true -or $manifest.data_quality_checks[$key] -ne $true) { $key }
    })
    $tickEvidence=$ticksAgree -and $unverified.Count -eq 0 -and $manifest.data_quality_verified -and
        $journal.Contains("InpRunLabel=$($manifest.run_label)") -and $journal -match 'GOLD,M5 [^\r\n]*generating based on real ticks' -and
        $contract.build -eq $quality.build -and $sc.execution_delay_ms -eq $quality.execution_delay_ms
    $script:stage='TRADE_TOTALS'
    $statRows=@(Read-Audit 'tester_statistics' 'NATIVE_STATISTICS')
    Assert-Record ($statRows.Count -eq 1) 'STATISTICS_COUNT'
    $stat=Read-Pairs $statRows[0].detail
    $closed=@(Read-Audit 'complete_trades' 'CLOSED' -Optional)
    $deals=@(Read-Audit 'deals' 'DEAL' -Optional)
    $nt=Get-HtmlNumber '交易总计|Total Trades'
    $nd=Get-HtmlNumber '总成交|Total Deals'
    $net=Convert-Number $stat.net_profit
    $eq=Convert-Number $stat.equity_dd
    $eqPct=Convert-Number $stat.equity_dd_relative_pct
    $balance=Get-HtmlNumber '最大结余亏损|Balance Drawdown Maximal'
    $balPct=Get-HtmlNumber '相对结余亏损|Balance Drawdown Relative'
    $sharpe=Get-HtmlNumber '夏普比率|Sharpe Ratio'
    $recovery=$null
    $nativePf=$null
    Assert-Record ($nt -eq (Convert-Number $stat.trades) -and ($nt -gt 0) -eq ($closed.Count -gt 0) -and $nd -eq $deals.Count -and
        [math]::Abs($net-(Get-HtmlNumber '总净盈利|Total Net Profit')) -lt 0.00501 -and
        [math]::Abs($eq-(Get-HtmlNumber '最大净值亏损|Equity Drawdown Maximal')) -lt 0.00501 -and
        [math]::Abs($eqPct-(Get-HtmlNumber '相对净值亏损|Equity Drawdown Relative')) -lt 0.00501) 'REPORT_AUDIT_TOTALS_MISMATCH'
    # Do not turn an undefined native PF into a large score for a no-loss sample.
    $grossLoss=Get-HtmlNumber '毛损|Gross Loss'
    Assert-Record ($grossLoss -le 0) 'UNEXPECTED_GROSS_LOSS'
    $nativePfFlag=if (!$nt) {'NO_TRADES'} elseif ($grossLoss -eq 0) {'NO_GROSS_LOSS'} else {'FINITE'}
    if ($nt -and $grossLoss -ne 0) {
        $nativePf=Get-HtmlNumber '盈利因子|Profit Factor'
        Assert-Record ([math]::Abs($nativePf-(Convert-Number $stat.profit_factor)) -lt 0.00501) 'PF_MISMATCH'
        $nativePf=Convert-Number $stat.profit_factor
    } else {
        # HTML and CSV may encode an undefined PF as DBL_MAX, infinity or zero.
        # No decimal conversion is allowed when the native denominator vanishes.
        $pfText=[string]$stat.profit_factor
        $pfSentinel=$pfText -match '^(?:1\.797693\d*[eE]\+?308|1797693\d{302}(?:\.0+)?|(?:1\.#[\w]+|[+-]?inf(?:inity)?))$'
        if ($nt -and $pfSentinel) { $nativePfFlag='NO_GROSS_LOSS_SENTINEL' }
    }
    if ($nt -and $balance -gt 0) {
        $recovery=Get-HtmlNumber '采收率|Recovery Factor'
        Assert-Record ([math]::Abs($recovery-(Convert-Number $stat.recovery)) -lt 0.00501) 'RECOVERY_MISMATCH'
        $recovery=Convert-Number $stat.recovery
    } else { $recovery=$null }
    $script:stage='POSITION_MATCH'
    $byPosition=@{}
    $tickets=@{}
    foreach ($d in $deals) {
        $v=Read-Pairs $d.detail
        $pos=$v.position_id
        Assert-Record ($pos -and $v.deal_ticket -and !$tickets.ContainsKey($v.deal_ticket)) 'DUPLICATE_OR_MISSING_TICKET'
        $tickets[$v.deal_ticket]=$true
        if (!$byPosition.ContainsKey($pos)) { $byPosition[$pos]=@{inQty=0d;outQty=0d;profit=0d;commission=0d;swap=0d;fee=0d;net=0d} }
        $p=$byPosition[$pos]
        $qty=Convert-Number $v.volume
        Assert-Record ($qty -gt 0 -and $v.entry -in '0','1','3') 'UNSUPPORTED_DEAL_ENTRY_OR_SIZE'
        if ($v.entry -eq '0') { $p.inQty+=$qty } else { $p.outQty+=$qty }
        foreach ($field in 'profit','commission','swap','fee','net') { $p[$field]+=Convert-Number $v[$field] }
    }
    Assert-Record ($closed.Count -eq $byPosition.Count) 'INCOMPLETE_POSITION_HISTORY'
    $profit=0d; $lots=0d; $fee=0d; $commission=0d; $swap=0d; $positive=0d; $negative=0d
    $streak=0; $maxStreak=0; $wins=0; $losses=0; $flat=0
    $seen=@{}
    $outcomes=@(foreach ($c in $closed) {
        $v=Read-Pairs $c.detail
        $pos=$v.position_id
        Assert-Record ($byPosition.ContainsKey($pos) -and !$seen.ContainsKey($pos) -and $v.currency -ceq 'USD') 'POSITION_IDENTITY'
        $p=$byPosition[$pos];$seen[$pos]=$true
        foreach ($field in 'profit','commission','swap','fee','net') {
            Assert-Record ([math]::Abs($p[$field]-(Convert-Number $v[$field])) -lt 0.000001) 'POSITION_AMOUNT_MISMATCH'
        }
        Assert-Record ($p.inQty -eq $p.outQty -and $p.inQty -eq (Convert-Number $v.volume) -and
            [math]::Abs($p.net-$p.profit-$p.commission-$p.fee-$p.swap) -lt 0.000001) 'POSITION_QUANTITY_OR_COST_MISMATCH'
        $lots+=$p.inQty; $fee+=$p.fee; $commission+=$p.commission; $swap+=$p.swap; $profit+=$p.profit
        [pscustomobject]@{time=[long]$v.exit_time;value=$p.net;strategy=$c.strategy_id;setup=$v.setup}
    })
    foreach ($c in ($outcomes|Sort-Object -Property time -Stable)) {
        if ($c.value -lt 0) { $losses++; $negative+=$c.value; $streak++; $maxStreak=[math]::Max($streak,$maxStreak) }
        else { $streak=0; if ($c.value -gt 0) { $wins++; $positive+=$c.value } else { $flat++ } }
    }
    $explicitCost=-($fee+$commission+$swap)
    Assert-Record ([math]::Abs($positive+$negative-$net) -lt 0.000001 -and
        [math]::Abs($profit-$explicitCost-$net) -lt 0.000001) 'UNRECONCILED_NET'
    $script:stage='SETUP_FUNNEL'
    $gates=@(Read-Audit 'c7_combo' 'C7_SETUP' -Optional)
    $final=@(Read-Audit 'c7_combo' 'C7_FINAL' -Optional)
    $armed=@(Read-Audit 'signals' 'ARMED' -Optional)
    $reserved=@(Read-Audit 'orders_audit' 'RESERVED' -Optional)
    $sent=@(Read-Audit 'orders_audit' 'ORDER_SENT' -Optional)
    $decisions=@(Read-Audit 'decision_log' -Optional)
    $issues=@(Read-Audit 'execution_errors' -Optional)
    $events=@(Read-Audit 'position_events' -Optional)
    $strategies=@($meta.enabled_strategies.Split(','))
    Assert-Record (($strategies -join ',') -ceq ($selected -join ',')) 'ENABLED_STRATEGIES_DRIFT'
    $funnel=[ordered]@{}
    foreach ($id in $strategies) {
        Assert-Record ($id -cmatch '^S[1-8]$' -and !$funnel.Contains($id)) 'STRATEGY_ID'
        $op=@($gates|Where-Object strategy_id -ceq $id)
        $valid=@($armed|Where-Object strategy_id -ceq $id)
        $res=@($reserved|Where-Object strategy_id -ceq $id)
        $requests=@($sent|Where-Object strategy_id -ceq $id)
        $done=@($outcomes|Where-Object strategy -ceq $id)
        $ds=@($decisions|Where-Object strategy_id -ceq $id)
        $retained=@{}
        $known=@{}
        $ready=0
        $vfiChecked=0
        $off=0
        foreach ($g in $op) {
            Assert-Record (!$known.ContainsKey($g.key)) 'DUPLICATE_SETUP'
            $known[$g.key]=$true
            $v=Read-Pairs $g.detail
            if ($v.ready -eq '1') { $ready++ }
            if ($v.allow -eq '1') { $retained[$g.key]=$true }
            if ($id -ceq 'S4' -and $v.policy -ceq 'VFI_SIGNAL_DELTA' -and $v.ready -ceq '1') {
                $delta=Convert-Number $v.delta
                $clock=[long]$v.trigger
                Assert-Record ([long]$v.source_bar+300 -eq $clock -and [long]$v.available_at -eq $clock -and
                    [long]$g.time_msc -ge $clock*1000L -and [long]$g.time_msc -lt ([long]$v.expires)*1000L -and
                    $v.volume_mode -ceq 'TICK' -and [math]::Abs((Convert-Number $v.vfi)-(Convert-Number $v.signal)-$delta) -lt 0.0000000000021d -and
                    [int](([int]$v.direction)*$delta -gt 0) -eq [int]$v.pass -and $v.pass -eq $v.allow) 'VFI_EVIDENCE_MISMATCH'
                $vfiChecked++
            }
            if ($v.mode -ceq '0' -and $v.policy -ceq 'ORIGINAL' -and $v.allow -ceq '1') { $off++ }
        }
        $summary=@($final|Where-Object strategy_id -ceq $id)
        $hasSummary=$summary.Count -eq 1
        if ($hasSummary) {
            $counts=Read-Pairs $summary[0].detail
            Assert-Record ([int]$counts.attempted -eq $known.Count -and [int]$counts.allowed -eq $retained.Count -and
                [int]$counts.ready -eq $ready) 'FINAL_GATE_TOTALS'
        }
        $validKeys=@{}; $resKeys=@{}; $closedKeys=@{}; $last=@{}
        foreach ($v in $valid) { $validKeys[$v.key]=$true }
        foreach ($v in $res) { $resKeys[$v.key]=$true }
        foreach ($v in $done) { $closedKeys[$v.setup]=$true }
        foreach ($v in $ds) { $last[$v.key]=$v }
        $unreserved=@($validKeys.Keys | Where-Object { !$resKeys.ContainsKey($_) })
        $stops=@(foreach ($key in $unreserved) {
            if ($last.ContainsKey($key)) { $last[$key] } else { [pscustomobject]@{event='NO_FINAL_REASON_RECORDED'} }
        })
        $flowOK=$hasSummary -and $retained.Count -eq $validKeys.Count -and
            @($validKeys.Keys|Where-Object {!$retained.ContainsKey($_)}).Count -eq 0 -and
            @($resKeys.Keys|Where-Object {!$validKeys.ContainsKey($_)}).Count -eq 0 -and
            @($closedKeys.Keys|Where-Object {!$resKeys.ContainsKey($_)}).Count -eq 0
        if ($id -ceq 'S8') {
            Assert-Record ($op.Count -eq 0) 'UNEXPECTED_C7_ON_HSS'
            $hssRows=@(Read-Audit 'hss8' -Optional)
            $found=$hashes.Contains("audit/$($manifest.run_id)_hss8.csv")
            $hss=Get-HssEvidence $hssRows $valid $validKeys $found
            $linkedOK=$hss.linkage -eq 'MATCH_TO_ARMED_VERIFIED' -and
                @($resKeys.Keys|Where-Object {!$validKeys.ContainsKey($_)}).Count -eq 0 -and
                @($closedKeys.Keys|Where-Object {!$resKeys.ContainsKey($_)}).Count -eq 0
            $funnel[$id]=[ordered]@{
                status=$(if ($linkedOK) {'SETUP_KEYS_MATCH'} else {'HSS_EVIDENCE_UNVERIFIED'})
                hss=$hss; attempts=$null; accepted=$hss.matches; filtered=$null
                armed=$validKeys.Count; reserved=$resKeys.Count; sent_events=$requests.Count
                closed=$done.Count; distinct_closed_setups=$closedKeys.Count
                armed_without_reservation=$unreserved.Count
                last_seen_reason_on_unreserved=(Get-EventCounts $stops)
                all_logged_decisions=(Get-EventCounts $ds)
            }
            continue
        }
        $funnel[$id]=[ordered]@{
            status=$(if ($flowOK) {'SETUP_KEYS_MATCH'} else {'UNVERIFIED_OR_NON_C7'})
            attempts=$known.Count; ready=$ready; accepted=$retained.Count; filtered=$known.Count-$retained.Count
            vfi_checked=$vfiChecked; gate_off=$off; armed=$validKeys.Count; reserved=$resKeys.Count
            sent_events=$requests.Count; closed=$done.Count; distinct_closed_setups=$closedKeys.Count
            armed_without_reservation=$unreserved.Count
            last_seen_reason_on_unreserved=(Get-EventCounts $stops)
            all_logged_decisions=(Get-EventCounts $ds)
        }
    }
    $script:stage='OUTPUT'
    $tradeCount=$closed.Count
    $gateOK=@($funnel.Values|Where-Object status -ne 'SETUP_KEYS_MATCH').Count -eq 0
    $trial=$strategyInputs
    foreach ($switch in 'InpC7Mode','InpUseBreakEven','InpBETriggerR','InpUseATRTrail','InpUsePartial','InpManagedEngine','InpRiskS4','InpRiskS7','InpRiskS8','InpPortfolioRiskPct') {
        $value=Read-Input $switch
        if ($null -ne $value -and $value -cmatch '^(?:true|false|[0-9]+(?:\.[0-9]+)?)$') { $trial[$switch]=$value }
    }
    $status=if (!$tickEvidence) {'TICK_EVIDENCE_UNVERIFIED'} elseif (!$gateOK) {'FUNNEL_UNVERIFIED'} elseif (!$tradeCount) {'NO_TRADES'} else {'RECONCILED'}
    [ordered]@{
        status=$status; scope='MT5_DEVELOPMENT_DIAGNOSTIC_ONLY'; scenario=[ordered]@{
            symbol='GOLD'; period='M5';from=$sc.from_date;to_exclusive=$sc.to_date
            initial_usd=[decimal]$sc.deposit; leverage=[int]$sc.leverage; delay_request_ms=[int]$sc.execution_delay_ms
            observed_delay_ms=$null; parameters=$trial
        }
        net_usd=$net; equity_dd_usd=$eq; equity_relative_pct=$eqPct; balance_dd_usd=$balance; balance_relative_pct=$balPct
        native_pf=$nativePf; native_pf_status=$nativePfFlag; matched_net_pf_status=$(if (!$tradeCount) {'NO_TRADES'} elseif (!$losses) {'NO_LOSING_POSITIONS'} else {'FINITE'}); matched_net_pf=(Get-Ratio $positive (-$negative)); trades=$tradeCount; native_trades=$nt; deals=$deals.Count
        wins=$wins; losses=$losses; flat=$flat; win_pct=(Get-Ratio (100*$wins) $tradeCount)
        mean_net_win=(Get-Ratio $positive $wins); mean_net_loss=(Get-Ratio $negative $losses)
        net_payoff_ratio=(Get-Ratio ($positive*$losses) (-$negative*$wins)); net_expectancy=(Get-Ratio $net $tradeCount)
        max_loss_streak=$(if ($tradeCount) {$maxStreak}); matched_lots=$lots
        fees=[ordered]@{commission=$commission;fee=$fee;swap=$swap}
        explicit_net_cost_usd=$explicitCost; explicit_net_cost_usd_per_lot=(Get-Ratio $explicitCost $lots)
        cost_scope='MATCHED_COMMISSION_FEE_SWAP_ONLY_SPREAD_AND_SLIPPAGE_NOT_DEDUCTED_AGAIN'
        cost_model=$(if ($contract.cost_model -ceq 'CALIBRATED') {'CALIBRATED'} else {'UNCALIBRATED_OR_UNKNOWN'})
        native_sharpe_html=$(if ($tradeCount) {$sharpe}); native_recovery=$recovery
        recomputed_balance_recovery=(Get-Ratio $net $balance); equity_recovery=(Get-Ratio $net $eq)
        score=$null; reason='SCORE_TARGETS_UNSET'
        funnel=$funnel; execution_errors=(Get-EventCounts $issues); position_events=(Get-EventCounts $events)
        quality=[ordered]@{
            model=4; build=[int]$quality.build; reported_ticks=[long]$tickCount; verified=[bool]$tickEvidence
            report_and_journal_counts_match=$ticksAgree; journal_real_tick_mode=($journal -match 'GOLD,M5 [^\r\n]*generating based on real ticks')
            no_reported_tick_fallback=[bool]$quality.checks.no_reported_tick_fallback
            coverage_independently_verified=$false; unverified_checks=$unverified
        }
        evidence=[ordered]@{
            receipt=$receipt; configs_restored=$true; verified_artifact_count=$hashes.Count
            manifest_sha256=$digest; report_sha256=$hashes[$htmlName]; source_sha256=$manifest.source_sha256
            ex5_sha256=$manifest.ex5_sha256; compile_log_sha256=$manifest.compile_log_sha256
            set_sha256=$manifest.set_sha256; ini_sha256=$hashes['tester.ini']
        }
    } | ConvertTo-Json -Depth 8
} catch {
    # Do not disclose filenames or raw values from malformed local evidence.
    [ordered]@{status='REJECTED';stage=$script:stage;code=$script:fault;line=$_.InvocationInfo.ScriptLineNumber} | ConvertTo-Json -Compress
    exit 1
}
