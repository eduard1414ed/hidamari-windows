using System.Globalization;
using System.Net;

namespace Hidamari;

/// The usage counter (Windows 1.2.0; the site's Privacy line approved by Ed, 4 December 2026): once a day the app asks
/// hidamari.tsarionov.com/windows/ping, so Ed can count how many copies are in use, and on the very first launch it adds
/// ?first=1. Nothing else goes with it: no cookie, no number of the computer, only the User-Agent with the app's version
/// (the same as MET is asked with). The server answers 204 with nothing in it and keeps the time, the version and the
/// mark, not the address (site/hidamari.caddy in the Mac app's repository).
///
/// The day is the computer's own day. A ping that does not go through (no network yet) is tried again at the next look
/// an hour later, until one goes through that day; never more than one a day goes through. In check mode the real address
/// is never asked: only the address a check gives (HIDAMARI_PING_URL), or none.
sealed class UsagePing
{
    public const string RealUrl = "https://hidamari.tsarionov.com/windows/ping";
    static readonly HttpClient http = MakeClient();
    readonly Settings settings;
    readonly Action save;
    readonly string? url;
    bool busy;

    public UsagePing(Settings settings, Action save, bool check)
    {
        this.settings = settings;
        this.save = save;
        url = check ? Environment.GetEnvironmentVariable("HIDAMARI_PING_URL") : RealUrl;
        if (url == null) Log.Write("usage: not counted in check mode (no HIDAMARI_PING_URL)");
    }

    static HttpClient MakeClient()
    {
        var h = new HttpClient(new SocketsHttpHandler
        {
            AllowAutoRedirect = false,
            UseCookies = false,
            PooledConnectionLifetime = TimeSpan.FromMinutes(5),
        }) { Timeout = TimeSpan.FromSeconds(30) };
        h.DefaultRequestHeaders.UserAgent.ParseAdd(MetSource.UserAgent);
        return h;
    }

    static string Today() => DateTime.Now.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);

    /// Counts this day if it is not counted yet. Call on the UI thread (it writes the settings).
    public async Task Maybe(string why)
    {
        if (url == null || busy) return;
        var today = Today();
        if (settings.PingDay == today) return;
        busy = true;
        var first = settings.PingFirstPending;
        try
        {
            using var r = await http.GetAsync(first ? url + "?first=1" : url, HttpCompletionOption.ResponseHeadersRead);
            int status = (int)r.StatusCode;
            if (status is >= 200 and < 300)
            {
                settings.PingDay = today;
                if (first) settings.PingFirstPending = false;
                save();
                Log.Write($"usage: counted for {today}{(first ? ", the first launch" : "")} ({status}, {why})");
            }
            else Log.Write($"usage: the server answered {status}; tried again within the hour ({why})");
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or WebException)
        {
            Log.Write($"usage: not counted ({e.GetType().Name}: {e.Message.Split('\n')[0]}); tried again within the hour ({why})");
        }
        finally { busy = false; }
    }
}
