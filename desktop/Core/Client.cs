using System.Net.NetworkInformation;

namespace SZUWeb.Core;

public sealed class Client(Store store, Portal portal)
{
    public async Task<LoginResult> Login(Credentials? oneTime, CancellationToken ct)
    {
        using var lease = await store.Lock("auth", ct);
        return await PerformLogin(oneTime ?? store.Account(), store.Settings().Mode, "手动认证", ct);
    }

    public async Task<LoginResult> SaveAndLogin(Credentials account, CancellationToken ct)
    {
        using var lease = await store.Lock("auth", ct);
        store.Save(account);
        return await PerformLogin(store.Account(), store.Settings().Mode, "手动认证", ct);
    }

    async Task<LoginResult> PerformLogin(Credentials? account, LoginMode mode, string action, CancellationToken ct)
    {
        if (account == null) return new(false, "请先保存校园网账号");
        var result = await portal.Login(account, mode, ct);
        store.Log(action, result.Message);
        return result;
    }

    public async Task<LoginResult> Logout(CancellationToken ct)
    {
        using var lease = await store.Lock("auth", ct);
        await store.Configure(s => s with { Auto = false }, ct);
        var campus = await portal.Status(ct);
        if (campus.Session is not { } session) return new(campus.Reachable,
            campus.Reachable ? "当前未登录，自动认证已暂停" : "校园网认证服务器不可达，自动认证已暂停");
        try
        {
            await portal.Logout(session, ct);
            var msg = $"已注销{session.Area.Title()}登录，自动认证已暂停";
            store.Log("注销", msg);
            return new(true, msg);
        }
        catch (PortalException e)
        {
            store.Log("注销失败", e.Message);
            return new(false, e.Message);
        }
    }

    public async Task Watch(Action<string> report, CancellationToken ct)
    {
        using var watcher = store.TryLock("watch");
        if (watcher == null) { report("已有后台实例在检测网络"); return; }
        using var wake = new SemaphoreSlim(0, 1);
        void Changed(object? sender, EventArgs args)
        {
            try { wake.Release(); }
            catch (SemaphoreFullException) { }
            catch (ObjectDisposedException) { }
        }
        NetworkChange.NetworkAddressChanged += Changed;
        int failures = 0;
        try
        {
            while (!ct.IsCancellationRequested)
            {
                var settings = store.Settings();
                string message;
                if (!settings.Auto) { message = "自动认证已暂停"; failures = 0; }
                else if (store.Account() == null) { message = "等待配置账号"; failures = 0; }
                else if (await Network.Online(ct)) { message = "外网可用"; failures = 0; }
                else
                {
                    using var lease = await store.Lock("auth", ct);
                    settings = store.Settings();
                    // Another process may have paused or completed login while we waited.
                    if (!settings.Auto) message = "自动认证已暂停";
                    else if (await Network.Online(ct)) { message = "外网可用"; failures = 0; }
                    else if (!(await portal.Status(ct)).Reachable) { message = "等待连接校园网"; failures = 0; }
                    else
                    {
                        var result = await PerformLogin(store.Account(), settings.Mode, "自动认证", ct);
                        message = result.Message;
                        failures = result.Success ? 0 : failures + 1;
                    }
                }
                report(message);
                await wake.WaitAsync(TimeSpan.FromSeconds(failures >= 3 ? 60 : settings.Interval), ct);
            }
        }
        finally { NetworkChange.NetworkAddressChanged -= Changed; }
    }
}
