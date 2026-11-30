using System.IO.Pipes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using Avalonia.Platform;
using Avalonia.Threading;

namespace SZUWeb.Desktop;

public partial class App : Application
{
    public override void Initialize() => AvaloniaXamlLoader.Load(this);

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            using var stream = AssetLoader.Open(new Uri("avares://SZUWeb/Assets/SZUWeb.png"));
            var icon = new WindowIcon(stream);
            var window = new MainWindow { Icon = icon };
            desktop.MainWindow = window;
            if (desktop.Args?.Contains("--minimized") == true) window.WindowState = WindowState.Minimized;

            void Show()
            {
                window.Show();
                window.WindowState = WindowState.Normal;
                window.Activate();
            }
            var show = new NativeMenuItem("打开 SZUWeb");
            show.Click += (_, _) => Show();
            var quit = new NativeMenuItem("退出");
            quit.Click += (_, _) => desktop.Shutdown();
            var menu = new NativeMenu { Items = { show, new NativeMenuItemSeparator(), quit } };
            var tray = new TrayIcon { Icon = icon, ToolTipText = "SZUWeb · 深圳大学校园网", Menu = menu };
            tray.Clicked += (_, _) => Show();
            TrayIcon.SetIcons(this, new TrayIcons { tray });
            _ = Listen(Show, window.Lifetime);
            desktop.Exit += (_, _) => tray.Dispose();
        }
        base.OnFrameworkInitializationCompleted();
    }

    static async Task Listen(Action show, CancellationToken ct)
    {
        try
        {
            while (!ct.IsCancellationRequested)
            {
                using var pipe = new NamedPipeServerStream(Program.Pipe, PipeDirection.In, 1,
                    PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await pipe.WaitForConnectionAsync(ct).ConfigureAwait(false);
                var signal = new byte[1];
                if (await pipe.ReadAsync(signal, ct).ConfigureAwait(false) == 1 && signal[0] == 1)
                    Dispatcher.UIThread.Post(show);
            }
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { }
    }
}
