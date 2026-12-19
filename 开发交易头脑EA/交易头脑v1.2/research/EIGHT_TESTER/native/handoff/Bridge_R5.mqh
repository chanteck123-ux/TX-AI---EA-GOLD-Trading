//BRIDGE_BEGIN
// TB500 研究版 v1.2 接口增量（S4/S8，TESTER ONLY，8 键路由）。只在复制件 EA 中 #include；v1.1 原文件不动。
// include 顺序：RE28_MagicGuard_V12 → TB500_S4S8_V12_Core → HSS8 → 本文件。本文件只引用在它之前已声明的：
//   struct Signal、Emit(Signal&)、Audit(string,int,string,string,string)、MqlTick quote、datetime Now()、
//   g_magics[8]、g_slots[8]、int Sid(magic)、RE28Sha256Hex(string,string&,int&)、Hss8()/Hss8Up()/Hss8Down()。
// include 本文件之前须定义下列适配宏，只指向 Core 现有标识，不新增可调输入：
//   TB8_S4_ON、TB8_S4_RISK_PCT、TB8_EQ_STOP_PCT、TB8_DAY_STOP_PCT、TB8_OTHERS_ON（S1/S2/S3/S5/S6 任一启用）。
// 字符串字面量全为 ASCII；中文注释可整体删除，不影响行为。
input bool     InpS7=false;
input bool     InpS8=true;
input int      InpS8Minutes=5;
input int      InpS8Lookback=1;
input datetime InpS8Month=D'2026.06.01';
input double   InpRiskS7=1.0;
input double   InpRiskS8=1.0;

#define TB8_IFACE      "RE_V1.2_TESTER_ONLY_S8"
#define TB8_BRIDGE     "BRIDGE_R5"
#define TB8_BASE       "b7768621"
#define TB8_KEYS       8
#define TB8_SID        7                      // S8 的零基序号
#define TB8_TICK       0.01
#define TB8_MAP_BYTES  84
#define TB8_MAP_SHA256 "e09d68cc5115f0d33cd9db85c0de95060eda7e69338eec9d0442af394b0755bd"

bool     g8_ok=false, g8_tokUsed=true;
string   g8_why="", g8_scope="", g8_cfgSha="";
datetime g8_lastBar=0, g8_lastEval=0, g8_lastEmit=0, g8_tokTrig=0;
long     g8_tokMsc=0;
int      g8_eval=0, g8_short=0, g8_gap=0, g8_rej=0, g8_none=0, g8_emit=0;
int      g8_stale=0, g8_dup=0, g8_late=0, g8_copyFail=0, g8_out=0;
int      g8_first=0, g8_catch=0, g8_errCode=0;
datetime g8_doneTrig=0;
int      g8_hit[3]={0,0,0};
int      g8_long[3]={0,0,0};

#define TB8_S7 6
#ifndef TB8_CAPITAL
#define TB8_CAPITAL    MathMin(AccountInfoDouble(ACCOUNT_EQUITY),AccountInfoDouble(ACCOUNT_BALANCE))
#endif
#ifndef TB8_USED_MONEY
#define TB8_USED_MONEY g_initial_risk     // 共享快照按当前保护价计算的开仓侧风险金额，含挂单及在途余量

#endif
struct Tb8Cfg
{
long magic[TB8_KEYS];
int slots[TB8_KEYS];
bool enabled[TB8_KEYS];
double total;
};
struct Tb8Book
{
int act[TB8_KEYS];
bool frozen[TB8_KEYS];
double used;
int s7Win, s7Loss;
bool anomaly;
};
Tb8Cfg g8_cfg;

// 纯函数，只判断能否新增风险；保护、退出、对账不经过这里。风险只比较一次：合计占用% + 本单% <= total

bool Tb8Admit(const Tb8Cfg &c,const Tb8Book &b,const int sid,const long magic,const double addPct,string &why)
  {
   int bad=(!MathIsValidNumber(b.used) || b.used<0.0 || b.s7Win<0 || b.s7Loss<0) ? 1 : 0;
   for(int i=0; i<TB8_KEYS; i++) if(b.act[i]<0) bad++;
   why="";
if(sid<0 || sid>=TB8_KEYS) why="ROUTE_SID";
else if(magic<=0 || c.magic[sid]!=magic) why="ROUTE_MAGIC";
else if(!c.enabled[sid]) why="ROUTE_CLOSED";
else if(b.anomaly) why="ANOMALY_NEW_BLOCKED";
else if(b.frozen[sid]) why="FROZEN";
else if(bad>0) why="BOOK_INVALID";
else if(b.act[sid]+1>c.slots[sid]) why="SLOT_FULL";
else if(sid==TB8_S7 && (b.s7Win>=6 || b.s7Loss>=6)) why="S7_DAY_LOCK";
else if(!MathIsValidNumber(addPct) || !(addPct>0.0)) why="ADD_INVALID";
else if(b.used+addPct>c.total+1.0e-6) why="TOTAL_RISK";
return (why=="");
}
// 适配：只读 PortfolioSnapshot、g_risk_reason、g_cooldown。不遍历持仓和挂单，不另加在途，不重算单笔风险

void Tb8BookBuild(Tb8Book &b,double &cap)
{
ZeroMemory(b);
cap=(double)(TB8_CAPITAL);
for(int k=0; k<TB8_KEYS; k++)
{
b.act[k]=(int)g_active[k];
b.frozen[k]=(Now()<g_cooldown[k]);
}
b.used=(cap>0.0 ? (double)(TB8_USED_MONEY)/cap*100.0 : -1.0);
// 分母不可用时得到 -1，判为 BOOK_INVALID

b.anomaly=(g_risk_reason!="");
// 组合级异常：只拦新增

}
// s7Win/s7Loss 恒为 0：本 EA 不产生 S7 意图

bool EightAdmit(const int sid,const long magic,const double addMoney,string &why)
{
Tb8Book b;
double cap=0.0;
Tb8BookBuild(b,cap);
double add=(cap>0.0 ? addMoney/cap*100.0 : -1.0);
bool ok=Tb8Admit(g8_cfg,b,sid,magic,add,why);
if(!ok) why+=StringFormat("|act=%d|used=%.4f|add=%.4f",(sid>=0 && sid<TB8_KEYS ? b.act[sid] : -1),b.used,add);
return ok;
}
void Tb8CfgReal(Tb8Cfg &c)
{
ZeroMemory(c);
for(int i=0; i<TB8_KEYS; i++)
{
c.magic[i]=(long)g_magics[i];
c.slots[i]=g_slots[i];
}
c.enabled[3]=(bool)(TB8_S4_ON);
c.enabled[TB8_SID]=InpS8;
c.enabled[TB8_S7]=false;
// S7 在独立 EA 中运行

c.total=2.0;
}
bool Tb8Exp(const Tb8Cfg &c,const Tb8Book &b,const int sid,const long magic,const double add,const string want,const string tag)
{
string w="";
bool ok=Tb8Admit(c,b,sid,magic,add,w);
if(ok!=(want=="") || w!=want)
{
g8_why="ADMIT_TEST_"+tag+"="+w;
return false;
}
return true;
}
// 全八路准入自测：真实配置逐路检查开/关；仅在测试副本打开八路，覆盖全部分支。只测准入逻辑，不表示八个策略并行

bool EightAdmitTest()
{
Tb8CfgReal(g8_cfg);
Tb8Cfg t=g8_cfg;
Tb8Book e, b;
ZeroMemory(e);
for(int route=0; route<TB8_KEYS; route++) t.enabled[route]=true; // synthetic only
long m4=t.magic[3], m7=t.magic[TB8_S7], m8=t.magic[TB8_SID];
for(int i=0; i<TB8_KEYS; i++)
{
bool on=(i==3 ? (bool)(TB8_S4_ON) : (i==TB8_SID ? InpS8 : false));
if(g8_cfg.enabled[i]!=on || g8_cfg.magic[i]!=(long)g_magics[i] || g8_cfg.slots[i]!=g_slots[i])
{
g8_why="ADMIT_CFG_S"+IntegerToString(i+1);
return false;
}
if(!Tb8Exp(g8_cfg,e,i,g8_cfg.magic[i],1.0,(on ? "" : "ROUTE_CLOSED"),"REAL_S"+IntegerToString(i+1)) || !Tb8Exp(t,e,i,t.magic[i],1.0,(t.enabled[i] ? "" : "ROUTE_CLOSED"),"T_S"+IntegerToString(i+1))) return false;
}
if(!Tb8Exp(t,e,-1,m8,1.0,"ROUTE_SID","SID_LO") || !Tb8Exp(t,e,TB8_KEYS,m8,1.0,"ROUTE_SID","SID_HI") || !Tb8Exp(t,e,TB8_SID,6802,1.0,"ROUTE_MAGIC","MAGIC") || !Tb8Exp(t,e,TB8_SID,m4,1.0,"ROUTE_MAGIC","CROSS") || !Tb8Exp(t,e,TB8_SID,m8,0.0,"ADD_INVALID","ZERO")) return false;
b=e;
b.act[3]=1;
b.used=1.0;
if(!Tb8Exp(t,b,3,m4,1.0,"","S4_SLOT2") || !Tb8Exp(t,b,TB8_SID,m8,1.0,"","S4_S8_2PCT")) return false;
b=e;
b.act[3]=2;
b.used=2.0;
if(!Tb8Exp(t,b,3,m4,1.0,"SLOT_FULL","S4_FULL") || !Tb8Exp(t,b,TB8_SID,m8,1.0,"TOTAL_RISK","S4X2_S8")) return false;
b=e;
b.act[3]=1;
b.act[TB8_SID]=1;
b.used=2.0;
if(!Tb8Exp(t,b,3,m4,1.0,"TOTAL_RISK","S4S8_S4")) return false;
b=e;
b.act[TB8_SID]=1;
b.used=1.0;
if(!Tb8Exp(t,b,TB8_SID,m8,1.0,"SLOT_FULL","S8_FULL")) return false;
b=e;
b.used=1.5;
if(!Tb8Exp(t,b,TB8_SID,m8,1.0,"TOTAL_RISK","PARTIAL_15")) return false;
b=e;
b.used=-1.0;
if(!Tb8Exp(t,b,3,m4,1.0,"BOOK_INVALID","CAP_BAD")) return false;
b=e;
b.act[0]=-1;
if(!Tb8Exp(t,b,3,m4,1.0,"BOOK_INVALID","NEG")) return false;
b=e;
b.frozen[TB8_SID]=true;
if(!Tb8Exp(t,b,TB8_SID,m8,1.0,"FROZEN","FRZ_S8") || !Tb8Exp(t,b,3,m4,1.0,"","FRZ_S4_FREE")) return false;
b=e;
b.anomaly=true;
if(!Tb8Exp(t,b,3,m4,1.0,"ANOMALY_NEW_BLOCKED","ANOM")) return false;
b=e;
b.s7Win=6;
if(!Tb8Exp(t,b,TB8_S7,m7,1.0,"S7_DAY_LOCK","S7_W6") || !Tb8Exp(t,b,TB8_SID,m8,1.0,"","S7_W6_S8_FREE")) return false;
b=e;
b.s7Loss=6;
if(!Tb8Exp(t,b,TB8_S7,m7,1.0,"S7_DAY_LOCK","S7_L6")) return false;
b=e;
b.s7Win=5;
b.s7Loss=5;
if(!Tb8Exp(t,b,TB8_S7,m7,1.0,"","S7_W5L5")) return false;
return true;
}

bool            Tb8IsS8(const int sid) { return (sid==TB8_SID); }
ENUM_TIMEFRAMES Tb8Tf()                { return (InpS8Minutes==15 ? PERIOD_M15 : PERIOD_M5); }

datetime Tb8NextMonth(const datetime m)
  {
   MqlDateTime d;
   TimeToStruct(m,d);
   d.mon++;
   if(d.mon>12) { d.mon=1; d.year++; }
   d.day=1; d.hour=0; d.min=0; d.sec=0;
   return StructToTime(d);
  }

string Tb8Stamp(const datetime t)
  {
   MqlDateTime d;
   TimeToStruct(t,d);
   return StringFormat("%04d%02d%02dT%02d%02d%02d",d.year,d.mon,d.day,d.hour,d.min,d.sec);
  }

// 84 字节映射文本只由编译进 EX5 的 g_magics 生成，期望哈希是编译常量；改输入无法同时替换映射与哈希
string Tb8MapText()
  {
   string s="TB_MAGIC_MAP_V2\n";
   for(int i=0; i<TB8_KEYS; i++)
      s+="S"+IntegerToString(i+1)+"="+IntegerToString((long)g_magics[i])+"\n";
   return s;
  }

bool Tb8MapOk(string &hex)
  {
   string m=Tb8MapText();
   int bytes=0;
   hex="";
   RE28Sha256Hex(m,hex,bytes);
   StringToLower(hex);
   return (bytes==TB8_MAP_BYTES && hex==TB8_MAP_SHA256);
  }

// 只有 sid 6 和 7 经过本文件。S7 在独立 EA 中运行，恒返回 -1；返回值 <=0 时执行器必须拒绝，不得按最小手数上调
double EightRiskPct(const int sid)
  {
   if(sid==TB8_SID && InpS8 && g8_ok) return InpRiskS8;
   return -1.0;
  }

bool EightRouteTest()
  {
   int want[8]={1,1,1,2,1,1,1,1};
   string h="";
   if(ArraySize(g_magics)!=TB8_KEYS || ArraySize(g_slots)!=TB8_KEYS) { g8_why="ROUTE_SIZE"; return false; }
   for(int i=0; i<TB8_KEYS; i++)
     {
      if(g_magics[i]==0 || Sid(g_magics[i])!=i || g_slots[i]!=want[i]) { g8_why="ROUTE_S"+IntegerToString(i+1); return false; }
      for(int j=i+1; j<TB8_KEYS; j++)
         if(g_magics[i]==g_magics[j]) { g8_why="ROUTE_COLLISION"; return false; }
     }
   if(g_magics[6]!=26082152 || g_magics[7]!=6801) { g8_why="ROUTE_S7_S8_MAGIC"; return false; }
   int u=Sid(6802);
   if(u>=0 && u<TB8_KEYS) { g8_why="ROUTE_UNKNOWN_MAPPED"; return false; }
   if(EightRiskPct(6)>0.0 || EightRiskPct(TB8_SID)!=(InpS8 ? InpRiskS8 : -1.0)) { g8_why="ROUTE_RISK"; return false; }
   if(!Tb8MapOk(h)) { g8_why="ROUTE_MAP_HASH"; return false; }
   return true;
  }

// 每行写成：ASCII 字段名 + ":" + 值的 UTF-8 字节数 + ":" + 值 + LF；不加 BOM，不带末尾 NUL
bool Tb8ScopeLine(uchar &buf[],const string name,const string value)
{
uchar v[], l[];
int nv=StringToCharArray(value,v,0,WHOLE_ARRAY,CP_UTF8); // 返回的字节数含末尾 0
if(nv<1 || v[nv-1]!=0) return false;
string len=IntegerToString(nv-1);
string line=name+":"+len+":"+value+"\n";
int nl=StringToCharArray(line,l,0,WHOLE_ARRAY,CP_UTF8);
if(nl<1 || l[nl-1]!=0 || nl-1!=StringLen(name)+StringLen(len)+3+(nv-1)) return false;
int old=ArraySize(buf);
if(ArrayResize(buf,old+nl-1)!=old+nl-1) return false;
ArrayCopy(buf,l,old,0,nl-1);
return true;
}
bool EightScope(string &out)
{
uchar buf[], key[], h[];
long login=AccountInfoInteger(ACCOUNT_LOGIN);
out="";
if(login<0) return false; // 要求无符号十进制；负值视为数据损坏
if(!Tb8ScopeLine(buf,"project","TradingBrainV1.2")
|| !Tb8ScopeLine(buf,"server",AccountInfoString(ACCOUNT_SERVER))
|| !Tb8ScopeLine(buf,"login",IntegerToString(login))
|| !Tb8ScopeLine(buf,"symbol",_Symbol)) return false;
if(CryptEncode(CRYPT_HASH_SHA256,buf,key,h)!=32) return false;
for(int i=0; i<32; i++) out+=StringFormat("%02x",h[i]);
return true; // 只输出小写哈希；明文含账户信息，不写日志或审计
}

string EightConfig()
  {
   string mh="";
   Tb8MapOk(mh);
   return "TB8_CONFIG\niface="+TB8_IFACE+"\nbridge="+TB8_BRIDGE+"\nbase="+TB8_BASE+"\nmap_sha256="+mh
          +"\nsymbol="+_Symbol+"\ntick="+DoubleToString(TB8_TICK,2)
          +"\ns4="+((TB8_S4_ON) ? "1" : "0")+"\ns7="+(InpS7 ? "1" : "0")+"\ns8="+(InpS8 ? "1" : "0")
          +"\ns8_tf=M"+IntegerToString(InpS8Minutes)+"\ns8_n="+IntegerToString(InpS8Lookback)
          +"\ns8_month="+TimeToString(InpS8Month,TIME_DATE)
          +"\nrisk_s4="+DoubleToString((double)(TB8_S4_RISK_PCT),4)+"\nrisk_s7="+DoubleToString(InpRiskS7,4)
          +"\nrisk_s8="+DoubleToString(InpRiskS8,4)+"\neq_stop="+DoubleToString((double)(TB8_EQ_STOP_PCT),4)
          +"\nday_stop="+DoubleToString((double)(TB8_DAY_STOP_PCT),4)
          +"\nhss8=EMA"+IntegerToString(HSS8_EMA)+"_SW"+IntegerToString(HSS8_SW)+"_PB"+IntegerToString(HSS8_PB)
          +"_DOJI"+DoubleToString(HSS8_DOJI,2)+"_EPS"+DoubleToString(HSS8_EPS,8)
          +"\ntp=1R_SEND_QUOTE\nfresh=FIRST_TICK_SAME_MSC_ONE_SHOT\nscan=CLOSED_COUNT_TIME_RANGE_CATCHUP_AUDIT_ONLY"
          +"\nadmit=SNAPSHOT_SLOTS_11121111_TOTAL_2PCT_CURRENT_SL_MINEQBAL_S7DAY_6W6L_NEW_ONLY\nscope=V1.1_SEC7\n";
  }

bool EightInitValid()
  {
   double ts=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   double s4=((TB8_S4_ON) ? (double)(TB8_S4_RISK_PCT) : 0.0), s8=(InpS8 ? InpRiskS8 : 0.0);
   double eq=(double)(TB8_EQ_STOP_PCT), dy=(double)(TB8_DAY_STOP_PCT);
   g8_ok=false; g8_why="";
   if(MQLInfoInteger(MQL_TESTER)==0)                                   g8_why="NOT_TESTER";
   else if(MQLInfoInteger(MQL_OPTIMIZATION)!=0)                        g8_why="OPTIMIZATION_NOT_REGISTERED";
   else if(_Symbol!="GOLD" || MathAbs(ts-TB8_TICK)>1.0e-12 || SymbolInfoInteger(_Symbol,SYMBOL_DIGITS)!=2) g8_why="SYMBOL_TICK";
   else if(InpS7 || (TB8_OTHERS_ON))                                   g8_why="ONLY_S4_S8";
   else if(!(TB8_S4_ON) && !InpS8)                                     g8_why="NONE_ENABLED";
   else if(InpS8Minutes!=5 && InpS8Minutes!=15)                        g8_why="S8_TF";
   else if(InpS8Lookback<1 || InpS8Lookback>3)                         g8_why="S8_N";
   else if(InpS8Month!=D'2026.06.01' && InpS8Month!=D'2026.08.01')     g8_why="S8_MONTH_NOT_DEV";
   else if(HSS8_EMA!=100 || HSS8_SW!=2 || HSS8_PB!=2 || MathAbs(HSS8_DOJI-0.10)>1.0e-12 || MathAbs(HSS8_EPS-1.0e-6)>1.0e-15) g8_why="HSS8_CONST";
   else if(!(InpRiskS8>0.0) || InpRiskS8>1.0 || !(InpRiskS7>0.0) || InpRiskS7>1.0) g8_why="RISK_S7_S8";
   else if((TB8_S4_ON) && !(s4>0.0))                                   g8_why="RISK_S4";
   else if(s4+s8>2.0+1.0e-9) g8_why="RISK_COMBINED"; // 静态条件：S4、S8 各一单可以共存；S4 第二槽由 Tb8Admit 动态限制合计≤2%
   else if(!(eq>0.0) || eq>3.0+1.0e-9 || !(dy>0.0) || dy>3.0+1.0e-9)   g8_why="EQ_DAY_STOP";
   if(g8_why=="")
     {
      g8_ok=true;                                                     // 路由自检中的风险查表需要 g8_ok
      if(!EightRouteTest()) g8_ok=false;
      else if(!EightAdmitTest()) g8_ok=false; // 建立 g8_cfg，并自测全部八路准入
      else if(!EightScope(g8_scope)) { g8_ok=false; g8_why="STATE_SCOPE"; }
      else
        {
         string c=EightConfig();
         int b=0;
         RE28Sha256Hex(c,g8_cfgSha,b);
         StringToLower(g8_cfgSha);
         if(StringLen(g8_cfgSha)!=64 || b<=0) { g8_ok=false; g8_why="CONFIG_SHA"; }
        }
     }
   if(!g8_ok) { Print("TB8_INIT_FAIL ",g8_why); return false; }
   g8_lastBar=0; g8_lastEmit=0; g8_doneTrig=0; g8_tokUsed=true;
   Print("TB8_INIT_OK ",TB8_IFACE," map=",TB8_MAP_SHA256," cfg=",g8_cfgSha," scope=",g8_scope);
   return true;
  }

// 执行器对 sid 7 用本函数替代 C7（ATR 偏离）与 Auto。令牌一次性：同一意图第二次调用、回放或换 Tick 都会被拒
bool EightFresh(Signal &s,string &why)
  {
   why="";
   if(s.sid!=TB8_SID) { why="S8_SID"; return false; }
   bool first=!g8_tokUsed;
   g8_tokUsed=true;
   if(!g8_ok || !InpS8)                                       why="S8_OFF";
   else if(!first)                                            why="S8_TOKEN_USED";
   else if(s.tf!=Tb8Tf())                                     why="S8_TF";
   else if(s.trigger!=g8_tokTrig || s.trigger!=g8_lastEmit)   why="S8_TRIGGER";
   else if(quote.time_msc!=g8_tokMsc)                         why="S8_QUOTE_MSC";
   else if(Now()>=s.expires) why="S8_EXPIRED"; // 与执行器的 now>=expires 同一边界
   else if((s.dir!=1 && s.dir!=-1) || !(s.sl>0.0))            why="S8_SHAPE";
   return (why=="");
  }

// 在 EightFresh 通过之后、定手数与 RiskGate 之前调用。按同一 quote 计算 1R；SL 和 TP 都须在止损位距离之外
bool EightTp(Signal &s,string &why)
  {
   double bid=quote.bid, ask=quote.ask, eps=TB8_TICK*HSS8_EPS;
   double stops=(double)SymbolInfoInteger(_Symbol,SYMBOL_TRADE_STOPS_LEVEL)*SymbolInfoDouble(_Symbol,SYMBOL_POINT);
   why="";
   if(s.sid!=TB8_SID || s.tp!=0.0 || !(bid>0.0) || ask<bid) { why="S8_TP_INPUT"; return false; }
   double risk=(s.dir>0 ? ask-s.sl : s.sl-bid);
   double tp=(s.dir>0 ? Hss8Up(ask+risk,TB8_TICK) : Hss8Down(bid-risk,TB8_TICK));
   bool ok=(risk>eps && tp>0.0) && (s.dir>0 ? (bid-s.sl>stops+eps && tp-bid>=stops-eps)
                                            : (s.sl-ask>stops+eps && ask-tp>=stops-eps));
   if(!ok) { why="S8_STOP_SIDE"; return false; }
   s.tp=NormalizeDouble(tp,2);
   return true;
  }

// 执行器取到 quote、完成旧仓保护、对账和退出之后才调用。每个新 K 只用首个可用 Tick
void Tb8Err(const datetime cur,const string stage)
  {
   g8_copyFail++;
   g8_errCode=GetLastError();
   Audit("hss8",TB8_SID,"HSS_DROP","S8|M"+IntegerToString(InpS8Minutes)+"|N"+IntegerToString(InpS8Lookback)+"|"+Tb8Stamp(cur),
         "drop=FETCH_ERROR|stage="+stage+"|err="+IntegerToString(g8_errCode)+"|next=CATCHUP_AUDIT_ONLY");
  }

// 评估闭柱 r[t]，输入为 r[0..t]。live=false 时只计数和审计，不发单
void Tb8Eval(const MqlRates &r[],const int t,const int tfSec,const datetime cur,const datetime now,const bool live)
  {
   g8_eval++; g8_lastEval=r[t].time;
   if(!live) g8_catch++;
   double sl1=0.0, sl2=0.0, sl3=0.0;
   string w1="", w2="", w3="";
   int d1=Hss8(r,t+1,tfSec,1,TB8_TICK,sl1,w1), d2=0, d3=0;
   if(d1==0)
     {
      if(StringFind(w1,"REJECT_INPUT:BARS")==0) g8_short++;   // 本月闭柱不足 100 根，属正常情况
      else if(w1=="GAP_LAST4") g8_gap++;
      else if(StringFind(w1,"REJECT")==0) g8_rej++;
      else g8_none++;
      return;
     }
   d2=Hss8(r,t+1,tfSec,2,TB8_TICK,sl2,w2);
   d3=Hss8(r,t+1,tfSec,3,TB8_TICK,sl3,w3);
   g8_hit[0]++; if(d1>0) g8_long[0]++;
   if(d2!=0) { g8_hit[1]++; if(d2>0) g8_long[1]++; }
   if(d3!=0) { g8_hit[2]++; if(d3>0) g8_long[2]++; }
   int    dir=(InpS8Lookback==1 ? d1  : (InpS8Lookback==2 ? d2  : d3));
   double sl =(InpS8Lookback==1 ? sl1 : (InpS8Lookback==2 ? sl2 : sl3));
   string why=(InpS8Lookback==1 ? w1  : (InpS8Lookback==2 ? w2  : w3));
   if(dir==0) return;
   datetime trig=r[t].time+tfSec;
   StringReplace(why,";","+");
   string key="S8|M"+IntegerToString(InpS8Minutes)+"|N"+IntegerToString(InpS8Lookback)+"|"+Tb8Stamp(r[t].time);
   string det="dir="+IntegerToString(dir)+"|sl="+DoubleToString(sl,2)+"|ref="+DoubleToString(r[t].close,2)
              +"|trig="+Tb8Stamp(trig)+"|why="+why;
   string drop=(!live ? "CATCHUP_NO_EMIT" : (trig!=cur ? "STALE_AFTER_GAP" : (trig<=g8_lastEmit ? "DUPLICATE" : "")));
   if(drop!="")
     {
      if(drop=="STALE_AFTER_GAP") g8_stale++;
      if(drop=="DUPLICATE") g8_dup++;
      Audit("hss8",TB8_SID,"HSS_DROP",key,det+"|drop="+drop);
      return;
     }
   long lag=quote.time_msc-(long)trig*1000;
   bool late=(lag>=1000);
   if(late) g8_late++;
   Signal s;
   ZeroMemory(s);
   s.sid=TB8_SID; s.dir=dir; s.trigger=trig; s.expires=now+1; s.tf=Tb8Tf();
   s.ref=r[t].close; s.sl=sl; s.tp=0.0; s.atr=0.0;
   s.structure="HSS8|"+key; s.family="HSS|"+key;
   s.path="S8/M"+IntegerToString(InpS8Minutes)+"/N"+IntegerToString(InpS8Lookback);
   s.detail=det+"|lag_ms="+IntegerToString(lag)+(late ? "|exp=NOW+1" : "|exp=TRIG+1");
   g8_lastEmit=trig; g8_tokTrig=trig; g8_tokMsc=quote.time_msc; g8_tokUsed=false; g8_emit++;
   Audit("hss8",TB8_SID,"HSS_MATCH",key,s.detail);
   Emit(s);
  }

// 每根 K 只在首个可用 Tick 处理一次：成功、月首根、出错都算处理过本 K。月首根不取数；出错后由下一根 K 补扫
void Scan8()
  {
   if(!g8_ok || !InpS8) return;
   if(!(quote.bid>0.0) || quote.ask<quote.bid || quote.time<=0) return;   // 不可用的 Tick 不算首 Tick
   int tfSec=InpS8Minutes*60;
   datetime now=Now(), cur=(datetime)((long)now-(long)now%tfSec);
   if(cur<=g8_lastBar) return;
   g8_lastBar=cur;
   datetime m0=InpS8Month, m1=Tb8NextMonth(InpS8Month);
   if(now<m0 || now>=m1) { g8_out++; return; }
   ENUM_TIMEFRAMES tf=Tb8Tf();
   ResetLastError();
   int nb=(cur>m0 ? Bars(_Symbol,tf,m0,cur-1) : 0); // 按时间数月首至 cur-1 的已收盘真实柱；不依赖新柱是否已建好；休市时段本无柱
   if(nb==0 && g8_doneTrig==0) { g8_first++; return; } // 本月还没有闭柱：月首正常情况，不取数，不计错误
   MqlRates r[];
   ArraySetAsSeries(r,false);
   int n=(nb>0 ? CopyRates(_Symbol,tf,m0,cur-1,r) : -1); // 升序；上限 cur-1，排除当前柱和未来数据
   datetime prev=(n>0 ? r[n-1].time : 0); // 尾部 g8_doneTrig=prev 仍沿用此变量
   string st=(nb<=0 ? "BARS_"+IntegerToString(nb) : (n!=nb ? "COPY_N"+IntegerToString(n)+"_B"+IntegerToString(nb)
   : (r[0].time<m0 ? "COPY_PREV_MONTH" : (prev+tfSec>cur ? "COPY_UNCLOSED" : (prev<=g8_doneTrig ? "NO_NEW_CLOSED" : "")))));
   if(st!="") { Tb8Err(cur,st); return; } // 真实错误：本 K 不发单，由下一根 K 补扫，只审计
   int j=n-1;
   while(j>0 && r[j-1].time>g8_doneTrig) j--;       // 补扫上次成功之后的全部闭柱；只有最新一根可以发单
   for(int t=j; t<n; t++) Tb8Eval(r,t,tfSec,cur,now,t==n-1);
   g8_doneTrig=prev;
  }

string EightSummary()
  {
   string f="S8SUM|tf=M%d|N=%d|month=%s|eval=%d|first=%d|catch=%d|short=%d|gap=%d|rej=%d|none=%d|hit=%d/%d/%d|long=%d/%d/%d";
   f+="|emit=%d|stale=%d|dup=%d|late=%d|copyfail=%d|errcode=%d|outmonth=%d|last=%s|cfg=%s";
   return StringFormat(f,InpS8Minutes,InpS8Lookback,TimeToString(InpS8Month,TIME_DATE),g8_eval,g8_first,g8_catch,g8_short,
                       g8_gap,g8_rej,g8_none,g8_hit[0],g8_hit[1],g8_hit[2],g8_long[0],g8_long[1],g8_long[2],g8_emit,
                       g8_stale,g8_dup,g8_late,g8_copyFail,g8_errCode,g8_out,Tb8Stamp(g8_lastEval),g8_cfgSha);
  }
