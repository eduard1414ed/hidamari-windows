using System.Diagnostics;
using System.Globalization;
using System.Text;
using Hidamari;

// Checks that need no Windows, run on Linux before the Windows machines start:
//   Tests <out folder>
// The city list and its search, the time zones of all its places, reading MET Norway's forecast, the weather's rules.
// Writes report.md (and symbols.md, the whole table of MET's symbols) into the out folder; exit code 0 only if
// nothing failed.

var outDir = args.Length > 0 ? args[0] : "results";
Directory.CreateDirectory(outDir);
var report = new StringBuilder("# Checks without Windows\n\n| | check | detail |\n|---|---|---|\n");
int failed = 0;
void Result(string name, bool pass, string detail)
{
    if (!pass) failed++;
    Console.WriteLine($"{(pass ? "PASS" : "FAIL")} {name}: {detail}");
    report.AppendLine($"| {(pass ? "PASS" : "**FAIL**")} | {name} | {detail.Replace("|", "\\|").Replace("\n", " ")} |");
}
var here = AppContext.BaseDirectory;
var inv = CultureInfo.InvariantCulture;

// ---------------- the city list ----------------
long memBefore = GC.GetTotalMemory(true);
var sw = Stopwatch.StartNew();
Cities cities;
using (var f = File.OpenRead(Path.Combine(here, "cities.gz"))) cities = Cities.Load(f);
var loadMs = sw.ElapsedMilliseconds;
long memLoaded = GC.GetTotalMemory(true) - memBefore;
Result("the list loads", cities.Count > 150_000, $"{cities.Count} places in {loadMs} ms, {memLoaded / 1e6:F0} MB while loaded ({new FileInfo(Path.Combine(here, "cities.gz")).Length / 1e6:F2} MB in the app)");

string First(string q) { var r = cities.Search(q); return r.Count == 0 ? "nothing" : $"{r[0].Title} ({r[0].Subtitle})"; }
string List(string q, int n = 5) => string.Join("; ", cities.Search(q, n).Select(m => $"{m.Title} ({m.Subtitle})"));
void Finds(string typed, string title, string subtitleHas)
{
    var r = cities.Search(typed);
    bool ok = r.Count > 0 && r[0].Title == title && r[0].Subtitle.Contains(subtitleHas);
    Result($"\"{typed}\" finds {title}, {subtitleHas} first", ok, List(typed));
}
Finds("munchen", "München", "Germany");
Finds("München", "München", "Germany");
Finds("Munich", "Munich", "Germany");
Finds("moscow", "Moscow", "Russia");
Finds("Москва", "Москва", "Russia");
Finds("mos", "Moscow", "Russia");
Finds("tok", "Tokyo", "Japan");
Finds("東京", "東京都", "Japan");
Finds("sao paulo", "São Paulo", "Brazil");
Finds("SÃO PAU", "São Paulo", "Brazil");
Finds("krakow", "Kraków", "Poland");
Finds("berlin", "Berlin", "Germany");
Finds("new york", "New York City", "United States");
Finds("zurich", "Zürich", "Switzerland");
Finds("reykjav", "Reykjavík", "Iceland");
Finds("ho chi", "Ho Chi Minh City", "Vietnam");
{
    var r = cities.Search("springfield", 8);
    bool regions = r.Count >= 3 && r.All(m => m.Subtitle.Contains(", ")) && r.Select(m => m.Subtitle).Distinct().Count() == r.Count;
    Result("places of one name in one country are told apart by their region", regions, List("springfield", 4));
}
{
    var r = cities.Search("paris", 3);
    Result("bigger places first", r.Count >= 2 && r[0].Subtitle == "France" && r[0].Population >= r[1].Population, List("paris", 3));
}
Result("nothing typed, nothing found; nonsense finds nothing", cities.Search("").Count == 0 && cities.Search("   ").Count == 0 && cities.Search("qqqzzzx").Count == 0, "empty");
{
    // one letter, every letter: how long the search takes
    var times = new List<double>();
    foreach (var c in "abcdefghijklmnopqrstuvwxyz")
    {
        var t = Stopwatch.StartNew();
        cities.Search(c.ToString());
        times.Add(t.Elapsed.TotalMilliseconds);
    }
    var t2 = Stopwatch.StartNew();
    cities.Search("ber");
    Result("the search answers quickly", times.Max() < 100, $"one letter: {times.Average():F1} ms on average, {times.Max():F1} ms at most (26 letters); three letters: {t2.Elapsed.TotalMilliseconds:F1} ms");
}
{
    var t = Stopwatch.StartNew();
    var (p, km, _) = cities.Nearest(52.52, 13.40);
    var (p2, km2, _) = cities.Nearest(-33.87, 151.21);
    var (p3, km3, _) = cities.Nearest(48.1374, 11.5755);
    Result("the nearest place to a point", p.Name == "Berlin" && p2.Name == "Sydney" && p3.Name == "Munich" && km < 5,
        $"Berlin → {p.Name} {km:F1} km; Sydney → {p2.Name} {km2:F1} km; Munich → {p3.Name} {km3:F1} km; {t.ElapsedMilliseconds} ms for three");
}
{
    // the place is only a point and a zone: Munich's own row
    var m = cities.Search("munich", 1)[0].Place;
    Result("a place carries its point and time zone", Math.Abs(m.Lat - 48.14) < 0.02 && Math.Abs(m.Lng - 11.58) < 0.02 && m.Zone == "Europe/Berlin", $"{m}");
}

// ---------------- time zones ----------------
{
    var unknown = cities.TimeZones.Where(z => !TimeZoneInfo.TryFindSystemTimeZoneById(z, out _)).ToList();
    Result("every time zone of the list is known (Linux; the Windows machines check theirs)", unknown.Count == 0,
        $"{cities.TimeZones.Count} zones{(unknown.Count > 0 ? ", unknown: " + string.Join(", ", unknown) : "")}");
}
// summer time, both halves of the world: offsets in January and July 2026, hours from UTC
var dst = new (string zone, double jan, double jul)[]
{
    ("Europe/Berlin", 1, 2), ("Europe/London", 0, 1), ("America/New_York", -5, -4), ("America/Los_Angeles", -8, -7),
    ("Australia/Sydney", 11, 10), ("Pacific/Auckland", 13, 12), ("America/Santiago", -3, -4), ("America/Sao_Paulo", -3, -3),
    ("Africa/Johannesburg", 2, 2), ("Asia/Tehran", 3.5, 3.5), ("Asia/Kolkata", 5.5, 5.5), ("Asia/Tokyo", 9, 9), ("Europe/Moscow", 3, 3),
};
foreach (var (zone, jan, jul) in dst)
{
    var tz = Zones.Lookup(zone, out var how);
    double a = tz.GetUtcOffset(new DateTimeOffset(2026, 1, 15, 12, 0, 0, TimeSpan.Zero)).TotalHours;
    double b = tz.GetUtcOffset(new DateTimeOffset(2026, 7, 15, 12, 0, 0, TimeSpan.Zero)).TotalHours;
    Result($"summer time: {zone}", a == jan && b == jul && how == null, $"January {a:+0.#;-0.#;0}, July {b:+0.#;-0.#;0} (should be {jan:+0.#;-0.#;0}, {jul:+0.#;-0.#;0})");
}
{
    // the change itself: Sydney goes to summer time on the first Sunday of October, Berlin on the last of March
    var syd = Zones.Find("Australia/Sydney");
    var ber = Zones.Find("Europe/Berlin");
    double s1 = syd.GetUtcOffset(new DateTimeOffset(2026, 10, 3, 12, 0, 0, TimeSpan.Zero)).TotalHours, s2 = syd.GetUtcOffset(new DateTimeOffset(2026, 10, 4, 12, 0, 0, TimeSpan.Zero)).TotalHours;
    double b1 = ber.GetUtcOffset(new DateTimeOffset(2026, 3, 28, 12, 0, 0, TimeSpan.Zero)).TotalHours, b2 = ber.GetUtcOffset(new DateTimeOffset(2026, 3, 29, 12, 0, 0, TimeSpan.Zero)).TotalHours;
    Result("summer time begins on the right day", s1 == 10 && s2 == 11 && b1 == 1 && b2 == 2, $"Sydney 3 → 4 October: {s1} → {s2}; Berlin 28 → 29 March: {b1} → {b2}");
}

// ---------------- MET Norway's forecast ----------------
var sample = File.ReadAllText(Path.Combine(here, "met", "sample.json"));
void At(string when, string expect, Func<MetForecast.Hour?, bool> ok)
{
    var h = MetForecast.At(sample, DateTimeOffset.Parse(when, inv));
    Result($"MET: the hour of {when}", ok(h), h == null ? "nothing for that moment" : $"step {h.Time:HH:mm}, {h.Weather}, symbol {h.Symbol}, precipitation {h.Precipitation?.ToString(inv) ?? "none"} mm; expected {expect}");
}
At("2026-11-22T10:20:00Z", "cloud 0.875, rain, wind 5.2", h => h != null && Math.Abs(h.Weather.Cloud - 0.875) < 1e-9 && h.Weather.Kind == WeatherKind.Rain && h.Weather.Wind == 5.2);
At("2026-11-22T11:59:00Z", "cloud 0.40, snow (sleet showers), wind 4.0", h => h != null && Math.Abs(h.Weather.Cloud - 0.402) < 1e-9 && h.Weather.Kind == WeatherKind.Snow);
At("2026-11-22T12:30:00Z", "clear (fair, night)", h => h != null && h.Weather.Cloud == 0 && h.Weather.Kind == WeatherKind.Clear);
At("2026-11-22T08:10:00Z", "before the first step: the first one", h => h != null && h.Time.Hour == 9);
At("2026-11-22T14:00:00Z", "nothing: more than an hour after the last hourly step", h => h == null);
At("2026-11-25T03:00:00Z", "a 6-hour step: snow from next_6_hours", h => h != null && h.Weather.Kind == WeatherKind.Snow && h.Symbol == "heavysnow");
At("2026-11-25T07:00:00Z", "nothing: past the 6 hours of the last step", h => h == null);
// a real answer: Chicago, asked on 22 Nov 2026 at 18:13 UTC (data: MET Norway, CC BY 4.0); it was raining there then
var real = File.ReadAllText(Path.Combine(here, "met", "real-chicago.json"));
var rh = MetForecast.At(real, DateTimeOffset.Parse("2026-11-22T18:13:00Z", inv));
Result("MET: a real answer is read (Chicago, 22 Nov 2026 18:13 UTC)",
    rh != null && rh.Time == DateTimeOffset.Parse("2026-11-22T18:00:00Z", inv) && rh.Symbol == "lightrain" && Math.Abs(rh.Weather.Cloud - 1.0) < 1e-9 && rh.Weather.Kind == WeatherKind.Rain && rh.Weather.Wind is > 0,
    rh == null ? "nothing for that moment" : $"step {rh.Time:HH:mm}, {rh.Weather}, symbol {rh.Symbol}, precipitation {rh.Precipitation?.ToString(inv) ?? "none"} mm; expected 18:00, cloud 1.00, rain, lightrain");
Result("MET: the point goes out with two decimals", MetForecast.Query(52.520008, 13.404954) == "lat=52.52&lon=13.4" && MetForecast.Query(-33.8688, 151.2093) == "lat=-33.87&lon=151.21",
    $"{MetForecast.Query(52.520008, 13.404954)}; {MetForecast.Query(-33.8688, 151.2093)}");
Result("MET: a broken answer is no weather, not a crash", Try(() => MetForecast.At("{\"type\":\"Feature\"}", DateTimeOffset.UtcNow) == null), "read as nothing");
static bool Try(Func<bool> f) { try { return f(); } catch { return false; } }

// the whole table of symbols, to read
{
    var all = new[] { "clearsky", "fair", "partlycloudy", "cloudy", "fog", "lightrain", "rain", "heavyrain", "lightrainshowers", "rainshowers", "heavyrainshowers",
        "lightrainandthunder", "rainandthunder", "heavyrainandthunder", "lightrainshowersandthunder", "rainshowersandthunder", "heavyrainshowersandthunder",
        "lightsleet", "sleet", "heavysleet", "lightsleetshowers", "sleetshowers", "heavysleetshowers", "lightsleetandthunder", "sleetandthunder", "heavysleetandthunder",
        "lightssleetshowersandthunder", "sleetshowersandthunder", "heavysleetshowersandthunder", "lightsnow", "snow", "heavysnow", "lightsnowshowers", "snowshowers",
        "heavysnowshowers", "lightsnowandthunder", "snowandthunder", "heavysnowandthunder", "lightssnowshowersandthunder", "snowshowersandthunder", "heavysnowshowersandthunder" };
    var md = new StringBuilder("| MET symbol_code | on the wall |\n|---|---|\n");
    foreach (var s in all) md.AppendLine($"| `{s}` | {MetForecast.KindOf(s) switch { WeatherKind.Rain => "rain (drops on the glass in Window)", WeatherKind.Snow => "frost (on the glass in Window)", _ => "dry: clouds from the cloud cover" }} |");
    File.WriteAllText(Path.Combine(outDir, "symbols.md"), md.ToString());
    bool every = all.All(MetForecast.Symbols.ContainsKey) && all.Length == MetForecast.Symbols.Count;
    Result("MET: every symbol has its place in the table", every && MetForecast.KindOf("rainshowers_polartwilight") == WeatherKind.Rain && MetForecast.KindOf("snow") == WeatherKind.Snow,
        $"{all.Length} symbols (symbols.md); _day, _night and _polartwilight are the same weather");
}

// ---------------- the weather's rules ----------------
{
    var t0 = new DateTimeOffset(2026, 11, 22, 10, 0, 0, TimeSpan.Zero);
    var berlin = Place.Berlin;
    var reading = new WeatherReading(new WeatherNow(0.6, WeatherKind.Rain, 5), t0, 52.52, 13.4, "test");
    var potsdam = berlin with { Name = "Potsdam", Lat = 52.40, Lng = 13.07 };     // about 26 km
    var near = berlin with { Lat = 52.6, Lng = 13.3 };                           // about 11 km
    Result("rules: a fresh answer is shown", WeatherRules.Current(reading, false, berlin, t0.AddHours(5.9)).Cloud == 0.6, "5.9 h after: cloud 0.6");
    Result("rules: an answer older than six hours makes the wall clear", WeatherRules.Current(reading, false, berlin, t0.AddHours(6)) == WeatherNow.Clear, "6 h after: clear");
    Result("rules: a failed request makes the wall clear", WeatherRules.Current(reading, true, berlin, t0.AddMinutes(1)) == WeatherNow.Clear, "clear");
    Result("rules: an answer counts within 20 km", WeatherRules.Current(reading, false, near, t0).Cloud == 0.6 && WeatherRules.Current(reading, false, potsdam, t0) == WeatherNow.Clear,
        $"{Place.Km(52.52, 13.4, near.Lat, near.Lng):F0} km: kept; Potsdam {Place.Km(52.52, 13.4, potsdam.Lat, potsdam.Lng):F0} km: clear");
    Result("rules: not asked again within 15 minutes for the same place", !WeatherRules.ShouldAsk(reading, false, berlin, t0.AddMinutes(14), false)
        && WeatherRules.ShouldAsk(reading, false, berlin, t0.AddMinutes(15), false) && WeatherRules.ShouldAsk(reading, false, potsdam, t0.AddMinutes(1), false)
        && WeatherRules.ShouldAsk(reading, false, berlin, t0.AddMinutes(1), true), "14 min: no; 15 min: yes; another place: yes; the hourly timer: yes");
    Result("rules: rain and frost on the glass thin the clouds (as on the Mac)", new WeatherNow(0.9, WeatherKind.Rain, null).DrawnIn(1).Cloud == 0.2
        && new WeatherNow(0.9, WeatherKind.Snow, null).DrawnIn(1).Cloud == 0.3 && new WeatherNow(0.9, WeatherKind.Rain, null).DrawnIn(0).Cloud == 0.9
        && new WeatherNow(0.1, WeatherKind.Rain, null).DrawnIn(1).Cloud == 0.1, "window: rain ≤ 0.2, frost ≤ 0.3; other scenes as they are");
    Result("rules: the weather by hand as on the Mac", WeatherNow.Manual("cloudy", 0).Cloud == 0.8 && WeatherNow.Manual("rain", 1) == new WeatherNow(0.9, WeatherKind.Rain, null)
        && WeatherNow.Manual("frost", 1).DrawnIn(1) == new WeatherNow(0.3, WeatherKind.Snow, null) && WeatherNow.Manual("rain", 0) == new WeatherNow(0.8, WeatherKind.Clear, null),
        "clear 0, cloudy 0.8, rain 0.9 → 0.2 in the window, frost 0.7 → 0.3, rain elsewhere cloudy");
}

// ---------------- stage 4 and the Mac's update 1.4: the shader's numbers, the same as the Mac's ----------------
{
    using var gz = new System.IO.Compression.GZipStream(File.OpenRead(Path.Combine(here, "lighting.json.gz")), System.IO.Compression.CompressionMode.Decompress);
    using var doc = System.Text.Json.JsonDocument.Parse(gz);
    int states = 0, off = 0, newer = 0, newYear = 0; double worst = 0; string worstAt = "", firstOff = "";
    foreach (var item in doc.RootElement.EnumerateArray())
    {
        var name = item.GetProperty("name").GetString()!;
        var i = item.GetProperty("input");
        var c = i.GetProperty("custom");
        (double, double)? shade = c.GetProperty("shade").ValueKind == System.Text.Json.JsonValueKind.Object
            ? (c.GetProperty("shade").GetProperty("x").GetDouble(), c.GetProperty("shade").GetProperty("y").GetDouble()) : null;
        var m = i.GetProperty("motion");
        double Opt(System.Text.Json.JsonElement e, string k, double otherwise) => e.TryGetProperty(k, out var v) ? v.GetDouble() : otherwise;
        // the motion of the Mac's update 1.4 (the window and the blinds); the older states have none of it
        bool moving = m.TryGetProperty("moving", out var mv) && mv.GetBoolean();
        var f = new WallFrameInput
        {
            Ms = i.GetProperty("ms").GetDouble(), Minutes = i.GetProperty("minutes").GetDouble(), Lat = i.GetProperty("lat").GetDouble(), Lng = i.GetProperty("lng").GetDouble(),
            Scene = i.GetProperty("scene").GetInt32(), Wall = i.GetProperty("wall").GetInt32(),
            Custom = new CustomWall(c.GetProperty("L").GetDouble(), c.GetProperty("x").GetDouble(), c.GetProperty("y").GetDouble(), c.GetProperty("k").GetDouble(), c.GetProperty("rough").GetDouble(), shade),
            WinPlant = i.GetProperty("winPlant").GetInt32(), Cloud = i.GetProperty("cloud").GetDouble(), Weather = i.GetProperty("weather").GetInt32(),
            Width = i.GetProperty("width").GetInt32(), Height = i.GetProperty("height").GetInt32(), Mirror = i.GetProperty("mirror").GetBoolean(),
            Motion = new Motion(m.GetProperty("t").GetDouble(), m.GetProperty("wind").GetDouble(), m.GetProperty("windLeaves").GetDouble(),
                moving, Opt(m, "windMs", 0), Opt(m, "leafT", 0), Opt(m, "wt", -1)),
        };
        var u = WallLighting.Uniforms(f);
        var s = item.GetProperty("uniforms");
        double[] A(string k) => s.GetProperty(k).ValueKind == System.Text.Json.JsonValueKind.Array ? s.GetProperty(k).EnumerateArray().Select(x => x.GetDouble()).ToArray() : new[] { s.GetProperty(k).GetDouble() };
        bool bad = false;
        void Bad(string what) { bad = true; if (firstOff == "") firstOff = $"{name}: {what}"; }
        void Near(string what, double cs, double swift)
        {
            double d = Math.Abs(cs - swift) / Math.Max(1, Math.Abs(swift));
            if (d > worst) { worst = d; worstAt = $"{name} {what} {cs:R} vs {swift:R}"; }
            if (d > 1e-9 || double.IsNaN(d)) Bad($"{what} {cs:R} vs {swift:R}");
        }
        var pairs = new List<(string name, double[] cs, double[] swift)>
        {
            ("res", u.Res, A("res")), ("wallH", new[] { u.WallH }, A("wallH")), ("tex", new[] { u.Tex }, A("tex")), ("src", new[] { u.Src }, A("src")),
            ("corner", new[] { u.Corner }, A("corner")), ("phase", new[] { u.Phase }, A("phase")), ("calm", new[] { u.Calm }, A("calm")), ("depth", u.Depth, A("depth")),
            ("wt", new[] { u.WT }, A("wt")), ("plantRect", u.PlantRect, A("plantRect")), ("l1", u.L1, A("l1")), ("rough", new[] { u.Rough }, A("rough")),
            ("c1", u.C1, A("c1")), ("frostBottom", new[] { u.FrostBottom }, A("frostBottom")), ("win1", u.Win1, A("win1")), ("wall", u.WallLin, A("wall")),
            ("scene", new double[] { u.Scene }, A("scene")), ("amb", u.Amb, A("amb")), ("layers", new double[] { u.Layers }, A("layers")),
            ("weather", new double[] { u.Weather }, A("weather")), ("t", new[] { u.T }, A("t")), ("wind", new[] { u.Wind }, A("wind")),
            ("windLeaves", new[] { u.WindLeaves }, A("windLeaves")), ("sunDegrees", new[] { u.SunDegrees }, A("sunDegrees")),
        };
        // the Mac's update 1.4: the new uniforms, the plant in the wind, the Tree's shadow key, all numbers in the shader's order
        bool v14 = s.TryGetProperty("phaseDay", out _);
        if (v14)
        {
            pairs.Add(("phaseDay", new[] { u.PhaseDay }, A("phaseDay"))); pairs.Add(("glassNight", new[] { u.GlassNight }, A("glassNight")));
            pairs.Add(("rainbow", new[] { u.Rainbow }, A("rainbow"))); pairs.Add(("all", u.All, A("all")));
            if (s.GetProperty("moving").GetBoolean() != u.Moving) Bad("moving");
            if (s.GetProperty("readsPlant").GetBoolean() != u.ReadsPlant) Bad("readsPlant");
            if (s.GetProperty("readsTree").GetBoolean() != u.ReadsTree) Bad("readsTree");
            var lv = s.GetProperty("leaves");
            if ((lv.ValueKind == System.Text.Json.JsonValueKind.Object) != (u.Leaves != null)) Bad("leaves: one has them, the other not");
            else if (u.Leaves is { } lp)
            {
                if (lv.GetProperty("plant").GetInt32() != lp.Plant || lv.GetProperty("scene").GetInt32() != lp.Scene) Bad("leaves: plant or scene");
                Near("leaves.ms", lp.Ms, lv.GetProperty("ms").GetDouble()); Near("leaves.t", lp.T, lv.GetProperty("t").GetDouble());
            }
            var tr = s.GetProperty("tree");
            if ((tr.ValueKind == System.Text.Json.JsonValueKind.Object) != (u.Tree != null)) Bad("tree: one has it, the other not");
            else if (u.Tree is { } tk)
            {
                Near("tree.offX", tk.OffX, tr.GetProperty("offX").GetDouble()); Near("tree.offY", tk.OffY, tr.GetProperty("offY").GetDouble());
                Near("tree.k", tk.K, tr.GetProperty("k").GetDouble()); Near("tree.t", tk.T, tr.GetProperty("t").GetDouble());
                Near("tree.wind", tk.Wind, tr.GetProperty("wind").GetDouble());
            }
        }
        // the Mac's update 1.5: the moon, the morning, the Holiday Tree's place, which New Year pictures the frame reads
        if (s.TryGetProperty("moon", out _))
        {
            pairs.Add(("moon", u.Moon, A("moon"))); pairs.Add(("morning", new[] { u.Morning }, A("morning")));
            pairs.Add(("xmasRect", u.XmasRect, A("xmasRect")));
            if (s.GetProperty("readsXmas").GetBoolean() != u.ReadsXmas) Bad("readsXmas");
            if (s.GetProperty("readsSnow").GetBoolean() != u.ReadsSnow) Bad("readsSnow");
            if (name.StartsWith("v15-")) newYear++;
        }
        if (s.GetProperty("mirror").GetBoolean() != u.Mirror) Bad("mirror");
        if (s.GetProperty("plant").GetString()!.Replace("(", "").Replace(")", "").ToLowerInvariant() != u.Plant.ToString().ToLowerInvariant()) Bad($"plant {u.Plant}");   // Swift: photo(5)
        foreach (var (pname, cs, swift) in pairs)
        {
            if (cs.Length != swift.Length) { Bad($"{pname}: {cs.Length} numbers vs {swift.Length}"); continue; }
            for (int k = 0; k < cs.Length; k++) Near($"{pname}[{k}]", cs[k], swift[k]);
        }
        states++;
        if (name.StartsWith("v14-")) newer++;
        if (bad) off++;
    }
    Result("the shader's numbers are the Mac's (Swift) for every state", states > 1000 && newer > 250 && newYear > 250 && off == 0,
        $"{states} states (the 119 compared on the screen, 624 more moments, places, walls, motions, and {newer} of the Mac's update 1.4: the four new scenes, " +
        $"the Tree rustling, the window and the blinds in motion; {newYear} of the Mac's update 1.5: the New Year collection), {off} differ{(off > 0 ? $", first: {firstOff}" : "")}; largest difference {worst:E1} ({worstAt})");
}

// ---------------- the Mac's update 1.4: the motion's clocks frame by frame, as the Mac's Swift runs them ----------------
{
    using var gz = new System.IO.Compression.GZipStream(File.OpenRead(Path.Combine(here, "motion.json.gz")), System.IO.Compression.CompressionMode.Decompress);
    using var doc = System.Text.Json.JsonDocument.Parse(gz);
    var lines = new List<string>(); bool allOk = true;
    foreach (var cl in doc.RootElement.GetProperty("clocks").EnumerateArray())
    {
        var name = cl.GetProperty("name").GetString()!;
        int scene = cl.GetProperty("scene").GetInt32();
        var st = cl.GetProperty("start");
        var kind = MotionClock.KindFor(scene);
        var clock = new MotionClock(kind, st.GetProperty("now").GetDouble(), st.GetProperty("windMs").GetDouble(), st.GetProperty("basePhase").GetDouble());
        int frames = 0, off = 0, fades = 0; double worst = 0; string first = "";
        bool Same(Motion cs, System.Text.Json.JsonElement swift, out string what)
        {
            what = "";
            var pairs = new (string n, double a, double b)[]
            {
                ("t", cs.T, swift.GetProperty("t").GetDouble()), ("wind", cs.Wind, swift.GetProperty("wind").GetDouble()),
                ("windLeaves", cs.WindLeaves, swift.GetProperty("windLeaves").GetDouble()), ("windMs", cs.WindMs, swift.GetProperty("windMs").GetDouble()),
                ("leafT", cs.LeafT, swift.GetProperty("leafT").GetDouble()), ("wt", cs.Wt, swift.GetProperty("wt").GetDouble()),
            };
            bool ok = cs.Moving == swift.GetProperty("moving").GetBoolean();
            if (!ok) what = "moving";
            foreach (var (n, a, b) in pairs)
            {
                double d = Math.Abs(a - b) / Math.Max(1, Math.Abs(b));
                worst = Math.Max(worst, d);
                if (d > 1e-9 || double.IsNaN(d)) { ok = false; what = $"{n} {a:R} vs {b:R}"; }
            }
            return ok;
        }
        foreach (var fr in cl.GetProperty("frames").EnumerateArray())
        {
            var got = clock.Frame(fr.GetProperty("now").GetDouble(), fr.GetProperty("windMs").GetDouble(), fr.GetProperty("basePhase").GetDouble());
            var want = fr.GetProperty("frame");
            bool ok = Same(got.Motion, want.GetProperty("motion"), out var what);
            var wf = want.GetProperty("from");
            if ((wf.ValueKind == System.Text.Json.JsonValueKind.Object) != (got.From != null)) { ok = false; what = "crossfade: one mixes, the other not"; }
            else if (got.From is { } from)
            {
                fades++;
                if (!Same(from, wf, out var w2)) { ok = false; what = "from: " + w2; }
                if (Math.Abs(got.Mix - want.GetProperty("mix").GetDouble()) > 1e-9) { ok = false; what = $"mix {got.Mix:R}"; }
            }
            frames++;
            if (!ok) { off++; if (first == "") first = $"frame {frames}: {what}"; }
        }
        allOk &= off == 0 && frames > 0;
        lines.Add($"{name} ({kind}): {frames} frames, {fades} mixed, {off} differ{(first != "" ? " (" + first + ")" : "")}, largest difference {worst:E1}");
    }
    Result("motion (the Mac's update 1.4): the clocks of the dapples, the water, the Tree, the window and the blinds are the Mac's frame by frame", allOk, string.Join("; ", lines));

    var tree = doc.RootElement.GetProperty("windTree").EnumerateArray().Select(p => (ms: p[0].GetDouble(), v: p[1].GetDouble())).ToList();
    var scale = doc.RootElement.GetProperty("scale").EnumerateArray().Select(p => (ms: p[0].GetDouble(), a: p[1].GetDouble(), amp: p[2].GetDouble())).ToList();
    bool treeOk = tree.All(p => Math.Abs(Wind.Tree(p.ms) - p.v) < 1e-12)
        && scale.All(p => Math.Abs(WindowLeaves.Scale(p.ms).A - p.a) < 1e-12 && Math.Abs(WindowLeaves.Scale(p.ms).Amp - p.amp) < 1e-12);
    Result("motion (the Mac's update 1.4): the Tree's rustle from the wind, and the plants' wind scale", treeOk,
        string.Join(", ", tree.Select(p => $"{p.ms:0.#} m/s → {Wind.Tree(p.ms):0.###}")) + $" (should be {string.Join(", ", tree.Select(p => p.v.ToString("0.###", inv)))})");
    bool kinds = MotionClock.KindFor(0) == MotionClock.Kind.Leaves && MotionClock.KindFor(3) == MotionClock.Kind.Water && MotionClock.KindFor(7) == MotionClock.Kind.Tree
        && MotionClock.KindFor(1) == MotionClock.Kind.Window && MotionClock.KindFor(2) == MotionClock.Kind.Window && MotionClock.KindFor(4) == MotionClock.Kind.Leaves;
    bool moves = Scenes.All.Where(WallLighting.Moves).SequenceEqual(new[] { 0, 1, 2, 3, 7 });
    bool mirrors = Scenes.All.Where(Scenes.Mirrors).SequenceEqual(new[] { 1, 2, 6, 7, 8, 9, 11 });
    bool known = Scenes.All.All(Scenes.IsKnown) && !Scenes.IsKnown(5) && !Scenes.IsKnown(13) && !Scenes.IsKnown(99) && !Scenes.IsKnown(-1)
        && Scenes.Index(8) == 7 && Scenes.Index(12) == 11;
    // the Mac's update 1.5: the New Year row, the scenes that draw their own wall
    bool newYear = Scenes.NewYear.SequenceEqual(new[] { 9, 10, 11, 12 }) && Scenes.All.Where(Scenes.OwnsItsWall).SequenceEqual(new[] { 11, 12 });
    Result("scenes (the Mac's updates 1.4 and 1.5): which move, which mirror, which numbers are scenes, the New Year row", kinds && moves && mirrors && known && newYear,
        $"move: {string.Join(" ", Scenes.All.Where(WallLighting.Moves))}; mirror with Light from: {string.Join(" ", Scenes.All.Where(Scenes.Mirrors))}; scenes {string.Join(" ", Scenes.All)} (5 free); New Year {string.Join(" ", Scenes.NewYear)}, own wall {string.Join(" ", Scenes.All.Where(Scenes.OwnsItsWall))}");
}

// ---------------- the Mac's update 1.4: the window's plant in the wind (WindowLeaves), as the Mac's Swift poses it ----------------
{
    using var gz = new System.IO.Compression.GZipStream(File.OpenRead(Path.Combine(here, "leaves.json.gz")), System.IO.Compression.CompressionMode.Decompress);
    using var doc = System.Text.Json.JsonDocument.Parse(gz);
    float[] F(System.Text.Json.JsonElement e) => e.EnumerateArray().Select(x => (float)x.GetDouble()).ToArray();
    // a float of the Mac's against ours: the same up to a step or two of float (the two systems' sin and cos may differ in the last bit)
    (int off, double worst) Compare(float[] cs, float[] swift)
    {
        if (cs.Length != swift.Length) return (Math.Max(cs.Length, swift.Length), double.PositiveInfinity);
        int off = 0; double worst = 0;
        for (int k = 0; k < cs.Length; k++)
        {
            double d = Math.Abs((double)cs[k] - swift[k]) / Math.Max(1, Math.Abs((double)swift[k]));
            if (double.IsNaN(d)) d = double.PositiveInfinity;
            worst = Math.Max(worst, d);
            if (d > 1e-4) off++;
        }
        return (off, worst);
    }
    var root = doc.RootElement;
    var (pOff, pWorst) = Compare(WindowLeaves.LeafProfile, F(root.GetProperty("profile")));
    Result("plant in the wind: the leaf's outline is the Mac's", pOff == 0 && WindowLeaves.LeafProfile.Length == 257, $"257 numbers, {pOff} differ, largest difference {pWorst:E1}");
    foreach (var r in root.GetProperty("rigs").EnumerateArray())
    {
        int plant = r.GetProperty("plant").GetInt32();
        var rig = WindowLeaves.Rig.FromResource(plant);
        bool shape = rig.W == r.GetProperty("w").GetDouble() && rig.H == r.GetProperty("h").GetDouble() && rig.Count == r.GetProperty("count").GetInt32();
        int placeOff = 0, layer = 0;
        foreach (var p in r.GetProperty("places").EnumerateArray()) placeOff += Compare(WindowLeaves.Place(plant, rig, layer++), F(p)).off;
        int poses = 0, off = 0; double worst = 0; float[]? second = null; (double t, double ms, double seed) secondAt = default;
        foreach (var p in r.GetProperty("poses").EnumerateArray())
        {
            double t = p.GetProperty("t").GetDouble(), ms = p.GetProperty("ms").GetDouble(), seed = p.GetProperty("seed").GetDouble();
            var got = rig.Pose(t, ms, seed);
            var (o, w) = Compare(got, F(p.GetProperty("data")));
            off += o; worst = Math.Max(worst, w); poses++;
            if (poses == 2) { second = got; secondAt = (t, ms, seed); }
        }
        // the memos only spare work: a fresh rig asked once gives the very same numbers as one asked frame after frame
        var fresh = WindowLeaves.Rig.FromResource(plant).Pose(secondAt.t, secondAt.ms, secondAt.seed);
        bool memoSame = second != null && fresh.SequenceEqual(second);
        Result($"plant in the wind: plant {plant}'s pieces are posed as on the Mac", shape && placeOff == 0 && off == 0 && poses > 0 && memoSame,
            $"{rig.W}×{rig.H} px, {rig.Count} pieces, {poses} poses (moments, winds, layers), {off} numbers differ, largest difference {worst:E1}; the three layers' places {(placeOff == 0 ? "the same" : "DIFFER")}; " +
            $"a fresh rig {(memoSame ? "gives the same numbers" : "gives OTHER numbers")}");
    }
    {
        var memos = new WindowLeaves.Memos();
        int poses = 0, off = 0, shapes = 0; double worst = 0; bool memoSame = true;
        foreach (var p in root.GetProperty("ficus").EnumerateArray())
        {
            double t = p.GetProperty("t").GetDouble(), ms = p.GetProperty("ms").GetDouble();
            var got = WindowLeaves.Ficus(t, ms, memos);
            var (o, w) = Compare(got, F(p.GetProperty("data")));
            off += o; worst = Math.Max(worst, w); poses++; shapes = got.Length / WindowLeaves.FicusStride;
            if (poses == 2) memoSame = WindowLeaves.Ficus(t, ms, new WindowLeaves.Memos()).SequenceEqual(got);
        }
        Result("plant in the wind: the drawn ficus is posed as on the Mac", poses > 0 && off == 0 && memoSame,
            $"{poses} poses of {shapes} strokes and leaves, {off} numbers differ, largest difference {worst:E1}; without the memos {(memoSame ? "the same numbers" : "OTHER numbers")}");
    }
}

// ---------------- stage 4: the motion's clock for a day and a week (tools/check-motion.swift, part 2) ----------------
{
    ulong seed = 7;
    ulong Next() { seed += 0x9E3779B97F4A7C15; var z = seed; z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) * 0x94D049BB133111EB; return z ^ (z >> 31); }
    double PhaseAt(double now) => WallLighting.Phase(Math.Floor(now / 300) * 5 % 1440);
    // the Tree's rustle and the window's motion (the Mac's update 1.4) are kept as the dapples are
    foreach (var (name, kind) in new[] { ("dapples'", MotionClock.Kind.Leaves), ("water's", MotionClock.Kind.Water), ("Tree's", MotionClock.Kind.Tree), ("window's", MotionClock.Kind.Window) })
    foreach (var days in new[] { 1.0, 7 })
    {
        seed = 7;
        double wind = 4;
        var clock = new MotionClock(kind, 0, wind, PhaseAt(0));
        double maxT = 0, maxJump = 0, lastRate = 0, maxWt = 0, maxLeafStep = 0, lastLeafT = 0; int fades = 0; bool fading = false; float? lastPh = null;
        long steps = (long)(days * 86400 * 30);
        for (long i = 0; i <= steps; i++)
        {
            double now = i / 30.0;
            if (i % (3600 * 30) == 0 && i > 0) wind = Next() % 151 / 10.0;
            var fr = clock.Frame(now, wind, PhaseAt(now));
            maxT = Math.Max(maxT, Math.Max(fr.Motion.T, fr.From?.T ?? 0));
            if (kind == MotionClock.Kind.Window)
            {
                // the rain's slow clock stays small; the leaves' own clock runs on with real time, never started again
                maxWt = Math.Max(maxWt, Math.Max(fr.Motion.Wt, fr.From?.Wt ?? 0));
                if (i > 0) maxLeafStep = Math.Max(maxLeafStep, Math.Abs(fr.Motion.LeafT - lastLeafT - 1 / 30.0));
                lastLeafT = fr.Motion.LeafT;
            }
            if (fr.From != null && !fading) fades++;
            fading = fr.From != null;
            if (kind == MotionClock.Kind.Water)
            {
                float ph = (float)PhaseAt(now) + (float)fr.Motion.T * (0.05f + 2.25f * (float)fr.Motion.Wind);
                if (lastPh is { } lp)
                {
                    double dph = (double)(ph - lp) % (2 * Math.PI);
                    if (dph > Math.PI) dph -= 2 * Math.PI; if (dph < -Math.PI) dph += 2 * Math.PI;
                    double expected = MotionClock.Rate(fr.Motion.Wind) / 30;
                    maxJump = Math.Max(maxJump, Math.Abs(dph - expected) / Math.Max(lastRate / 30, expected));
                }
                lastPh = ph; lastRate = MotionClock.Rate(fr.Motion.Wind);
            }
        }
        string span = days == 1 ? "a day" : "a week";
        if (kind == MotionClock.Kind.Water)
            Result($"motion: the water's clock runs {span} without a jump", maxT < 2 * Math.PI / 0.05 + 1 && maxJump < 0.02,
                $"wind changing every hour (0–15 m/s), uPhase every 5 min: largest uT {maxT:F1} s (never more than one turn), largest step off the expected one {100 * maxJump:F4} % of a step");
        else if (kind == MotionClock.Kind.Window)
            Result($"motion: the window's clock runs {span} and stays small", maxT <= MotionClock.LeavesSpan + MotionClock.Crossfade + 1 && fades > 0
                && maxWt < MotionClock.WtLimit + 1 && maxLeafStep < 1e-6,
                $"largest uT {maxT:F1} s, {fades} crossfades; the rain's slow clock at most {maxWt:F2} (set back past {MotionClock.WtLimit:F0}); the leaves' clock off its 1/30 s steps by {maxLeafStep:E1} s at most");
        else
            Result($"motion: the {name} clock runs {span} and stays small", maxT <= MotionClock.LeavesSpan + MotionClock.Crossfade + 1 && fades > 0,
                $"largest uT {maxT:F1} s (a new clock every {MotionClock.LeavesSpan / 60:F0} min and with every new wind); {fades} crossfades");
    }
    // the still picture stays the approved one: Animation off means no motion at all
    var still = WallLighting.Uniforms(new WallFrameInput { Ms = 1_781_949_600_000, Minutes = 780, Scene = 0, Width = 2160, Height = 1350 });
    Result("motion: off, the frame is the still one", still.T == 0 && still.Wind == 0 && still.WindLeaves == 0, "uT 0, uWind 0, uWindLeaves 0");
    // the water's first moving frame is exactly the still one (the clock lands on the still phase)
    var wc = new MotionClock(MotionClock.Kind.Water, 100, 4, WallLighting.Phase(780));
    var w0 = wc.Frame(100, 4, WallLighting.Phase(780));
    Result("motion: the water starts from the still picture", Math.Abs(w0.Motion.T) < 1e-9, $"first uT {w0.Motion.T:E1}");
}

// ---------------- stage 4: frames exactly 30 or 15 a second on any screen ----------------
{
    var lines = new List<string>(); bool ok = true;
    foreach (var hz in new[] { 60.0, 75, 90, 120, 144, 165, 240, 48 })
    foreach (var fps in new[] { 30, 15 })
    {
        var slots = new FrameSlots();
        int n = 0; double secs = 600;
        for (long k = 0; k < (long)(secs * hz); k++) if (slots.Due(k / hz, fps, 1 / hz)) n++;
        double rate = n / secs;
        bool good = Math.Abs(rate - fps) <= (hz < 2 * fps ? 0.5 : 0.01) && slots.Skipped == 0;
        ok &= hz < fps || good;
        lines.Add($"{hz:F0} Hz → {rate:F3}");
    }
    // a screen whose rate changes (variable refresh): 144 Hz, then 60, then 100
    var vr = new FrameSlots(); int vn = 0; double t = 0;
    foreach (var (hz, secs) in new[] { (144.0, 200.0), (60.0, 200.0), (100.0, 200.0) })
        for (long k = 0; k < (long)(secs * hz); k++) { t += 1 / hz; if (vr.Due(t, 30, 1 / hz)) vn++; }
    lines.Add($"144→60→100 Hz → {vn / 600.0:F3}");
    ok &= Math.Abs(vn / 600.0 - 30) < 0.05;
    // the drawing held up for 100 ms: the frames it missed are counted, the rate goes on
    var held = new FrameSlots(); int hn = 0;
    for (long k = 0; k < 60 * 60; k++) { double at = k / 60.0 + (k >= 600 && k < 606 ? 0.1 : 0); if (k >= 600 && k < 606) continue; if (held.Due(at, 30, 1 / 60.0)) hn++; }
    lines.Add($"held up 100 ms: {held.Skipped} skipped");
    ok &= held.Skipped >= 2 && held.Skipped <= 4;
    Result("motion: exactly 30 (mains) or 15 (battery) frames a second whatever the screen's rate", ok, string.Join("; ", lines));
}

File.WriteAllText(Path.Combine(outDir, "report.md"), report.ToString());
Console.WriteLine(failed == 0 ? "all passed" : $"{failed} failed");
return failed == 0 ? 0 : 1;
