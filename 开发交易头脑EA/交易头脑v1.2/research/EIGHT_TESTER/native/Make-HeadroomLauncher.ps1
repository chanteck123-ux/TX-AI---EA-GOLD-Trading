#requires -Version 7.5
# Derive an isolated launcher for one pre-registered schedule. Keep the original driver,
# source/preflight/lease checks, prior budgets, all immutable receipts and safety checks.
param([Parameter(Mandatory)][string]$Lab,[Parameter(Mandatory)][ValidateSet('Headroom')][string]$Stage)
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
$Lab=(Resolve-Path $Lab).Path
foreach($f in 'Run-Eight','Invoke-Eight'){
    if(Test-Path "$Lab/$($f.Split('-')[0])-$Stage.ps1"){throw 'Launcher exists'}
}
if((Get-FileHash "$Lab/Invoke-Eight.ps1").Hash -ne 'EC466CCB5F3777EFA881658FA5BE5662AAF5B202D7F5D3FFB2BBD1B9BF86302C' -or
   (Get-FileHash "$Lab/Run-Eight.ps1").Hash -ne 'EB182EEDDD7080AEB709C58C755E2EA1FCE6B3300A55CA02521561DF01908726'){throw 'Origin changed'}
$driver=[IO.File]::ReadAllText("$Lab/Invoke-Eight.ps1")
$run=[IO.File]::ReadAllText("$Lab/Run-Eight.ps1")
$guard=@'
            $newPolicy=Join-Path $PSScriptRoot 'r40/__PLAN__'
            Assert-Digest $newPolicy '__HASH__'
            $schedule=Read-Record $newPolicy
            $cell=$schedule.builds[$BatchId]
            if(!$cell -or $BuildType -cne 'PRODUCTION' -or $SourceCommit -cne $cell.local_source -or
               $Period -cnotin __PERIOD__ -or $RunId -cne "T8_$($BatchId)___ROUTE___$Period" -or
               $BatchId -cnotin __REVS__ -or (Test-Path $registration)){throw 'Unregistered or duplicate cell'}
            Assert-Digest $ParameterFile $cell.set
            $budget=@($requested|Where-Object {$_.BaseName -cmatch '__PATTERN__'})
            if($budget.Count -ge $schedule.budget.scheduled_runs){throw 'Study attempt budget exhausted'}
'@
if($Stage -eq 'Headroom'){
 $guard=$guard.Replace('__PLAN__','headroom-policy.json').Replace('__HASH__','D791E72C6C903F9F45A35004B16EA7AF58FF3BBA1A749EAA733B4E6C82B8D2CF').Replace('__PERIOD__',"'JUNE','AUG'").Replace('__ROUTE__','S4').Replace('__REVS__',"'R9','R10'").Replace('__PATTERN__','^T8_R(9|10)_S4_(JUNE|AUG)$')
}
$anchor='if ($requested.Count -ge 30) {throw ''Native attempt budget exhausted''}'
if(!$driver.Contains($anchor) -or !$run.Contains('Invoke-Eight.ps1')){throw 'Bad integration point'}
$driver=$driver.Replace($anchor,$guard).Replace('policy_sha256=(Get-FileHash "$PSScriptRoot/eight-policy.json").Hash','policy_sha256=(Get-FileHash $newPolicy).Hash')
$run=$run.Replace('Invoke-Eight.ps1',"Invoke-$Stage.ps1")
[IO.File]::WriteAllText("$Lab/Invoke-$Stage.ps1",$driver,[Text.UTF8Encoding]::new($false))
[IO.File]::WriteAllText("$Lab/Run-$Stage.ps1",$run,[Text.UTF8Encoding]::new($false))
