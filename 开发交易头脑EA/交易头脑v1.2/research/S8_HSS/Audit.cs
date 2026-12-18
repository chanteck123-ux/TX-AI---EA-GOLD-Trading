// Separate research harness. No broker connection or order instructions.
using OfflineResearch.S8;
using System.Globalization;
using System.Security.Cryptography;
using System.Text.Json;

internal static class Audit
{
    internal readonly record struct Raw(long OpenTime, decimal O, decimal H, decimal L, decimal C, long Ticks);
    internal static void Check(bool ok, string reason)
    {
        if (!ok) throw new InvalidDataException(reason);
    }

    internal static Raw[] ReadWindow(string directory, JsonElement input, int minutes, int month)
    {
        string name = $"M{minutes}-{month:D2}.csv";
        Check(input.GetProperty("input").GetString() == name, "Unexpected input");
        byte[] raw = File.ReadAllBytes(Path.Combine(directory, name));
        Check(Convert.ToHexStringLower(SHA256.HashData(raw)) == input.GetProperty("sha256").GetString(), "Snapshot changed");
        using var csv = new StreamReader(new MemoryStream(raw));
        Check(csv.ReadLine() == "server_epoch,open,high,low,close,tick_volume,spread,real_volume", "Header");
        var start = new DateTimeOffset(2026, month, 1, 0, 0, 0, TimeSpan.Zero);
        var list = new List<Raw>();
        while (csv.ReadLine() is { } line)
        {
            string[] f = line.Split(',');
            Check(f.Length == 8, "Wrong column count");
            var b = new Raw(long.Parse(f[0]), decimal.Parse(f[1]), decimal.Parse(f[2]), decimal.Parse(f[3]), decimal.Parse(f[4]), long.Parse(f[5]));
            Check(b.OpenTime >= start.ToUnixTimeSeconds() && b.OpenTime < start.AddMonths(1).ToUnixTimeSeconds(), "Wrong server month");
            Check(b.OpenTime % (minutes * 60) == 0 && (list.Count == 0 || list[^1].OpenTime < b.OpenTime), "Unsorted or misaligned");
            Check(b.Ticks > 0 && b.L > 0 && b.H >= Math.Max(b.O, b.C) && b.L <= Math.Min(b.O, b.C), "Invalid source bar");
            list.Add(b);
        }
        Check(input.GetProperty("rows").GetInt32() == list.Count, "Incomplete window");
        return list.ToArray();
    }

    // Month-local snapshots only. A gap cannot count as a consecutive pullback or volume comparison.
    internal static bool Continuous(Raw[] bars, int end, int minutes)
        => bars[end].OpenTime - bars[end - 3].OpenTime == 3L * minutes * 60;

    internal static long Prior(Raw[] bars, int end, int n)
        => bars[(end - n)..end].Max(b => b.Ticks);

    private static S8Params Settings(int minutes, int n) => new(minutes,
        EmaPeriod: 100, EmaSmaSeed: false, WarmupBars: 0, SwingLeft: 2, SwingRight: 2,
        SwingsOnHeikinAshi: false, MinPullbackBars: 2, WickTolTicks: 0m,
        DojiMaxBodyRatio: 0.10m, VolumeLookback: n, SlBufferTicks: 1m, TickSize: 0.01m, MinRR: 1m);

    // Isolate the bar predicate. Real close as a locked zero-spread test fixture, never an execution price.
    // Stop/target geometry is unit-tested separately; no fills, profit or trade statistics are emitted.
    static S8Intent Probe(Bar[] prefix, S8Params p)
    {
        var last = prefix[^1];
        return S8Hss.Evaluate(prefix, last.Close, last.Close, last.OpenTime.AddMinutes(p.BarMinutes), p);
    }

    static int Main(string[] args)
    {
        CultureInfo.CurrentCulture = CultureInfo.InvariantCulture;
        if (args.Length != 2) throw new ArgumentException("Supply protocol.json and the directory of authorized month extracts.");
        var protocolBytes = File.ReadAllBytes(args[0]);
        var protocolText = System.Text.Encoding.UTF8.GetString(protocolBytes).Replace("\r", "").TrimEnd();
        Check(Convert.ToHexStringLower(SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(protocolText))) == "fa93e8b17d7fe2a87914e54b8136b0e59e7eb187398992196ba8e5e569f8cd31", "Unexpected protocol");
        using var protocol = JsonDocument.Parse(protocolBytes);
        foreach (int m in new[] { 5, 15 })
            foreach (int n in new[] { 1, 2, 3 })
                Check(new S8Params(m, n) == Settings(m, n), "Candidate defaults changed");
        var output = new List<object>();
        int files = 0, positiveCases = 0, equalityCases = 0;
        foreach (int tf in new[] { 5, 15 })
            foreach (int month in new[] { 6, 8 })
            {
                var src = ReadWindow(args[1], protocol.RootElement.GetProperty("inputs")[files++], tf, month);
                var bars = src.Select(b => new Bar(DateTimeOffset.FromUnixTimeSeconds(b.OpenTime).DateTime, b.O, b.H, b.L, b.C, b.Ticks)).ToArray();
                var first = bars[..100];
                var p = Settings(tf, 1);
                DateTime close = first[^1].OpenTime.AddMinutes(tf);
                S8Intent Bad(Bar[] a, DateTime at, S8Params spec) => S8Hss.Evaluate(a, 100m, 100.01m, at, spec);
                Check(Bad(first, close.AddMilliseconds(-1), p).Reasons[^1].Contains("LAST_BAR_NOT_CLOSED"), "Accepted incomplete candle");
                Check(Bad(first.Reverse().ToArray(), close, p).Reasons[^1].Contains("TIME_NOT_ASCENDING"), "Accepted reversed input");
                Check(Bad(first[..99], close, p).Reasons[^1].Contains("TOO_FEW_BARS"), "Warmup");
                Check(Bad(first, close, p with { VolumeLookback = 4 }).Reasons[^1].Contains("PARAM_OUT_OF_RANGE"), "Unregistered N");
                Check(Bad(first, close, p with { MinRR = .9m }).Reasons[^1].Contains("PARAM_OUT_OF_RANGE"), "Sub-1R");
                int gap = 0, structure = 0, clean = 0, doji = 0;
                int[] buys = new int[3], sells = new int[3], aligned = new int[3];
                var failures = new SortedDictionary<string, int>();
                // N affects only the final volume test. For earlier failures the same closed-bar history is shared.
                for (int t = 99; t < bars.Length; t++)
                {
                    if (!Continuous(src, t, tf)) { gap++; continue; }
                    var prefix = bars[..(t + 1)];
                    var a = Probe(prefix, p);
                    string stage = "PASS";
                    if (a.Side == S8Side.None)
                    {
                        Check(a.Reasons.Count == 4 && a.Reasons[2].StartsWith("LONG:") && a.Reasons[3].StartsWith("SHORT:"), "Unexpected non-signal outcome");
                        stage = (a.Reasons[2] == "LONG:PRICE_NOT_BEYOND_EMA" ? a.Reasons[3] : a.Reasons[2]).Split(':')[1];
                        failures[stage] = failures.GetValueOrDefault(stage) + 1;
                    }
                    bool reachedVolume = stage is "PASS" or "DOJI_VOLUME_BELOW_PRIOR_MAX";
                    if (reachedVolume || stage == "TRIGGER_NOT_DOJI" || stage.StartsWith("PULLBACK_NOT_CLEAN")) structure++;
                    if (reachedVolume || stage == "TRIGGER_NOT_DOJI") clean++;
                    if (!reachedVolume) continue;
                    doji++;
                    for (int n = 1; n <= 3; n++)
                    {
                        var spec = Settings(tf, n);
                        var intent = n == 1 ? a : Probe(prefix, spec);
                        long prior = Prior(src, t, n);
                        Check((intent.Side != S8Side.None) == (src[t].Ticks >= prior), "Wrong volume lookback");
                        if (intent.Side == S8Side.None) continue;
                        bool lng = intent.Side == S8Side.Long;
                        if (lng) buys[n - 1]++; else sells[n - 1]++;
                        if (intent.DojiColorAligned) aligned[n - 1]++;
                        Check(intent.OfflineIntentOnly && intent.SignalBarOpenTime == bars[t].OpenTime, "Identity");
                        Check(intent.Risk > 0 && intent.Reward >= intent.Risk && (lng ? intent.StopLoss < src[t].L : intent.StopLoss > src[t].H), "Geometry");
                        // Synthetic boundary perturbations on this prefix only. Never counted as historical signals.
                        var edge = (Bar[])prefix.Clone();
                        edge[^1] = edge[^1] with { TickVolume = prior };
                        Check(Probe(edge, spec).Side == intent.Side, "Equality should pass");
                        edge[^1] = edge[^1] with { TickVolume = prior - 1 };
                        Check(Probe(edge, spec).Reasons.Any(s => s.EndsWith("DOJI_VOLUME_BELOW_PRIOR_MAX")), "Below threshold");
                        equalityCases++;
                        var quote = S8Hss.Evaluate(prefix, src[t].C, src[t].C + 0.01m, bars[t].OpenTime.AddMinutes(tf), spec);
                        if (quote.Side != S8Side.None)
                            Check(quote.Entry == (lng ? src[t].C + 0.01m : src[t].C) && quote.Reward >= quote.Risk, "Bid/ask or RR");
                        positiveCases++;
                    }
                }
                var counts = Enumerable.Range(0, 3).Select(i => buys[i] + sells[i]).ToArray();
                Check(counts[0] >= counts[1] && counts[1] >= counts[2] && failures.Values.Sum() + counts[0] + 99 + gap == src.Length, "Funnel");
                output.Add(new
                {
                    timeframe = "M" + tf,
                    month,
                    rows = bars.Length,
                    warmup = 99,
                    excludedGap = gap,
                    structure,
                    clean,
                    doji,
                    variants = Enumerable.Range(0, 3).Select(i => new { N = i + 1, longs = buys[i], shorts = sells[i], signals = counts[i], sameColor = aligned[i] }),
                    firstFailureN1 = failures
                });
            }
        Console.WriteLine(JsonSerializer.Serialize(new { scope = "S8_BAR_PREDICATES_NO_FILLS", positiveCases, equalityCases, output }, new JsonSerializerOptions { WriteIndented = true }));
        return 0;
    }
}
