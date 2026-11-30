using System.IO.Pipes;
using System.Security.Cryptography;
using System.Text;
using Avalonia;
using SZUWeb.Core;

namespace SZUWeb.Desktop;

static class Program
{
    internal static readonly Store Store = new();
    internal static readonly string Pipe = "SZUWeb-" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(Store.Root)))[..20];

    [STAThread]
    public static void Main(string[] args)
    {
        using var lease = Store.TryLock("desktop");
        if (lease == null)
        {
            if (!args.Contains("--minimized"))
            {
                using var client = new NamedPipeClientStream(".", Pipe, PipeDirection.Out);
                try { client.Connect(2000); client.WriteByte(1); }
                catch (Exception e) when (e is IOException or TimeoutException) { }
            }
            return;
        }
        AppBuilder.Configure<App>().UsePlatformDetect().StartWithClassicDesktopLifetime(args);
    }
}
