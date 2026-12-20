#requires -Version 7.5
# Runs a fresh bounded replay twice. Test fixtures are synthetic and kept apart from actual reports.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$RunsRoot,
    [Parameter(Mandatory)][string]$ArchiveRoot,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$IdsRoot,
    [ValidateRange(1,6)][int]$Workers=3
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$OutDir=[IO.Path]::GetFullPath($OutDir,$PWD.Path)
$RunsRoot=(Resolve-Path -LiteralPath $RunsRoot).Path
$ArchiveRoot=(Resolve-Path -LiteralPath $ArchiveRoot).Path
if (!$IdsRoot){$IdsRoot=[IO.Path]::GetFullPath("$RunsRoot/../../../../ids")}
foreach($root in $RunsRoot,$ArchiveRoot,$IdsRoot){
    if(($OutDir+'/').Replace('\','/').StartsWith(($root+'/').Replace('\','/'),[StringComparison]::OrdinalIgnoreCase)){
        throw 'SEPARATE_TEST_OUTPUT_REQUIRED'
    }
}
$watch=Join-Path $PSScriptRoot 'Watch-Hss.ps1'
$testDir=Join-Path $OutDir ('test-'+[guid]::NewGuid().ToString('N'))
$fake=Join-Path $testDir 'synthetic'
[void][IO.Directory]::CreateDirectory($fake)
$count=0
function Confirm-Result($Condition,[string]$Code){
    if(!$Condition){throw $Code}
    $script:count++
}
function Read-Checked([string]$Dir,[string]$Key){
    $file=Join-Path $Dir "$Key.json"
    Confirm-Result ((Get-FileHash -LiteralPath $file).Hash -ieq $Key) 'Output identity'
    $body=Get-Content -LiteralPath $file -Raw
    Confirm-Result ($body -cnotmatch '(?i)(?:[A-Z]:[\\/]|private_keys|run_label|ACCOUNT_LOGIN|ACCOUNT_SERVER|\d{8}T\d{6})') 'Nonpublic data found'
    $x=$body|ConvertFrom-Json -AsHashtable
    Confirm-Result (!$x.automatic_promotion -and !$x.active_trading -and $null -eq $x.ranking -and
        $null -eq $x.score -and $x.score_status -ceq 'SCORE_TARGETS_UNSET') 'Promotion disabled'
    return $x
}
$common=@{ArchiveRoot=$ArchiveRoot;IdsRoot=$IdsRoot;Workers=$Workers}
$wait=@(& $watch @common -RunsRoot $fake -OutDir $testDir -Passes 2 -PollSeconds 1|ConvertFrom-Json)
Confirm-Result ($wait.Count -eq 2 -and $wait[0].snapshot -ceq $wait[1].snapshot) 'Repeated empty polling'
$x=Read-Checked $testDir $wait[0].snapshot
Confirm-Result ($x.state -ceq 'WAIT_FOR_MATCHED_RUNS' -and $x.completed -eq 0 -and $x.missing.Count -eq 12 -and
    $null -eq $x.unique_trigger_count -and $x.pairs.Count -eq 0) 'Missing runs'
$id='T8_R1_M5_N1_AUG'
$cell=Join-Path $fake $id
[void][IO.Directory]::CreateDirectory($cell)
'{"status":"COMPLETE"}'|Set-Content -LiteralPath "$cell/native_result.json"
$pending=(& $watch @common -RunsRoot $fake -OutDir $testDir)|ConvertFrom-Json
Confirm-Result ($pending.state -ceq 'WAIT_FOR_MATCHED_RUNS' -and $pending.completed -eq 0) 'No verified receipt'
$proof=[ordered]@{queue_id=$id;configs_restored=$true;data_quality_verified=$true;build_type='PRODUCTION'
    ex5_sha256='071d1e1e1c7282cd6155f9842c600a1bbcbead8e1e07c3a857b26c263a321d74';native_result_sha256='0'*64}
$proof|ConvertTo-Json|Set-Content -LiteralPath "$cell/verified.json"
function Expect-Invalid([string]$Stage){
    $bad=(& $watch @common -RunsRoot $fake -OutDir $testDir)|ConvertFrom-Json
    $x=Read-Checked $testDir $bad.snapshot
    Confirm-Result ($x.state -ceq 'INVALID_EVIDENCE' -and $x.invalid[$id] -ceq $Stage -and $x.pairs.Count -eq 0) "Invalid stage $Stage"
}
Expect-Invalid 'RECEIPT'
$proof.native_result_sha256=(Get-FileHash -LiteralPath "$cell/native_result.json").Hash
$proof|ConvertTo-Json|Set-Content -LiteralPath "$cell/verified.json"
'{}'|Set-Content -LiteralPath "$cell/scenario.json"
Expect-Invalid 'REGISTRATION'
Copy-Item -LiteralPath "$RunsRoot/$id/scenario.json" -Destination "$cell/scenario.json" -Force
'InpRiskS8=2.0'|Set-Content -LiteralPath "$cell/effective.set"
Expect-Invalid 'SETTINGS'
$full=@(foreach($index in 1..2){
    (& $watch @common -RunsRoot $RunsRoot -OutDir $OutDir)|ConvertFrom-Json
})
Confirm-Result ($full[0].snapshot -ceq $full[1].snapshot) 'Full replay reproducibility'
$x=Read-Checked $OutDir $full[0].snapshot
Confirm-Result ($x.state -ceq 'COMPLETE_HOLD_FOR_REVIEW' -and $x.completed -eq 12 -and $x.pairs.Count -eq 8 -and
   $x.invalid.Count -eq 0 -and $x.missing.Count -eq 0) '12 clean cells'
Confirm-Result ($x.unique_trigger_count -eq 11 -and $x.variant_hit_count -eq 24 -and
   $x.unique_reserved_setups -eq 2 -and $x.variant_reservations -eq 3) 'Deduplication'
Confirm-Result (@($x.pairs|Where-Object assessment -eq 'NO_TRADE_IN_ONE_OR_BOTH').Count -eq 7) 'Zero trades cannot qualify'
$pair=($x.pairs|Where-Object variant -eq 'T8_R1_M5_N2_AUG').variant_minus_control
Confirm-Result ($pair.net_usd -eq 0 -and $pair.native_pf -eq 0 -and $pair.hits -eq -1 -and
    $pair.rejections.SPREAD_TOO_HIGH_RELATIVE -eq -1) 'Repeated trade'
$pair=($x.pairs|Where-Object variant -eq 'T8_R1_M15_N3_AUG').variant_minus_control
Confirm-Result ($pair.net_usd -eq 3.37 -and $pair.equity_dd_usd -eq -5.71 -and $pair.trades -eq -1 -and
   $null -eq $pair.native_pf -and $null -eq $pair.explicit_net_cost_usd_per_lot) 'Undefined rates'
[ordered]@{status='PASS';checks=$count;replays=2;snapshot=$full[0].snapshot}|ConvertTo-Json -Compress
