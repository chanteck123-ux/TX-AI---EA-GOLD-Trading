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
    ($spec.changes.line -join ',') -cne '62,258,2736,2737,2738,3047,3094,3106,3332'){throw 'R4 or patch changed'}
$inputLines=[IO.File]::ReadAllLines("$original/$f")
$files=@(Get-ChildItem -LiteralPath $original -File)
if($files.Count -ne 7){throw 'R4 file set'}
foreach($file in $files){
    $hash=(git -C "$Lab/source-history" rev-parse "$($spec.base):R4/$($file.Name)")
    if(!$hash -or $hash -cne (git -C "$Lab/source-history" hash-object --no-filters $file.FullName)){throw 'Unpinned R4 source'}
}
foreach($v in 2,4){
    $rev=if($v -eq 2){'R6'}else{'R7'}
    $out="$Lab/eight/$rev"
    $set="$Lab/eight_inputs/S4_ENTRY_$v.set"
    if((Test-Path $out) -or (Test-Path $set)){throw 'Refuse to overwrite a candidate'}
    $lines=[Collections.Generic.List[string]]::new()
    $lines.AddRange($inputLines)
    foreach($c in ($spec.changes|Sort-Object line -Descending)){
        $text=$c.code.Replace('InpS4EntryReserveTicks=2;', "InpS4EntryReserveTicks=$v;")
        if($c.op -ceq 'after'){$lines.Insert($c.line,$text)}
        elseif($c.op -ceq 'replace'){$lines[$c.line-1]=$text}
        else{throw 'Unsupported edit'}
    }
    if(@($lines|Where-Object {$_ -match 'InitialRisk\(.+true,(s\.)?sid\)'}).Count -ne 3 -or
       @($lines|Where-Object {$_ -match 'InitialRisk\(.+,true\)'}).Count -gt 0){throw 'Stress routing incomplete'}
    [void][IO.Directory]::CreateDirectory($out)
    foreach($file in $files|Where-Object Name -ne $f){Copy-Item -LiteralPath $file.FullName -Destination $out}
    [IO.File]::WriteAllText("$out/$f",($lines -join [char]10)+[char]10,[Text.UTF8Encoding]::new($true))
    $params=@(Get-Content "$Lab/eight_inputs/S4_ON.set")+@("InpS4EntryReserveTicks=$v","InpSlippageReserveTicks=2","InpResetEmergencyLock=false")
    [IO.File]::WriteAllText($set,($params -join [char]10)+[char]10,[Text.UTF8Encoding]::new($false))
    Get-FileHash "$out/$f",$set|ForEach-Object Hash
}
