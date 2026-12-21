#requires -Version 7.5
# Build a separate diagnostic artifact. Never replace or edit the normal research EA.
param([Parameter(Mandatory)][string]$Source,[Parameter(Mandatory)][string]$Patch,
      [Parameter(Mandatory)][string]$Output)
Set-StrictMode -Version Latest
$ErrorActionPreference='Stop'
$p=Get-Content $Patch -Raw|ConvertFrom-Json
if($p.scope -cne 'TESTER_ONLY_FAULT_INJECTION' -or $p.base -cne '3cb83c1c213d49ce1a3b4663f3207545dd6a8f690b00ec422211628bc2bac28d' -or
   (Get-FileHash $Source).Hash -ine $p.base -or (Test-Path $Output) -or
   [IO.Path]::GetFileName($Output) -cne 'TB_S7_R41_FAULT.mq5'){throw 'Wrong source or output'}
$lines=[Collections.Generic.List[string]]::new()
$lines.AddRange([IO.File]::ReadAllLines((Resolve-Path $Source).Path))
$index=$lines.FindIndex([Predicate[string]]{param($s) $s.Trim() -ceq 'R41Maintain();'})
if($index -lt 1 -or !$p.code.Contains('R44_INJECTION') -or $p.code -match '(?i)OrderSend|OrderDelete|PositionClose|PositionModify|FileOpen|WebRequest|#import|\.Buy\(|\.Sell\(|ExpertRemove|[\u201c\u201d]'){throw 'Bad injection'}
$lines.Insert($index+1,$p.code)
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $Output))
[IO.File]::WriteAllText($Output,($lines -join [char]10)+[char]10,[Text.UTF8Encoding]::new($true))
(Get-FileHash $Output).Hash
