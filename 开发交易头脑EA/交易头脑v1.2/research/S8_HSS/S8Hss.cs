// S8 HSS 离线候选判定：Heikin Ashi + 真实收盘 EMA。纯函数：无 Main、IO、网络、下单，不生成 magic；手数、保证金、对账归 RiskExecution。
// 现行接口恰好 7 个 ID（S1–S7），S8 没有 ID；直接加入现行 magic 映射会被 RE-28 判为未知键并关闭新单。
#nullable enable
using System;
using System.Collections.Generic;
using System.Linq;
namespace OfflineResearch.S8;
// 已收盘普通 K 线：OpenTime 为开盘时间，按时间严格升序；TickVolume 为 Tick 量。
public sealed record Bar(DateTime OpenTime, decimal Open, decimal High, decimal Low, decimal Close, long TickVolume);
// 周期与量回看数须显式传入。其余研究默认值对齐 protocol.json 和 Audit.Settings，未做收益验证。
public sealed record S8Params(int BarMinutes, int VolumeLookback, int EmaPeriod = 100, bool EmaSmaSeed = false, int WarmupBars = 0,
int SwingLeft = 2, int SwingRight = 2, bool SwingsOnHeikinAshi = false, int MinPullbackBars = 2,
decimal WickTolTicks = 0m, decimal DojiMaxBodyRatio = 0.10m,
decimal SlBufferTicks = 1m, decimal TickSize = 0.01m, decimal MinRR = 1.0m);
public enum S8Side { None, Long, Short }
public sealed record S8Intent(S8Side Side, decimal Entry, decimal StopLoss, decimal TakeProfit, decimal Risk,
decimal Reward, bool DojiColorAligned, DateTime SignalBarOpenTime, IReadOnlyList<string> Reasons)
{ public bool OfflineIntentOnly => true; }
public static class S8Hss
{
    public static S8Intent Evaluate(IReadOnlyList<Bar> bars, decimal bid, decimal ask, DateTime decisionTime, S8Params p)
    {
        var why = new List<string> { "OFFLINE_INTENT_ONLY", "NO_MAGIC_INTERFACE_HAS_7_IDS" };
        if (Validate(bars, bid, ask, decisionTime, p) is string bad) { why.Add("REJECT_INPUT:" + bad); return NoIntent(why, default); }
        int n = bars.Count, t = n - 1, ready = p.EmaPeriod - 1 + p.WarmupBars;
        decimal tick = p.TickSize, alpha = 2m / (p.EmaPeriod + 1), sum = 0m;
        decimal[] ho = new decimal[n], hc = new decimal[n], hh = new decimal[n], hl = new decimal[n], ema = new decimal[n];
        for (int i = 0; i < n; i++)
        {
            Bar b = bars[i];   // 本研究月首 HA 柱取原值，其后递推，未与 MT5 逐柱核验
            hc[i] = i == 0 ? b.Close : (b.Open + b.High + b.Low + b.Close) / 4m;
            ho[i] = i == 0 ? b.Open : (ho[i - 1] + hc[i - 1]) / 2m;
            hh[i] = Math.Max(b.High, Math.Max(ho[i], hc[i]));
            hl[i] = Math.Min(b.Low, Math.Min(ho[i], hc[i]));
            if (i == 0 || (p.EmaSmaSeed && i < p.EmaPeriod)) { sum += b.Close; ema[i] = p.EmaSmaSeed ? sum / (i + 1) : b.Close; }
            else ema[i] = ema[i - 1] + alpha * (b.Close - ema[i - 1]);
        }
        decimal[] lo = p.SwingsOnHeikinAshi ? hl : bars.Select(b => b.Low).ToArray();
        decimal[] hi = p.SwingsOnHeikinAshi ? hh : bars.Select(b => b.High).ToArray();
        decimal range = hh[t] - hl[t];
        bool doji = range > 0m && Math.Abs(hc[t] - ho[t]) <= p.DojiMaxBodyRatio * range;
        bool volume = bars[t].TickVolume >= Enumerable.Range(1, p.VolumeLookback).Max(j => bars[t - j].TickVolume);
        // 最近两个已确认摆动点：两侧严格比较，右侧确认柱不晚于触发柱 t，不用未来柱。
        (int Last, int Prev) TwoSwings(decimal[] x, bool isLow)
        {
            int last = -1;
            for (int k = t - p.SwingRight; k >= Math.Max(ready, p.SwingLeft); k--)
            {
                bool swing = Enumerable.Range(k - p.SwingLeft, p.SwingLeft + p.SwingRight + 1)
                .All(j => j == k || (isLow ? x[k] < x[j] : x[k] > x[j]));
                if (!swing) continue;
                if (last < 0) last = k; else return (last, k);
            }
            return (-1, -1);
        }
        string? Check(bool lng)
        {
            if (lng ? bars[t].Close <= ema[t] : bars[t].Close >= ema[t]) return "PRICE_NOT_BEYOND_EMA";
            decimal[] x = lng ? lo : hi;
            var (k2, k1) = TwoSwings(x, lng);
            if (k2 < 0) return "NO_CONFIRMED_SWING_PAIR";
            if (lng ? x[k2] <= x[k1] : x[k2] >= x[k1]) return lng ? "NO_HIGHER_LOW" : "NO_LOWER_HIGH";
            if (lng ? x[k2] <= ema[k2] : x[k2] >= ema[k2]) return "STRUCTURE_NOT_BEYOND_EMA";
            if (k2 >= t - p.MinPullbackBars) return "STRUCTURE_INSIDE_PULLBACK";
            for (int j = k2 + 1; j <= t; j++)
                if (lng ? x[j] < x[k2] : x[j] > x[k2]) return "STRUCTURE_BROKEN_BEFORE_TRIGGER";
            decimal tol = p.WickTolTicks * tick;
            for (int m = 1; m <= p.MinPullbackBars; m++)   // 触发前最近几根都须是干净的逆向 HA
            {
                int i = t - m;
                bool against = lng ? hc[i] < ho[i] : hc[i] > ho[i];
                bool clean = lng ? hh[i] - Math.Max(ho[i], hc[i]) <= tol : Math.Min(ho[i], hc[i]) - hl[i] <= tol;
                if (!against || !clean) return $"PULLBACK_NOT_CLEAN_T-{m}";
            }
            if (!doji) return "TRIGGER_NOT_DOJI";
            return volume ? null : "DOJI_VOLUME_BELOW_PRIOR_MAX";
        }
        string? rl = Check(true), rs = Check(false);
        if (rl != null && rs != null) { why.Add("LONG:" + rl); why.Add("SHORT:" + rs); return NoIntent(why, bars[t].OpenTime); }
        bool isLong = rl == null;
        decimal entry = isLong ? ask : bid;   // 买：Ask 进、Bid 出；卖：Bid 进、Ask 出
        decimal sl = isLong ? Down(hl[t] - p.SlBufferTicks * tick, tick) : Up(hh[t] + p.SlBufferTicks * tick, tick);
        if (isLong ? sl >= bid : sl <= ask) { why.Add("REJECT:STOP_NOT_BEYOND_MARKET"); return NoIntent(why, bars[t].OpenTime); }
        decimal risk = isLong ? entry - sl : sl - entry;
        decimal tp = isLong ? Up(entry + p.MinRR * risk, tick) : Down(entry - p.MinRR * risk, tick);
        if (tp <= 0m) { why.Add("REJECT:TARGET_NOT_POSITIVE"); return NoIntent(why, bars[t].OpenTime); }
        bool aligned = isLong ? hc[t] > ho[t] : hc[t] < ho[t];
        why.Add(isLong ? "LONG_CANDIDATE" : "SHORT_CANDIDATE");
        why.Add(aligned ? "DOJI_COLOR_ALIGNED" : "DOJI_COLOR_OPPOSITE_MARK_ONLY");
        return new S8Intent(isLong ? S8Side.Long : S8Side.Short, entry, sl, tp, risk,
        isLong ? tp - entry : entry - tp, aligned, bars[t].OpenTime, why);
    }
    static string? Validate(IReadOnlyList<Bar>? bars, decimal bid, decimal ask, DateTime now, S8Params p)
    {
        if (p.BarMinutes <= 0 || p.EmaPeriod < 2 || p.WarmupBars < 0 || p.SwingLeft < 1 || p.SwingRight < 1
        || p.MinPullbackBars < 2 || p.WickTolTicks < 0m || p.DojiMaxBodyRatio <= 0m || p.DojiMaxBodyRatio >= 1m
        || p.VolumeLookback is < 1 or > 3 || p.SlBufferTicks < 0m || p.TickSize <= 0m || p.MinRR < 1m) return "PARAM_OUT_OF_RANGE";
        if (bid <= 0m || ask < bid || bid % p.TickSize != 0m || ask % p.TickSize != 0m) return "QUOTE_INVALID";
        if (bars == null || bars.Count < Math.Max(p.EmaPeriod + p.WarmupBars, p.VolumeLookback + p.MinPullbackBars + 1)) return "TOO_FEW_BARS";
        for (int i = 0; i < bars.Count; i++)
        {
            Bar? b = bars[i];
            if (b == null || b.Low <= 0m || b.High < Math.Max(b.Open, b.Close) || b.Low > Math.Min(b.Open, b.Close)
            || b.TickVolume < 0) return $"BAR_INVALID_{i}";
            if (i > 0 && b.OpenTime <= bars[i - 1].OpenTime) return $"TIME_NOT_ASCENDING_{i}";
        }
        return bars[bars.Count - 1].OpenTime.AddMinutes(p.BarMinutes) > now ? "LAST_BAR_NOT_CLOSED" : null;
    }
    static S8Intent NoIntent(List<string> why, DateTime at) => new(S8Side.None, 0m, 0m, 0m, 0m, 0m, false, at, why);
    static decimal Down(decimal v, decimal tick) => Math.Floor(v / tick) * tick;
    static decimal Up(decimal v, decimal tick) => Math.Ceiling(v / tick) * tick;
}
