#requires -Version 7.3
# Offline reference only. Reads JSON and computes hashes. No access to terminals or orders.
[CmdletBinding(DefaultParameterSetName='Vectors')]
param(
    [Parameter(ParameterSetName='Vectors')]
    [string] $Vectors = (Join-Path $PSScriptRoot 'map-vectors.json'),
    [Parameter(Mandatory,ParameterSetName='Inspect')]
    [string] $MapFile,
    [Parameter(Mandatory,ParameterSetName='Inspect')]
    [string] $PolicyHash,
    [Parameter(Mandatory,ParameterSetName='Inspect')]
    [ValidateSet('v1.1','v1.2')] [string] $Contract,
    [Parameter(Mandatory,ParameterSetName='Inspect')]
    [ValidateSet('TESTER','DEMO','LIVE')] [string] $Context,
    [Parameter(ParameterSetName='Inspect')]
    [long[]] $KnownOtherMagic = @()
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Frozen reference identities are NOT read from the candidate or the vector file.
$script:profiles = @{
    'v1.1' = @{
        Header='TB_MAGIC_MAP_V1'
        Ids=[long[]]@(6101,6201,6301,6401,6501,6601,26082152)
        Size=76
        Hash='4f399760e585925f19469972e8cd2a27b00515533c718acaff2298f54e08a5ce'
    }
    'v1.2' = @{
        Header='TB_MAGIC_MAP_V2'
        Ids=[long[]]@(6101,6201,6301,6401,6501,6601,26082152,6801)
        Size=84
        Hash='e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd'
    }
}

function Get-CanonicalIdentity([string] $Header,[long[]] $Ids) {
    $parts = @( $Header
        for ($index = 0; $index -lt $Ids.Count; $index++) {
            'S' + ($index + 1).ToString([cultureinfo]::InvariantCulture) + '=' + $Ids[$index].ToString([cultureinfo]::InvariantCulture)
        }
    )
    $wire = ($parts -join "`n") + "`n"
    $bytes = [Text.UTF8Encoding]::new($false,$true).GetBytes($wire)
    [pscustomobject][ordered]@{
        bytes=$bytes.Length
        sha256=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
        canonical=$wire
    }
}

function Test-MapIdentity {
    param([string] $Version,[string] $RawMap,[string] $Hash,[string] $Mode,[long[]] $Known)
    $out = [pscustomobject][ordered]@{
        decision='REJECT'
        reason='UNSUPPORTED_VERSION'
        canonical_bytes=$null
        canonical_sha256=$null
    }
    if ($Version -cnotin 'v1.1','v1.2') { return $out }
    $p = $script:profiles[$Version]
    # Even the legacy profile is only inspected under this offline tester audit.
    if ($Mode -cne 'TESTER') { $out.reason='TESTER_ONLY'; return $out }
    $doc = $null
    $ids = [long[]]::new($p.Ids.Count)
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $used = [Collections.Generic.HashSet[long]]::new()
    $other = [Collections.Generic.HashSet[long]]::new()
    foreach ($knownId in @(26082102,26082303) + $Known) {
        if ($knownId -le 0) { $out.reason='INVALID_KNOWN_LIST'; return $out }
        [void]$other.Add($knownId)
    }
    try {
        $options = [Text.Json.JsonDocumentOptions]::new()
        $options.MaxDepth=8
        $doc = [Text.Json.JsonDocument]::Parse($RawMap,$options)
        if ($doc.RootElement.ValueKind -ne [Text.Json.JsonValueKind]::Object) {
            $out.reason='NOT_OBJECT'; return $out
        }
        # Enumerate original decoded keys. Deserializing into a hashtable first loses duplicates.
        foreach ($prop in $doc.RootElement.EnumerateObject()) {
            $key = $prop.Name
            if (-not $seen.Add($key)) { $out.reason='DUPLICATE_KEY'; return $out }
            if ($key -cnotmatch '\AS[1-8]\z') { $out.reason='UNEXPECTED_ID'; return $out }
            $ix = [int]$key.Substring(1) - 1
            if ($ix -ge $ids.Length) { $out.reason='UNEXPECTED_ID'; return $out }
            $token = $prop.Value.GetRawText()
            $id = 0L
            if ($prop.Value.ValueKind -ne [Text.Json.JsonValueKind]::Number -or
                $token -cnotmatch '\A[1-9][0-9]*\z' -or
                -not [long]::TryParse($token,[Globalization.NumberStyles]::None,[cultureinfo]::InvariantCulture,[ref]$id)) {
                $out.reason='INVALID_MAGIC'; return $out
            }
            if (-not $used.Add($id)) { $out.reason='DUPLICATE_MAGIC'; return $out }
            $ids[$ix]=$id
        }
    } catch {
        # Malformed JSON or an invalid Unicode key is never a valid map.
        $out.reason='INVALID_JSON'; return $out
    } finally {
        if ($null -ne $doc) { $doc.Dispose() }
    }
    if ($seen.Count -ne $ids.Length) { $out.reason='MISSING_ID'; return $out }
    $actual = Get-CanonicalIdentity $p.Header $ids
    $out.canonical_sha256=$actual.sha256
    $out.canonical_bytes=$actual.bytes
    foreach ($id in $ids) {
        if ($other.Contains($id)) { $out.reason='KNOWN_CONFLICT'; return $out }
    }
    if ($Hash -cnotmatch '\A[0-9a-f]{64}\z') { $out.reason='INVALID_HASH_SYNTAX'; return $out }
    if ($actual.sha256 -cne $Hash) { $out.reason='POLICY_HASH_MISMATCH'; return $out }
    # A valid hash over an attacker- or operator-replaced map is still not the registered identity.
    for ($k=0; $k -lt $ids.Length; $k++) {
        if ($ids[$k] -ne $p.Ids[$k]) { $out.reason='UNREGISTERED_MAPPING'; return $out }
    }
    if ($actual.bytes -ne $p.Size -or $actual.sha256 -cne $p.Hash) {
        $out.reason='UNREGISTERED_DIGEST'; return $out
    }
    $out.reason='REGISTERED_IDENTITY'
    $out.decision='MATCH'
    return $out
}

$fingerprints=[ordered]@{}
foreach ($v in 'v1.1','v1.2') {
    $policy=$script:profiles[$v]
    $value=Get-CanonicalIdentity $policy.Header $policy.Ids
    if ($value.bytes -ne $policy.Size -or $value.sha256 -cne $policy.Hash) { throw "Reference hash failed at $v" }
    $fingerprints[$v]=$value
}
if ($PSCmdlet.ParameterSetName -eq 'Inspect') {
    $fullPath=(Resolve-Path -LiteralPath $MapFile -ErrorAction Stop).Path
    $mapText=[Text.UTF8Encoding]::new($false,$true).GetString([IO.File]::ReadAllBytes($fullPath))
    $verdict=Test-MapIdentity -Version $Contract -RawMap $mapText -Hash $PolicyHash -Mode $Context -Known $KnownOtherMagic
    $verdict | ConvertTo-Json
    if ($verdict.decision -ne 'MATCH') { throw "Map rejected: $($verdict.reason)" }
    return
}
$body=[IO.File]::ReadAllText((Resolve-Path -LiteralPath $Vectors).Path,[Text.UTF8Encoding]::new($false,$true))
$spec=$body | ConvertFrom-Json -Depth 10
if ($spec.schema -cne 'TB_MAP_EXPECTATIONS_1' -or $spec.cases.Count -ne 60) { throw 'Unexpected test set' }
$names=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
$rows=@(foreach ($case in $spec.cases) {
    if (-not $names.Add($case.id)) { throw "Duplicate vector $($case.id)" }
    $v=Test-MapIdentity -Version $case.contract -RawMap $case.map_json -Hash $case.policy_hash -Mode $case.context -Known $case.additional_known
    if ($v.reason -cne $case.expected_reason -or $v.decision -cne $case.expected_decision -or
        $v.canonical_sha256 -cne $case.expected_map_sha256 -or $v.canonical_bytes -ne $case.expected_bytes) {
        throw "Unexpected result for $($case.id): $($v | ConvertTo-Json -Compress)"
    }
    [pscustomobject][ordered]@{id=$case.id;contract=$case.contract;decision=$v.decision;reason=$v.reason;sha256=$v.canonical_sha256;bytes=$v.canonical_bytes}
})
[ordered]@{
    scope='STATIC_IDENTITY_REFERENCE_ONLY'
    execution_authorized=$false
    mt5_runs=0
    references=$fingerprints
    passed=$rows.Count
    matching_maps=@($rows | Where-Object decision -eq 'MATCH').Count
    rejected_maps=@($rows | Where-Object decision -eq 'REJECT').Count
    rows=$rows
} | ConvertTo-Json -Depth 8
