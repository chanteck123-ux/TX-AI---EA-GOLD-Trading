// 返回值：0 = 本 EA 持有；1 = 非本 EA magic，忽略；2 = 本 EA magic 但账本 sid 缺失或不符，此时不管理、只阻新增
int OwnClass(const int actual,const string stored)
{
if(actual<0) return 1;
return (stored==DoubleToString((double)actual,16) ? 0 : 2); // 按 StatePut 的同一格式逐字比较；不用 StringToInteger，因为空串会得 0，误配 S1
}
// 风险版本 = 0.01 手单位 ×1e11 + 预算×1e6；手数 <900、预算 <1e5 时为精确整数。预算或手数 <=0 时返回 0，表示不校验（与原 initialbudget>0 条件一致）
double RiskSig(const double volume,const double budget)
{
if(!(budget>0.0) || !(volume>0.0)) return 0.0;
return MathRound(volume*100.0)*1.0e11+MathRound(budget*1.0e6);
}
bool NeedVerify(const double stored,const double sig) { return (sig>0.0 && stored!=sig); }
bool OwnRiskSelfTest()
{
string s7=DoubleToString(6.0,16), s8=DoubleToString(7.0,16);
if(OwnClass(7,s8)!=0 || OwnClass(7,s7)!=2 || OwnClass(6,s8)!=2 || OwnClass(7,"")!=2 || OwnClass(0,"")!=2
|| OwnClass(7,"7")!=2 || OwnClass(7,DoubleToString(7.0,15))!=2 || OwnClass(-1,s8)!=1) return false;
double a=RiskSig(0.01,4.98765432), stored=0.0, big=RiskSig(50.0,99999.123456);
int writes=0;
for(int rep=0; rep<3; rep++) // 同一持仓快照重复 3 次，应只写 1 次
if(NeedVerify(stored,a)) { stored=StringToDouble(DoubleToString(a,16)); writes++; }
if(!(a>0.0) || writes!=1 || stored!=a || StringToDouble(DoubleToString(big,16))!=big) return false;
if(RiskSig(0.01,4.987654320000001)!=a || RiskSig(0.01*3,5.0)!=RiskSig(0.03,5.0)) return false; // 浮点噪声不触发重写
if(!NeedVerify(stored,RiskSig(0.02,9.97530864)) || !NeedVerify(stored,RiskSig(0.01,5.1))) return false; // 加量或预算变化必须重验
if(!NeedVerify(1.0,a) || NeedVerify(stored,RiskSig(0.01,0.0))) return false; // 旧标志 1 会重验一次；预算 <=0 不校验
return true;
}
