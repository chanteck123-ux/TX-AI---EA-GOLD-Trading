#requires -Version 7.3
# Read completed tester archives only. No terminal, broker connection, or live configuration.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RunsRoot,
    [Parameter(Mandatory)][string]$ReferenceRoot,
    [Parameter(Mandatory)][string]$Archive,
    [ValidateRange(1,1440)][int]$Cycles=1,
    [ValidateRange(1,3600)][int]$Seconds=20
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$policyHash='541a135db30132b7b75ccb1bd6210bdfd14f4ff2649b89812253622bd96439e2'
function Assert-Pair($Ok,[string]$Reason) { if(!$Ok){throw $Reason} }
function Get-PairSha($Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }
function Get-PairRun($Root,$Key,$Month,$Mode) {
    $dir=Join-Path $Root $Key
    $end=Join-Path $dir 'state_evidence/manifest.json'
    if (!(Test-Path -LiteralPath $end)) { return $null }
    $state=Get-Content -LiteralPath $end -Raw|ConvertFrom-Json
    $record=Get-Content -LiteralPath "$dir/native_result.json" -Raw|ConvertFrom-Json
    Assert-Pair ($state.queue_id -ceq $Key -and $state.run_id -ceq $record.run_id -and
        $state.native_receipt_sha256 -eq (Get-PairSha "$dir/native_result.json") -and
        $state.source_commit -ceq $study.source -and $state.configs_restored) 'Bad run identity'
    foreach ($name in 'state.journal','initialized.marker') {
        Assert-Pair ($state.state_sha256.$name -eq (Get-PairSha "$dir/state_evidence/$name")) 'State evidence drift'
    }
    $raw=& (Join-Path $PSHOME pwsh) -NoProfile -NonInteractive -File "$PSScriptRoot/Measure-Native.ps1" -RunDir $dir
    Assert-Pair ($LASTEXITCODE -eq 0) "Raw evidence rejected: $Key"
    $out=$raw|ConvertFrom-Json -AsHashtable
    $sc=$out.scenario
    $f=$out.funnel.S4
    $dates=if($Month -eq 'JUNE'){'2026.06.01/2026.07.01'}else{'2026.08.01/2026.09.01'}
    Assert-Pair ($out.status -ceq 'RECONCILED' -and $out.quality.verified -and $out.quality.model -eq 4 -and
        $out.evidence.ex5_sha256 -eq $study.ex5 -and $out.evidence.configs_restored -and $out.evidence.receipt -ceq 'VERIFIED_RECEIPT_MATCH' -and
        $sc.symbol -ceq 'GOLD' -and $sc.period -ceq 'M5' -and $sc.initial_usd -eq 500 -and $sc.leverage -eq 1000 -and
        $sc.delay_request_ms -eq 250 -and ($sc.from+'/'+$sc.to_exclusive) -ceq $dates) 'Run not comparable'
    $params=$sc.parameters
    Assert-Pair ($params.InpC7Mode -ceq [string]$Mode -and $params.InpUseBreakEven -ceq 'true' -and
        $params.InpBETriggerR -eq '1.25' -and $params.InpUseATRTrail -ceq 'false' -and $params.InpUsePartial -ceq 'false' -and
        $params.InpManagedEngine -eq '4' -and [decimal]$params.InpRiskS4 -eq 2 -and [decimal]$params.InpPortfolioRiskPct -eq 2) 'Risk or filter changed'
    $expect=@('InpAllowRealTrading=false','InpAudit=true','InpPanel=false','InpS1=false','InpS2=false','InpS3=false','InpS4=true','InpS5=false','InpS6=false')
    if ($Key.StartsWith('VF1_')) { $expect+=@("InpC7Mode=$Mode",'InpUseBreakEven=true') }
    $lines=@(Get-Content -LiteralPath "$dir/effective.set"|Where-Object {$_ -and $_ -cnotlike 'InpRunLabel=*'})
    Assert-Pair ((($lines|Sort-Object) -join ',') -ceq (($expect|Sort-Object) -join ',')) 'Unexpected input'
    Assert-Pair ($f.status -ceq 'SETUP_KEYS_MATCH' -and $f.attempts -gt 0 -and
        (($Mode -eq 0 -and $f.gate_off -eq $f.attempts) -or ($Mode -eq 2 -and $f.vfi_checked -eq $f.attempts))) 'Filter path unclear'
    $out.evidence.state_manifest_sha256=Get-PairSha $end
    return $out
}
function Write-PairSnapshot($Record) {
    $bytes=[Text.Encoding]::UTF8.GetBytes(($Record|ConvertTo-Json -Depth 15).Replace("`r",'')+"`n")
    $sha=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
    [void][IO.Directory]::CreateDirectory($Archive)
    $file=Join-Path $Archive "$sha.json"
    if (!(Test-Path -LiteralPath $file)) {
        $tmp=Join-Path $Archive ([guid]::NewGuid().ToString('N')+'.tmp')
        [IO.File]::WriteAllBytes($tmp,$bytes)
        [IO.File]::Move($tmp,$file,$false)
    }
    Assert-Pair ((Get-PairSha $file) -ceq $sha) 'Corrupt receipt'
    $sha
}
for ($cycle=0; $cycle -lt $Cycles; $cycle++) {
    if ($cycle) { Start-Sleep -Seconds $Seconds }
    Assert-Pair ((Get-PairSha "$PSScriptRoot/factor-policy.json") -ceq $policyHash) 'Policy changed'
    $study=Get-Content "$PSScriptRoot/factor-policy.json" -Raw|ConvertFrom-Json
    $runs=[ordered]@{}
    $pairs=[ordered]@{}
    $safety=[Collections.Generic.List[string]]::new()
    $miss=$false
    $gain=$false
    foreach ($m in 'JUNE','AUG') {
        $refId=if($m -ceq 'JUNE'){'F28_08_JUNE'}else{'F28_09_AUG'}
        $ref=Get-PairRun $ReferenceRoot $refId $m 2
        Assert-Pair ($null -ne $ref) 'Historical control missing'
        foreach ($v in 'OFF','ON') {
            $id="VF1_${v}_$m"
            $data=Get-PairRun $RunsRoot $id $m $(if($v -ceq 'ON'){2}else{0})
            if ($null -eq $data) {continue}
            Assert-Pair ($data.quality.build -eq $ref.quality.build -and $data.quality.reported_ticks -eq $ref.quality.reported_ticks -and
                $data.evidence.source_sha256 -ceq $ref.evidence.source_sha256) 'Build or data drift'
            $runs[$id]=$data
            foreach ($event in $data.execution_errors.Keys) {
                if ($event -ne 'DAILY_EQUITY_STOP') { $safety.Add("$id/$event") }
            }
        }
        if (!$runs.Contains("VF1_ON_$m") -or !$runs.Contains("VF1_OFF_$m")) {continue}
        $on=$runs["VF1_ON_$m"]
        $off=$runs["VF1_OFF_$m"]
        $diff=[ordered]@{}
        foreach($k in 'net_usd','equity_dd_usd','equity_relative_pct','balance_dd_usd','native_pf','trades','explicit_net_cost_usd','explicit_net_cost_usd_per_lot','net_expectancy','matched_lots'){
            Assert-Pair ($null -ne $on[$k] -and $null -ne $off[$k] -and $ref[$k] -eq $on[$k]) "Missing metric or baseline drift: $m $k"
            $diff[$k]=[Math]::Round([decimal]$off[$k]-[decimal]$on[$k],10)
        }
        $miss=$miss -or $diff.net_usd -lt 0 -or $diff.equity_dd_usd -gt 0 -or $diff.equity_relative_pct -gt 0
        $gain=$gain -or $diff.net_usd -gt 0
        $pairs[$m]=[ordered]@{reference_manifest=$ref.evidence.manifest_sha256;control_metrics_match=$true;off_minus_on=$diff}
    }
    $state=if ($pairs.Count -ne 2){'WAIT_FOR_MATCHED_RUNS'}elseif($safety.Count){'HOLD_FOR_RECONCILIATION'}elseif($miss -or !$gain){'RETAIN_CONTROL_SWITCH_HYPOTHESIS'}else{'HOLD_FOR_INDEPENDENT_REVIEW'}
    $recommend=if($state -eq 'WAIT_FOR_MATCHED_RUNS'){'Collect only; no ranking.'}elseif($safety.Count){'Reconcile execution events and daily stops before another variant. Preserve both versions.'}elseif($miss -or !$gain){'Retain VFI control. Review VFI change and matched random benchmarks.'}else{'Check risk and engine parity before validation.'}
    $payload=[ordered]@{
        batch=$study.id;family='S4_GOLD_M5_VFI';policy_sha256=$policyHash;source=$study.source;weight_version='V12_PF35_20261215'
        completed=$runs.Count;result=$state;economic_rule=$(if ($pairs.Count -eq 2){if ($miss -or !$gain){'NO_IMPROVEMENT'}else{'IMPROVED_PENDING_SAFETY'}}else{'PENDING'})
        safety_review=$safety.ToArray();recommendation=$recommend;score=$null;score_status='SCORE_TARGETS_UNSET'
        automatic_promotion=$false;active_trading=$false;reviewed=$false;months=$pairs;runs=$runs
    }
    $fingerprint=Write-PairSnapshot $payload
    [ordered]@{id=$fingerprint;state=$state;completed=$runs.Count;months=$pairs}|ConvertTo-Json -Depth 6 -Compress
    if ($pairs.Count -eq 2) {break}
}
