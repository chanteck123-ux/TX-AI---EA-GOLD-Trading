//HSS8_BEGIN
// S8 HSS 信号候选（交易头脑 V1.2 研究）。TESTER ONLY 8 键接口获双方批准后才能接入。
// 纯函数：不调用交易、指标、账户、终端或时间 API；不生成 magic、手数或 TP。
// 规则对齐 C# 离线判定 S8Params(tfSec/60, N) 的研究默认值：EMA100 用真实收盘价，以首根收盘为种子；HA 首柱取原值；
// 摆动点用真实高/低，左右各 2 根严格比较，中心 >= 零基 99；最近摆动早于最后两根回调，且之后未被突破；
// 触发前 2 根逆向 HA 无指定影线；HA 十字星实体 <= HA 全幅 10%；Tick 量 >= 前 N 根最大值；末 4 柱须连续。
// 输入 a[0..count-1]：从测试月首开始的已收盘原生柱，按开盘时间升序（非 series）；末柱已收盘、无前视由调用者保证。
// 返回 +1 买 / -1 卖 / 0 无。sl 在 HA 影线外 1 tick，按 tick 向外取整；TP 1R、止损/冻结距离由执行方按实际报价核算。
#define HSS8_EMA   100      // EMA 周期；最少 100 柱，摆动中心下限 99（EMA-1，预热 0）
#define HSS8_SW    2        // 摆动左右根数
#define HSS8_PB    2        // 逆向干净回调根数
#define HSS8_DOJI  0.10     // HA 实体 / HA 全幅 上限
#define HSS8_EPS   1.0e-6   // 比较容差（单位 tick）：远大于 double 误差，远小于 1 tick

double Hss8Down(const double v,const double tick) { return MathFloor(v/tick+HSS8_EPS)*tick; }
double Hss8Up(const double v,const double tick)   { return MathCeil(v/tick-HSS8_EPS)*tick; }

int Hss8Digits(const double tick)
  {
   int d=0;
   while(d<8 && MathAbs(tick*MathPow(10,d)-MathRound(tick*MathPow(10,d)))>1.0e-9) d++;
   return d;
  }

// 最近两个已确认摆动点：k2 较近，k1 较远；中心 k <= t-2，右侧确认柱不晚于 t
bool Hss8Swings(const double &x[],const int t,const bool isLow,const double eps,int &k2,int &k1)
  {
   k2=-1; k1=-1;
   for(int k=t-HSS8_SW; k>=HSS8_EMA-1; k--)
     {
      bool sw=true;
      for(int j=k-HSS8_SW; j<=k+HSS8_SW && sw; j++)
         if(j!=k) sw=(isLow ? x[k]<x[j]-eps : x[k]>x[j]+eps);
      if(!sw) continue;
      if(k2<0) k2=k;
      else { k1=k; return true; }
     }
   return false;
  }

// 单方向判定：通过时返回 ""，否则返回首个失败原因；检查顺序与 C# Check 一致
string Hss8Side(const bool lng,const MqlRates &a[],const int t,const int N,const double eps,const double &x[],
                const double &ema[],const double &ho[],const double &hc[],const double &hh[],const double &hl[])
  {
   if(lng ? !(a[t].close>ema[t]+eps) : !(a[t].close<ema[t]-eps)) return "PRICE_NOT_BEYOND_EMA";
   int k2=-1,k1=-1;
   if(!Hss8Swings(x,t,lng,eps,k2,k1)) return "NO_CONFIRMED_SWING_PAIR";
   if(lng ? !(x[k2]>x[k1]+eps) : !(x[k2]<x[k1]-eps)) return (lng ? "NO_HIGHER_LOW" : "NO_LOWER_HIGH");
   if(lng ? !(x[k2]>ema[k2]+eps) : !(x[k2]<ema[k2]-eps)) return "STRUCTURE_NOT_BEYOND_EMA";
   if(k2>=t-HSS8_PB) return "STRUCTURE_INSIDE_PULLBACK";
   for(int j=k2+1; j<=t; j++)
      if(lng ? x[j]<x[k2]-eps : x[j]>x[k2]+eps) return "STRUCTURE_BROKEN_BEFORE_TRIGGER";
   for(int m=1; m<=HSS8_PB; m++)
     {
      int i=t-m;
      bool against=(lng ? hc[i]<ho[i]-eps : hc[i]>ho[i]+eps);
      bool clean=(lng ? hh[i]-MathMax(ho[i],hc[i])<=eps : MathMin(ho[i],hc[i])-hl[i]<=eps);
      if(!against || !clean) return "PULLBACK_NOT_CLEAN_T-"+IntegerToString(m);
     }
   double range=hh[t]-hl[t];
   if(!(range>eps) || MathAbs(hc[t]-ho[t])>HSS8_DOJI*range+eps) return "TRIGGER_NOT_DOJI";
   long prior=0;
   for(int j=1; j<=N; j++)
      if(a[t-j].tick_volume>prior) prior=a[t-j].tick_volume;
   return (a[t].tick_volume>=prior ? "" : "DOJI_VOLUME_BELOW_PRIOR_MAX");
  }

int Hss8(const MqlRates &a[],const int count,const int tfSec,const int N,const double tick,double &sl,string &why)
  {
   sl=0.0; why="";
   if((tfSec!=300 && tfSec!=900) || N<1 || N>3 || !MathIsValidNumber(tick) || tick<=0.0)
     { why="REJECT_INPUT:PARAM"; return 0; }
   if(ArrayGetAsSeries(a) || count<HSS8_EMA || count>ArraySize(a))
     { why="REJECT_INPUT:BARS"; return 0; }
   for(int i=0; i<count; i++)
     {
      // 四价之和非有限即含 NaN/Inf；要求 OHLC 自洽、Tick 量为正、开盘时间对齐周期且严格升序
      if(!MathIsValidNumber(a[i].open+a[i].high+a[i].low+a[i].close) || a[i].low<=0.0
         || a[i].high<MathMax(a[i].open,a[i].close) || a[i].low>MathMin(a[i].open,a[i].close)
         || a[i].tick_volume<=0 || (long)a[i].time%tfSec!=0 || (i>0 && a[i].time<=a[i-1].time))
        { why="REJECT_INPUT:BAR_"+IntegerToString(i); return 0; }
     }
   int t=count-1;
   if((long)a[t].time-(long)a[t-3].time!=(long)tfSec*3) { why="GAP_LAST4"; return 0; }
   double ho[],hc[],hh[],hl[],ema[],lo[],hi[];
   if(ArrayResize(ho,count)!=count || ArrayResize(hc,count)!=count || ArrayResize(hh,count)!=count
      || ArrayResize(hl,count)!=count || ArrayResize(ema,count)!=count || ArrayResize(lo,count)!=count
      || ArrayResize(hi,count)!=count)
     { why="REJECT_INPUT:MEMORY"; return 0; }
   double eps=tick*HSS8_EPS, alpha=2.0/(HSS8_EMA+1);
   ho[0]=a[0].open; hc[0]=a[0].close; ema[0]=a[0].close;     // HA 首柱取原值；EMA 以首根收盘为种子
   for(int i=0; i<count; i++)
     {
      if(i>0)
        {
         hc[i]=(a[i].open+a[i].high+a[i].low+a[i].close)/4.0;
         ho[i]=(ho[i-1]+hc[i-1])/2.0;
         ema[i]=ema[i-1]+alpha*(a[i].close-ema[i-1]);
        }
      hh[i]=MathMax(a[i].high,MathMax(ho[i],hc[i]));
      hl[i]=MathMin(a[i].low,MathMin(ho[i],hc[i]));
      lo[i]=a[i].low; hi[i]=a[i].high;
     }
   string rl=Hss8Side(true,a,t,N,eps,lo,ema,ho,hc,hh,hl);
   string rs=Hss8Side(false,a,t,N,eps,hi,ema,ho,hc,hh,hl);
   if(rl!="" && rs!="") { why="LONG:"+rl+";SHORT:"+rs; return 0; }
   bool lng=(rl=="");
   double v=(lng ? Hss8Down(hl[t]-tick,tick) : Hss8Up(hh[t]+tick,tick));
   v=NormalizeDouble(v,Hss8Digits(tick));
   if(v<=0.0 || (lng ? v>=a[t].low : v<=a[t].high)) { why="REJECT:SL_GEOMETRY"; return 0; }
   sl=v;
   why=(lng ? "LONG_CANDIDATE" : "SHORT_CANDIDATE");
   why+=((lng ? hc[t]>ho[t]+eps : hc[t]<ho[t]-eps) ? ";DOJI_COLOR_ALIGNED" : ";DOJI_COLOR_OPPOSITE_MARK_ONLY");
   return (lng ? 1 : -1);
  }
//HSS8_END
