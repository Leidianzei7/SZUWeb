using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace SZUWeb.Core;

public static class Network
{
    static readonly string[] Resolvers = ["119.29.29.29", "223.5.5.5", "114.114.114.114", "8.8.8.8"];

    public static (IPAddress IP, int Index, string Name)? PhysicalInterface()
    {
        try
        {
            foreach (var nic in NetworkInterface.GetAllNetworkInterfaces()
                .Where(n => n.OperationalStatus == OperationalStatus.Up &&
                    n.NetworkInterfaceType is NetworkInterfaceType.Wireless80211 or NetworkInterfaceType.Ethernet)
                .OrderByDescending(n => n.GetIPProperties().GatewayAddresses.Count > 0))
            {
                var props = nic.GetIPProperties();
                var ip = props.UnicastAddresses.Select(a => a.Address).FirstOrDefault(a =>
                    a.AddressFamily == AddressFamily.InterNetwork && !IPAddress.IsLoopback(a) && !a.ToString().StartsWith("169.254."));
                if (ip != null && props.GetIPv4Properties() is { } v4) return (ip, v4.Index, nic.Name);
            }
        }
        catch (NetworkInformationException) { }
        return null;
    }

    public static async Task<bool> Online(CancellationToken ct)
    {
        var nic = PhysicalInterface();
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(2));
        async Task<bool> Connect(string host)
        {
            using var socket = new Socket(AddressFamily.InterNetwork, SocketType.Stream, ProtocolType.Tcp);
            try
            {
                if (nic is { } lan)
                {
                    socket.Bind(new IPEndPoint(lan.IP, 0));
                    if (OperatingSystem.IsWindows() || OperatingSystem.IsLinux())
                    {
                        try
                        {
                            // IP_UNICAST_IF in Winsock's ws2ipdef.h and Linux's uapi/linux/in.h.
                            int option = OperatingSystem.IsWindows() ? 31 : 50;
                            socket.SetRawSocketOption((int)ProtocolType.IP, option,
                                BitConverter.GetBytes(IPAddress.HostToNetworkOrder(lan.Index)));
                        }
                        catch (SocketException) { /* Source address binding still applies. */ }
                    }
                }
                await socket.ConnectAsync(IPAddress.Parse(host), 53, timeout.Token);
                return true;
            }
            catch (SocketException) { return false; }
            catch (OperationCanceledException) { return false; }
        }

        var pending = Resolvers.Select(Connect).ToList();
        while (pending.Count > 0)
        {
            var done = await Task.WhenAny(pending);
            pending.Remove(done);
            if (await done)
            {
                await timeout.CancelAsync();
                await Task.WhenAll(pending);
                ct.ThrowIfCancellationRequested();
                return true;
            }
        }
        ct.ThrowIfCancellationRequested();
        return false;
    }
}
