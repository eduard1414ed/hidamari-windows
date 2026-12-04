using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

// Windows 1.2 (stage 7, the Mac's 1.5): the New Year collection and the usage counter.
// - an update from the Store's 1.1.1 (its own bundle, built from tag windows-stage-6.1): the choices are kept and the
//   support window comes once;
// - the New Year row of the card, clicked as a person does: Snow and Frost dim the walls, close the own-wall picker,
//   keep the chosen wall;
// - a scene this version does not know (99) shows Dapples and does not make the file "broken";
// - the usage counter against a small server of the check's own (never the real one);
// - the time of one frame of each scene, and whether the card answers while the sun is dragged over Frost at night.
static partial class Check
{
    /// The Store's 1.1.1, signed for this run like the others (the workflow gives it; none: that part is N/A).
    static readonly string? oldBundle = Environment.GetEnvironmentVariable("HIDAMARI_CHECK_OLD_BUNDLE") is { Length: > 0 } ob ? Path.GetFullPath(ob) : null;

    static readonly int[] AllScenes = { 0, 1, 2, 3, 4, 6, 7, 8, 9, 10, 11, 12 };

    // ================= an update from the Store's 1.1.1 =================

    static void UpdateFrom111()
    {
        const string g = "package: update from 1.1.1";
        if (oldBundle == null || !File.Exists(oldBundle)) { Result(g, "an update from the Store's 1.1.1", "N/A", "no 1.1.1 bundle given (HIDAMARI_CHECK_OLD_BUNDLE)"); return; }
        // this runs before Setup: Windows 11's first sign-in screen (windows-11-arm) would cover the desktop, and the app
        // rightly pauses under it
        CloseFirstSignIn();
        Desk.MinimizeAll();
        Thread.Sleep(2000);
        Ps($"Get-AppxPackage -Name {PackageName} | Remove-AppxPackage");
        var (c1, o1) = Ps($"Add-AppxPackage -Path '{oldBundle}'");
        var old = Find();
        Result(g, "the Store's 1.1.1 installs", c1 == 0 && old != null && old.Version.StartsWith("1.1.1"), $"{old?.FullName ?? "not installed"}{(c1 == 0 ? "" : "; " + o1)}");
        if (old == null) return;
        familyName = old.FamilyName;
        try
        {
            // the person's choices in 1.1.1: the Tree, the umber wall, the palm; 1.1.1's support window already seen
            WriteSettings(new() { ["scene"] = 7, ["wall"] = 4, ["plant"] = 5, ["supportShownVersion"] = "1.1.1" });
            using (var r = Run.App(Alias, Path.Combine(outDir, "from-1.1.1-old"), env: SupportRule))
            {
                try
                {
                    var frame = r.Next("frame 1 (", TimeSpan.FromSeconds(180));
                    Thread.Sleep(3000);
                    var head = r.Lines().FirstOrDefault(x => x.Contains(" for Windows, pid ")) ?? "";
                    Pictures.Shot("package/from-1.1.1-before.png");
                    Result(g, "1.1.1 runs with the person's choices (the Tree, umber wall, the palm)", frame != null && head.Contains("Hidamari 1.1.1"), $"{head}; {frame ?? "no frame"}");
                }
                finally { Quit(r); }
            }
            var before = File.ReadAllText(SettingsFile);

            // the Store's update: the new bundle over the old one
            var sw = Stopwatch.StartNew();
            var (c2, o2) = Ps($"Add-AppxPackage -Path '{bundle}'");
            var now = Find();
            Result(g, "the new package installs over 1.1.1, as the Store's update does", c2 == 0 && now != null && now.Version != old.Version && now.FamilyName == old.FamilyName,
                $"{sw.Elapsed.TotalSeconds:F1} s; {old.Version} → {now?.Version ?? "none"}{(c2 == 0 ? "" : "; " + o2)}");
            if (now == null) return;

            using (var r = Run.App(Alias, Path.Combine(outDir, "from-1.1.1-new"), env: SupportRule))
            {
                try
                {
                    var frame = r.Next("frame 1 (", TimeSpan.FromSeconds(180));
                    var head = r.Lines().FirstOrDefault(x => x.Contains(" for Windows, pid ")) ?? "";
                    var shown = r.Next("support window shown (after an update)", TimeSpan.FromSeconds(60));
                    var l = SupportLayoutSeen(r);
                    Thread.Sleep(1000);
                    Pictures.Shot("package/from-1.1.1-after.png");
                    var after = Run.Read(SettingsFile);
                    var st = WallState(r)?.GetProperty("state");
                    bool same = SameChoices(before, after);
                    int? scene = st?.GetProperty("scene").GetInt32(), wall = st?.GetProperty("wall").GetInt32();
                    Result(g, "after the update: the new version draws the same scene and wall (the Tree, umber), the palm kept",
                        frame != null && head.Contains("Hidamari " + now.Version[..now.Version.LastIndexOf('.')]) && same && scene == 7 && wall == 4,
                        $"{head}; settings {(same ? "the same choices" : "changed")}; drawn: scene {scene?.ToString() ?? "?"}, wall {wall?.ToString() ?? "?"}");
                    Result(g, "after the update the support window opens by itself, and the new version is remembered",
                        shown != null && l != null && Shown(after) == AppVersion3(r), $"{shown ?? "not shown"}; supportShownVersion {Shown(after)}");
                    if (l != null) { Native.Click(l.At_("done")); r.Next("support window closed: ", TimeSpan.FromSeconds(10)); }
                }
                finally { Quit(r); }
            }
            using (var r = Run.App(Alias, Path.Combine(outDir, "from-1.1.1-again"), env: SupportRule))
            {
                try
                {
                    r.Next("frame 1 (", TimeSpan.FromSeconds(180));
                    Thread.Sleep(5000);
                    var lines = r.Lines().Where(x => x.Contains("support window")).ToList();
                    Result(g, "the next start: the support window does not come again", !lines.Any(x => x.Contains("window shown")),
                        lines.Count == 0 ? "no line about it" : string.Join(" / ", lines));
                }
                finally { Quit(r); }
            }
        }
        finally
        {
            // Install takes it from here: the package removed, the new one installed afresh
            familyName = null;
        }
    }

    // ================= the New Year row of the card =================

    static void NewYearCard()
    {
        const string g = "card: New Year";
        WriteSettings(new() { ["scene"] = 0, ["wall"] = 1 });
        using var run = StartApp("card-new-year", new() { ["HIDAMARI_RENDERER"] = "direct3d", ["HIDAMARI_CHECK_PNG"] = "none" });
        try
        {
            Clock(run, 12, 10);
            var (l, _) = OpenByIcon(run);
            if (l == null) { Command(run, new { @do = "open" }); l = LayoutAfter(run, DateTime.UtcNow.AddSeconds(-1), x => x.Open, 30); }
            if (l == null) { Result(g, "the card opens", false, "no layout"); return; }
            l = SettledLayout(run) ?? l;
            Pictures.Crop(Pictures.Shot(null), l.Window, "card/new-year-row.png");
            var heading = l.Str("newYearHeading");
            bool rowOk = l.Has("newYearHeading") && l.Has("newYearFilm") && new[] { 9, 10, 11, 12 }.All(sc => l.Has($"scene{sc}"));
            Result(g, "the New Year row: its heading and its four frames", rowOk && heading == "❄︎ LIMITED NEW YEAR SERIES",
                $"heading \"{heading}\" ({l.Rect("newYearHeading")}); film {l.Rect("newYearFilm")}; picture card/new-year-row.png");

            // the own-wall picker open, then Snow chosen with a click: the picker closes, the walls dim, the wall is kept
            l = ClickCard(run, l, "own", until: x => x.Picker) ?? l;
            bool pickerWasOpen = l.Picker;
            var target = l.Has("scene11") ? l.Rect("scene11") : Rectangle.Empty;
            bool onScreen = target != Rectangle.Empty && ScreenRect.Contains(Desk.Center(target));
            if (onScreen) l = ClickCard(run, l, "scene11", until: x => x.Str("scene") == "11" && !x.Picker) ?? l;
            else Command(run, new { @do = "choose", type = "set", change = new { scene = 11 } });
            run.Next(x => x.Contains(" frame "), TimeSpan.FromSeconds(150));
            l = SettledLayout(run) ?? ReadLayout(run) ?? l;
            Pictures.Crop(Pictures.Shot(null), l.Window, "card/new-year-snow.png");
            var opacity = double.TryParse(l.Str("wallsOpacity"), NumberStyles.Float, CultureInfo.InvariantCulture, out var op) ? op : -1;
            Result(g, "Snow chosen with a click: the own-wall picker closes, the walls dim to 0.32, the chosen wall is kept",
                onScreen && pickerWasOpen && !l.Picker && l.Str("scene") == "11" && l.Is("wallsDimmed") && Math.Abs(opacity - 0.32) < 0.005 && l.Str("wall") == "1",
                $"picker before {pickerWasOpen}, after {l.Picker}; scene {l.Str("scene")}; walls dimmed {l.Is("wallsDimmed")}, opacity {l.Str("wallsOpacity")}; wall {l.Str("wall")}" +
                (onScreen ? "" : "; the Snow frame was not on the screen, chosen by command"));

            // a click on another wall does nothing while Snow is shown
            if (l.Has("wall3"))
            {
                run.Mark();
                Native.Click(l.At_("wall3"));
                Thread.Sleep(1500);
                var l2 = ReadLayout(run) ?? l;
                var chosen = run.Lines().Any(x => x.Contains("chosen") && x.Contains("wall"));
                Result(g, "while Snow is shown a click on a wall changes nothing", l2.Str("wall") == "1" && l2.Str("scene") == "11",
                    $"wall {l2.Str("wall")}, scene {l2.Str("scene")}{(chosen ? "; the journal noted a choice" : "")}");
            }

            // Frost at night: still dimmed; then the Holiday Tree: the walls come back, the wall as it was
            Clock(run, 22, 40);
            Command(run, new { @do = "choose", type = "set", change = new { scene = 12 } });
            run.Next(x => x.Contains(" frame "), TimeSpan.FromSeconds(150));
            l = SettledLayout(run) ?? l;
            Pictures.Crop(Pictures.Shot(null), l.Window, "card/new-year-frost-night.png");
            bool frostDim = l.Is("wallsDimmed");
            Clock(run, 17, 30);
            Command(run, new { @do = "choose", type = "set", change = new { scene = 9 } });
            run.Next(x => x.Contains(" frame "), TimeSpan.FromSeconds(150));
            l = SettledLayout(run) ?? l;
            Pictures.Crop(Pictures.Shot(null), l.Window, "card/new-year-holiday-tree.png");
            Result(g, "Frost dims the walls too; the Holiday Tree brings them back with the wall as it was",
                frostDim && !l.Is("wallsDimmed") && l.Str("wall") == "1" && l.Str("wallsOpacity") == "1",
                $"Frost dimmed {frostDim}; Holiday Tree: dimmed {l.Is("wallsDimmed")}, opacity {l.Str("wallsOpacity")}, wall {l.Str("wall")}");
            // no Animation row for the New Year scenes (the Mac's 1.5: they do not move)
            Result(g, "no Animation row for the New Year scenes", l.Str("animationRow") == "0", $"Animation row height {l.Str("animationRow")}");
            Esc();
        }
        finally { Command(run, new { @do = "realClock" }); Quit(run); WriteSettings(new()); }
    }

    // ================= a scene this version does not know =================

    static void UnknownScene()
    {
        const string g = "settings";
        WriteSettings(new() { ["scene"] = 99, ["wall"] = 2 });
        try { File.Delete(Path.Combine(DataFolder, "settings.broken.json")); } catch { }
        using var run = StartApp("unknown-scene");
        try
        {
            var said = run.Lines().FirstOrDefault(x => x.Contains("settings: scene 99 is not one this version knows"));
            var broken = run.Lines().FirstOrDefault(x => x.Contains("settings: the file is broken"));
            var st = WallState(run)?.GetProperty("state");
            int? scene = st?.GetProperty("scene").GetInt32(), wall = st?.GetProperty("wall").GetInt32();
            Result(g, "a scene this version does not know (99): Dapples, the rest kept, the file not taken for broken",
                said != null && broken == null && scene == 0 && wall == 2 && !File.Exists(Path.Combine(DataFolder, "settings.broken.json")),
                $"{said ?? "no line about scene 99"}; drawn: scene {scene?.ToString() ?? "?"}, wall {wall?.ToString() ?? "?"}{(broken != null ? "; but: " + broken : "")}");
        }
        finally { Quit(run); WriteSettings(new()); }
    }

    // ================= the usage counter =================

    /// A tiny web server of the check's own on this machine: answers 204, as Caddy does, and keeps what it was asked.
    sealed class PingServer : IDisposable
    {
        readonly TcpListener listener = new(IPAddress.Loopback, 0);
        public readonly List<(string line, Dictionary<string, string> headers)> Asked = new();
        public int Port => ((IPEndPoint)listener.LocalEndpoint).Port;
        public string Url => $"http://127.0.0.1:{Port}/windows/ping";
        public PingServer()
        {
            listener.Start();
            new Thread(() =>
            {
                while (true)
                {
                    TcpClient c;
                    try { c = listener.AcceptTcpClient(); } catch { return; }
                    try
                    {
                        using (c)
                        {
                            c.ReceiveTimeout = 5000;
                            var s = c.GetStream();
                            var buf = new byte[8192]; int n = 0;
                            while (n < buf.Length)
                            {
                                int k = s.Read(buf, n, buf.Length - n);
                                if (k <= 0) break;
                                n += k;
                                if (Encoding.ASCII.GetString(buf, 0, n).Contains("\r\n\r\n")) break;
                            }
                            var lines = Encoding.ASCII.GetString(buf, 0, n).Split("\r\n");
                            var h = lines.Skip(1).TakeWhile(x => x.Length > 0).Select(x => x.Split(':', 2))
                                .Where(p => p.Length == 2).GroupBy(p => p[0].Trim().ToLowerInvariant()).ToDictionary(x => x.Key, x => x.First()[1].Trim());
                            lock (Asked) Asked.Add((lines[0], h));
                            var answer = Encoding.ASCII.GetBytes("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n");
                            s.Write(answer, 0, answer.Length);
                        }
                    }
                    catch { }
                }
            }) { IsBackground = true }.Start();
        }
        public int Count { get { lock (Asked) return Asked.Count; } }
        public void Dispose() => listener.Stop();
    }

    static JsonObject SettingsNow() => JsonNode.Parse(File.ReadAllText(SettingsFile))!.AsObject();

    /// A line anywhere in the run's log (the counter asks at the start, often before the first frame StartApp waits for).
    static string? Anywhere(Run r, string text, TimeSpan timeout)
    {
        var sw = Stopwatch.StartNew();
        do
        {
            var l = r.Lines().FirstOrDefault(x => x.Contains(text));
            if (l != null) return l;
            Thread.Sleep(250);
        } while (sw.Elapsed < timeout);
        return null;
    }

    static void UsageCounter()
    {
        const string g = "usage counter";
        var today = DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        using var server = new PingServer();
        // a port nobody listens on: the network is not there yet
        int closed; { var t = new TcpListener(IPAddress.Loopback, 0); t.Start(); closed = ((IPEndPoint)t.LocalEndpoint).Port; t.Stop(); }
        Dictionary<string, string> Env(string url) => new() { ["HIDAMARI_RENDERER"] = "direct3d", ["HIDAMARI_CHECK_PNG"] = "none", ["HIDAMARI_PING_URL"] = url };

        // 1. the very first launch, without a network: not counted, the first-launch mark waits
        try { File.Delete(SettingsFile); } catch { }
        using (var r = StartApp("usage-first-no-network", Env($"http://127.0.0.1:{closed}/windows/ping")))
        {
            try
            {
                var not = Anywhere(r, "usage: not counted", TimeSpan.FromSeconds(40));
                Thread.Sleep(1500);
                Esc();
                Thread.Sleep(1000);
                var s = SettingsNow();
                Result(g, "the first launch without a network: not counted, the first-launch mark kept for later",
                    not != null && s["pingFirstPending"]?.GetValue<bool>() == true && s["pingDay"] == null, $"{not ?? "no line"}; settings: {s["pingFirstPending"]}, {s["pingDay"]}");
            }
            finally { Quit(r); }
        }

        // 2. the network is there: one request, with ?first=1, the version in the User-Agent and nothing else
        using (var r = StartApp("usage-first", Env(server.Url)))
        {
            try
            {
                var counted = Anywhere(r, "usage: counted for ", TimeSpan.FromSeconds(40));
                Thread.Sleep(1500);
                var s = SettingsNow();
                var (line, h) = server.Count > 0 ? server.Asked[0] : ("none", new Dictionary<string, string>());
                var ua = h.GetValueOrDefault("user-agent", "");
                var version = AppVersion3(r);
                Result(g, "next start with a network: one request, GET /windows/ping?first=1, the app's version in the User-Agent",
                    counted != null && server.Count == 1 && line == "GET /windows/ping?first=1 HTTP/1.1" && ua.StartsWith($"Hidamari/{version}") && ua.Contains("(Windows;"),
                    $"{counted ?? "no line"}; asked {server.Count}×: {line}; User-Agent \"{ua}\"");
                var extra = h.Keys.Except(new[] { "host", "user-agent", "connection", "accept-encoding", "accept", "traceparent" }).ToList();
                Result(g, "no cookie and nothing else that tells one computer from another", !h.ContainsKey("cookie") && extra.Count == 0,
                    $"headers: {string.Join(", ", h.Keys)}");
                Result(g, "the day is noted, the first-launch mark gone", s["pingDay"]?.GetValue<string>() == today && s["pingFirstPending"]?.GetValue<bool>() != true,
                    $"pingDay {s["pingDay"]}, pingFirstPending {s["pingFirstPending"]}");
            }
            finally { Quit(r); }
        }

        // 3. the same day again: nothing asked
        using (var r = StartApp("usage-same-day", Env(server.Url)))
        {
            try
            {
                Thread.Sleep(8000);
                Result(g, "started again the same day: not asked again", server.Count == 1 && !r.Lines().Any(x => x.Contains("usage: counted")),
                    $"asked {server.Count}× in all");
            }
            finally { Quit(r); }
        }

        // 4. the next day: asked again, without the first-launch mark
        var obj = SettingsNow();
        obj["pingDay"] = DateTime.Now.AddDays(-1).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        File.WriteAllText(SettingsFile, obj.ToJsonString());
        using (var r = StartApp("usage-next-day", Env(server.Url)))
        {
            try
            {
                var counted = Anywhere(r, "usage: counted for ", TimeSpan.FromSeconds(40));
                var line = server.Count > 1 ? server.Asked[1].line : "none";
                Result(g, "the next day: asked once more, without ?first=1", counted != null && server.Count == 2 && line == "GET /windows/ping HTTP/1.1",
                    $"{counted ?? "no line"}; {line}");
            }
            finally { Quit(r); }
        }

        // 5. in check mode without an address of the check's own: never the real server
        WriteSettings(new());
        using (var r = StartApp("usage-check-mode"))
        {
            try
            {
                Thread.Sleep(3000);
                var said = r.Lines().FirstOrDefault(x => x.Contains("usage: "));
                Result(g, "the checks never ask the real server", said != null && said.Contains("not counted in check mode"), said ?? "no line");
            }
            finally { Quit(r); }
        }
    }

    // ================= the time of a frame, scene by scene =================

    static void FrameCost()
    {
        const string g = "frame cost";
        WriteSettings(new() { ["scene"] = 0, ["wall"] = 1 });
        using var run = StartApp("frame-cost", new() { ["HIDAMARI_RENDERER"] = "direct3d", ["HIDAMARI_CHECK_PNG"] = "none" });
        var rows = new List<Dictionary<string, object?>>();
        try
        {
            foreach (var sc in AllScenes)
                foreach (var (when, h, m) in new[] { ("day", 12, 10), ("night", 22, 40) })
                {
                    Clock(run, h, m);
                    run.Mark();
                    Command(run, new { @do = "choose", type = "set", change = new { scene = sc } });
                    run.Next("batch ", TimeSpan.FromSeconds(180));
                    var ms = new List<double>();
                    for (int i = 0; i < 3; i++)
                    {
                        run.Mark(); Run.Signal("Draw");
                        var b = run.Next("batch ", TimeSpan.FromSeconds(180));
                        if (b != null && Run.Number(b, "frames ready after ") is double v) ms.Add(v);
                    }
                    ms.Sort();
                    rows.Add(new() { ["scene"] = sc, ["when"] = when, ["ms"] = ms.Count > 0 ? ms[ms.Count / 2] : null, ["all"] = ms });
                }
            facts["frameCost"] = rows;
            facts["frameCostScreen"] = $"{ScreenRect.Width}x{ScreenRect.Height}";
            var text = string.Join("; ", rows.Select(r => $"{r["scene"]} {r["when"]} {r["ms"]} ms"));
            Result(g, "one frame of each scene, day and night, on the whole screen (Direct3D)", rows.All(r => r["ms"] != null), $"{ScreenRect.Width}x{ScreenRect.Height}: {text}");

            // Frost at night, the heaviest: the card open, the sun dragged for 12 s; the app must keep answering
            Clock(run, 22, 40);
            Command(run, new { @do = "choose", type = "set", change = new { scene = 12 } });
            run.Next("batch ", TimeSpan.FromSeconds(180));
            var (l, _) = OpenByIcon(run);
            l ??= ReadLayout(run);
            if (l == null || !l.Has("arc")) { Result(g, "the card answers while the sun is dragged over Frost at night", false, "the card did not open"); return; }
            var a = l.At_("arc", 0.15, 0.5); var b2 = l.At_("arc", 0.85, 0.5);
            var replies = new List<double>();
            int from = run.Lines().Length;
            var drag = new Thread(() =>
            {
                Native.Down(a);
                var sw = Stopwatch.StartNew();
                while (sw.Elapsed < TimeSpan.FromSeconds(12))
                {
                    double t = (Math.Sin(sw.Elapsed.TotalSeconds * 1.2) + 1) / 2;
                    Native.MoveTo(new Point((int)(a.X + (b2.X - a.X) * t), a.Y));
                    Thread.Sleep(16);
                }
                Native.Up();
            });
            drag.Start();
            Thread.Sleep(1000);
            for (int i = 0; i < 8; i++)
            {
                var sw = Stopwatch.StartNew();
                var reply = Command(run, new { @do = "motion" });
                replies.Add(reply == "no reply" ? 90000 : Math.Round(sw.Elapsed.TotalMilliseconds));
                Thread.Sleep(700);
            }
            drag.Join();
            var frames = run.Lines().Skip(from).Count(x => x.Contains("(the sun is dragged)"));
            facts["frostDrag"] = new { replies, frames };
            // a command's answer goes through the app's own window thread, which also takes the card's messages:
            // a reply within a second means the card is not held up by the frames being drawn
            Result(g, "the card answers while the sun is dragged over Frost at night", replies.Max() < 1000,
                $"the app's answers took {string.Join(", ", replies)} ms; {frames} frames drawn while dragging");
            Esc();
        }
        finally { Command(run, new { @do = "realClock" }); Quit(run); WriteSettings(new()); }
    }
}
