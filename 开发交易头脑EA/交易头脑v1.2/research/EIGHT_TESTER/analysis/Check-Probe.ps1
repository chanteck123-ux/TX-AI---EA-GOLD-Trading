#requires -Version 7.5
param([Parameter(Mandatory)][string]$Lab)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
function Confirm-Probe($test,[string]$note){if(!$test){throw $note}}
function Get-Digest($p){(Get-FileHash -LiteralPath $p).Hash.ToLowerInvariant()}
function Read-Probe($id,$dir){
    $meta=Get-Content "$dir/verified.json" -Raw|ConvertFrom-Json
    $source=Get-Content "$dir/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
    Confirm-Probe ($meta.queue_id -ceq $id -and $meta.ea_run_id -ceq $source.run_id -and
        $source.status -ceq 'COMPLETE' -and $source.configs_restored -and $source.data_quality_verified -and
        $meta.native_result_sha256 -ieq (Get-Digest "$dir/native_result.json")) 'receipt'
    foreach($p in $source.evidence_sha256.GetEnumerator()){Confirm-Probe ($p.Value -ieq (Get-Digest "$dir/$($p.Key)")) 'run hash'}
    return $source
}
function Get-Rows($from,$stem,$required=$true){
    $name="$($from.run_id)_$stem.csv"
    $p=Join-Path $from.location "audit/$name"
    if(!$from.evidence_sha256.Contains("audit/$name")){
        Confirm-Probe (!$required -and !(Test-Path $p)) "missing or unsigned $stem"
        return
    }
    Import-Csv -LiteralPath $p
}
$Lab=(Resolve-Path -LiteralPath $Lab).Path
$root="$Lab/eight_native"
$case='T8_R5_LIMIT'
$study="$Lab/checks/probe-policy.json"
Confirm-Probe ((Get-Digest $study) -ceq '9e202d87a07be1973af86f38b53fa5ca031647c02c5fbe16fc8990832e8aaef5') 'probe policy'
$dir="$root/R5/INJECTION/TB500_S4S8_V12_Test/runs/$case"
$base="$root/R4/PRODUCTION/TB500_S4S8_V12/runs/T8_R4_S4_JUNE"
$probe=Read-Probe $case $dir
$reference=Read-Probe 'T8_R4_S4_JUNE' $base
$probe.location=$dir
$reference.location=$base
$h=@(Get-ChildItem "$Lab/eight/R4/*.mqh")
Confirm-Probe ($h.Count -eq 6) 'expected six headers'
foreach($file in $h){
    Confirm-Probe ((Get-Digest $file.FullName) -ceq (Get-Digest "$Lab/eight/R5/$($file.Name)")) 'header changed'
}
$identity=Get-Content "$root/ids/$case.json" -Raw|ConvertFrom-Json
Confirm-Probe ($identity.build.build_type -ceq 'INJECTION' -and $identity.period -ceq 'SMOKE' -and
    $identity.build.ex5_sha256 -ieq $probe.ex5_sha256 -and $identity.input_sha256 -ieq (Get-Digest "$Lab/eight_inputs/S4_ON.set")) 'injection scope'
$journal=Get-Content "$dir/tester_journal.log" -Raw
Confirm-Probe ($journal.Contains('TB8_INJECTION used_pct=2.00 run_validity=DIAGNOSTIC_INJECTION_NOT_PERFORMANCE')) 'probe marker'
Confirm-Probe ($journal -match 'E8_MAP_TEST 50/50' -and $journal -match 'E8_OWN_RISK_OK' -and $journal -match 'RE28_SUMMARY gate=OPEN reason=RE28_OPEN allowed_checks=[1-9]\d* denied_checks=0 reserved_after_check=0') 'early gate'
$decisions=@(Get-Rows $probe 'decision_log'|Where-Object {$_.event -clike 'TOTAL_RISK*'})
$signals=@(Get-Rows $probe 'signals'|Where-Object {$_.event -ceq 'ARMED' -and $_.strategy_id -ceq 'S4'})
$keys=@($decisions.key |Sort-Object -Unique)
Confirm-Probe ($keys.Count -gt 0 -and $signals.Count -gt 0) 'no admission attempt'
foreach($r in $decisions){
    Confirm-Probe ($r.key -cin $signals.key -and $r.strategy_id -ceq 'S4' -and $r.event -cmatch '^TOTAL_RISK\|act=0\|used=2\.0000\|add=([0-9.]+)$') 'typed rejection'
    $pct=[decimal]::Parse($Matches[1],[cultureinfo]::InvariantCulture)
    Confirm-Probe ($pct -gt 0 -and $pct -le 2.0001) 'additional risk'
}
foreach($type in 'orders_audit','deals','complete_trades'){Confirm-Probe (@(Get-Rows $probe $type $false).Count -eq 0) 'unexpected trade'}
$stats=@(Get-Rows $probe 'tester_statistics')
Confirm-Probe ($stats.Count -eq 1 -and $stats[0].detail -cmatch '^net_profit=0\.0+;equity_dd=0\.0+;' -and $stats[0].detail -cmatch ';trades=0\.0+;') 'statistics'
$normal=@(Get-Rows $reference 'orders_audit'|Where-Object {$_.server_time -like '2026.06.01*' -and $_.event -ceq 'RESERVED'})
$overlap=@($normal|Where-Object {$_.key -cin $keys})
Confirm-Probe ($normal.Count -eq 2 -and $overlap.Count -eq 2) 'control comparison'
$spot=foreach($row in $overlap){
    $check=@($decisions|Where-Object {$_.key -ceq $row.key -and $_.time_msc -ceq $row.time_msc})
    Confirm-Probe ($check.Count -eq 1 -and $check[0].detail -match '^equity=500\.0+;initial_risk=0\.0+;equity_risk=0\.0+$') 'probe base at common quote'
    Confirm-Probe ($row.detail -cmatch ';risk=([0-9]+\.[0-9]+);budget=') 'control risk'
    $usd=[decimal]::Parse($Matches[1],[cultureinfo]::InvariantCulture)
    Confirm-Probe ($check[0].event -cmatch 'add=([0-9]+\.[0-9]+)$') 'probe percentage'
    $add=[decimal]::Parse($Matches[1],[cultureinfo]::InvariantCulture)
    Confirm-Probe ([math]::Abs($add-100D*$usd/500D) -le 0.00005D) 'unit conversion'
    [ordered]@{control_planned_risk_usd=$usd;probe_equity_usd=500;reported_add_percent=$add}
}
[ordered]@{
    id=$case;type='SYNTHETIC_OCCUPANCY_ADAPTER_ONLY';status='REJECTED_AS_EXPECTED'
    input_sha256=$identity.input_sha256;policy_sha256=Get-Digest $study;source=$identity.build.source_commit
    headers_same_as_r4=$h.Count;compile_log=$identity.build.compile_log_sha256;ex5=$probe.ex5_sha256
    receipt=Get-Digest "$dir/native_result.json";control_receipt=Get-Digest "$base/native_result.json"
    control_first_day_reserved=$normal.Count;control_keys_also_rejected=$overlap.Count
    same_setup_and_millisecond_amount_checks=@($spot)
    map_gate='OPEN';s4_armed=$signals.Count;logged_total_risk=$decisions.Count
    distinct_total_risk=$keys.Count;assumed_used_pct=2;reservations=0;sent=0;trades=0;net_usd=0;equity_dd_usd=0
    real_second_position=$false;concurrent_strategy_verification=$false;promotion=$false
}|ConvertTo-Json -Depth 4
