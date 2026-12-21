#requires -Version 7.5
# Apply a reviewed Claude Code patch to a verified private I18 copy without
# changing the original, original defaults or original terminal.
param([Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Patch,
      [Parameter(Mandatory)][string]$Output)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$spec=Get-Content $Patch -Raw|ConvertFrom-Json
if($spec.scope -cne 'S7_TESTER_ONLY' -or $spec.base -cne '41f443dd4ee26c495354f3955d7931be92e3b09c1e70458fbbf1a446baef4f2f' -or
    (Get-FileHash $Source).Hash -ine $spec.base -or (Test-Path $Output)){throw 'Source or destination mismatch'}
$src=[IO.File]::ReadAllLines((Resolve-Path $Source).Path)
$lines=[Collections.Generic.List[string]]::new()
$lines.AddRange($src)
$addresses=@{}
foreach($change in ($spec.changes|Sort-Object @{Expression="line";Descending=$true},@{Expression="op";Descending=$false})){
    $index=[int]$change.line
    $addresses.Add("$index-$($change.op)",$true);$addresses[$index]=$true
    if($index -notin 1,2025,2132,3435,3761,4594,4595,4596,4604,4605,6835,9230 -or
       $change.code -match '(?i)OrderSend|OrderDelete|PositionClose|PositionModify|FileOpen|WebRequest|#import|\.Buy\(|\.Sell\(|[\u201c\u201d]'){throw "Unexpected edit at $index"}
    if($change.op -ceq 'before'){$index--}
    elseif($change.op -cne 'after'){throw 'Insertions only'}
    $lines.Insert($index,$change.code)
}
if(!$addresses.ContainsKey([int]3761) -or !$addresses.ContainsKey([int]6835) -or !$addresses.ContainsKey([int]9230)){throw 'Mandatory bindings missing'}
$merged=($lines -join [char]10)+[char]10
if(!$merged.Contains('HistorySelect(') -or !$merged.Contains('R41_FINAL') -or !$merged.Contains('MQL_TESTER')){throw 'Missing module'}
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $Output))
[IO.File]::WriteAllText($Output,$merged,[Text.UTF8Encoding]::new($true))
(Get-FileHash $Output).Hash
