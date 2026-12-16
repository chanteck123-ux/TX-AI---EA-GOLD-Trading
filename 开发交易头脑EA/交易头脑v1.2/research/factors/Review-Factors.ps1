#requires -Version 7.2
# Offline evidence triage. Output is never a trade, run request, score or deployment.
[CmdletBinding()]
param(
    [string]$Archive,
    [ValidateRange(1,10000)][int]$Cycles = 1,
    [ValidateRange(1,3600)][int]$IntervalSeconds = 60
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
function Get-TextDigest([string]$Text) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text.Replace([string][char]13,'').TrimEnd())
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

function New-Review {
    $source = [ordered]@{}
    $parts = @{}
    foreach ($file in 'catalog.json','development.json','observations.json','reviews.json','../candidate.template.json') {
        $raw = Get-Content -LiteralPath (Join-Path $PSScriptRoot $file) -Raw
        $source[$file] = Get-TextDigest $raw
        $parts[$file] = $raw | ConvertFrom-Json -AsHashtable
    }
    # This adapter is explicitly limited to the reviewed discovery pair. No dynamic data paths.
    if ($source['catalog.json'] -cne '1591ff1633c5166bd59c6ba719f7ece50d0d4aa9c570476f53e9b2f92fdafb17' -or
        $source['development.json'] -cne '8d6b1d5f07c1af8340fb3d8bc28c74bc4655039cc1bfb127b59a71545e7d0333') { throw 'Unreviewed family or data revision' }
    $catalog = $parts['catalog.json']
    $manifest = $parts['development.json']
    $observed = $parts['observations.json']
    $ledger = $parts['reviews.json']
    $policy = $parts['../candidate.template.json'].score_policy
    $expected = @{native_mt5_pf=35; net_profit_usd=25; relative_equity_drawdown=20; complete_trades=10; cost_usd_per_round_turn_standard_lot=10}
    if ($policy.weight_version -cne 'V12_PF35_20261215' -or $policy.weights.Count -ne $expected.Count) { throw 'Weight policy mismatch' }
    foreach ($key in $expected.Keys) {
        if ($policy.weights[$key] -ne $expected[$key]) { throw "Wrong weight: $key" }
    }
    if ($catalog.family -cne 'S4_GOLD_M5_VFI' -or $catalog.use -cne 'DEVELOPMENT_DIAGNOSTIC_ONLY' -or
        $observed.family -cne $catalog.family -or $ledger.family -cne $catalog.family -or
        $observed.role -cne 'DIAGNOSTIC_ONLY' -or $null -ne $observed.counterfactual_pnl -or
        $manifest.scope -cne 'S4_VFI_RE28_DEVELOPMENT_ONLY' -or $observed.manifest_sha256 -cne $source['development.json'] -or
        $ledger.primary_metric -cne 'matched_cost_adjusted_net_usd_vs_control_250ms') { throw 'Family, metric, evidence identity or role mismatch' }
    foreach ($doc in $catalog,$manifest,$observed,$ledger) { if ($doc.schema -ne 1) { throw 'Unexpected schema' } }
    if ($ledger.reviews -isnot [array] -or $policy.status -cne 'SCORE_TARGETS_UNSET' -or $null -ne $policy.score) { throw 'Wrong policy or ledger shape' }
    $ids = @{}
    $rules = @{}
    foreach ($card in $catalog.components) {
        $formula = ($card.rule -replace '\s','').ToLowerInvariant()
        if (!$formula -or $ids.ContainsKey($card.id) -or $rules.ContainsKey($formula)) { throw 'Duplicate or empty factor' }
        $ids[$card.id] = $true
        $rules[$formula] = $true
    }
    if ($ids.Count -ne 5) { throw 'Expected one reference and four hypotheses' }
    foreach ($id in 'S4_DELTA_v1','S4_REMOVE_v1','S4_ZERO_v1','S4_CHANGE_v1','S4_RANDOM_v1') {
        if (!$ids.ContainsKey($id)) { throw 'Unknown catalog revision' }
    }
    if ($manifest.runs.Count -ne 2 -or $observed.runs.Count -ne 2) { throw 'Expected paired development windows' }
    $summary = @(foreach ($i in 0,1) {
        $run = $observed.runs[$i]
        $meta = $manifest.runs[$i]
        if ($meta.role -cne 'USED_DEVELOPMENT_DIAGNOSTIC' -or $meta.platform -cne 'MT5' -or $meta.delay_ms -ne 250 -or
            $meta.run -cne $run.run -or $meta.window -cne $run.window -or $run.window -cne @('2026-06','2026-08')[$i]) {
            throw 'Window, role, platform or delay mismatch'
        }
        $c = $run.cells
        $n = $trades = 0
        $net = 0d
        if ($c.Count -ne 4) { throw 'Expected four cells' }
        foreach ($name in 'both','delta_only','zero_only','neither') {
            $v = $c[$name]
            foreach ($field in 'setups','armed','reserved','closed','no_observed_trade') {
                if ($v[$field] -isnot [long] -or $v[$field] -lt 0) { throw 'Invalid count' }
            }
            $reasonCount = 0
            foreach ($value in $v.last_reason.Values) {
                if ($value -isnot [long] -or $value -le 0) { throw 'Invalid reason count' }
                $reasonCount += $value
            }
            $allow = if ($name -in 'both','delta_only') { $v.setups } else { 0 }
            if ($v.armed -ne $allow -or $v.reserved -gt $allow -or $v.closed -ne $v.reserved -or
                $v.setups -ne $v.closed + $v.no_observed_trade -or $reasonCount -ne $v.no_observed_trade -or
                (($null -eq $v.observed_net_usd) -ne ($v.closed -eq 0))) { throw 'Broken funnel or imputed outcome' }
            $n += $v.setups
            $trades += $v.closed
            if ($v.closed) { $net += [math]::Round([decimal]$v.observed_net_usd,2) }
        }
        if (!$n -or !$trades) { throw 'Missing development evidence' }
        [pscustomobject][ordered]@{
            window=$run.window; setups=$n; closed=$trades; observed_net_usd=$net
            disagreement=$c.delta_only.setups+$c.zero_only.setups
            new_pass_without_outcome=$c.zero_only.setups
            would_filter_observed_count=$c.delta_only.closed
            would_filter_observed_net_usd=$c.delta_only.observed_net_usd
            unreserved_after_gate=$c.both.no_observed_trade+$c.delta_only.no_observed_trade
        }
    })
    if ($source['observations.json'] -cne '90e62de698503bd68d84a358d0f3f4aea0653ecf11ff20c29ee858d3a96610e7') {
        throw 'Unreviewed or altered observations'
    }
    # Reviews are human-verified paired batch summaries. Diagnostics alone never count as a win or loss.
    $digests = [Collections.Generic.List[string]]::new()
    $seen = @{}
    $misses = $attempts = 0
    $state = 'PROPOSE_ONLY'
    $reason = 'NO_PAIRED_TRIALS'
    $policyDigest = $null
    foreach ($item in $ledger.reviews) {
        if ($item -isnot [Collections.IDictionary]) { throw 'Invalid review shape' }
        foreach ($field in 'result','batch','family','metric','role','evidence_sha256','policy_sha256','weight_version','catalog_sha256') {
            if ($item[$field] -isnot [string]) { throw "Non-scalar review field: $field" }
        }
        $digests.Add((Get-TextDigest ($item | ConvertTo-Json -Compress -Depth 10)))
        if ($state -ne 'PROPOSE_ONLY') { throw 'Review after hold requires a separately reviewed revision' }
        if ($item.family -cne $catalog.family -or $item.role -cne 'DEVELOPMENT' -or
            $item.metric -cne $ledger.primary_metric -or $item.batch -cnotmatch '^[A-Z0-9_-]+$' -or
            $item.evidence_sha256 -cnotmatch '^[a-f0-9]{64}$' -or $seen.ContainsKey($item.batch) -or
            $seen.ContainsKey($item.evidence_sha256) -or $item.attempts -isnot [long] -or $item.attempts -lt $item.new_candidates -or
            $item.new_candidates -isnot [long] -or $item.new_candidates -notin 1..4 -or
            $item.catalog_sha256 -cne $source['catalog.json'] -or $item.weight_version -cne $policy.weight_version -or
            $item.policy_sha256 -cnotmatch '^[a-f0-9]{64}$' -or $item.finding -isnot [string] -or
            [string]::IsNullOrWhiteSpace($item.finding) -or
            $item.reviewed -isnot [bool] -or !$item.reviewed) { throw 'Unreviewed, duplicate or invalid batch' }
        if ($null -eq $policyDigest) { $policyDigest = $item.policy_sha256 }
        if ($policyDigest -cne $item.policy_sha256) { throw 'Policy drift within the same family' }
        $seen[$item.batch] = $seen[$item.evidence_sha256] = $true
        $attempts += $item.attempts
        $reason = $item.result
        switch -CaseSensitive ($item.result) {
            'NO_IMPROVEMENT' { $misses++ }
            'IMPROVED' { $misses = 0; $state = 'HOLD_FOR_VALIDATION_REVIEW' }
            'INCONCLUSIVE' { $state = 'HOLD_FOR_DATA' }
            'FAULT' { $state = 'HOLD_FOR_RECONCILIATION' }
            'BUDGET_SPENT' { $state = 'HOLD_FOR_BUDGET' }
            default { throw 'Unknown result' }
        }
        if ($misses -ge 2) { $state = 'STOP_FAMILY' }
    }
    $proposals = @()
    if ($state -eq 'PROPOSE_ONLY') {
        if (($summary | Measure-Object new_pass_without_outcome -Sum).Sum -gt 0) { $proposals += 'S4_REMOVE_v1' }
        if (($summary | Measure-Object disagreement -Sum).Sum -gt 0) { $proposals += 'S4_ZERO_v1' }
        if ($proposals.Count) { $proposals += 'S4_RANDOM_v1' }
        if ($misses -eq 1) { $proposals = @('S4_CHANGE_v1','S4_RANDOM_v1') }
    }
    return [ordered]@{
        schema=1; family=$catalog.family; weight_version=$policy.weight_version
        review_chain=$digests.ToArray()
        inputs=$source; observations=$summary; reviewed_batches=$ledger.reviews.Count; attempts=$attempts
        consecutive_misses=$misses; state=$state; reason=$reason; proposed_for_review=$proposals
        required_before_runs=@('CHECK_PRIOR_TRIALS','RECONCILE_ENGINES','REGISTER_WINDOWS_SEEDS_AND_BUDGET')
        live_actions=$false; new_tests=0; score=$null; score_status='SCORE_TARGETS_UNSET'
    }
}

function Save-Snapshot([string]$Json, [string]$Directory) {
    $path = Join-Path $Directory ((Get-TextDigest $Json)+'.json')
    if (Test-Path -LiteralPath $path) {
        if ((Get-TextDigest (Get-Content -LiteralPath $path -Raw)) -cne (Get-TextDigest $Json)) {
            throw 'Existing receipt corrupted'
        }
        return
    }
    $tmp = Join-Path $Directory ([guid]::NewGuid().ToString('N')+'.tmp')
    try {
        [IO.File]::WriteAllText($tmp, $Json+[char]10, [Text.UTF8Encoding]::new($false))
        [IO.File]::Move($tmp, $path, $false)
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp }
    }
}

if ($Cycles -gt 1 -and !$Archive) { throw 'Repeated review requires an archive directory' }
if ($Archive) { $Archive = [IO.Directory]::CreateDirectory($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Archive)).FullName }
$last = ''
for ($i=0; $i -lt $Cycles; $i++) {
    if ($i -gt 0) { Start-Sleep -Seconds $IntervalSeconds }
    $result = New-Review
    $json = ($result | ConvertTo-Json -Depth 9).Replace([string][char]13,'')
    if ($json -cne $last) {
        if ($Archive) {
            foreach ($past in (Get-ChildItem -LiteralPath $Archive -File -Filter '*.json')) {
                $oldText = Get-Content -LiteralPath $past.FullName -Raw
                if ((Get-TextDigest $oldText) -cne $past.BaseName) { throw 'Archive changed or foreign receipt' }
                $old = $oldText | ConvertFrom-Json -AsHashtable
                if ($old.family -cne $result.family -or $old.review_chain.Count -gt $result.review_chain.Count) {
                    throw 'History truncated or family changed'
                }
                for ($j=0; $j -lt $old.review_chain.Count; $j++) {
                    if ($old.review_chain[$j] -cne $result.review_chain[$j]) { throw 'History rewritten' }
                }
            }
            Save-Snapshot $json $Archive
        }
        $json
        $last = $json
    }
    if ($result.state -ne 'PROPOSE_ONLY') { break }
}
