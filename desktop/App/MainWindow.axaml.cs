using Avalonia;
using Avalonia.Controls;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Threading;
using SZUWeb.Core;

namespace SZUWeb.Desktop;

public partial class MainWindow : Window
{
    readonly Store store = Program.Store;
    readonly Portal portal = new();
    readonly Client client;
    readonly CancellationTokenSource stop = new();
    CancellationToken ct => stop.Token;
    internal CancellationToken Lifetime => ct;
    Session? session;
    bool busy;

    public MainWindow()
    {
        client = new(store, portal);
        InitializeComponent();
        ModeBox.ItemsSource = Enum.GetValues<LoginMode>().Select(m => m.Title()).ToList();
        StartupBox.IsEnabled = OperatingSystem.IsWindows() || OperatingSystem.IsLinux();
        Closed += (_, _) => { stop.Cancel(); portal.Dispose(); };
        Opened += async (_, _) =>
        {
            _ = Monitor();
            await Run(async () =>
            {
                ReloadSettings();
                ReloadAccount();
                if (AccountBox.Text == "") Tabs.SelectedIndex = 1;
                await Refresh();
            });
        };
    }

    void ReloadSettings()
    {
        var settings = store.Settings();
        AutoBox.IsChecked = settings.Auto;
        ModeBox.SelectedIndex = (int)settings.Mode;
        IntervalBox.Value = settings.Interval;
        StartupBox.IsChecked = Startup.Enabled();
    }

    void ReloadAccount()
    {
        var account = store.Account();
        AccountBox.Text = account?.Account ?? "";
        PasswordBox.Text = "";
        AccountState.Text = account == null ? "尚未保存账号" : $"已保存账号 {account.Account}";
    }

    async Task Monitor()
    {
        try { await client.Watch(s => Dispatcher.UIThread.Post(() => MonitorText.Text = s), ct); }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception e) { if (!ct.IsCancellationRequested) MonitorText.Text = "自动检测已停止：" + e.Message; }
    }

    async Task Refresh()
    {
        var internet = Network.Online(ct);
        var campus = await portal.Status(ct);
        Connectivity.Text = await internet ? "外网可用" : "外网不可用";
        var nic = Network.PhysicalInterface();
        LocalIP.Text = nic is { } lan ? $"本机 IP  {lan.IP}  ·  {lan.Name}" : "未检测到物理网卡地址";
        session = campus.Session;
        SessionText.Text = session?.Summary ?? (campus.Reachable ? "当前设备未登录" : "无法连接校园网认证服务器");
        if (session is { } online && store.Account() is { } saved &&
            !online.User.Split('@')[0].Equals(saved.Account.Split('@')[0], StringComparison.OrdinalIgnoreCase))
            SessionText.Text += $"\n保存的账号为 {saved.Account}，请核对当前会话。";
    }

    async Task Run(Func<Task> work)
    {
        if (busy) return;
        busy = true;
        LoginButton.IsEnabled = RefreshButton.IsEnabled = LogoutButton.IsEnabled = SaveAccountButton.IsEnabled = false;
        Feedback.Text = "处理中…";
        try { await work(); if (Feedback.Text == "处理中…") Feedback.Text = ""; }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
        catch (Exception e) { if (!ct.IsCancellationRequested) Feedback.Text = e.Message; }
        finally
        {
            busy = false;
            LoginButton.IsEnabled = RefreshButton.IsEnabled = SaveAccountButton.IsEnabled = true;
            LogoutButton.IsEnabled = session != null;
        }
    }

    async Task<bool> Confirm(string text, string action)
    {
        var dialog = new Window { Title = action, SizeToContent = SizeToContent.Height, Width = 400,
            CanResize = false, WindowStartupLocation = WindowStartupLocation.CenterOwner, Icon = Icon };
        var cancel = new Button { Content = "取消", IsCancel = true };
        var ok = new Button { Content = action };
        cancel.Click += (_, _) => dialog.Close(false);
        ok.Click += (_, _) => dialog.Close(true);
        dialog.Content = new StackPanel { Margin = new Thickness(22), Spacing = 18, Children =
            { new TextBlock { Text = text, TextWrapping = Avalonia.Media.TextWrapping.Wrap },
              new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
                  Spacing = 8, Children = { cancel, ok } } } };
        return await dialog.ShowDialog<bool>(this);
    }

    async void OnRefresh(object? sender, RoutedEventArgs e) => await Run(Refresh);
    async void OnLogin(object? sender, RoutedEventArgs e) => await Run(async () =>
    {
        Feedback.Text = (await client.Login(null, ct)).Message;
        await Refresh();
    });
    async void OnLogout(object? sender, RoutedEventArgs e) => await Run(async () =>
    {
        if (session == null) return;
        string text = $"注销{session.Area.Title()}的账号 {session.User}（{session.IP}）并暂停自动认证？";
        if (Network.PhysicalInterface()?.IP.ToString() != session.IP) text += "\n经路由器上网时，共用此登录的设备也会断网。";
        if (!await Confirm(text, "注销")) return;
        Feedback.Text = (await client.Logout(ct)).Message;
        ReloadSettings();
        await Refresh();
    });

    async void OnSaveAccount(object? sender, RoutedEventArgs e) => await Run(async () =>
    {
        Feedback.Text = (await client.SaveAndLogin(new Credentials(AccountBox.Text ?? "", PasswordBox.Text ?? ""), ct)).Message;
        ReloadAccount();
        await Refresh();
    });

    async void OnClearAccount(object? sender, RoutedEventArgs e) => await Run(async () =>
    {
        if (!await Confirm("删除本机保存的校园网账号和密码？", "清除账号")) return;
        using (await store.Lock("auth", ct)) store.Clear();
        ReloadAccount();
        Feedback.Text = "已清除保存的账号";
    });

    async void OnSaveSettings(object? sender, RoutedEventArgs e) => await Run(async () =>
    {
        if (StartupBox.IsEnabled && (StartupBox.IsChecked == true) != Startup.Enabled())
            Startup.Set(StartupBox.IsChecked == true);
        await store.Configure(_ => new Preferences(AutoBox.IsChecked == true, (int)(IntervalBox.Value ?? 10),
            (LoginMode)ModeBox.SelectedIndex), ct);
        ReloadSettings();
        Feedback.Text = "设置已保存";
    });

    void ReloadLogs() => LogText.Text = string.Join(Environment.NewLine, store.Logs(200).DefaultIfEmpty("暂无日志"));
    async void OnLogs(object? sender, RoutedEventArgs e) => await Run(() => { ReloadLogs(); return Task.CompletedTask; });
    void OnTabChanged(object? sender, SelectionChangedEventArgs e)
    {
        if (e.Source != Tabs) return;
        try
        {
            if (Tabs.SelectedIndex == 2 && IsVisible) ReloadSettings();
            if (Tabs.SelectedIndex == 3) ReloadLogs();
        }
        catch (Exception ex) { Feedback.Text = ex.Message; }
    }
}
