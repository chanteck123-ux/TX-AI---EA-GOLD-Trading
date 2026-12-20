#requires -Version 7.5
param([Parameter(Mandatory)][string]$Lab,[Parameter(Mandatory)][string]$Patch)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$Lab=(Resolve-Path $Lab).Path
$spec=Get-Content $Patch -Raw|ConvertFrom-Json
$original="$Lab/eight/R4"
$f="TB500_V12_Bridge.mqh"
$dest="$Lab/eight/R8"
if((Test-Path $dest) -or (Get-FileHash "$original/$f").Hash -ine $spec.base_bridge_sha256 -or
    ($spec.changes.line -join ',') -cne '58,66,76,99,136,144,192,195,199'){throw 'R4, R8 or patch mismatch'}
$files=@(Get-ChildItem -LiteralPath $original -File)
if($files.Count -ne 7){throw 'R4 file set'}
foreach($file in $files){
    $hash=(git -C "$Lab/source-history" rev-parse "$($spec.base):R4/$($file.Name)")
    if(!$hash -or $hash -cne (git -C "$Lab/source-history" hash-object --no-filters $file.FullName)){throw 'Unpinned R4 source'}
}
$lines=[Collections.Generic.List[string]]::new()
$lines.AddRange([IO.File]::ReadAllLines("$original/$f"))
foreach($c in ($spec.changes|Sort-Object line -Descending)){
    if($c.op -ceq 'after'){$lines.Insert($c.line,$c.code)}
    elseif($c.op -ceq 'replace'){$lines[$c.line-1]=$c.code}
    else{throw 'Unsupported edit'}
}
$text=($lines -join [char]10)+[char]10
if([regex]::Matches($text,'if\(!Tb8Sweep\(').Count -ne 12 -or $text.Contains('S7_DAY_LOCK') -or
   !$text.Contains('c.enabled[TB8_S7]=false;') -or !$text.Contains('S7_SCOPE_SELFTEST_OK')){throw 'Scope'}
[void][IO.Directory]::CreateDirectory($dest)
foreach($file in $files|Where-Object Name -ne $f){Copy-Item -LiteralPath $file.FullName -Destination $dest}
[IO.File]::WriteAllText("$dest/$f",$text,[Text.UTF8Encoding]::new($true))
(Get-FileHash "$dest/$f").Hash
