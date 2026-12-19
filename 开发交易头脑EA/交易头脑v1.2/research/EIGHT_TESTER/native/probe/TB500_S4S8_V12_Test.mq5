// Dedicated tester-only injection. Never use for performance measurement.
#define TB8_INJ_USED_PCT 2.0
#define TB8_USED_MONEY (TB8_INJ_USED_PCT/100.0*MathMin(AccountInfoDouble(ACCOUNT_EQUITY),AccountInfoDouble(ACCOUNT_BALANCE)))
#property strict
#property version "1.49"
#property description "TradingBrain eight ID interface research, TESTER ONLY"
#include "TB500_S4S8_V12_Core.mqh"
class Tb8InjTag { public: Tb8InjTag(void) { Print("TB8_INJECTION used_pct=",DoubleToString(TB8_INJ_USED_PCT,2)," run_validity=DIAGNOSTIC_INJECTION_NOT_PERFORMANCE"); } };
Tb8InjTag g_tb8_inj_tag;
