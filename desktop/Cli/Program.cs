using System.Reflection;
using System.Text;
using SZUWeb.Core;

namespace SZUWeb.Cli;

static class Program
{
    const string Usage = """
        SZUWeb · 深圳大学校园网认证

        szuweb-cli status                      查看外网、校园网会话与账号状态
        szuweb-cli login [账号 [密码]]          立即登录，省略账号时使用已保存账号
        szuweb-cli logout                      注销本机会话并暂停自动认证
        szuweb-cli account show|clear          查看或清除已保存的账号
        szuweb-cli account set <账号> [密码]    保存账号，省略密码时隐藏输入
        szuweb-cli auto on|off                 开关自动认证
        szuweb-cli mode auto|srun|eportal      选择认证区域
        szuweb-cli interval <5–60>             设置检测间隔（秒）
        szuweb-cli watch                       前台持续检测并自动认证，Ctrl+C 退出
        szuweb-cli logs [条数]                 查看最近日志（默认 20 条）
        szuweb-cli reset --yes                 清除账号、设置、日志和登录启动项
        szuweb-cli version                     查看版本
        """;

    static string Password()
    {
        if (Console.IsInputRedirected) return Console.ReadLine() ?? "";
        Console.Error.Write("统一身份认证密码：");
        var password = new StringBuilder();
        while (true)
        {
            var key = Console.ReadKey(true);
            if (key.Key == ConsoleKey.Enter) { Console.Error.WriteLine(); return password.ToString(); }
            if (key.Key == ConsoleKey.Backspace) { if (password.Length > 0) password.Length--; }
            else if (!char.IsControl(key.KeyChar)) password.Append(key.KeyChar);
        }
    }

    static Credentials ReadAccount(string[] args, int index)
    {
        string password = args.Length > index + 1 ? args[index + 1] : Password();
        if (string.IsNullOrWhiteSpace(args[index]) || password.Length == 0) throw new ArgumentException("请填写账号和密码");
        return new(args[index].Trim(), password);
    }

    static int Print(LoginResult result)
    {
        (result.Success ? Console.Out : Console.Error).WriteLine(result.Message);
        return result.Success ? 0 : 1;
    }

    public static async Task<int> Main(string[] args)
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        if (args is [] or ["help" or "--help" or "-h"]) { Console.WriteLine(Usage); return 0; }
        if (args is ["version" or "--version" or "-v"])
        {
            Console.WriteLine("SZUWeb " + Assembly.GetExecutingAssembly().GetName().Version!.ToString(3)); return 0;
        }
        using var stop = new CancellationTokenSource();
        Console.CancelKeyPress += (_, e) => { e.Cancel = true; stop.Cancel(); };
        var ct = stop.Token;
        try
        {
            var store = new Store();
            using var portal = new Portal();
            var client = new Client(store, portal);
            switch (args)
            {
                case ["status"]:
                    var online = Network.Online(ct);
                    var campus = await portal.Status(ct);
                    var settings = store.Settings();
                    bool available = await online;
                    Console.WriteLine(available ? "外网可用" : "外网不可用");
                    if (Network.PhysicalInterface() is { } lan) Console.WriteLine($"本机 IP：{lan.IP}（{lan.Name}）");
                    Console.WriteLine("校园网：" + (campus.Session?.Summary ?? (campus.Reachable ? "未登录" : "不可达")));
                    Console.WriteLine("已保存账号：" + (store.Account()?.Account ?? "未配置"));
                    Console.WriteLine($"自动认证：{(settings.Auto ? "开启" : "关闭")} · 每 {settings.Interval} 秒 · {settings.Mode.Title()}");
                    return available ? 0 : 1;
                case ["login"]:
                    return Print(await client.Login(null, ct));
                case ["login", _] or ["login", _, _]:
                    return Print(await client.Login(ReadAccount(args, 1), ct));
                case ["logout"]:
                    return Print(await client.Logout(ct));
                case ["account"] or ["account", "show"]:
                    Console.WriteLine(store.Account()?.Account ?? "未配置"); return 0;
                case ["account", "clear"]:
                    using (await store.Lock("auth", ct)) store.Clear();
                    Console.WriteLine("已清除账号"); return 0;
                case ["account", "set", _] or ["account", "set", _, _]:
                    var creds = ReadAccount(args, 2);
                    using (await store.Lock("auth", ct)) store.Save(creds);
                    Console.WriteLine("已保存账号 " + creds.Account); return 0;
                case ["auto", "on" or "off"]:
                    await store.Configure(s => s with { Auto = args[1] == "on" }, ct);
                    Console.WriteLine(args[1] == "on" ? "已开启自动认证" : "已暂停自动认证"); return 0;
                case ["mode", "auto" or "srun" or "eportal"]:
                    var mode = Enum.Parse<LoginMode>(args[1], true);
                    await store.Configure(s => s with { Mode = mode }, ct);
                    Console.WriteLine(mode.Title()); return 0;
                case ["interval", var value] when int.TryParse(value, out var seconds) && seconds is >= 5 and <= 60:
                    await store.Configure(s => s with { Interval = seconds }, ct);
                    Console.WriteLine($"检测间隔为 {seconds} 秒"); return 0;
                case ["watch"]:
                    string? previous = null;
                    await client.Watch(s => { if (s != previous) Console.WriteLine(s); previous = s; }, ct);
                    return 0;
                case ["logs"] or ["logs", _]:
                    int count = 20;
                    if (args.Length == 2 && (!int.TryParse(args[1], out count) || count < 1)) break;
                    foreach (var line in store.Logs(count).DefaultIfEmpty("暂无日志")) Console.WriteLine(line);
                    return 0;
                case ["reset", "--yes"]:
                    await store.Reset(ct); Console.WriteLine("已清除账号、设置、日志和登录启动项"); return 0;
            }
            Console.Error.WriteLine(Usage); return 2;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { return 130; }
        catch (ArgumentException e) { Console.Error.WriteLine(e.Message); return 2; }
        catch (Exception e) { Console.Error.WriteLine(e.Message); return 1; }
    }
}
