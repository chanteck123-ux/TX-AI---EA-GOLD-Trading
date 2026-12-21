#requires -Version 7.5
param([Parameter(Mandatory)][string]$Lab,[Parameter(Mandatory)][string]$Patch)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$Lab=(Resolve-Path $Lab).Path
$old="$Lab/eight/R10"
$file='TB500_S4S8_V12_Core.mqh'
$new="$Lab/eight/R11"
$settings="$Lab/eight_inputs/S4_HEADROOM_5.set"
$p=Get-Content $Patch -Raw|ConvertFrom-Json
if($p.base -cne '2f5c147d741f5271df52bfcd76f783fc7c6c708e' -or $p.changes.Count -ne 2 -or $p.scope -cne 'TESTER_ONLY' -or
   (Get-FileHash "$old/$file").Hash -cne 'E8BF7EFAEEE67E04129D80776CBB78150E27270621C703CD81B2F5CE0B9E2607' -or
   (Get-FileHash "$Lab/eight_inputs/S4_HEADROOM_10.set").Hash -cne '59898480D8A4BB7D8136058EAED6D435E45E3401FEA4A856A7D36EB58D045F27' -or
   (Test-Path $new) -or (Test-Path $settings)){throw 'Changed baseline or occupied target'}
$lines=[IO.File]::ReadAllLines("$old/$file")
foreach($c in $p.changes){
   $n=[int]$c.line-1
   if($lines[$n] -cne $c.was -or $c.code -match '[\r\n]'){throw 'Patch address'}
   $lines[$n]=$c.code
}
$files=@(Get-ChildItem $old -File)
if($files.Count -ne 7){throw 'Source set'}
foreach($f in $files){
   if((git -C "$Lab/source-history" rev-parse "$($p.base):R10/$($f.Name)") -cne (git -C "$Lab/source-history" hash-object --no-filters $f.FullName)){throw 'Source drift'}
}
[void][IO.Directory]::CreateDirectory($new)
foreach($f in $files|Where-Object Name -ne $file){Copy-Item -LiteralPath $f.FullName -Destination $new}
[IO.File]::WriteAllText("$new/$file",($lines -join [char]10)+[char]10,[Text.UTF8Encoding]::new($true))
$set=[IO.File]::ReadAllText("$Lab/eight_inputs/S4_HEADROOM_10.set").Replace('InpS4HeadroomPct=10','InpS4HeadroomPct=5')
[IO.File]::WriteAllText($settings,$set,[Text.UTF8Encoding]::new($false))
Get-FileHash "$new/$file",$settings|ForEach-Object Hash
