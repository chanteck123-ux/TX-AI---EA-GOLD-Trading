#requires -Version 7.5
# Offline only. Mutate isolated fixtures, never the original evidence.
[CmdletBinding()]
param()
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$checks=0
function Confirm-Queue([bool]$condition,[string]$label){
    if(!$condition){throw "Failed: $label"}
    $script:checks++
}
function Get-Cents([double]$amount){
    if(![double]::IsFinite($amount) -or [math]::Abs($amount*100-[math]::Round($amount*100)) -gt 1e-8){throw 'Non-cent input'}
    [long][math]::Round($amount*100)
}
function Confirm-Rejection([scriptblock]$action,[string]$label,[string]$expected){
    $denied=$false
    try{$null=& $action}catch{$denied=$_.Exception.Message.Contains($expected)}
    Confirm-Queue $denied $label
}
$root=[IO.Directory]::CreateTempSubdirectory('tb8-review-').FullName
try {
    $f=Join-Path $root 'factors'
    foreach($folder in 'factors/paired','EIGHT_TESTER/evidence'){
        [void][IO.Directory]::CreateDirectory((Join-Path $root $folder))
    }
    foreach($file in 'Sync-Research.ps1','Review-Factors.ps1','Review-Reserve.ps1','catalog.json','development.json','observations.json','reviews.json','../candidate.template.json'){
        Copy-Item -LiteralPath "$PSScriptRoot/$file" -Destination "$f/$file"
    }
    $paths='paired/results.json','../EIGHT_TESTER/evidence/hss.json','../EIGHT_TESTER/evidence/execution-review.json','../EIGHT_TESTER/evidence/match-vfi.json','../EIGHT_TESTER/evidence/R4-regression.json'
    $paths+='../EIGHT_TESTER/evidence/entry-risk.json'
    $paths+='../EIGHT_TESTER/evidence/reserve-results.json'
    foreach($path in $paths){Copy-Item -LiteralPath "$PSScriptRoot/$path" -Destination "$f/$path"}
    $tool="$f/Sync-Research.ps1"
    $archive=Join-Path $root 'snapshots'
    $a=& $tool -Archive $archive
    $b=& $tool -Archive $archive
    $q=$a|ConvertFrom-Json -AsHashtable
    $expected=[IO.File]::ReadAllText("$PSScriptRoot/research-queue.json").Replace([string][char]13,'').TrimEnd()
    Confirm-Queue ($a -ceq $expected -and $b -ceq $a) 'exact replay'
    $files=@(Get-ChildItem -LiteralPath $archive -File)
    Confirm-Queue ($files.Count -eq 1 -and (Get-FileHash $files[0]).Hash -ieq $files[0].BaseName) 'idempotent archive'
    Confirm-Queue (!$q.starts_new_tests -and !$q.live_actions -and !$q.approved -and !$q.permits_promotion -and $null -eq $q.score) 'research only'
    Confirm-Queue ($q.S4.runs -eq 4 -and $q.S4.state -ceq 'HOLD_FOR_RECONCILIATION' -and !$q.S4.review_complete) 'S4 blocked'
    Confirm-Queue ($q.S8.runs -eq 12 -and $q.S8.state -ceq 'HOLD_FOR_DATA' -and $q.S8.no_trade_pairs -eq 7 -and $q.S8.filled_opportunities -eq 2) 'S8 sample'
    $rows=$q.S4.entry_reserve.Values
    $trial=$q.S4.reserve_comparison
    Confirm-Queue (!$trial.promotion -and $trial.runs -eq 4 -and $trial.matched -eq 174 -and $trial.status -ceq 'RETAIN_R4_HOLD_R7') 'no unapproved adoption'
    Confirm-Queue ($trial.months.JUNE.common -eq 48 -and $trial.months.JUNE.only_control -eq 2 -and
        $trial.months.JUNE.only_candidate -eq 1 -and (Get-Cents $trial.months.JUNE.delta.net_usd) -eq 2637 -and
        $trial.months.JUNE.delta.overruns -eq 1) 'June economics cannot override risk'
    . "$f/Review-Reserve.ps1"
    $study=Get-Content "$f/../EIGHT_TESTER/evidence/reserve-results.json" -Raw|ConvertFrom-Json -AsHashtable
    $study.decision='PROMOTE'
    Confirm-Rejection {Get-ReserveDecision $study} 'promotion' 'No promotion'
    $study.months.JUNE.control.entry_ticks=4
    Confirm-Rejection {Get-ReserveDecision $study} 'mislabelled control' 'Unverified entry comparison'
    Confirm-Queue ($q.schema -eq 4 -and $rows.Count -eq 4 -and ($rows|Measure-Object above_reserve -Sum).Sum -eq 71 -and
        ($rows|Measure-Object covered -Sum).Sum -eq 60 -and ($rows|Measure-Object overruns -Sum).Sum -eq 11 -and
        ($rows|Measure-Object at_min_lot -Sum).Sum -eq 11) 'budget versus reserve'
    Confirm-Queue ((($rows|ForEach-Object {Get-Cents $_.net_on_overrun_trades_usd})|Measure-Object -Sum).Sum -eq -227) 'net overrun trades'
    Confirm-Queue (($rows.p95_adverse_ticks -join ',') -ceq '39,39,16,20') 'adverse percentiles'
    $m5=$q.S8.fixed_stop_audit.M5
    $m15=$q.S8.fixed_stop_audit.M15
    Confirm-Queue ($m5.planned_stop_and_target_ticks -eq 267 -and $m5.filled_stop_ticks -eq 232 -and $m5.filled_target_ticks -eq 302 -and $m5.filled_gross_R -gt 1) 'M5 fill'
    Confirm-Queue ($m15.planned_stop_and_target_ticks -eq 317 -and $m15.filled_stop_ticks -eq 319 -and $m15.filled_target_ticks -eq 315 -and $m15.filled_gross_R -lt 1) 'M15 fill'
    foreach($month in 'JUNE','AUG'){
        $row=$q.S4.matched_attribution[$month]
        Confirm-Queue ((Get-Cents $row.realized_on_previously_blocked_usd)+(Get-Cents $row.other_realized_change_usd) -eq (Get-Cents $row.net_change_off_usd)) "attribution $month"
    }
    foreach($path in $paths){
        [IO.File]::AppendAllText("$f/$path"," ")
        Confirm-Rejection { & $tool } "tamper $path" 'Missing or revised evidence'
        Copy-Item -LiteralPath "$PSScriptRoot/$path" -Destination "$f/$path" -Force
    }
    [IO.File]::AppendAllText($files[0].FullName," ")
    Confirm-Rejection { & $tool -Archive $archive } 'archive tamper' 'Archived data mismatch'
    "PASS $checks checks. No native launches."
} finally {
    $tmp=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')
    $actual=(Resolve-Path -LiteralPath $root).Path
    if((Split-Path -Parent $actual) -eq $tmp -and (Split-Path -Leaf $actual) -like 'tb8-review-*'){
        Remove-Item -LiteralPath $actual -Recurse -Force
    }
}
