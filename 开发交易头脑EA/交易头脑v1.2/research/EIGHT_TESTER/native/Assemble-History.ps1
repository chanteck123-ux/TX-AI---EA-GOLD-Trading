#requires -Version 7.5
param([Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Patch,
      [Parameter(Mandatory)][string]$Output)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$spec=Get-Content $Patch -Raw|ConvertFrom-Json
if($spec.scope -cne 'S7_TESTER_ONLY' -or $spec.base -cne '7d5ed96172d0d3b41c8acc2beb02961342ab9150261ac6e2c805565c6de54e71' -or
    (Get-FileHash $Source).Hash -ine $spec.base -or (Test-Path $Output) -or
    ($spec.changes.line -join ',') -cne '9,66,69,78,115,124'){throw 'Revision, source or target'}
$lines=[Collections.Generic.List[string]]::new()
$lines.AddRange([IO.File]::ReadAllLines((Resolve-Path $Source).Path))
foreach($c in ($spec.changes|Sort-Object line -Descending)){
    $i=[int]$c.line-1
    if($lines[$i] -cne $c.was -or $c.code -match '(?i)OrderSend|OrderDelete|PositionClose|PositionModify|FileOpen|WebRequest|#import|\.Buy\(|\.Sell\(|[\u201c\u201d]'){throw 'Unexpected change'}
    if($c.op -ceq 'replace'){$lines[$i]=$c.code}
    elseif($c.op -ceq 'after'){$lines.Insert($i+1,$c.code)}
    else{throw 'Operation'}
}
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $Output))
[IO.File]::WriteAllText($Output,($lines -join [char]10)+[char]10,[Text.UTF8Encoding]::new($true))
(Get-FileHash $Output).Hash
