#requires -Version 7.5
param([string]$Lab=(Split-Path $PSScriptRoot),[switch]$ResumeVerified)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
Set-Location -LiteralPath $Lab
$policy="$Lab/r40/midpoint-policy.json"
if((Get-FileHash $policy).Hash -cne 'EC2104E89310F439314CCAFB7B4CB671B4635A6F00F50ED0D8C15575392E4F0D'){throw 'Unregistered policy'}
$spec=Get-Content $policy -Raw|ConvertFrom-Json
foreach($rev in 'R11'){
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
   & ./Run-Midpoint.ps1 -ReleaseId $sha -Batch $rev -Period $m -Id $id -SetFile $set |Out-File "checks/$id.native.log" -Encoding utf8NoBOM
   & ./Archive-Eight.ps1 -Ids @($id)|Out-File "checks/$id.state.log" -Encoding utf8NoBOM
  }
  $src=Get-Content $reg -Raw|ConvertFrom-Json
  if($src.input_sha256 -ine $arm.set -or $src.build.source_commit -cne $sha -or $src.period -cne $m){throw "Registration drift $id"}
  $j=Get-Content "$dest/tester_journal.log" -Raw
  if($j -notmatch 'E8_MAP_TEST 50/50' -or $j -notmatch 'TB8_INIT_OK'){throw "Self checks $id"}
  $a=& "$PSHOME/pwsh" -NoProfile -File ./analysis/Measure-Eight.ps1 -RunDir $dest
  if($LASTEXITCODE -or ($a|ConvertFrom-Json).status -cne 'RECONCILED'){throw "Metrics $id $a"}
  $a|Set-Content "checks/$id.Measure-Eight.json" -Encoding utf8NoBOM
  "VERIFIED $id $(Get-Date -Format o)"
 }
}
