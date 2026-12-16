#requires -Version 7.2
# Offline audit of immutable development receipts only. No EA, order or engine calls.
[CmdletBinding()]
param([Parameter(Mandatory)][string]$RunsRoot)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-TextDigest([string]$Text) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text.Replace([string][char]13,'').TrimEnd())
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

function Confirm-Digest($Path, $Expected) {
    if ($Expected -notmatch '^[0-9a-f]{64}$' -or (Get-FileHash -LiteralPath $Path).Hash -ne $Expected) {
        throw "Evidence mismatch: $(Split-Path -Leaf $Path)"
    }
}

function Read-Details($Row) {
    $fields = @{}
    foreach ($item in $Row.detail.Split(';')) {
        $kv = $item.Split('=',2)
        if ($kv.Count -ne 2 -or !$kv[0] -or $fields.ContainsKey($kv[0])) { throw 'Malformed event detail' }
        $fields[$kv[0]] = $kv[1]
    }
    return $fields
}

function Read-Number([string]$Value) {
    if ($Value -cnotmatch '^-?[0-9]+(\.[0-9]+)?$') { throw 'Invalid or missing decimal' }
    return [decimal]::Parse($Value, [cultureinfo]::InvariantCulture)
}

function Read-S4Rows($Folder, $Run, $Kind, $Event) {
    $file = Join-Path $Folder "audit/$($Run.ea)_$Kind.csv"
    Confirm-Digest $file $Run.files.$Kind
    foreach ($row in (Import-Csv -LiteralPath $file)) {
        if ($row.strategy_id -cne 'S4' -or ($Event -and $row.event -cne $Event)) { continue }
        if ($row.run_id -cne $Run.ea -or $row.config_hash -cne $Run.config -or
            $row.ea_version -cne '1.46-RE28V2' -or $row.rule_version -cne 'GSM6_I5_S4_BE125' -or
            $row.server_time.Substring(0,7).Replace('.','-') -cne $Run.window) { throw 'Run identity or window mismatch' }
        $row
    }
}

function Get-VfiCell($Row) {
    $f = Read-Details $Row
    if ($f.ready -ne '1' -or $f.mode -ne '2' -or $f.tf_seconds -ne '300' -or
        $f.volume_mode -cne 'TICK' -or $f.snapshot_policy -cne 'FIRST_EMIT_IMMUTABLE' -or
        $f.policy -cne 'VFI_SIGNAL_DELTA' -or $f.direction -notin @('-1','1')) { throw 'Unsupported or unready setup' }
    $trigger = [long]$f.trigger
    $ms = [long]$Row.time_msc
    if ([long]$f.source_bar + 300 -ne $trigger -or [long]$f.available_at -ne $trigger -or
        [long]$f.expires -ne $trigger + 300 -or $ms -lt $trigger * 1000 -or $ms -ge ($trigger + 300) * 1000 -or
        $Row.key -cne "S4|GOLD|$($f.direction)|S4_MOMENTUM_$($f.source_bar)_$($f.direction)|$trigger") {
        throw 'Snapshot timing or setup identity mismatch'
    }
    $v = Read-Number $f.vfi
    $delta = $v - (Read-Number $f.signal)
    if ([math]::Abs($delta - (Read-Number $f.delta)) -gt 0.000000000002d) { throw 'Inconsistent delta' }
    # Text precision is 12 decimals. Do not infer signs from rounded near-zero observations.
    if ([math]::Abs($delta) -le 0.000000000001d -or [math]::Abs($v) -le 0.000000000001d) {
        throw 'Ambiguous sign requires full precision'
    }
    $allow = [int]$f.direction * $delta -gt 0
    if ($f.allow -cne ([string][int]$allow) -or $f.pass -cne $f.allow) { throw 'Gate differs from trace' }
    $zero = [int]$f.direction * $v -gt 0
    if ($allow) { if ($zero) { return 'both' }; return 'delta_only' }
    if ($zero) { return 'zero_only' }
    return 'neither'
}

function Measure-Run($Run, $Bundle) {
    $folder = Join-Path $RunsRoot $Run.run
    $html = @(Get-ChildItem -LiteralPath "$folder/report" -File -Filter '*.html')
    if ($html.Count -ne 1) { throw 'Expected exactly one HTML report' }
    Confirm-Digest $html[0].FullName $Run.report_sha256
    Confirm-Digest "$folder/compiled/TB500_S4_RE28.ex5" $Bundle.ex5_sha256
    Confirm-Digest "$folder/effective.set" $Run.set_sha256
    Confirm-Digest "$folder/tester.ini" $Run.ini_sha256
    $cells = [ordered]@{}
    foreach ($name in 'both','delta_only','zero_only','neither') {
        $cells[$name] = [ordered]@{setups=0; armed=0; reserved=0; closed=0; no_observed_trade=0; observed_net_usd=$null; last_reason=[ordered]@{}}
    }
    $stages = @{}
    foreach ($row in (Read-S4Rows $folder $Run 'c7_combo' 'C7_SETUP')) {
        $name = Get-VfiCell $row
        if ($stages.ContainsKey($row.key)) { throw 'Duplicate setup' }
        $stages[$row.key] = @{cell=$name; step=0; last=$null; ms=[long]$row.time_msc}
        $cells[$name].setups++
    }
    if (!$stages.Count) { throw 'Empty development run' }
    foreach ($row in (Read-S4Rows $folder $Run 'decision_log' $null)) {
        if (!$stages.ContainsKey($row.key) -or $row.event -cnotmatch '^[A-Z_]+$') { throw 'Unknown rejection' }
        $stages[$row.key].last = $row.event
    }
    $positions = @{}
    foreach ($step in 1,2,3) {
        $kind = @('','signals','orders_audit','complete_trades')[$step]
        $evt = @('','ARMED','RESERVED','CLOSED')[$step]
        foreach ($row in (Read-S4Rows $folder $Run $kind $evt)) {
            $key = $row.key
            if ($step -eq 3) {
                $f = Read-Details $row
                if ($f.currency -cne 'USD' -or $f.position_id -cne $key -or $positions.ContainsKey($key)) { throw 'Trade identity mismatch' }
                $positions[$key] = $true
                $key = $f.setup
            }
            $st = $stages[$key]
            if (!$st -or $st.step -ne ($step-1) -or $st.cell -notin 'both','delta_only' -or [long]$row.time_msc -lt $st.ms) {
                throw "Missing, out-of-order or duplicate $evt"
            }
            $st.step = $step
            $st.ms = [long]$row.time_msc
            $cell = $cells[$st.cell]
            if ($step -eq 1) { $cell.armed++ }
            if ($step -eq 2) { $cell.reserved++ }
            if ($step -eq 3) {
                $net = Read-Number $f.net
                $sum = (Read-Number $f.profit) + (Read-Number $f.commission) + (Read-Number $f.swap) + (Read-Number $f.fee)
                if ($net -ne $sum) { throw 'Net reconciliation failed' }
                $cell.closed++
                $cell.observed_net_usd = [decimal]$cell.observed_net_usd + $net
            }
        }
    }
    foreach ($st in $stages.Values) {
        $cell = $cells[$st.cell]
        if ($st.step -eq 3) { continue }
        if ($st.step -eq 2 -or ($st.step -eq 0 -and $st.cell -in 'both','delta_only')) { throw 'Incomplete order path' }
        $cell.no_observed_trade++
        $reason = if ($st.step -eq 0) { 'VFI_FILTER' } else { $st.last }
        if (!$reason) { throw 'Missing reason for unreserved setup' }
        $cell.last_reason[$reason] = 1 + [int]$cell.last_reason[$reason]
    }
    foreach ($cell in $cells.Values) {
        $orderedReasons = [ordered]@{}
        foreach ($reason in ($cell.last_reason.Keys | Sort-Object -CaseSensitive -Culture en-US)) {
            $orderedReasons[$reason] = $cell.last_reason[$reason]
        }
        $cell.last_reason = $orderedReasons
    }
    return [ordered]@{run=$Run.run; window=$Run.window; cells=$cells}
}

$manifestText = Get-Content -LiteralPath "$PSScriptRoot/development.json" -Raw
if ((Get-TextDigest $manifestText) -cne '8d6b1d5f07c1af8340fb3d8bc28c74bc4655039cc1bfb127b59a71545e7d0333') {
    throw 'Unreviewed development manifest'
}
$manifest = $manifestText | ConvertFrom-Json
if ($manifest.schema -ne 1 -or $manifest.scope -cne 'S4_VFI_RE28_DEVELOPMENT_ONLY') { throw 'Unknown evidence scope' }
$seen = @{}
foreach ($r in $manifest.runs) {
    if ($r.run -cnotmatch '^[A-Z0-9_]+$' -or $r.ea -cnotmatch '^[A-F0-9]{8}$' -or
        $r.role -cne 'USED_DEVELOPMENT_DIAGNOSTIC' -or $r.platform -cne 'MT5' -or $r.delay_ms -ne 250 -or
        $r.window -notin '2026-06','2026-08' -or $seen.ContainsKey($r.window)) { throw 'Unapproved or overlapping evidence' }
    $seen[$r.window] = $true
}
if ($seen.Count -ne 2) { throw 'Incomplete pair' }
$results = @(foreach ($r in $manifest.runs) { Measure-Run $r $manifest })
[ordered]@{schema=1; family='S4_GOLD_M5_VFI'; role='DIAGNOSTIC_ONLY'; manifest_sha256=(Get-TextDigest $manifestText); counterfactual_pnl=$null; runs=$results} | ConvertTo-Json -Depth 9
