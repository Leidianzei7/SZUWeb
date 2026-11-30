using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace SZUWeb.Core;

public enum LoginMode { Auto, Srun, Eportal }
public enum Area { Srun, Eportal }

public static class Labels
{
    public static string Title(this Area area) => area == Area.Srun ? "教学区" : "宿舍区";
    public static string Title(this LoginMode mode) => mode switch
    {
        LoginMode.Srun => "仅教学区", LoginMode.Eportal => "仅宿舍区", _ => "自动（教学区优先）"
    };
}

public record Session(Area Area, string User, string IP, long Bytes, long Seconds,
                      string Plan = "", int Devices = 0, string Vlan = "0")
{
    public string Summary => $"{Area.Title()} · {User} · {IP}\n已用 {Bytes / 1048576d:N1} MiB · 在线 {Seconds / 60} 分钟"
                           + (Area == Area.Srun ? $" · {Plan} · {Devices} 台设备" : "");
}
public record CampusStatus(bool Reachable, Session? Session);
public record LoginResult(bool Success, string Message);

public sealed class PortalException(string message) : Exception(message);

public sealed class Portal : IDisposable
{
    const string Srun = "https://net.szu.edu.cn";
    const string Dorm = "http://172.30.255.42";
    const string DormPortal = Dorm + ":801/eportal/portal/";
    static readonly Dictionary<string, string> messages = ReadMessages();
    readonly HttpClient http;
    readonly Func<CancellationToken, Task<bool>> probe;
    readonly Func<TimeSpan, CancellationToken, Task> wait;

    public Portal(HttpMessageHandler? handler = null, Func<CancellationToken, Task<bool>>? probe = null,
                  Func<TimeSpan, CancellationToken, Task>? wait = null)
    {
        http = new HttpClient(handler ?? new HttpClientHandler { UseProxy = false, AllowAutoRedirect = false })
            { Timeout = TimeSpan.FromSeconds(8) };
        http.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("SZUWeb", "1.2"));
        this.probe = probe ?? Network.Online;
        this.wait = wait ?? Task.Delay;
    }

    static Dictionary<string, string> ReadMessages()
    {
        using var stream = typeof(Portal).Assembly.GetManifestResourceStream("PortalMessages.json")!;
        return JsonSerializer.Deserialize<Dictionary<string, string>>(stream)!;
    }

    static string Field(JsonElement json, string key) =>
        json.TryGetProperty(key, out var value) && value.ValueKind is JsonValueKind.String or JsonValueKind.Number
            ? value.ToString() : "";

    static long Number(JsonElement json, string key) => long.TryParse(Field(json, key), out var v) ? v : 0;
    static bool SrunOk(JsonElement json) => Field(json, "error") == "ok" || Field(json, "res") == "ok" || Field(json, "st") == "1";
    static bool DormOk(JsonElement json) => Field(json, "result") is "1" or "ok";

    static string ErrorMessage(JsonElement json, string fallback)
    {
        string code = Field(json, "ecode"), policy = Field(json, "ploy_msg"), detail = Field(json, "error_msg");
        string[] candidates = [policy.StartsWith("E0000") ? "" : policy, code == "E2901" ? detail : "",
            code is "0" or "E0000" ? "" : code, detail, Field(json, "error")];
        foreach (var raw in candidates.Where(x => x.Length > 0))
        {
            var key = Regex.IsMatch(raw, @"^E\d{4}") && !raw.StartsWith("E2901") ? raw[..5] : raw;
            if (messages.TryGetValue(key, out var text)) return text;
            var words = Regex.Split(key.Replace(".", ""), @"[_ ,]+").Where(word => word.Length > 0);
            if (messages.TryGetValue(string.Concat(words.Select(w => char.ToUpperInvariant(w[0]) + w[1..])), out text)) return text;
        }
        return candidates.FirstOrDefault(x => x.Length > 0) ?? fallback;
    }

    static Uri Url(string path, params (string Key, string Value)[] fields) => new(fields.Length == 0 ? path :
        path + "?" + string.Join("&", fields.Select(x => x.Key + "=" + Uri.EscapeDataString(x.Value))));

    async Task<HttpResponseMessage> Get(Uri uri, CancellationToken ct)
    {
        try { return await http.GetAsync(uri, ct); }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested) { throw new PortalException("连接超时"); }
        // HttpRequestException can include the full request URI. Keep credentials out of errors and logs.
        catch (HttpRequestException e) { throw new PortalException(e.HttpRequestError == HttpRequestError.SecureConnectionError
            ? "认证服务器的 TLS 证书验证失败" : "无法连接认证服务器"); }
    }

    static async Task<string> Body(HttpResponseMessage response, CancellationToken ct)
    {
        var data = await response.Content.ReadAsByteArrayAsync(ct);
        try { return new UTF8Encoding(false, true).GetString(data); }
        catch (DecoderFallbackException)
        {
            Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
            return Encoding.GetEncoding("GB18030").GetString(data);
        }
    }

    async Task<JsonElement> Json(Uri uri, CancellationToken ct)
    {
        using var response = await Get(uri, ct);
        if (!response.IsSuccessStatusCode) throw new PortalException($"认证服务器返回 HTTP {(int)response.StatusCode}");
        var body = (await Body(response, ct)).Trim();
        if (!body.StartsWith('{'))
        {
            int first = body.IndexOf('('), last = body.LastIndexOf(')');
            if (first < 0 || last <= first) throw new PortalException("认证服务器的响应格式错误");
            body = body[(first + 1)..last];
        }
        try
        {
            using var doc = JsonDocument.Parse(body);
            if (doc.RootElement.ValueKind == JsonValueKind.Object) return doc.RootElement.Clone();
        }
        catch (JsonException) { }
        throw new PortalException("认证服务器的响应格式错误");
    }

    async Task<string> AccessId(CancellationToken ct)
    {
        var uri = new Uri(Srun + "/");
        try
        {
            for (int i = 0; i < 4; i++)
            {
                var id = Regex.Match(uri.Query, @"[?&]ac_id=(\d+)");
                if (id.Success) return id.Groups[1].Value;
                using var response = await Get(uri, ct);
                if ((int)response.StatusCode is >= 300 and < 400 && response.Headers.Location is { } location)
                {
                    var next = new Uri(uri, location);
                    if (next.Scheme != "https" || next.Authority != uri.Authority) break;
                    uri = next;
                    continue;
                }
                var match = Regex.Match(await Body(response, ct), @"\bac_id=(\d+)");
                if (match.Success) return match.Groups[1].Value;
                break;
            }
        }
        catch (PortalException) { }
        return "1";
    }

    async Task LoginSrun(Credentials creds, CancellationToken ct)
    {
        var acid = await AccessId(ct);
        var challenge = await Json(Url(Srun + "/cgi-bin/get_challenge", ("callback", "_"), ("username", creds.Account), ("ip", "")), ct);
        var token = Field(challenge, "challenge");
        var ip = Field(challenge, "client_ip");
        if (ip == "") ip = Field(challenge, "online_ip");
        if (Field(challenge, "error") is not ("" or "ok") || token == "" || ip == "")
            throw new PortalException(ErrorMessage(challenge, "获取认证挑战失败"));
        var signed = SrunCrypto.Sign(creds.Account, creds.Password, ip, acid, token);
        string os = OperatingSystem.IsWindows() ? "Windows" : "Linux";
        var result = await Json(Url(Srun + "/cgi-bin/srun_portal", ("callback", "_"), ("action", "login"),
            ("username", creds.Account), ("password", signed.Password), ("os", os), ("name", os),
            ("double_stack", "0"), ("info", signed.Info), ("chksum", signed.Checksum), ("ac_id", acid),
            ("ip", ip), ("n", "200"), ("type", "1")), ct);
        if (!SrunOk(result)) throw new PortalException(ErrorMessage(result, "认证失败"));
    }

    async Task LoginDorm(Credentials creds, CancellationToken ct)
    {
        var result = await Json(Url(DormPortal + "login", ("user_account", ",0," + creds.Account),
            ("user_password", creds.Password)), ct);
        string msg = Field(result, "msg");
        if (Field(result, "result") != "0" && !msg.Contains("认证成功"))
            throw new PortalException(msg.Length > 0 ? msg : "认证失败");
    }

    public async Task<LoginResult> Login(Credentials creds, LoginMode mode, CancellationToken ct)
    {
        var areas = mode switch { LoginMode.Srun => new[] { Area.Srun }, LoginMode.Eportal => [Area.Eportal], _ => [Area.Srun, Area.Eportal] };
        var errors = new List<string>();
        foreach (var area in areas)
        {
            try
            {
                if (area == Area.Srun) await LoginSrun(creds, ct); else await LoginDorm(creds, ct);
            }
            catch (PortalException ex)
            {
                errors.Add($"{area.Title()}：{ex.Message.Replace(creds.Password, "***", StringComparison.Ordinal)}");
                continue;
            }
            foreach (int seconds in new[] { 1, 2 })
            {
                await wait(TimeSpan.FromSeconds(seconds), ct);
                if (await probe(ct)) return new(true, $"{area.Title()}认证成功");
            }
            return new(false, $"已登录{area.Title()}，但无法访问外网，可能已欠费或被限制访问。");
        }
        return new(false, string.Join("；", errors));
    }

    static string Nonce() => Random.Shared.Next(500, 10500).ToString();

    async Task<Session?> OnlineInfo(Area area, CancellationToken ct)
    {
        if (area == Area.Srun)
        {
            var info = await Json(Url(Srun + "/cgi-bin/rad_user_info", ("callback", "_")), ct);
            if (Field(info, "error") == "") throw new PortalException("无法识别教学区状态");
            if (Field(info, "error") != "ok") return null;
            return new(area, Field(info, "user_name"), Field(info, "online_ip"), Number(info, "sum_bytes"),
                Number(info, "sum_seconds"), Field(info, "products_name"), (int)Number(info, "online_device_total"));
        }
        var dorm = await Json(Url(Dorm + "/drcom/chkstatus", ("callback", "dr1002"), ("jsVersion", "4.X"),
            ("v", Nonce()), ("lang", "zh")), ct);
        if (Field(dorm, "result") == "") throw new PortalException("无法识别宿舍区状态");
        if (!DormOk(dorm)) return null;
        var ip = Field(dorm, "v46ip");
        return new(area, Field(dorm, "uid"), ip.Length > 0 ? ip : Field(dorm, "v4ip"),
            Number(dorm, "flow") * 1024, Number(dorm, "time") * 60, Vlan: Number(dorm, "vid").ToString());
    }

    public async Task<CampusStatus> Status(CancellationToken ct)
    {
        async Task<CampusStatus> Query(Area area)
        {
            try { return new(true, await OnlineInfo(area, ct)); }
            catch (PortalException) { return new(false, null); }
        }
        var results = await Task.WhenAll(Query(Area.Srun), Query(Area.Eportal));
        return new(results.Any(r => r.Reachable), results.Select(r => r.Session).FirstOrDefault(s => s != null));
    }

    public async Task Logout(Session current, CancellationToken ct)
    {
        if (current.Area == Area.Srun)
        {
            var time = DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString();
            var sign = SrunCrypto.Sha1(time + current.User + current.IP + "1" + time);
            try
            {
                var result = await Json(Url(Srun + "/cgi-bin/rad_user_dm", ("callback", "_"), ("ip", current.IP),
                    ("username", current.User), ("time", time), ("unbind", "1"), ("sign", sign)), ct);
                if (SrunOk(result)) return;
            }
            catch (PortalException) { }
            var fallback = await Json(Url(Srun + "/cgi-bin/srun_portal", ("callback", "_"), ("action", "logout"),
                ("username", current.User), ("ip", current.IP), ("ac_id", await AccessId(ct))), ct);
            if (!SrunOk(fallback)) throw new PortalException(ErrorMessage(fallback, "注销失败"));
            return;
        }
        var reply = await Json(Url(DormPortal + "logout", ("callback", "dr1004"), ("login_method", "1"),
            ("user_account", "drcom"), ("user_password", "123"), ("ac_logout", "0"), ("register_mode", "1"),
            ("wlan_user_ip", current.IP), ("wlan_user_ipv6", ""), ("wlan_vlan_id", current.Vlan),
            ("wlan_user_mac", "000000000000"), ("wlan_ac_ip", "172.30.255.41"), ("wlan_ac_name", ""),
            ("jsVersion", "4.1.3"), ("v", Nonce()), ("lang", "zh")), ct);
        if (!DormOk(reply)) throw new PortalException(Field(reply, "msg") is { Length: > 0 } msg ? msg : "注销失败");
        foreach (var ms in new[] { 500, 1500 })
        {
            await wait(TimeSpan.FromMilliseconds(ms), ct);
            try { if (await OnlineInfo(Area.Eportal, ct) == null) return; }
            catch (PortalException) { }
        }
        throw new PortalException("服务器已确认注销，但尚未确认设备下线");
    }

    public void Dispose() => http.Dispose();
}
