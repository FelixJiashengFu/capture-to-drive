using System.Buffers.Text;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Web;

namespace CaptureToDrive;

internal static class CloudAuthLoopback
{
    // https://www.rfc-editor.org/rfc/rfc7636.txt (sections 4.1 and 4.2)
    private static string RandomValue() => Base64Url.EncodeToString(RandomNumberGenerator.GetBytes(32));
    internal static string Challenge(string verifier) =>
        Base64Url.EncodeToString(SHA256.HashData(Encoding.ASCII.GetBytes(verifier)));

    public static async Task<(string Code, string Verifier, string RedirectUri)> AuthorizeAsync(
        CloudAuthClient client, Action<Uri> openBrowser, CancellationToken cancellation, TimeSpan? limit = null)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(limit ?? TimeSpan.FromMinutes(3));
        try
        {
            deadline.Token.ThrowIfCancellationRequested();
            // Bind an ephemeral port before opening the browser. No URL ACL or wildcard listener.
            using var listener = new TcpListener(IPAddress.Loopback, 0) { ExclusiveAddressUse = true };
            listener.Start(4);
            int port = ((IPEndPoint)listener.LocalEndpoint).Port;
            string host = client.Provider == CloudProvider.Google ? "127.0.0.1" : "localhost";
            var redirect = new Uri($"http://{host}:{port}/");
            string verifier = RandomValue();
            string state = RandomValue();
            openBrowser(LoginUri(client, redirect, state, Challenge(verifier)));

            while (true)
            {
                using var socket = await listener.AcceptTcpClientAsync(deadline.Token);
                using var stream = socket.GetStream();
                using var idle = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token);
                idle.CancelAfter(TimeSpan.FromSeconds(4));
                string? header;
                try { header = await ReadHeaderAsync(stream, idle.Token); }
                catch (OperationCanceledException) when (!deadline.IsCancellationRequested) { continue; }
                catch (IOException) { continue; }
                if (header is null) continue; // Browser preconnect, closed before sending a request.

                string? code = null;
                try { code = ParseCallback(header, redirect, state); }
                finally { await ReplyAsync(stream, code is not null, deadline.Token); }
                return (code, verifier, redirect.AbsoluteUri);
            }
        }
        catch (OperationCanceledException)
        {
            throw new CloudFailure(cancellation.IsCancellationRequested ? "已取消授权。" : "浏览器授权超时，请重新连接。");
        }
        catch (SocketException)
        {
            throw new CloudFailure("无法接收本机登录回调。请检查本机回环连接设置后重试。");
        }
    }

    private static Uri LoginUri(CloudAuthClient client, Uri redirect, string state, string challenge)
    {
        bool google = client.Provider == CloudProvider.Google;
        string endpoint = google ? "https://accounts.google.com/o/oauth2/v2/auth"
            : "https://login.microsoftonline.com/common/oauth2/v2.0/authorize";
        var query = HttpUtility.ParseQueryString("");
        query["client_id"] = client.ClientId;
        query["redirect_uri"] = redirect.AbsoluteUri;
        query["response_type"] = "code";
        query["scope"] = client.Scope;
        query["state"] = state;
        query["code_challenge"] = challenge;
        query["code_challenge_method"] = "S256";
        query["prompt"] = google ? "consent select_account" : "select_account";
        if (google) query["access_type"] = "offline";
        else query["response_mode"] = "query";
        return new Uri(endpoint + "?" + query);
    }

    private static async Task<string?> ReadHeaderAsync(NetworkStream stream, CancellationToken token)
    {
        byte[] bytes = new byte[32 * 1024];
        int length = 0;
        while (length < bytes.Length)
        {
            int count = await stream.ReadAsync(bytes.AsMemory(length), token);
            if (count == 0) return null;
            length += count;
            int end = bytes.AsSpan(0, length).IndexOf("\r\n\r\n"u8);
            if (end >= 0) return Encoding.ASCII.GetString(bytes, 0, end);
        }
        throw new CloudFailure("本机授权回调过长，请重新连接。");
    }

    internal static string ParseCallback(string header, Uri redirect, string state)
    {
        const string invalid = "登录回调校验失败，请重新连接。";
        string[] lines = header.Split("\r\n");
        string[] request = lines[0].Split(' ');
        string[] hosts = lines.Where(line => line.StartsWith("Host:", StringComparison.OrdinalIgnoreCase)).ToArray();
        if (request is not ["GET", var target, "HTTP/1.1" or "HTTP/1.0"] || !target.StartsWith("/?", StringComparison.Ordinal)
            || target.Contains('#') || hosts.Length != 1 || !hosts[0][5..].Trim().Equals(redirect.Authority, StringComparison.OrdinalIgnoreCase))
            throw new CloudFailure(invalid);

        var query = HttpUtility.ParseQueryString(target[2..]);
        if (query.GetValues("state") is not [string actual]
            || !CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(state), Encoding.UTF8.GetBytes(actual)))
            throw new CloudFailure(invalid);
        if (query.GetValues("error") is not null)
            throw new CloudFailure(query["error"] == "access_denied" ? "已取消授权。" : "服务未批准授权，请检查应用注册及权限。");
        if (query.GetValues("code") is not [string code] || code.Length == 0 || code.Any(c => c is < '!' or > '~'))
            throw new CloudFailure(invalid);
        return code;
    }

    private static async Task ReplyAsync(NetworkStream stream, bool valid, CancellationToken token)
    {
        string status = valid ? "200 OK" : "400 Bad Request";
        string text = valid ? "已收到授权结果，请返回“截图归档”查看连接状态。" : "未能确认授权，请返回“截图归档”重试。";
        string reply = $"HTTP/1.1 {status}\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\n" +
            "Referrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'none'\r\nX-Content-Type-Options: nosniff\r\n" +
            $"Connection: close\r\nContent-Length: {Encoding.UTF8.GetByteCount(text)}\r\n\r\n{text}";
        try { await stream.WriteAsync(Encoding.UTF8.GetBytes(reply), token); }
        catch (IOException) { /* The tab may already be closed. */ }
    }
}
