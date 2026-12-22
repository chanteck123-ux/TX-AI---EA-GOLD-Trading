#requires -Version 7.5
# Evidence only. No changes to the original matrix or the MQL implementation.
param([Parameter(Mandatory)][string]$Matrix,[Parameter(Mandatory)][string]$Lab)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
function Read-Sealed([string]$name,[string]$expected){
    $bytes=[IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $name).Path)
    if([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -ine $expected){throw 'Evidence identity changed'}
    [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff)
}
$hash='074b4e5f41d839349cbbd7b49279188a247fe6c8f699ce282e7160d187c9576c'
$reference=(Read-Sealed $Matrix $hash)|ConvertFrom-Json
$inside=@($reference.items|Where-Object id -NotIn 'F3','G5')
if($reference.items.Count -ne 39 -or $inside.Count -ne 37 -or @($reference.items.id|Sort-Object -Unique).Count -ne 39){throw 'Invalid matrix'}
$split=[ordered]@{}
foreach($key in 'PASS','FAIL','UNTESTED','ASSUMPTION'){
    $ids=@($inside|Where-Object status -CEQ $key|ForEach-Object id)
    if($ids.Count -ne $reference.counts.in_scope.$key){throw 'Scope drift'}
    $split[$key]=$ids
}
foreach($id in 'F3','G5'){
    if(($reference.items|Where-Object id -CEQ $id).status -cne $reference.counts.separate.$id){throw 'Separate rows'}
}
$bridgeHash='3f5d5b69bd6c5784d17f026492caa0e4ce88b2b300bc21eaa095ca14b05c7068'
$coreHash='f30546355f7bfd0a99ff51312c2ecff85df3099690349706fd9db349274a901e'
$bridge=(Read-Sealed "$Lab/eight/R11/TB500_V12_Bridge.mqh" $bridgeHash) -split '\r?\n'
$core=(Read-Sealed "$Lab/eight/R11/TB500_S4S8_V12_Core.mqh" $coreHash) -split '\r?\n'
if(!$bridge[120].Contains('c.enabled[TB8_S7]=false') -or !$bridge[324].Contains('ONLY_S4_S8') -or
   !$core[3034].Contains('g_active[sid]++') -or !$core[3045].Contains('g_active[sid]++') -or
   !$core[3053].Contains('if(filled<=0)g_active[sid]++') -or !$core[3148].Contains('manage_pending') -or
   !$core[3176].Contains('ExplicitFailure(result.retcode)')){throw 'Static observation changed'}
[ordered]@{
    scope='FROZEN_HISTORICAL_MATRIX_AND_STATIC_R11_ONLY'
    historical_matrix=$reference.revision;historical_sha256=$hash;historical_verdict=$reference.verdict
    historical_rows=$split;historical_separate=$reference.counts.separate;matrix_rescored=$false
    current_source='R11';core_sha256=$coreHash;bridge_sha256=$bridgeHash
    route_evidence=[ordered]@{lines=@(121,325);allowed=@('S4','S8');standalone_S7_is_shared=$false}
    slot_evidence=[ordered]@{lines=@(3035,3046,3054);open_question='One setup with two positions, unsettled and cancelled remainder'}
    protection_evidence=[ordered]@{lines=@(3149,3177);open_question='Indeterminate modification while original position remains open'}
    original_matrix_gaps=@($reference.items|Where-Object id -In 'B1b','B4','C1','D2','D3','G4'|Select-Object id,item,status)
    shared_execution_verified=$false;release=$false;new_orders=0
}|ConvertTo-Json -Depth 8
