#requires -Version 7.5
[CmdletBinding()]
param([Parameter(Mandatory)][string]$Lab,[Parameter(Mandatory)][string]$Patch)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$Lab=(Resolve-Path -LiteralPath $Lab).Path
$spec=Get-Content $Patch -Raw|ConvertFrom-Json
$original="$Lab/eight/R4"
$f='TB500_S4S8_V12_Core.mqh'
if($spec.scope -cne 'TESTER_ONLY' -or $spec.base_core_sha256 -ine (Get-FileHash "$original/$f").Hash -or
    ($spec.changes.line -join ',') -cne '62,258,3101,3102,3107,3148,3162,3163,3332'){throw 'R4 or patch changed'}
$inputLines=[IO.File]::ReadAllLines("$original/$f")
$files=@(Get-ChildItem -LiteralPath $original -File)
if($files.Count -ne 7){throw 'R4 file set'}
foreach($file in $files){
    $hash=(git -C "$Lab/source-history" rev-parse "$($spec.base):R4/$($file.Name)")
    if(!$hash -or $hash -cne (git -C "$Lab/source-history" hash-object --no-filters $file.FullName)){throw 'Unpinned R4 source'}
}
foreach($v in 0,10){
    $rev=if($v -eq 0){'R9'}else{'R10'}
    $out="$Lab/eight/$rev"
    $set="$Lab/eight_inputs/S4_HEADROOM_$v.set"
    if((Test-Path $out) -or (Test-Path $set)){throw 'Refuse to overwrite a candidate'}
    $lines=[Collections.Generic.List[string]]::new()
    $lines.AddRange($inputLines)
    foreach($c in ($spec.changes|Sort-Object line -Descending)){
        $text=$c.code.Replace('InpS4HeadroomPct=0;', "InpS4HeadroomPct=$v;")
        if($c.op -ceq 'after'){$lines.Insert($c.line,$text)}
        elseif($c.op -ceq 'replace'){$lines[$c.line-1]=$text}
        else{throw 'Unsupported edit'}
    }
    if(@($lines|Where-Object {$_ -cmatch "^input int InpS4HeadroomPct=$v;"}).Count -ne 1 -or
       @($lines|Where-Object {$_ -cmatch '^input ENUM_GSM_LOT_MODE InpLotMode=AUTO_RISK;'}).Count -ne 1 -or
       ($lines -join [char]10) -match '[\u201c\u201d]'){throw 'Unregistered lot mode, quote or default'}
    [void][IO.Directory]::CreateDirectory($out)
    foreach($file in $files|Where-Object Name -ne $f){Copy-Item -LiteralPath $file.FullName -Destination $out}
    [IO.File]::WriteAllText("$out/$f",($lines -join [char]10)+[char]10,[Text.UTF8Encoding]::new($true))
    $params=@(Get-Content "$Lab/eight_inputs/S4_ON.set")+@("InpS4HeadroomPct=$v","InpSlippageReserveTicks=2","InpResetEmergencyLock=false")
    [IO.File]::WriteAllText($set,($params -join [char]10)+[char]10,[Text.UTF8Encoding]::new($false))
    Get-FileHash "$out/$f",$set|ForEach-Object Hash
}
