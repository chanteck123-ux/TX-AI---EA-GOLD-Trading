#requires -Version 7.5
param([ValidatePattern('^R[0-9]+$')] [string]$Rev='R3')
$ErrorActionPreference='Stop'
Set-StrictMode -Version Latest
Set-Location $PSScriptRoot
$source="$PSScriptRoot/sources/b77686214b2c7f286e9560f65134001710d0474e"
$old=(Get-Content policy.json -Raw|ConvertFrom-Json).frozen_source_files
function Confirm-Source {
 foreach ($f in $old.PSObject.Properties){if((Get-FileHash -LiteralPath "$source/$($f.Name)").Hash -ine $f.Value){throw $f.Name}}
}
Confirm-Source
$target="$PSScriptRoot/eight/$Rev"
if(Test-Path -LiteralPath $target){throw 'Use new revision'}
[void][IO.Directory]::CreateDirectory($target)
function Emit-Text([string]$name,[string]$text) {
 [IO.File]::WriteAllText("$target/$name",($text.Replace([string][char]13,'').TrimEnd()+[char]10),[Text.UTF8Encoding]::new($true))
}
$g=[IO.File]::ReadAllLines("$source/RE28_MagicGuard.mqh")
$u=[IO.File]::ReadAllLines("$source/TB500_S4_RE28_Core.mqh")
$lf=[string][char]10
$g[17]+=$lf+'#define RE28_V12_KEYS 8'+$lf+'#define RE28_V12_MAP_BYTES 84'
$g[18]=$g[18].Replace('RE28_MAGIC_GUARD_V2','RE28_TESTER_TB8')
$g[19]=$g[19].Replace('630b5d999b14650fa0467f00c7b0a1ff9345aae9','ac0ab6dfc609c7eb34fab2aac61691a063e6a62a')
$g[51]=$g[51].Replace('26082152};','26082152,6801};')
$g[26]=$g[26].Replace('26082152}', '26082152,\"S8\":6801}')
$g[424]+=$lf+'   if(name=="S8") return 7;'
$g[699]=$g[699].Replace('k<6','k<RE28_V12_KEYS')
$g[996]=$g[996].Replace('frozen_bytes==76','frozen_bytes==RE28_V12_MAP_BYTES')
$g[1004]=$g[1004].Replace('g_re28_map.hash==InpPolicyMagicMapHash?', 'g_re28_map.hash==InpPolicyMagicMapHash && g_re28_map.hash==RE28_FROZEN_MAP_HASH?')
foreach($idx in 1025,1031){$g[$idx]+=$lf+'      g_magics[6]=26082152; g_magics[7]=6801;'}
$guard=($g -join $lf).Replace('4f399760e585925f19469972e8cd2a27b00515533c718acaff2298f54e08a5ce','e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd').Replace('TB_MAGIC_MAP_V1','TB_MAGIC_MAP_V2').Replace('ids[7]','ids[RE28_V12_KEYS]').Replace('frozen[7]','frozen[RE28_V12_KEYS]').Replace('seen[7]','seen[RE28_V12_KEYS]').Replace('count!=7','count!=RE28_V12_KEYS').Replace('<7;','<RE28_V12_KEYS;').Replace('S1..S7','S1..S8').Replace('S7=<id>','S8=<id>').Replace('re28_trading_magics_s1_s6','re28_trading_magics_s1_s8').Replace('RiskExecution v1.1','RiskExecution v1.2 TESTER')
if (!$guard.Contains('g_re28_map.hash==RE28_FROZEN_MAP_HASH?') -or !$guard.Contains('\"S8\":6801') -or !$guard.Contains('26082152,6801};')){throw 'guard drift'}
Emit-Text 'RE28_MagicGuard_V12.mqh' $guard
Copy-Item -LiteralPath "$source/S4ClosedBar.mqh" -Destination $target
Emit-Text 'HSS8.mqh' ([IO.File]::ReadAllText("$PSScriptRoot/handoff/HSS8.mqh"))
Emit-Text 'TB500_V12_Bridge.mqh' ([IO.File]::ReadAllText("$PSScriptRoot/handoff/Bridge_R3_clean.mqh"))
$u[26]='input group "TB8 research only: GOLD / native tester";'
$u[26]=$u[26].TrimEnd(';')
$u[30]='input bool InpS4=false;'
$u[32]+=$lf+'#define TB_V12_KEYS 8'+$lf+'#define TB8_S4_ON InpS4'+$lf+'#define TB8_S4_RISK_PCT InpRiskS4'+$lf+'#define TB8_EQ_STOP_PCT InpEquityRiskPct'+$lf+'#define TB8_DAY_STOP_PCT InpDayLossPct'+$lf+'#define TB8_OTHERS_ON (InpS1 || InpS2 || InpS3 || InpS5 || InpS6)'
$u[97]=$u[97].Replace('};',',"S7 Scalping reserved","S8 HSS"};')
$u[98]=$u[98].Replace('};',',"GSM_SCALP","TB8_HSS"};')
$u[99]=$u[99].Replace('6601};','6601,26082152,6801};')
$u[100]=$u[100].Replace('};',',1,1};')
foreach($i in 95,98,99,100,101,2660,2663,2667,2668,2669,2670){$u[$i-1]=$u[$i-1].Replace('[6]','[TB_V12_KEYS]')}
$u[116]=$u[116].Replace('case 5:return InpS6;', 'case 5:return InpS6; case 6:return false; case 7:return Tb8Enabled();')
$u[117]=$u[117].Replace('switch(sid)','if(sid>=6)return EightRiskPct(sid);switch(sid)')
$u[244]=' if(!EightScope(g_scope)){g_global_reason="STATE_SCOPE_INVALID";return false;}'
$u[245]=' // A stable length-prefixed scope and unique tester run suffix are independent of the strategy map.'
$u[250]+=$lf+' parameter_dump+="|"+EightConfig();'
$u[251]=' int configBytes=0; if(!RE28Sha256Hex(parameter_dump,g_config,configBytes) || configBytes<=0)return false;'
foreach($i in 301,306){$u[$i-1]=$u[$i-1].Replace('sid>5','sid>=TB_V12_KEYS')}
$u[310]=' if(s.sid<6 && !AutoAllow(s))return;'
$u[311]=' if(s.sid<6 && !C7Allow(s))return;'
foreach($i in 119,2684,2732,2877,3010,3036,3196,3199,3212,3220,3232,3307,3321){$u[$i-1]=$u[$i-1].Replace('<6;','<TB_V12_KEYS;').Replace('sid<6)','sid<TB_V12_KEYS)')}
$u[2674]=[IO.File]::ReadAllText("$PSScriptRoot/handoff/Ownership_R4.mqh")+$lf+$u[2674]
$u[2677]=' return (sid<0||actual==sid) && OwnClass(actual,StateText("book."+Id(pid)+".sid",""))==0;'
$u[3146]='   double vsig=RiskSig(volume,initialbudget);'+$lf+'   if(NeedVerify(StateGet(k+"entry_risk_verified"),vsig) || (vsig>0 && StateText(k+"verified_entry")!=DoubleToString(entry,16))){'
$u[3153]='   }SetText(k+"verified_entry",DoubleToString(entry,16));StatePut(k+"entry_risk_verified",vsig);'
$u[2685]='#include "RE28_MagicGuard_V12.mqh"'+$lf+'#include "HSS8.mqh"'+$lf+'#include "TB500_V12_Bridge.mqh"'+$lf+'bool Tb8Enabled(){return InpS8;}'
$u[2685]+=$lf+'#include "MapFixtures.mqh"'
Emit-Text 'MapFixtures.mqh' ([IO.File]::ReadAllText("$PSScriptRoot/handoff/MapFixtures.mqh"))
$u[2686]=$u[2687]=$u[2688]=''
$u[3030]=' if(Tb8IsS8(s.sid)){if(!EightFresh(s,why)||!EightTp(s,why))return false;}else '+$u[3030]
$u[3042]=$u[3042].Replace('if(s.atr','if(!Tb8IsS8(s.sid) && (s.atr').Replace('s.atr){','s.atr)){')
$u[3048]=' double rr=Tb8IsS8(s.sid)?1.0:(s.sid==3?1.5:2.0);'
$u[3049]=$u[3049].Replace('double tp=','double tp=Tb8IsS8(s.sid)?s.tp:')
$u[3069]+=$lf+' if(!EightAdmit(s.sid,(long)req.magic,risk,why))return false;'
$u[3079]=$u[3079].Replace('rotation+6)%6','rotation+TB_V12_KEYS)%TB_V12_KEYS')
$u[3097]=$u[3097].Replace('%6','%TB_V12_KEYS')
$u[3099]=$u[3099].Replace('if(Now()<queue[i].expires','if(!Tb8IsS8(queue[i].sid) && Now()<queue[i].expires')
$u[3148]=$u[3148].Replace('actual>initialbudget+1e-8','actual>initialbudget+(Tb8IsS8(sid)?0.0:1e-8)')
$u[3155]=$u[3155].Replace('sid==4','sid>=6 || sid==4')
$u[3272]=' // Research isolation: tester only, no release identity or production migration.'
$u[3273]=' if(!IsTester() || InpAllowRealTrading || InpPortfolioRiskPct>2 || InpManagedEngine!=4 || InpLotMode!=AUTO_RISK || InpEmergencyDDPct>10)return INIT_PARAMETERS_INCORRECT;'
$u[3274]=$u[3275]=''
$u[3281]+=$lf+' if(!T8CheckMap() || !EightInitValid() || !OwnRiskSelfTest())return INIT_FAILED; Print("E8_OWN_RISK_OK");'
$u[3293]=$u[3293].Replace('S4 C7T1','TB8 RESEARCH')
$u[3307]=' if(InpS4){Scan15();Scan6();C7ScanState();} Scan8();ExecuteQueue();'
$u[3318]=' C7Final();Print(EightSummary());Audit("hss8",7,"HSS_SUMMARY","SUMMARY",EightSummary());'
$core=($u -join $lf).Replace('1.46-RE28V2','1.48-TB8-R3').Replace('GSM6_I5_S4_BE125','TB8_HSS_V12').Replace('TB500_S4_RE28_CORE_MQH','TB500_S4S8_V12_CORE_MQH')
if(!$core.Contains('g_slots[TB_V12_KEYS]={1,1,1,2,1,1,1,1}') -or !$core.Contains('bool InpS4=false;') -or !$core.Contains('case 7:return Tb8Enabled()')){throw 'core drift'}
Emit-Text 'TB500_S4S8_V12_Core.mqh' $core
Emit-Text 'TB500_S4S8_V12.mq5' ('#property strict'+$lf+'#property version "1.48"'+$lf+'#property description "TradingBrain eight ID interface research, TESTER ONLY"'+$lf+'#include "TB500_S4S8_V12_Core.mqh"')
Confirm-Source
