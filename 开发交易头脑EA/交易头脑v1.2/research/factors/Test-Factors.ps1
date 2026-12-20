#requires -Version 7.2
# Pure repository checks. Synthetic review records are confined to a temporary directory.
[CmdletBinding()]
param([string]$RunsRoot)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$checks = 0
function Confirm-Check([bool]$ok, [string]$name) {
    if (!$ok) { throw "Failed: $name" }
    $script:checks++
}
function Confirm-Blocked([scriptblock]$action,[string]$message) {
    $blocked=$false
    try { $null=& $action } catch { if ($_.Exception.Message -notlike "*$message*") { throw }; $blocked=$true }
    Confirm-Check $blocked $message
}
function Write-TestLedger([array]$items) {
    $ledger.reviews = $items
    $ledger | ConvertTo-Json -Depth 9 | Set-Content -LiteralPath "$stage/reviews.json" -Encoding utf8NoBOM
}
$root = [IO.Directory]::CreateTempSubdirectory('tb-factor-').FullName
try {
    $stage = (New-Item -ItemType Directory -Path "$root/factors").FullName
    foreach ($file in 'Review-Factors.ps1','catalog.json','development.json','observations.json','reviews.json') {
        Copy-Item -LiteralPath "$PSScriptRoot/$file" -Destination $stage
    }
    Copy-Item -LiteralPath "$PSScriptRoot/../candidate.template.json" -Destination $root
    $plan = Get-Content -LiteralPath "$PSScriptRoot/../../docs/PLAN_CN.md" -Raw
    $template = Get-Content -LiteralPath "$root/candidate.template.json" -Raw | ConvertFrom-Json
    $w = $template.score_policy.weights
    $fields = 'native_mt5_pf','net_profit_usd','relative_equity_drawdown','complete_trades','cost_usd_per_round_turn_standard_lot'
    $names = 'S_pf','S_profit','S_dd','S_trades','S_cost'
    $expected = 35,25,20,10,10
    $formula = ($plan -split '\r?\n' | Where-Object { $_ -match '^\s+Score\s+=' }).Trim()
    $sum=0
    foreach ($i in 0..4) {
        $value=$w.($fields[$i])
        Confirm-Check ($value -eq $expected[$i] -and $formula.Contains("0.$value*"+$names[$i])) $names[$i]
        $sum+=$value
    }
    Confirm-Check ($sum -eq 100 -and ($formula.Split('+')).Length -eq 5) 'five weights'
    foreach ($anchor in 'P_target','D_good','D_bad','F_target','N_target','C_good','C_bad') {
        Confirm-Check ($null -eq $template.score_policy.$anchor) "unset $anchor"
    }
    $real = & "$PSScriptRoot/Review-Factors.ps1"
    Confirm-Check ($real.Trim() -ceq (Get-Content "$PSScriptRoot/queue.json" -Raw).Replace([string][char]13,'').Trim()) 'replay queue'
    $q = $real | ConvertFrom-Json
    Confirm-Check ($null -eq $q.score -and !$q.live_actions -and $q.new_tests -eq 0) 'offline only'
    if ($RunsRoot) {
        $data = & "$PSScriptRoot/Measure-Vfi.ps1" -RunsRoot $RunsRoot
        Confirm-Check ($data.Replace([string][char]13,'').Trim() -ceq (Get-Content "$PSScriptRoot/observations.json" -Raw).Replace([string][char]13,'').Trim()) 'replay pinned CSV'
    }
    $tool = "$stage/Review-Factors.ps1"
    $ledger = Get-Content "$stage/reviews.json" -Raw | ConvertFrom-Json -AsHashtable
    $x = @{family=$ledger.family; batch='SYNTH_1'; role='DEVELOPMENT'; metric=$ledger.primary_metric
        weight_version=$q.weight_version; catalog_sha256=$q.inputs.'catalog.json'; policy_sha256=('a'*64)
        evidence_sha256=('b'*64); new_candidates=1; attempts=2; reviewed=$true
        finding='Synthetic fixture only'; result='NO_IMPROVEMENT'}
    $y = $x.Clone()
    $y.batch='SYNTH_2'
    $y.evidence_sha256='c'*64
    foreach ($case in @{'IMPROVED'='HOLD_FOR_VALIDATION_REVIEW';'FAULT'='HOLD_FOR_RECONCILIATION';'INCONCLUSIVE'='HOLD_FOR_DATA';'BUDGET_SPENT'='HOLD_FOR_BUDGET'}.GetEnumerator()) {
        $t=$x.Clone()
        $t.result=$case.Key
        Write-TestLedger @($t)
        Confirm-Check ((& $tool|ConvertFrom-Json).state -ceq $case.Value) $case.Key
    }
    Write-TestLedger @($x,$x)
    Confirm-Blocked { & $tool } 'duplicate'
    $t=$x.Clone()
    $t.role='OOS'
    Write-TestLedger @($t)
    Confirm-Blocked { & $tool } 'invalid batch'
    $t=$x.Clone()
    $t.result=@('NO_IMPROVEMENT','NO_IMPROVEMENT')
    Write-TestLedger @($t)
    Confirm-Blocked { & $tool } 'Non-scalar'
    Write-TestLedger @($x)
    $archive="$root/receipts"
    $first = & $tool -Archive $archive -Cycles 2 -IntervalSeconds 1 | ConvertFrom-Json
    Confirm-Check ($first.consecutive_misses -eq 1 -and 'S4_CHANGE_v1' -in $first.proposed_for_review) 'first miss'
    $null=& $tool -Archive $archive
    Confirm-Check (@(Get-ChildItem $archive -File).Count -eq 1) 'idempotent restart'
    Write-TestLedger @($x,$y)
    $stopped=& $tool -Archive $archive | ConvertFrom-Json
    Confirm-Check ($stopped.state -eq 'STOP_FAMILY' -and $stopped.proposed_for_review.Count -eq 0 -and $stopped.attempts -eq 4) 'two misses'
    Write-TestLedger @($x)
    Confirm-Blocked { & $tool -Archive $archive } 'truncated'
    $x.finding='Changed old evidence'
    Write-TestLedger @($x,$y)
    Confirm-Blocked { & $tool -Archive $archive } 'rewritten'
    $template.score_policy.weights.native_mt5_pf=20
    $template | ConvertTo-Json -Depth 30 |Set-Content "$root/candidate.template.json"
    Confirm-Blocked { & $tool } 'Wrong weight'
    "PASS $checks checks. Private receipts checked: $([bool]$RunsRoot)"
} finally {
    $tmpHome=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\','/')
    $resolved=(Resolve-Path -LiteralPath $root).Path
    if ((Split-Path -Parent $resolved) -eq $tmpHome -and (Split-Path -Leaf $resolved) -like 'tb-factor-*') {
        Remove-Item -LiteralPath $resolved -Recurse -Force
    }
}
