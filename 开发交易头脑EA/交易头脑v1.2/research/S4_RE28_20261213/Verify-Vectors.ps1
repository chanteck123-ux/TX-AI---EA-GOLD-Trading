#requires -Version 7.0
param([string]$VectorFile = (Join-Path $PSScriptRoot 're28_vectors.json'))

$ErrorActionPreference = 'Stop'
$vectors = Get-Content -LiteralPath $VectorFile -Raw -Encoding utf8 | ConvertFrom-Json
$ids = @(1..7 | ForEach-Object { "S$_" })
$results = foreach ($case in $vectors.cases) {
    $document = [System.Text.Json.JsonDocument]::Parse([string]$case.map_json)
    try {
        $entries = [System.Collections.Generic.Dictionary[string,long]]::new([StringComparer]::Ordinal)
        $seen = [System.Collections.Generic.HashSet[long]]::new()
        $valid = $true
        foreach ($entry in $document.RootElement.EnumerateObject()) {
            $value = [long]0
            if ($entry.Name -cnotin $ids -or $entry.Value.ValueKind -ne [System.Text.Json.JsonValueKind]::Number -or !$entry.Value.TryGetInt64([ref]$value) -or $value -le 0) {
                $valid = $false
                break
            }
            if (!$entries.TryAdd($entry.Name, $value) -or !$seen.Add($value)) {
                $valid = $false
                break
            }
        }

        $hash = $null
        if ($valid -and $entries.Count -eq $ids.Count) {
            $canonical = [Text.StringBuilder]::new("TB_MAGIC_MAP_V1`n")
            foreach ($id in $ids) {
                [void]$canonical.Append($id).Append('=').Append($entries[$id].ToString([Globalization.CultureInfo]::InvariantCulture)).Append([char]10)
            }
            $bytes = [Text.Encoding]::UTF8.GetBytes($canonical.ToString())
            $hash = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        }
        $collision = @($case.known_other_instance_magics | Where-Object { $seen.Contains([long]$_) }).Count -gt 0
        $gateOpen = $null -ne $hash -and !$collision -and $case.margin_mode -ceq 'RETAIL_HEDGING' -and $case.hedge_allowed -and !$case.fifo_close
        if ($hash -cne $case.expected_map_sha256 -or $gateOpen -ne $case.expect_new_entry_gate_open) {
            throw "Oracle disagrees with registered expectation: $($case.id)"
        }
        [pscustomobject]@{ id = $case.id; map_sha256 = $hash; local_gate_open = $gateOpen }
    } finally {
        $document.Dispose()
    }
}
[pscustomobject]@{
    status = 'ORACLE_INPUTS_VERIFIED'
    scope = 'Offline vectors only. MQL5 production, injected build and native Tester acceptance are untested.'
    count = $results.Count
    vectors_sha256 = (Get-FileHash -LiteralPath $VectorFile -Algorithm SHA256).Hash.ToLowerInvariant()
    cases = @($results)
} | ConvertTo-Json -Depth 5
