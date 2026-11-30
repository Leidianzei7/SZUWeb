using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace SZUWeb.Core;

public sealed class Credentials(string account, string password)
{
    public string Account { get; } = account;
    public string Password { get; } = password;
}
public record Preferences(bool Auto = true, int Interval = 10, LoginMode Mode = LoginMode.Auto);

public sealed class Store
{
    const UnixFileMode DirMode = UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute;
    const UnixFileMode FileMode600 = UnixFileMode.UserRead | UnixFileMode.UserWrite;
    static readonly JsonSerializerOptions Json = new() { Converters = { new JsonStringEnumConverter<LoginMode>() } };
    public string Root { get; }

    public Store(string? root = null)
    {
        var baseDir = Environment.GetFolderPath(OperatingSystem.IsWindows()
            ? Environment.SpecialFolder.LocalApplicationData : Environment.SpecialFolder.ApplicationData,
            Environment.SpecialFolderOption.DoNotVerify);
        Root = root ?? Path.Combine(baseDir, "SZUWeb");
        PrivateDirectory(Root);
    }

    static void RefuseLink(string path)
    {
        if (new FileInfo(path).LinkTarget != null) throw new IOException("配置路径指向了符号链接");
    }

    static void PrivateDirectory(string path)
    {
        RefuseLink(path);
        if (OperatingSystem.IsWindows()) Directory.CreateDirectory(path);
        else
        {
            Directory.CreateDirectory(path, DirMode);
            File.SetUnixFileMode(path, DirMode);
        }
    }

    FileStream OpenPrivate(string path, FileMode mode, FileShare sharing)
    {
        RefuseLink(path);
        var options = new FileStreamOptions { Mode = mode, Access = FileAccess.ReadWrite, Share = sharing };
        if (!OperatingSystem.IsWindows()) options.UnixCreateMode = FileMode600;
        return new FileStream(path, options);
    }

    public FileStream? TryLock(string name)
    {
        string path = Path.Combine(Root, name + ".lock");
        RefuseLink(path);
        try { return OpenPrivate(path, FileMode.OpenOrCreate, FileShare.None); }
        catch (IOException) when (File.Exists(path)) { return null; }
    }

    public async Task<FileStream> Lock(string name, CancellationToken ct)
    {
        while (true)
        {
            ct.ThrowIfCancellationRequested();
            if (TryLock(name) is { } lease) return lease;
            await Task.Delay(120, ct);
        }
    }

    void Write<T>(string name, T value)
    {
        string path = Path.Combine(Root, name), temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        RefuseLink(path);
        try
        {
            using (var file = OpenPrivate(temp, FileMode.CreateNew, FileShare.None))
            {
                JsonSerializer.Serialize(file, value, Json);
                file.Flush(true);
            }
            File.Move(temp, path, true);
        }
        finally { File.Delete(temp); }
    }

    T? Read<T>(string name)
    {
        var path = Path.Combine(Root, name);
        RefuseLink(path);
        try
        {
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            if (!OperatingSystem.IsWindows()) File.SetUnixFileMode(file.SafeFileHandle, FileMode600);
            return JsonSerializer.Deserialize<T>(file, Json);
        }
        catch (FileNotFoundException) { return default; }
        catch (JsonException) { throw new InvalidDataException("配置文件损坏：" + name); }
    }

    public Preferences Settings()
    {
        var settings = Read<Preferences>("settings.json") ?? new();
        return settings with { Interval = Math.Clamp(settings.Interval, 5, 60) };
    }

    public async Task Configure(Func<Preferences, Preferences> update, CancellationToken ct)
    {
        using var lease = await Lock("settings", ct);
        var settings = update(Settings());
        if (settings.Interval is < 5 or > 60) throw new ArgumentOutOfRangeException(nameof(settings), "检测间隔应为 5 至 60 秒");
        Write("settings.json", settings);
    }

    record StoredAccount(string Account, string Secret);

    public Credentials? Account()
    {
        var saved = Read<StoredAccount>("credentials.json");
        if (saved == null) return null;
        if (string.IsNullOrEmpty(saved.Account) || string.IsNullOrEmpty(saved.Secret))
            throw new InvalidDataException("账号文件损坏，请重新保存账号");
        string password = OperatingSystem.IsWindows()
            ? Encoding.UTF8.GetString(ProtectedData.Unprotect(Convert.FromBase64String(saved.Secret), null, DataProtectionScope.CurrentUser))
            : saved.Secret;
        return new(saved.Account, password);
    }

    public void Save(Credentials creds)
    {
        if (string.IsNullOrWhiteSpace(creds.Account) || creds.Password.Length == 0)
            throw new ArgumentException("请填写账号和密码");
        string secret = OperatingSystem.IsWindows()
            ? Convert.ToBase64String(ProtectedData.Protect(Encoding.UTF8.GetBytes(creds.Password), null, DataProtectionScope.CurrentUser))
            : creds.Password;
        Write("credentials.json", new StoredAccount(creds.Account.Trim(), secret));
    }

    public void Clear() => File.Delete(Path.Combine(Root, "credentials.json"));

    public async Task Reset(CancellationToken ct)
    {
        using var auth = await Lock("auth", ct);
        using var settings = await Lock("settings", ct);
        Clear();
        File.Delete(Path.Combine(Root, "settings.json"));
        RefuseLink(LogDir);
        if (Directory.Exists(LogDir))
            foreach (var file in Directory.EnumerateFiles(LogDir, "auth_????-??-??.log")) File.Delete(file);
        if (Startup.Enabled()) Startup.Set(false);
    }

    string LogDir => Path.Combine(Root, "logs");

    public void Log(string action, string message)
    {
        PrivateDirectory(LogDir);
        var now = DateTime.Now;
        var leaf = Path.Combine(LogDir, $"auth_{now:yyyy-MM-dd}.log");
        using (var file = OpenPrivate(leaf, FileMode.OpenOrCreate, FileShare.Read))
        {
            file.Seek(0, SeekOrigin.End);
            using var writer = new StreamWriter(file);
            writer.WriteLine($"{now:HH:mm:ss}  {action}  {message.ReplaceLineEndings(" ")}");
        }
        foreach (var path in Directory.EnumerateFiles(LogDir, "auth_*.log"))
        {
            if (DateTime.TryParseExact(Path.GetFileNameWithoutExtension(path).AsSpan(5), "yyyy-MM-dd",
                CultureInfo.InvariantCulture, DateTimeStyles.None, out var day) && day < now.Date.AddDays(-29))
                File.Delete(path);
        }
    }

    public IEnumerable<string> Logs(int count)
    {
        if (!Directory.Exists(LogDir)) return [];
        return Directory.EnumerateFiles(LogDir, "auth_*.log").OrderDescending()
            .Take(30).SelectMany(path => File.ReadLines(path).Reverse()
                .Select(line => Path.GetFileNameWithoutExtension(path)[5..] + " " + line)).Take(count);
    }
}
