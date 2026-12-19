#requires -Version 7.5
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Lab,[ValidatePattern('^R[3-9]$')][string]$Revision='R3',[switch]$Partial)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$Lab=(Resolve-Path -LiteralPath $Lab).Path
function Require-Result($Test,[string]$Why){if(!$Test){throw "$id $Why"}}
function Confirm-File([string]$path,[string]$expected){
 Require-Result ($expected -match '^[0-9a-f]{64}$' -and (Get-FileHash -LiteralPath $path).Hash -ieq $expected) 'Digest'
}
function Get-Record([string]$dir,[string]$cell){
 $v=Get-Content "$dir/verified.json" -Raw|ConvertFrom-Json
 Require-Result ($v.queue_id -ceq $cell -and $v.configs_restored -and $v.data_quality_verified) 'Receipt'
 Confirm-File "$dir/native_result.json" $v.native_result_sha256
 $r=Get-Content "$dir/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
 Require-Result ($r.run_id -ceq $v.ea_run_id -and $r.status -ceq 'COMPLETE' -and $r.ex5_sha256 -ieq $v.ex5_sha256) 'Identity'
 foreach($entry in $r.evidence_sha256.GetEnumerator()){Confirm-File "$dir/$($entry.Key)" $entry.Value}
 return $v
}
function Get-Stream($dir,$rid,$name){
 $path="$dir/audit/$($rid)_$name.csv"
 if(!(Test-Path -LiteralPath $path)){return}
 foreach($row in (Import-Csv -LiteralPath $path)){
   Require-Result ($row.run_id -ceq $rid) 'Row mismatch'
   @($row.strategy_id,$row.time_msc,$row.event,$row.key,$row.detail) -join [char]9
 }
}
$summary=[ordered]@{version=$Revision;scope='TESTER_ONLY_ENGINEERING';runs=[ordered]@{};missing=@();score=$null;approved=$false}
foreach($suffix in 'BASE','LEGACY','DOUBLE','M5_N1_JUNE','M5_N1_AUG','M5_N2_AUG','M15_N1_JUNE','M15_N1_AUG','S4_JUNE','S4_AUG'){
 $id="T8_$($Revision)_$suffix"
 $dir="$Lab/eight_native/$Revision/PRODUCTION/TB500_S4S8_V12/runs/$id"
 if($Partial -and (!(Test-Path "$Lab/checks/$id.state.log") -or ($suffix -like 'S4*' -and !(Test-Path "$Lab/checks/$id.Measure-Eight.json")) -or ($suffix -like 'M*' -and !(Test-Path "$Lab/checks/$id.Compare-S8.json")))){$summary.missing+=$id;continue}
 $v=Get-Record $dir $id
 $log=Get-Content "$dir/tester_journal.log" -Raw
 Require-Result ($log -match 'E8_OWN_RISK_OK' -and $log -match 'E8_MAP_TEST 50/50' -and $log -match 'TB8_INIT_OK' -and $log -match 'RE28_SUMMARY gate=(OPEN|CLOSED) reason=(\S+) allowed_checks=(\d+) denied_checks=(\d+) reserved_after_check=(\d+)') 'Gate evidence'
 $result=[ordered]@{receipt=$v.native_result_sha256;html=$v.report_sha256;ex5=$v.ex5_sha256;gate=$Matches[1];reason=$Matches[2];passed=[int]$Matches[3];refused=[int]$Matches[4];reservations=[int]$Matches[5]}
 $summary.runs[$id]=$result
 if($suffix -in 'LEGACY','DOUBLE'){
   Require-Result ($result.gate -ceq 'CLOSED' -and !$result.passed -and $result.refused -gt 0 -and !$result.reservations -and !(Test-Path "$dir/audit/$($v.ea_run_id)_deals.csv")) 'Fail closed'
   continue
 }
 Require-Result ($result.gate -ceq 'OPEN') 'Gate not open'
 if($suffix -notlike 'S4*'){
   $sum=@(Import-Csv "$dir/audit/$($v.ea_run_id)_hss8.csv"|Where-Object event -eq HSS_SUMMARY)
   if($Revision -eq 'R3' -and $suffix -eq 'BASE'){
       Require-Result ($sum.Count -eq 1 -and $sum[0].detail -match '\|first=1\|catch=1\|' -and $sum[0].detail -match '\|copyfail=1\|errcode=0\|') 'Failed smoke changed'
       $result.first_bar=1;$result.fetch_errors=1;$result.catchup=1;$result.fault='REJECTED_SERIES_BAR0';continue
   }
   Require-Result ($sum.Count -eq 1 -and $sum[0].detail -match '\|first=1\|catch=0\|' -and $sum[0].detail -match '\|copyfail=0\|errcode=0\|') 'Fetch'
   $result.first_bar=1;$result.fetch_errors=0;$result.catchup=0
 }
 if($suffix -eq 'BASE'){continue}
 if($suffix -like 'S4*'){
    $reference='VF1_ON_'+$suffix.Substring(3)
    $old="$Lab/native/VFI_PAIR_01/PRODUCTION/TB500_S4_RE28/runs/$reference"
 }else{
    $reference="T8_R1_$suffix"
    $old="$Lab/eight_native/R1/PRODUCTION/TB500_S4S8_V12/runs/$reference"
    $cross=Get-Content "$Lab/checks/$id.Compare-S8.json" -Raw|ConvertFrom-Json
    Require-Result ($cross.native_sha256 -ieq $v.native_result_sha256 -and $cross.scan_counts_match -and $cross.all_N_counts_match -and $cross.status -ceq 'SELECTED_CLOSED_SIGNALS_MATCH') 'Cross-check'
    $result.matches=$cross.selected.matched
 }
 $base=Get-Record $old $reference
 $result.reference=$reference
 $result.reference_receipt=$base.native_result_sha256
 $result.streams=[ordered]@{}
 foreach($stream in 'deals','deal_times','complete_trades','orders_audit','execution_errors','decision_log'){
    $a=@(Get-Stream $dir $v.ea_run_id $stream)
    $b=@(Get-Stream $old $base.ea_run_id $stream)
    $result.streams[$stream]=[ordered]@{count=$a.Count;base_count=$b.Count;equal=($a.Count -eq $b.Count -and ($a -join [char]10) -ceq ($b -join [char]10))}
 }
 $z=Get-Content "$Lab/checks/$id.Measure-Eight.json" -Raw|ConvertFrom-Json
 Require-Result ($z.status -cin 'RECONCILED','NO_TRADES' -and $z.evidence.manifest_sha256 -ieq $v.native_result_sha256) 'Diagnostic mismatch'
 foreach($key in 'net_usd','equity_dd_usd','equity_relative_pct','native_pf','trades','explicit_net_cost_usd','explicit_net_cost_usd_per_lot'){ $result[$key]=$z.$key }
 $result.all_streams_equal=@($result.streams.Values|Where-Object {!$_.equal}).Count -eq 0
}
$summary|ConvertTo-Json -Depth 8
