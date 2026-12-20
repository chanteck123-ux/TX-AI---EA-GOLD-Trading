#requires -Version 7.5
using namespace OfflineResearch.S8
# Compares the candidate's closed-bar predicates, not its simulated fill prices.
# Run from a fresh pwsh process using the unmodified private first/recheck archive.
[CmdletBinding(DefaultParameterSetName='Compare')]
param(
    [Parameter(Mandatory,ParameterSetName='Compare')][string]$RunDir,
    [Parameter(Mandatory,ParameterSetName='Reference')][switch]$ReferenceOnly,
    [string]$ArchiveRoot=(Join-Path $PSScriptRoot '../../gold-factor-lab-20261216/S8-verified'),
    [string]$InputDirectory,
    [switch]$IncludePrivateDetail
)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$stage='ARCHIVE'
$script:fault='INVALID_EVIDENCE'
function Confirm-S8($Ok,[string]$Code) {
    if (!$Ok) { $script:fault=$Code; throw 'Invalid evidence' }
}
function Read-S8Number([string]$Text) {
    [decimal]::Parse($Text,[Globalization.NumberStyles]::Float,[Globalization.CultureInfo]::InvariantCulture)
}
function Confirm-S8File([string]$Path,[string]$Sha) {
    Confirm-S8 (!((Get-Item -LiteralPath $Path).Attributes -band [IO.FileAttributes]::ReparsePoint) -and
        (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash -eq $Sha) 'IDENTITY_MISMATCH'
}
function Get-S8EvidenceDigest($Entries) {
    $serialized=($Entries|ConvertTo-Json -Depth 5 -Compress)
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes([string]$serialized))).ToLowerInvariant()
}
function Get-S8Reference($Window,$Prior) {
    $timeframe=[int]$Window.tf.Substring(1)
    $file=Join-Path $InputDirectory $Window.input
    Confirm-S8File $file $Window.sha256
    $bars=[Collections.Generic.List[Bar]]::new()
    $params=@(foreach ($n in 1..3) { [S8Params]::new($timeframe,$n) })
    $hits=[Collections.Generic.List[object]]::new()
    $lookup=@{}
    $counts=@(0,0,0); $longs=@(0,0,0)
    # Each first tick in a later bar permits one evaluation of the preceding
    # bar. Month-end has no eligible next tick within that same test window.
    $scan=[ordered]@{evaluated=$Window.rows-1; short=0; gaps=0; rejected=0; none=0}
    foreach ($r in (Import-Csv -LiteralPath $file)) {
        $time=[DateTimeOffset]::FromUnixTimeSeconds([long]$r.server_epoch).DateTime
        $bid=Read-S8Number $r.close
        $bars.Add([Bar]::new($time,(Read-S8Number $r.open),(Read-S8Number $r.high),(Read-S8Number $r.low),$bid,[long]$r.tick_volume))
        $stamp=$time.ToString('yyyyMMddTHHmmss',[cultureinfo]::InvariantCulture)
        $lookup[$stamp]=$bars.Count
        if ($bars.Count -lt 100) {
            if ($bars.Count -lt $Window.rows) {$scan.short++}
            continue
        }
        if (($time-$bars[$bars.Count-4].OpenTime).TotalMinutes -ne 3*$timeframe) {
            if ($bars.Count -lt $Window.rows) {$scan.gaps++}
            continue
        }
        $at=$time.AddMinutes($timeframe)
        foreach ($p in $params) {
            $signal=[S8Hss]::Evaluate($bars,$bid,$bid,$at,$p)
            if ($signal.Side -eq [S8Side]::None) {
                Confirm-S8 ($signal.Reasons.Count -eq 4) 'REFERENCE_INPUT_REJECTED'
                # The last gate compares the volume to a nondecreasing maximum.
                break
            }
            $n=$p.VolumeLookback
            $sign=if ($signal.Side -eq [S8Side]::Long) {1} else {-1}
            $counts[$n-1]++
            if ($sign -eq 1) { $longs[$n-1]++ }
            $hits.Add([ordered]@{row=$bars.Count; N=$n; open=$stamp; trigger=$at.ToString('yyyyMMddTHHmmss',[cultureinfo]::InvariantCulture)
                direction=$sign; sl=$signal.StopLoss; ref=$bid})
        }
    }
    Confirm-S8 ($bars.Count -eq $Window.rows -and $lookup.Count -eq $bars.Count -and $Prior.rows -eq $Window.rows -and
        $Prior.timeframe -ceq $Window.tf -and $Window.month -ceq ('2026-{0:D2}' -f $Prior.month)) 'REFERENCE_WINDOW'
    foreach ($v in $Prior.variants) {
        Confirm-S8 ($v.signals -eq $counts[$v.N-1] -and $v.longs -eq $longs[$v.N-1] -and
            $v.shorts -eq $counts[$v.N-1]-$longs[$v.N-1]) 'REFERENCE_COUNTS_DRIFTED'
    }
    Confirm-S8 (@($hits | Where-Object row -eq $bars.Count).Count -eq 0) 'UNTRADEABLE_LAST_BAR_SIGNAL'
    $scan.none=$scan.evaluated-$scan.short-$scan.gaps-$counts[0]
    $record=[ordered]@{timeframe=$Window.tf; month=$Window.month; rows=$bars.Count; input_sha256=$Window.sha256; counts=$counts; expected_scan=$scan
        longs=$longs; trigger_rows=@($hits|Where-Object N -eq 1|ForEach-Object row); event_digest=Get-S8EvidenceDigest $hits}
    if ($IncludePrivateDetail) { $record.private_events=$hits.ToArray() }
    return @{public=$record; events=$hits.ToArray(); lookup=$lookup}
}
function Compare-S8Events($Reference,$Observed,$Lookback) {
    $expected=@{}
    foreach ($s in $Reference.events) { if ($s.N -eq $Lookback) { $expected[$s.open]=$s } }
    $seen=@{}
    $differences=[Collections.Generic.List[object]]::new()
    $matched=0
    foreach ($item in $Observed) {
        $key=$item.open
        $reasons=[Collections.Generic.List[string]]::new()
        if ($seen.ContainsKey($key)) { $reasons.Add('DUPLICATE') }
        $seen[$key]=$true
        if (!$expected.ContainsKey($key)) { $reasons.Add('UNEXPECTED') }
        else {
            $ref=$expected[$key]
            foreach ($field in 'trigger','direction','sl','ref') {
                if ($ref[$field] -cne $item[$field]) { $reasons.Add($field.ToUpperInvariant()+'_MISMATCH') }
            }
        }
        if ($item.dropped) { $reasons.Add('DROPPED_BY_MT5') }
        if (!$reasons.Count) { $matched++ }
        else { $differences.Add([ordered]@{row=$Reference.lookup[$key];issues=$reasons.ToArray()}) }
    }
    foreach ($key in ($expected.Keys|Sort-Object)) {
        if (!$seen.ContainsKey($key)) { $differences.Add([ordered]@{row=$Reference.lookup[$key];issues=@('MISSING')}) }
    }
    return [ordered]@{N=[int]$Lookback; expected=$expected.Count; seen=$Observed.Count; matched=$matched
        differences=$differences.ToArray()}
}
try {
    Confirm-S8 ([Environment]::Version.Major -ge 10 -and !('OfflineResearch.S8.S8Hss' -as [type])) 'FRESH_PWSH_DOTNET10_REQUIRED'
    $archive=Join-Path $ArchiveRoot 'recheck'
    if (!$InputDirectory) { $InputDirectory=Join-Path $ArchiveRoot 'inputs' }
    $dll=Join-Path $archive 'bin/Release/net10.0/S8Audit.dll'
    $hash='b418201736b498869eba186abc3d75e4eb37f7863af59e0c647628d44a6b131e'
    Confirm-S8File $dll $hash
    Confirm-S8File "$archive/protocol.json" '6953c9a5314154523f68d4f3f3b0507b9151e2f3038f3d05eb0c6fef047bb0b1'
    Confirm-S8File "$archive/results.json" '8c66932f5ab80578d1753d4742d2e0bac5dc677219c72f983b7b37d29fd7a793'
    Add-Type -LiteralPath $dll
    $source=Get-Content -LiteralPath "$archive/protocol.json" -Raw|ConvertFrom-Json
    $registered=Get-Content -LiteralPath "$archive/results.json" -Raw|ConvertFrom-Json
    if ($ReferenceOnly) {
        $stage='REFERENCE_REPLAY'
        $unique=0; $all=0
        $windows=@(foreach ($i in 0..3) {
            $ref=Get-S8Reference $source.inputs[$i] $registered.output[$i]
            $unique+=$ref.public.counts[0]
            $all+=$ref.events.Count
            $ref.public
        })
        Confirm-S8 ($unique -eq 11 -and $all -eq 24) 'REFERENCE_TOTALS_DRIFTED'
        [ordered]@{status='REFERENCE_ONLY'; dll_sha256=$hash; triggers=$unique; variant_hits=$all; windows=$windows}|ConvertTo-Json -Depth 8
        return
    }
    $stage='NATIVE'
    $json=& (Join-Path $PSHOME pwsh) -NoProfile -NonInteractive -File "$PSScriptRoot/Measure-Eight.ps1" -RunDir $RunDir
    Confirm-S8 ($LASTEXITCODE -eq 0) 'NATIVE_AUDIT_FAILED'
    $a=$json|ConvertFrom-Json -AsHashtable
    Confirm-S8 ($a.quality.verified -and $a.scenario.parameters.InpS8 -ceq 'true') 'NO_VERIFIED_S8_RUN'
    $tf='M'+$a.scenario.parameters.InpS8Minutes
    $n=[int]$a.scenario.parameters.InpS8Lookback
    $month=$a.scenario.parameters.InpS8Month.Replace('.','-').Substring(0,7)
    $monthStart=[datetime]::ParseExact($month+'-01','yyyy-MM-dd',[cultureinfo]::InvariantCulture)
    Confirm-S8 ($a.scenario.to_exclusive -ceq $monthStart.AddMonths(1).ToString('yyyy.MM.dd',[cultureinfo]::InvariantCulture)) 'FULL_DEVELOPMENT_MONTH_REQUIRED'
    $which=@(0..3|Where-Object { $source.inputs[$_].tf -ceq $tf -and $source.inputs[$_].month -ceq $month })
    Confirm-S8 ($which.Count -eq 1) 'UNREGISTERED_WINDOW'
    $stage='REFERENCE_REPLAY'
    $i=$which[0]
    $ref=Get-S8Reference $source.inputs[$i] $registered.output[$i]
    $stage='MATCH'
    Confirm-S8File "$RunDir/native_result.json" $a.evidence.manifest_sha256
    $manifest=Get-Content -LiteralPath "$RunDir/native_result.json" -Raw|ConvertFrom-Json -AsHashtable
    $file="audit/$($manifest.run_id)_hss8.csv"
    $observed=[Collections.Generic.List[object]]::new()
    if ($manifest.evidence_sha256.Contains($file)) {
        Confirm-S8File "$RunDir/$file" $manifest.evidence_sha256[$file]
        foreach ($event in (Import-Csv -LiteralPath "$RunDir/$file" -Encoding utf8)) {
            if ($event.event -cnotin 'HSS_MATCH','HSS_DROP') {continue}
            $v=@{}
            foreach ($pair in $event.detail.Split('|')) {
                $parts=$pair.Split('=',2)
                if ($parts.Count -eq 2) { $v[$parts[0]]=$parts[1] }
            }
            $observed.Add([ordered]@{open=$event.key.Split('|')[-1];trigger=$v.trig;direction=[int]$v.dir;
                sl=Read-S8Number $v.sl;ref=Read-S8Number $v.ref;dropped=$event.event -ceq 'HSS_DROP'})
        }
    }
    $match=Compare-S8Events $ref $observed $n
    $hss=$a.funnel.S8.hss
    $totalsOK=$null -ne $hss.summary -and ($hss.summary.hits -join ',') -ceq ($ref.public.counts -join ',') -and
        ($hss.summary.longs -join ',') -ceq ($ref.public.longs -join ',')
    $scanOK=$null -ne $hss.summary
    foreach ($field in $ref.public.expected_scan.Keys) {
        if ($scanOK -and $hss.summary[$field] -ne $ref.public.expected_scan[$field]) { $scanOK=$false }
    }
    $status=if ($a.status -cnotin 'RECONCILED','NO_TRADES') { 'NATIVE_FUNNEL_UNVERIFIED' }
        elseif (!$totalsOK -or $match.differences.Count) { 'SIGNAL_DIVERGENCE' }
        elseif (!$scanOK) { 'SCAN_COUNTS_DIVERGE' }
        elseif (!$match.expected) { 'NO_SIGNAL_IN_BOTH' }
        else { 'SELECTED_CLOSED_SIGNALS_MATCH' }
    [ordered]@{status=$status; dll_sha256=$hash; native_status=$a.status; native_sha256=$a.evidence.manifest_sha256
        reference=$ref.public; selected=$match; all_N_counts_match=$totalsOK; scan_counts_match=$scanOK; native_hss=$hss
        execution_validated=$false;scope='BAR_OPEN_TRIGGER_DIRECTION_STOP_REFERENCE_PRICE_ONLY'}|ConvertTo-Json -Depth 10
} catch {
    [ordered]@{status='REJECTED';stage=$stage;code=$script:fault;line=$_.InvocationInfo.ScriptLineNumber}|ConvertTo-Json -Compress
    exit 1
}
