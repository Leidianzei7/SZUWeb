using System.Net;
using System.Reflection;
using System.Text.Json;
using SZUWeb.Core;

static class Program
{
    static void Check(bool value, string label)
    {
        if (!value) throw new Exception("Failed: " + label);
    }

    record Vector(string content, string key, string expected);
    static void Vectors()
    {
        using var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("srun-vectors.json")!;
        foreach (var v in JsonSerializer.Deserialize<Vector[]>(stream)!)
            Check(SrunCrypto.Encode(v.content, v.key) == v.expected, "shared xEncode vector");
        const string info = """{"username":"demo","password":"\"深😀/\\","ip":"192.0.2.8","acid":"2","enc_ver":"srun_bx1"}""";
        Check(SrunCrypto.Info("demo", "\"深😀/\\", "192.0.2.8", "2") == info, "UTF-8 info");
        Check(SrunCrypto.Sha1("abc") == "a9993e364706816aba3e25717850c26c9cd0d89d", "SHA1");
        var signed = SrunCrypto.Sign("demo", "what do ya want for nothing?", "192.0.2.8", "1", "Jefe");
        Check(signed.Password == "{MD5}750c783e6ab0b503eaa86e310a5db738", "RFC 2202");
    }

    static Dictionary<string, string> Query(Uri uri) => uri.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries)
        .Select(s => s.Split('=', 2)).ToDictionary(q => q[0], q => Uri.UnescapeDataString(q[1]));

    sealed class Handler(Func<Uri, HttpResponseMessage> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct) =>
            Task.FromResult(respond(request.RequestUri!));
    }
    static HttpResponseMessage Reply(string body) => new(HttpStatusCode.OK) { Content = new StringContent(body) };
    static Portal Mock(Func<Uri, HttpResponseMessage> reply, bool online = true) =>
        new(new Handler(reply), _ => Task.FromResult(online), (_, _) => Task.CompletedTask);

    static async Task Login()
    {
        var creds = new Credentials("demo@dx", "mock +/&=深");
        bool posted = false;
        using var srun = Mock(uri =>
        {
            if (uri.AbsolutePath == "/") return new(HttpStatusCode.Found) { Headers = { Location = new Uri("/portal?ac_id=2", UriKind.Relative) } };
            if (uri.AbsolutePath.EndsWith("get_challenge")) return Reply("""_({"error":"ok","challenge":"demo","client_ip":"192.0.2.8"})""");
            var q = Query(uri);
            var signed = SrunCrypto.Sign(creds.Account, creds.Password, "192.0.2.8", "2", "demo");
            Check(uri.Host == "net.szu.edu.cn" && q["ac_id"] == "2" && q["username"] == creds.Account &&
                q["password"] == signed.Password && q["info"] == signed.Info && q["chksum"] == signed.Checksum, "SRun login query");
            posted = true;
            return Reply("""_({"error":"ok"})""");
        });
        Check((await srun.Login(creds, LoginMode.Auto, default)).Success && posted, "verified teaching login");
        bool dormCalled = false;
        using var fallback = Mock(uri =>
        {
            if (uri.AbsolutePath == "/") return Reply("ac_id=1");
            if (uri.Host == "net.szu.edu.cn") return Reply("""_({"error":"login_error","ecode":"E2553"})""");
            var q = Query(uri);
            Check(q["user_account"] == ",0," + creds.Account && q["user_password"] == creds.Password, "dorm percent-encoding");
            dormCalled = true;
            return Reply("""dr({"result":0})""");
        }, online: false);
        var rejected = await fallback.Login(creds, LoginMode.Srun, default);
        Check(!rejected.Success && rejected.Message.Contains("帐号或密码错误") && !dormCalled, "mode isolation and shared error table");
        var blocked = await fallback.Login(creds, LoginMode.Auto, default);
        Check(dormCalled && !blocked.Success && blocked.Message.Contains("已登录宿舍区"), "fallback and recheck");
    }

    static async Task StatusAndLogout()
    {
        int statusCalls = 0;
        bool signed = false, fallback = false;
        using var teaching = Mock(uri =>
        {
            switch (uri.AbsolutePath)
            {
                case "/cgi-bin/rad_user_info":
                    return Reply("""_({"error":"ok","user_name":"demo","online_ip":"192.0.2.9","sum_bytes":1200})""");
                case "/drcom/chkstatus": return Reply("""dr({"result":0})""");
                case "/cgi-bin/rad_user_dm":
                    var q = Query(uri);
                    signed = q["sign"] == SrunCrypto.Sha1(q["time"] + "demo192.0.2.91" + q["time"]);
                    return Reply("""_({"error":"fail"})""");
                case "/": return Reply("ac_id=1");
                case "/cgi-bin/srun_portal":
                    fallback = Query(uri)["action"] == "logout";
                    return Reply("""_({"res":"ok"})""");
                default: throw new Exception("Unexpected endpoint");
            }
        });
        var status = await teaching.Status(default);
        Check(status.Session is { Bytes: 1200, Area: Area.Srun }, "teaching status");
        await teaching.Logout(status.Session!, default);
        Check(signed && fallback, "signed logout with fallback");
        bool logout = false;
        using var dorm = Mock(uri =>
        {
            if (uri.Host == "net.szu.edu.cn") throw new HttpRequestException("offline");
            if (uri.AbsolutePath.EndsWith("logout"))
            {
                var q = Query(uri);
                logout = q["wlan_vlan_id"] == "17" && q["wlan_user_ip"] == "192.0.2.9";
                return Reply("""dr({"result":1})""");
            }
            return Reply(++statusCalls <= 2
                ? """dr({"result":"ok","uid":"demo","v4ip":"192.0.2.9","vid":"17","flow":"2","time":1})"""
                : """dr({"result":0})""");
        });
        var current = await dorm.Status(default);
        Check(current.Session is { Bytes: 2048, Seconds: 60, Area: Area.Eportal }, "dorm units");
        await dorm.Logout(current.Session!, default);
        Check(logout && statusCalls == 3, "dorm logout confirmed offline");
        using var invalid = Mock(_ => Reply("<html>unrelated network</html>"));
        Check(!(await invalid.Status(default)).Reachable, "foreign portal is not campus");
    }

    static async Task Storage()
    {
        var dir = Path.Combine(Path.GetTempPath(), "szuweb-test-" + Guid.NewGuid().ToString("N"));
        try
        {
            var store = new Store(dir);
            var credentials = new Credentials("demo-account", "mock/password");
            Check(store.Account() == null && store.Settings().Auto, "defaults");
            store.Save(credentials);
            Check(store.Account()?.Password == credentials.Password, "credential round-trip");
            var file = Path.Combine(dir, "credentials.json");
            if (OperatingSystem.IsWindows())
                Check(!File.ReadAllText(file).Contains(credentials.Password), "Windows DPAPI");
            else
                Check((int)File.GetUnixFileMode(dir) == 0x1c0 && (int)File.GetUnixFileMode(file) == 0x180, "private permissions");
            await Task.WhenAll(Enumerable.Range(0, 10).Select(_ => Task.Run(() => store.Configure(s => s with { Interval = s.Interval + 1 }, default))));
            Check(store.Settings().Interval == 20, "concurrent updates");
            using var portal = Mock(_ => Reply("""_({"error":"not_online_error","result":0})"""));
            var outcome = await new Client(store, portal).Logout(default);
            Check(outcome.Success && !store.Settings().Auto, "logout pauses watcher even when offline");
            store.Log("测试", "本地日志");
            Check(store.Logs(1).Single().Contains("本地日志"), "logs");
            store.Clear();
            Check(store.Account() == null, "clear credentials");
            if (!OperatingSystem.IsWindows())
            {
                File.CreateSymbolicLink(file, Path.Combine(dir, "missing"));
                try { store.Account(); throw new Exception("Accepted credential symlink"); }
                catch (IOException) { }
            }
        }
        finally { Directory.Delete(dir, true); }
    }

    static async Task Main()
    {
        Vectors();
        await Login();
        await StatusAndLogout();
        await Storage();
        Console.WriteLine("Passed shared vectors, verified login, campus status, both logout paths, storage and concurrency.");
    }
}
