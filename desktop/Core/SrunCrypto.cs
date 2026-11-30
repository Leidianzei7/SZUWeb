using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Text;

namespace SZUWeb.Core;

public static class SrunCrypto
{
    const string Standard = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const string Alphabet = "LVoJPiCN2R8G90yg+hmFHuacZ1OWMnrsSTXkYpUq/3dlbfKwv6xztjI7DeBE45QA";

    static uint[] Words(byte[] bytes, int minimum, bool appendLength)
    {
        int count = (bytes.Length + 3) / 4;
        var words = new uint[Math.Max(minimum, count + (appendLength ? 1 : 0))];
        for (int i = 0; i < bytes.Length; i++)
            words[i / 4] |= (uint)bytes[i] << (8 * (i % 4));
        if (appendLength) words[count] = (uint)bytes.Length;
        return words;
    }

    public static string Encode(string content, string challenge)
    {
        if (content.Length == 0) return "";
        var words = Words(Encoding.UTF8.GetBytes(content), 0, true);
        var key = Words(Encoding.UTF8.GetBytes(challenge), 4, false);
        uint z = words[^1], sum = 0;
        unchecked
        {
            for (int round = 0; round < 6 + 52 / words.Length; round++)
            {
                sum += 0x9E3779B9;
                int e = (int)((sum >> 2) & 3);
                for (int p = 0; p < words.Length; p++)
                {
                    uint y = words[(p + 1) % words.Length];
                    // The portal's xEncode uses three additions in this specific order.
                    uint mix = ((z >> 5) ^ (y << 2)) + (((y >> 3) ^ (z << 4)) ^ (sum ^ y))
                             + (key[(p & 3) ^ e] ^ z);
                    z = words[p] += mix;
                }
            }
        }

        var encoded = new byte[words.Length * 4];
        for (int i = 0; i < words.Length; i++)
            BinaryPrimitives.WriteUInt32LittleEndian(encoded.AsSpan(4 * i), words[i]);
        return string.Concat(Convert.ToBase64String(encoded).Select(c => c == '=' ? c : Alphabet[Standard.IndexOf(c)]));
    }

    // The portal expects UTF-8 JSON with literal non-ASCII characters and fixed field order.
    static string Quote(string value)
    {
        var result = new StringBuilder("\"");
        foreach (char c in value)
            result.Append(c switch
            {
                '"' => "\\\"", '\\' => "\\\\", '\b' => "\\b", '\f' => "\\f",
                '\n' => "\\n", '\r' => "\\r", '\t' => "\\t",
                < ' ' => $"\\u{(int)c:x4}", _ => c.ToString()
            });
        return result.Append('"').ToString();
    }

    public static string Info(string user, string password, string ip, string acid) =>
        "{\"username\":" + Quote(user) + ",\"password\":" + Quote(password) + ",\"ip\":" + Quote(ip)
        + ",\"acid\":" + Quote(acid) + ",\"enc_ver\":\"srun_bx1\"}";

    public static string Sha1(string value) => Convert.ToHexStringLower(SHA1.HashData(Encoding.UTF8.GetBytes(value)));

    public static (string Password, string Info, string Checksum) Sign(string user, string password,
                                                                       string ip, string acid, string token)
    {
        string hash = Convert.ToHexStringLower(HMACMD5.HashData(Encoding.UTF8.GetBytes(token), Encoding.UTF8.GetBytes(password)));
        string info = "{SRBX1}" + Encode(Info(user, password, ip, acid), token);
        string checksum = Sha1(token + string.Join(token, user, hash, acid, ip, "200", "1", info));
        return ("{MD5}" + hash, info, checksum);
    }
}
