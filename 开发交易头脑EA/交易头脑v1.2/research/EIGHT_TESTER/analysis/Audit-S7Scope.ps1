#requires -Version 7.5
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Lab)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Assert-Scope($condition,[string]$message){if(!$condition){throw "S7 scope mismatch $message"}}
function Digest-Scope($path){(Get-FileHash -LiteralPath $path).Hash.ToLowerInvariant()}
function Read-ScopeRecord($path){Get-Content -LiteralPath $path -Raw|ConvertFrom-Json -AsHashtable}
$base="$PSScriptRoot/.."
$reg=Read-ScopeRecord "$base/ledger-policy.json"
$hash=Digest-Scope "$base/ledger-policy.json"
Assert-Scope ($hash -ceq '5e03453a28f82f03f2efd4dbea68cd6dcaa26b6243a2a11a65c18c328fb7a395') 'policy'
$id=$reg.run_id;$spec=$reg.builds.R8
$run="$Lab/eight_native/R8/PRODUCTION/TB500_S4S8_V12/runs/$id"
$batch=Read-ScopeRecord "$Lab/eight_native/ids/$id.json"
$manifest=Read-ScopeRecord "$run/native_result.json"
$source=Read-ScopeRecord "$run/source_manifest.json"
$verified=Read-ScopeRecord "$run/verified.json"
$state=Read-ScopeRecord "$run/state_evidence/manifest.json"
$build=Read-ScopeRecord "$run/compiled/build.json"
$s=$manifest.scenario
Assert-Scope ($s.from_date -ceq '2026.06.01' -and $s.to_date -ceq '2026.06.02' -and $s.symbol -ceq 'GOLD' -and
    $s.deposit -eq 500 -and $s.leverage -eq 1000 -and $s.execution_delay_ms -eq 250 -and $manifest.model -eq 4 -and
    $manifest.configs_restored -and $manifest.data_quality_verified -and $manifest.status -ceq 'COMPLETE' -and
    $verified.queue_id -ceq $id -and $manifest.run_id -ceq $verified.ea_run_id -and
    (Digest-Scope "$run/native_result.json") -ieq $verified.native_result_sha256 -and
    $state.native_receipt_sha256 -ieq $verified.native_result_sha256 -and
    $state.source_commit -ceq $spec.local_source -and $state.run_id -ceq $manifest.run_id -and
    $state.end_summary.run_end_state_ok -ceq '1' -and $state.init_summary.init_state_ok -ceq '1' -and
    (Digest-Scope "$run/state_evidence/state.journal") -ieq $state.state_sha256['state.journal']) 'native receipt'
Assert-Scope ($batch.policy_sha256 -ieq $hash -and $batch.input_sha256 -ieq $spec.set -and
    (Digest-Scope "$base/native/eight_inputs/legacy.set") -ieq $spec.set -and
    $batch.build.source_commit -ceq $spec.local_source -and $batch.build.ex5_sha256 -ieq $manifest.ex5_sha256 -and
    $build.errors -eq 0 -and $build.warnings -eq 0 -and $source.files.Count -eq 7 -and
    $source.files['TB500_V12_Bridge.mqh'] -ieq $spec.bridge -and
    (Digest-Scope "$run/compiled/TB500_S4S8_V12.ex5") -ieq $manifest.ex5_sha256 -and
    (Digest-Scope "$run/compiled/compile.log") -ieq $manifest.compile_log_sha256) 'build'
foreach($file in $source.files.Keys){
    Assert-Scope ($file -cmatch '^\w+\.mq[5h]$' -and (Digest-Scope "$Lab/eight/R8/$file") -ieq $source.files[$file]) 'file'
    if($file -cne 'TB500_V12_Bridge.mqh'){Assert-Scope ((Digest-Scope "$Lab/eight/R4/$file") -ieq $source.files[$file]) 'unchanged R4'}
}
foreach($p in $manifest.evidence_sha256.Keys){
    Assert-Scope ($p -cmatch '^(?:(audit|report|compiled)/)?[\w.-]+$' -and !$p.Contains('..') -and
        (Digest-Scope "$run/$p") -ieq $manifest.evidence_sha256[$p]) 'evidence'
}
$settings=Get-Content -LiteralPath "$run/effective.set"
foreach($k in Get-Content -LiteralPath "$base/native/eight_inputs/legacy.set"){Assert-Scope ($k -cin $settings) 'legacy inputs'}
$code=Get-Content "$Lab/eight/R8/TB500_V12_Bridge.mqh" -Raw
$calls=[regex]::Matches($code,'if\(!Tb8Sweep\(t,b,')
Assert-Scope ($calls.Count -eq 12 -and $code.Contains('c.enabled[TB8_S7]=false;') -and !$code.Contains('S7_DAY_LOCK')) 'scope'
$j=Get-Content "$run/tester_journal.log" -Raw
$summary=[regex]::Match($j,'RE28_SUMMARY gate=CLOSED reason=RE28_MAGIC_MAP_INVALID allowed_checks=0 denied_checks=(\d+) reserved_after_check=0')
Assert-Scope ($summary.Success -and [int]$summary.Groups[1].Value -gt 0 -and
    [regex]::Matches($j,'S7_SCOPE_SELFTEST_OK').Count -eq 1 -and $j.IndexOf('TB8_INIT_OK') -gt $j.IndexOf('S7_SCOPE_SELFTEST_OK') -and
    $j.Contains('E8_MAP_TEST 50/50') -and $j.Contains('generating based on real ticks')) 'journal'
$rid=$manifest.run_id
foreach($kind in 'orders_audit','complete_trades','deals','deal_times'){
    $p="$run/audit/"+$rid+"_$kind.csv"
    if(Test-Path $p){Assert-Scope (@(Import-Csv -LiteralPath $p).Count -eq 0) 'unexpected trading'}
}
$stat=@(Import-Csv -LiteralPath "$run/audit/$($rid)_tester_statistics.csv")
Assert-Scope ($stat.Count -eq 1 -and $stat[0].run_id -ceq $rid) 'statistics'
foreach($item in 'trades','equity_dd','equity_dd_relative_pct','net_profit'){
    Assert-Scope ($stat[0].detail -cmatch "(^|;)$item=0(\.0+)?(;|$)") $item
}
[ordered]@{
    status='SYNTHETIC_ADMISSION_ONLY';run=$id;policy=$hash;source=$state.source_commit;ex5=$manifest.ex5_sha256
    compile_log=$manifest.compile_log_sha256;errors=0;warnings=0;native=$verified.native_result_sha256
    html=$verified.report_sha256;state=Digest-Scope "$run/state_evidence/manifest.json"
    unchanged_files=6;synthetic_states=$calls.Count;routes=8;checks=$calls.Count*8
    selftest_marker='S7_SCOPE_SELFTEST_OK';config='REAL_S7_DISABLED';legacy_gate='CLOSED_INVALID_MAP'
    denials=[int]$summary.Groups[1].Value;reservations=0;orders=0;trades=0;net_usd=0;equity_dd_usd=0
    history_bound=$false;full_s7_ledger=$false;approved=$false;live=$false
}|ConvertTo-Json -Depth 5
