#requires -Version 7.5
# One bounded reproduction of the approved development batches. Offline analysis only.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Lab,
    [Parameter(Mandatory)][string]$ReferenceRoot,
    [Parameter(Mandatory)][string]$ArchiveRoot,
    [Parameter(Mandatory)][string]$OutDir,
    [string]$I18Package,
    [ValidateRange(1,6)][int]$Workers=3,
    [ValidateRange(1,1440)][int]$Passes=1,
    [ValidateRange(1,3600)][int]$IntervalSeconds=60
)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$tools=(Resolve-Path "$PSScriptRoot/../EIGHT_TESTER/analysis").Path
$Lab=(Resolve-Path -LiteralPath $Lab).Path
$ReferenceRoot=(Resolve-Path -LiteralPath $ReferenceRoot).Path
$ArchiveRoot=(Resolve-Path -LiteralPath $ArchiveRoot).Path
$OutDir=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
$vf="$Lab/native/VFI_PAIR_01/PRODUCTION/TB500_S4_RE28/runs"
$h8="$Lab/eight_native/R1/PRODUCTION/TB500_S4S8_V12/runs"
foreach($tree in "$Lab/native","$Lab/eight_native",$ReferenceRoot,$ArchiveRoot,$PSScriptRoot,$tools) {
    $relative=[IO.Path]::GetRelativePath($tree,$OutDir)
    if(![IO.Path]::IsPathRooted($relative) -and !($relative -match '^\.\.([/\\]|$)')){throw 'Use an output folder separate from inputs'}
}
function Read-Analysis([string]$name,[string[]]$options){
    $raw=& "$PSHOME/pwsh" -NoProfile -NonInteractive -File "$tools/$name.ps1" @options
    if($LASTEXITCODE -or !$raw){throw "Could not reproduce $name"}
    ($raw -join [char]10).Replace([string][char]13,'').TrimEnd()
}
function Compare-Proof([string]$file,[string]$text){
    if($text -cne ([IO.File]::ReadAllText("$tools/../evidence/$file.json").Replace([string][char]13,'').TrimEnd())){throw "Evidence drift in $file"}
}
for($i=1;$i -le $Passes;$i++){
    $s4=(& "$PSScriptRoot/paired/Watch-Paired.ps1" -RunsRoot $vf -ReferenceRoot $ReferenceRoot -Archive "$OutDir/paired")|ConvertFrom-Json
    $s8=(Read-Analysis 'Watch-Hss' @('-RunsRoot',$h8,'-ArchiveRoot',$ArchiveRoot,'-OutDir',"$OutDir/hss",'-Workers',"$Workers"))|ConvertFrom-Json
    if($s8.invalid -or $s8.state -ceq 'INVALID_EVIDENCE'){throw 'S8 evidence rejected'}
    if($s4.completed -ne 4 -or $s8.completed -ne 12){
        [ordered]@{pass=$i;state='WAIT_FOR_MATCHED_RUNS';S4=$s4.completed;S8=$s8.completed;new_orders=0}|ConvertTo-Json -Compress
        if($i -lt $Passes){Start-Sleep -Seconds $IntervalSeconds}
        continue
    }
    if($s4.id -ine (Get-FileHash "$PSScriptRoot/paired/results.json").Hash -or
       $s8.snapshot -ine (Get-FileHash "$tools/../evidence/hss.json").Hash){throw 'Source snapshots changed'}
    Compare-Proof 'match-vfi' (Read-Analysis 'Match-Vfi' @('-RunsRoot',$vf))
    Compare-Proof 'entry-risk' (Read-Analysis 'Match-Vfi' @('-RunsRoot',$vf,'-EntryRisk'))
    Compare-Proof 'execution-review' (Read-Analysis 'Audit-Executions' @('-RunsRoot',$h8))
    Compare-Proof 'R4-regression' (Read-Analysis 'Check-Regression' @('-Lab',$Lab,'-Revision','R4'))
    Compare-Proof 'reserve-results' (Read-Analysis 'Audit-Reserve' @('-Lab',$Lab))
    Compare-Proof 'headroom' (Read-Analysis 'Test-Headroom' @('-Lab',$Lab))
    Compare-Proof 'midpoint' (Read-Analysis 'Test-Midpoint' @('-Lab',$Lab,'-PolicySha','EC2104E89310F439314CCAFB7B4CB671B4635A6F00F50ED0D8C15575392E4F0D'))
    Compare-Proof 'S7-injection' (Read-Analysis 'Test-S7Injection' @('-Lab',$Lab,'-PolicySha','15C4F4309DFA7B0979DB1A56A9414CB64BBBA4C694AD173742C5137C9FFA4AE3'))
    Compare-Proof 'overrun-trace' (Read-Analysis 'Test-OverrunTrace' @('-Lab',$Lab))
    Compare-Proof 'clock' (Read-Analysis 'Test-ProtectionClock' @('-Lab',$Lab))
    Compare-Proof 'S7-scope' (Read-Analysis 'Audit-S7Scope' @('-Lab',$Lab))
    if($I18Package){
        Compare-Proof 'S7-ledger' (Read-Analysis 'Audit-S7Ledger' @('-Package',$I18Package))
        Compare-Proof 'S7-identity' (Read-Analysis 'Test-S7Identity' @('-Package',$I18Package))
        Compare-Proof 'parallel-overlap' (Read-Analysis 'Compare-Parallel' @('-Package',$I18Package,'-RunsRoot',$h8))
        Compare-Proof 'collisions' (Read-Analysis 'Test-Collisions' @('-Package',$I18Package,'-Lab',$Lab))
        Compare-Proof 'S7-native' (Read-Analysis 'Test-S7Native' @('-Package',$I18Package,'-Control',"$Lab/r41control",
            '-ControlPolicySha','6EF8AB8F18E3D5B93CEF1D5E86E1E6AF81840B6FFC1B9432F630D3AFCA4EADC0','-Study',"$Lab/r41",
            '-PolicySha','8A492FCD1D284F1F7C0DD1B33A2A8A05D1AEA5F5507C3225192E9121F08ECA88'))
        Compare-Proof 'S7-history' (Read-Analysis 'Test-S7Native' @('-Package',$I18Package,'-Control',"$Lab/r41control",
            '-ControlPolicySha','6EF8AB8F18E3D5B93CEF1D5E86E1E6AF81840B6FFC1B9432F630D3AFCA4EADC0','-Study',"$Lab/r43",
            '-PolicySha','F686C33DF56BBE7609D89728115CDA90BC89A8A5B1E5124D8FA11D931FAB3996'))
    }
    $queue=& "$PSScriptRoot/Sync-Research.ps1" -Archive "$OutDir/queue"
    $q=$queue|ConvertFrom-Json
    [ordered]@{pass=$i;state='REPLAY_VERIFIED';S4=$s4.completed;S4_reserve=$q.S4.reserve_comparison.runs;
        S4_headroom=$q.S4.headroom.runs;S4_overruns_after=$q.S4.headroom.candidate_overruns;protection_clock_checked=$true;
        S7_identity_checked=[bool]$I18Package;parallel_overlay_checked=[bool]$I18Package;
        S7_native_checked=[bool]$I18Package;collision_cap_checked=[bool]$I18Package;
        S4_midpoint=$q.S4.midpoint.runs;S4_midpoint_status=$q.S4.midpoint.status;S4_august_trace_checked=$true;
        S7_history_change_checked=[bool]$I18Package;S7_fault_checked=$true;
        S7_history_checked=[bool]$I18Package;S7_admission_rechecked=$true;S8=$s8.completed;S4_next=$q.S4.state;S8_next=$q.S8.state;
        setups=$q.S8.distinct_triggers;filled=$q.S8.filled_opportunities;approval=$false;new_orders=0}|ConvertTo-Json -Compress
    break
}
