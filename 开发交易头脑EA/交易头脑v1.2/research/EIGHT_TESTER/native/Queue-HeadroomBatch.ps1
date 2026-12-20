#requires -Version 7.5
param([string]$Lab=(Split-Path $PSScriptRoot),[switch]$ResumeVerified)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Set-Location -LiteralPath $Lab
$policy="$Lab/r40/headroom-policy.json"
if((Get-FileHash $policy).Hash -cne 'D791E72C6C903F9F45A35004B16EA7AF58FF3BBA1A749EAA733B4E6C82B8D2CF'){throw 'Unregistered policy'}
$spec=Get-Content $policy -Raw|ConvertFrom-Json
function Read-TradeEvents($path,$stream){
 $rec=Get-Content "$path/verified.json" -Raw|ConvertFrom-Json
 if(!$rec.configs_restored -or !$rec.data_quality_verified -or (Get-FileHash "$path/native_result.json").Hash -ine $rec.native_result_sha256){throw 'Receipt'}
 $v=Get-Content "$path/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
 $relative='audit/'+$rec.ea_run_id+"_$stream.csv"
 if((Get-FileHash "$path/$relative").Hash -ine $v.evidence_sha256[$relative]){throw 'Evidence'}
 foreach($x in (Import-Csv -LiteralPath "$path/$relative")){
    if($x.run_id -cne $rec.ea_run_id){throw 'Wrong row'}
    @($x.strategy_id,$x.time_msc,$x.event,$x.key,$x.detail) -join [char]9
 }
}
foreach($rev in 'R9','R10'){
 $arm=$spec.builds.$rev
 $set="eight_inputs/S4_HEADROOM_$($arm.headroom_pct).set"
 $sha=(Get-Content "./$rev.sha" -Raw).Trim()
 if($sha -cne $arm.local_source -or (Get-FileHash $set).Hash -cne $arm.set -or (Get-FileHash "eight/$rev/TB500_S4S8_V12_Core.mqh").Hash -cne $arm.core){throw 'Source or set drift'}
 foreach($file in Get-ChildItem "eight/$rev" -File){
   if((git -C source-history rev-parse "$($sha):$rev/$($file.Name)") -cne (git -C source-history hash-object --no-filters $file.FullName)){throw 'Source drift'}
 }
 foreach($m in 'JUNE','AUG'){
  $id="T8_$($rev)_S4_$m"
  $reg="eight_native/ids/$id.json"
  $dest="eight_native/$rev/PRODUCTION/TB500_S4S8_V12/runs/$id"
  if(Test-Path $reg){
   if(!$ResumeVerified -or !(Test-Path "$dest/verified.json") -or !(Test-Path "$dest/state_evidence/state.journal")){throw "Interrupted: $id"}
  }else{
   "START $id $(Get-Date -Format o)"
   & ./Run-Headroom.ps1 -ReleaseId $sha -Batch $rev -Period $m -Id $id -SetFile $set |Out-File "checks/$id.native.log" -Encoding utf8NoBOM
   & ./Archive-Eight.ps1 -Ids @($id)|Out-File "checks/$id.state.log" -Encoding utf8NoBOM
  }
  $src=Get-Content $reg -Raw|ConvertFrom-Json
  if($src.input_sha256 -ine $arm.set -or $src.build.source_commit -cne $sha -or $src.period -cne $m){throw "Registration drift $id"}
  $j=Get-Content "$dest/tester_journal.log" -Raw
  if($j -notmatch 'E8_MAP_TEST 50/50' -or $j -notmatch 'TB8_INIT_OK'){throw "Self checks $id"}
  $a=& "$PSHOME/pwsh" -NoProfile -File ./analysis/Measure-Eight.ps1 -RunDir $dest
  if($LASTEXITCODE -or ($a|ConvertFrom-Json).status -cne 'RECONCILED'){throw "Metrics $id $a"}
  $a|Set-Content "checks/$id.Measure-Eight.json" -Encoding utf8NoBOM
  if($rev -eq 'R9'){
   $old="eight_native/R4/PRODUCTION/TB500_S4S8_V12/runs/T8_R4_S4_$m"
   foreach($stream in $spec.control_streams){
    $x=@(Read-TradeEvents $old $stream);$y=@(Read-TradeEvents $dest $stream)
    if(!$x.Count -or ($x -join [char]10) -cne ($y -join [char]10)){throw "Control drift $m $stream"}
   }
  }
  "VERIFIED $id $(Get-Date -Format o)"
 }
}
