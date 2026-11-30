using Microsoft.Win32;

namespace SZUWeb.Core;

public static class Startup
{
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    static string DesktopFile => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData,
        Environment.SpecialFolderOption.DoNotVerify), "autostart", "SZUWeb.desktop");

    public static bool Enabled()
    {
        if (!OperatingSystem.IsWindows()) return OperatingSystem.IsLinux() && File.Exists(DesktopFile);
        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        return key?.GetValue("SZUWeb") is string;
    }

    public static void Set(bool enabled)
    {
        string exe = Environment.ProcessPath ?? throw new InvalidOperationException("找不到程序文件");
        if (OperatingSystem.IsWindows())
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (enabled) key.SetValue("SZUWeb", $"\"{exe}\" --minimized"); else key.DeleteValue("SZUWeb", false);
        }
        else if (OperatingSystem.IsLinux())
        {
            if (!enabled) { File.Delete(DesktopFile); return; }
            Directory.CreateDirectory(Path.GetDirectoryName(DesktopFile)!);
            // Escape both the Exec argument and the desktop-entry string layer.
            var quoted = exe.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("$", "\\$").Replace("\u0060", "\\\u0060")
                .Replace("%", "%%").Replace("\\", "\\\\");
            var temp = DesktopFile + "." + Guid.NewGuid().ToString("N");
            try
            {
                File.WriteAllText(temp, $"[Desktop Entry]\nType=Application\nName=SZUWeb\nExec=\"{quoted}\" --minimized\nTerminal=false\n");
                File.Move(temp, DesktopFile, true);
            }
            finally { File.Delete(temp); }
        }
    }
}
