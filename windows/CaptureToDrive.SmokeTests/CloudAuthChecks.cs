using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Text;
using System.Web;

namespace CaptureToDrive;

internal static class CloudAuthChecks
{
    private const string GoogleId = "123-test.apps.googleusercontent.com";
    private const string MicrosoftId = "00112233-4455-6677-8899-aabbccddeeff";
    private const string Private = "private-fixture";

    public static async Task RunAsync()
    {
        VerifyClientConfiguration();
        await VerifyCallbacksAsync();
        await VerifyGoogleSessionAsync();
        await VerifyOneDriveSessionAsync();
#if WINDOWS
        await VerifyWindowsVaultAsync();
#endif
    }

    private static void VerifyClientConfiguration()
    {
        var env = new Dictionary<string, string>();
        var metadata = new Dictionary<string, string>();
        CloudAuthClient? Read(CloudProvider p) => CloudAuthClient.Configured(p,
            key => env.GetValueOrDefault(key), key => metadata.GetValueOrDefault(key));
        Check(Read(CloudProvider.Google) is null && Read(CloudProvider.OneDrive) is null,
            "Missing settings must offer native configuration.");
        metadata["GoogleDriveClientID"] = "123-published.apps.googleusercontent.com";
        metadata["OneDriveClientID"] = MicrosoftId.ToUpperInvariant();
        Check(Read(CloudProvider.Google)?.ClientId == metadata["GoogleDriveClientID"]
            && Read(CloudProvider.OneDrive)?.ClientId == MicrosoftId, "Published client IDs were ignored.");
        env["CAPTURE_TO_DRIVE_GOOGLE_CLIENT_ID"] = GoogleId;
        env["CAPTURE_TO_DRIVE_GOOGLE_CLIENT_SECRET"] = Private;
        env["CAPTURE_TO_DRIVE_MICROSOFT_CLIENT_ID"] = "11223344-5566-7788-99aa-bbccddeeff11";
        Check(Read(CloudProvider.Google) is { ClientId: GoogleId, Secret: Private }
            && Read(CloudProvider.OneDrive) is { Secret: null } ms && ms.ClientId != MicrosoftId,
            "Environment configuration should override metadata without sharing a secret.");

        var imported = CloudAuthClient.InstalledJson("""
            {"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"private-fixture",
            "auth_uri":"https://untrusted.invalid/","token_uri":"https://untrusted.invalid/"}}
            """u8.ToArray());
        Check(imported == Read(CloudProvider.Google) && !imported.ToString().Contains(Private),
            "Only installed Google credentials should be imported.");
        foreach (string json in new[] { "{}", "{", """{"web":{"client_id":"private-fixture"}}""",
            """{"installed":{"client_id":"https://untrusted.invalid/"}}""",
            """{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":{}}}""" })
            Reject(() => CloudAuthClient.InstalledJson(Encoding.UTF8.GetBytes(json)));
        Reject(() => Read((CloudProvider)99));
        env["CAPTURE_TO_DRIVE_MICROSOFT_CLIENT_ID"] = Private;
        Reject(() => Read(CloudProvider.OneDrive));
    }

    private static async Task VerifyCallbacksAsync()
    {
        // RFC 7636, Appendix B.
        Check(CloudAuthLoopback.Challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
            == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM", "PKCE S256 mismatch.");
        var states = new HashSet<string>();
        var google = new CloudAuthClient(CloudProvider.Google, GoogleId, Private);
        foreach (var client in new[] { google, CloudAuthClient.Microsoft(MicrosoftId) })
        {
            Uri? login = null;
            Task<string>? page = null;
            var flow = await CloudAuthLoopback.AuthorizeAsync(client, uri =>
            {
                login = uri;
                page = CallbackAsync(uri);
            }, default, TimeSpan.FromSeconds(5));
            var query = HttpUtility.ParseQueryString(login!.Query);
            bool isGoogle = client.Provider == CloudProvider.Google;
            Check(login.GetLeftPart(UriPartial.Path) == (isGoogle ? "https://accounts.google.com/o/oauth2/v2/auth"
                : "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"), "Incorrect authorization endpoint.");
            Check(query["client_id"] == client.ClientId && query["response_type"] == "code"
                && query["code_challenge_method"] == "S256" && query["code_challenge"] == CloudAuthLoopback.Challenge(flow.Verifier)
                && query["state"] is { Length: >= 43 } state && states.Add(state) && state != flow.Verifier
                && !login.Query.Contains(Private) && !login.Query.Contains(flow.Verifier), "Unsafe authorization URL.");
            Check(isGoogle ? query["scope"] == "https://www.googleapis.com/auth/drive.file" && query["access_type"] == "offline"
                : query["scope"] == "offline_access Files.ReadWrite.AppFolder", "Unexpected access request.");
            Check(flow.RedirectUri == query["redirect_uri"] && flow.RedirectUri.StartsWith(isGoogle
                ? "http://127.0.0.1:" : "http://localhost:") && flow.RedirectUri.EndsWith('/')
                && flow.Code == "private-fixture/+", "Invalid loopback code or redirect.");
            string response = await page!;
            Check(response.StartsWith("HTTP/1.1 200") && response.Contains("no-store") && !response.Contains(Private),
                "The browser response must not reflect the authorization code.");
        }

        var expected = new Uri("http://127.0.0.1:1234/");
        foreach (string request in new[] { "GET /?code=x&state=wrong", "GET /?code=x&state=s&state=s",
            "GET /?state=s&code=x&code=y", "GET /?state=s&code=x&error=private-fixture", "GET /?state=s",
            "GET /?code=x", "POST /?code=x&state=s", "GET /other?state=s&code=x", "GET /?state=s&code=%0A" })
            Reject(() => CloudAuthLoopback.ParseCallback(request + " HTTP/1.1\r\nHost: 127.0.0.1:1234\r\n\r\n", expected, "s"));
        Reject(() => CloudAuthLoopback.ParseCallback("GET /?state=s&code=x HTTP/1.1\r\nHost: untrusted.invalid\r\n\r\n", expected, "s"));
        Reject(() => CloudAuthLoopback.ParseCallback("GET /?state=s&error=access_denied&error_description=private-fixture HTTP/1.1\r\nHost: 127.0.0.1:1234\r\n\r\n", expected, "s"));
        using var cancellation = new CancellationTokenSource();
        var canceled = await RejectAsync(() => CloudAuthLoopback.AuthorizeAsync(google, _ => cancellation.Cancel(), cancellation.Token));
        var timeout = await RejectAsync(() => CloudAuthLoopback.AuthorizeAsync(google, _ => { }, default, TimeSpan.Zero));
        Check(canceled.Message.Contains("取消") && timeout.Message.Contains("超时"), "Cancellation and timeout must be distinct.");
    }

    private static async Task<string> CallbackAsync(Uri url)
    {
        var query = HttpUtility.ParseQueryString(url.Query);
        var redirect = new Uri(query["redirect_uri"]!);
        using var socket = new TcpClient();
        await socket.ConnectAsync(IPAddress.Loopback, redirect.Port);
        using var stream = socket.GetStream();
        string header = $"GET /?state={query["state"]}&code=private-fixture%2F%2B HTTP/1.1\r\nHost: {redirect.Authority}\r\n\r\n";
        await stream.WriteAsync(Encoding.ASCII.GetBytes(header));
        using var input = new StreamReader(stream);
        return await input.ReadToEndAsync();
    }

    private const string Granted = """{"token_type":"Bearer","access_token":"first","refresh_token":"r1","expires_in":3600,"id_token":"private-fixture"}""";
    private const string Rotated = """{"token_type":"Bearer","access_token":"second","refresh_token":"r2","expires_in":30}""";
    private const string Renewed = """{"token_type":"Bearer","access_token":"third","expires_in":3600}""";
    private const string User = """{"user":{"permissionId":"user-1","emailAddress":"a@example.invalid"}}""";

    private static async Task VerifyGoogleSessionAsync()
    {
        var service = new Service();
        using var http = new HttpClient(service);
        var store = new MemoryStore();
        var auth = new CloudAuth(http, store);
        var client = new CloudAuthClient(CloudProvider.Google, GoogleId, Private);
        Check(await auth.AccountAsync(client.Provider) is null, "A registration is not an authenticated session.");
        service.Reply(Granted);
        service.Reply(User);
        var account = await service.ConnectAsync(auth, client);
        var form = HttpUtility.ParseQueryString(service.Calls[0].Body);
        var browser = HttpUtility.ParseQueryString(service.Login!.Query);
        Check(service.Calls[0].Url == "https://oauth2.googleapis.com/token" && form["client_secret"] == Private
            && form["grant_type"] == "authorization_code" && form["code"] == "private-fixture/+"
            && form["client_id"] == GoogleId && form["redirect_uri"] == browser["redirect_uri"]
            && CloudAuthLoopback.Challenge(form["code_verifier"]!) == browser["code_challenge"], "Incorrect Google code exchange.");
        Check(service.Calls[1].Url.StartsWith("https://www.googleapis.com/drive/v3/about?fields=user(")
            && service.Calls[1].Auth == "Bearer first" && account.Id.Contains(GoogleId)
            && account.Label.Contains("a@example.invalid") && !account.Id.Contains(Private), "Account not bound to Drive user.");
        var restored = new CloudAuth(http, store);
        Check(await restored.AccountAsync(client.Provider) == account
            && await restored.TokenAsync(account with { Label = "changed" }, false) == "first", "Session or label change broke reuse.");
        var mismatch = await RejectAsync(() => restored.TokenAsync(account with { Id = "unrelated" }, true));
        Check(mismatch.RequiresLogin && service.Calls.Count == 2, "Mismatched account must not refresh.");

        service.Reply(Rotated);
        service.Reply(User);
        Check(await auth.TokenAsync(account, true) == "second" && service.Calls[2].Body.Contains("grant_type=refresh_token")
            && service.Calls[2].Body.Contains("refresh_token=r1"), "Forced refresh failed.");
        service.Reply(Renewed);
        service.Reply(User);
        var reused = await Task.WhenAll(auth.TokenAsync(account, false), restored.TokenAsync(account, false));
        Check(reused is ["third", "third"] && service.Calls.Count == 6 && service.Calls[4].Body.Contains("refresh_token=r2")
            && store.Read(client.Provider)?.RefreshToken == "r2", "Concurrent expiry handling or rotation failed.");
        service.Reply("""{"error":"invalid_grant","error_description":"private-fixture"}""", 400);
        var revoked = await RejectAsync(() => auth.TokenAsync(account, true));
        Check(revoked.RequiresLogin && !revoked.Retryable, "Revoked credentials require a fresh login.");

        service.Reply(Granted);
        service.Reply(User.Replace("user-1", "user-2"));
        var next = await service.ConnectAsync(auth, client);
        Check(next.Id != account.Id, "Two different Drive users shared an ID.");
        await RejectAsync(() => auth.TokenAsync(account, false));
        service.Reply(Granted);
        service.Reply(User);
        var otherApp = await service.ConnectAsync(auth, client with { ClientId = "456-test.apps.googleusercontent.com" });
        Check(otherApp.Id != account.Id, "The same user under a different registration reused an ID.");
        await RejectAsync(() => auth.TokenAsync(account, false));
        await auth.DisconnectAsync(client.Provider);
        Check(await restored.AccountAsync(client.Provider) is null, "Disconnect did not remove the protected record.");
        await RejectAsync(() => auth.TokenAsync(otherApp, false));
    }

    private static async Task VerifyOneDriveSessionAsync()
    {
        var service = new Service();
        using var http = new HttpClient(service);
        var auth = new CloudAuth(http, new MemoryStore());
        var client = CloudAuthClient.Microsoft(MicrosoftId);
        service.Reply(Granted);
        service.Reply("""{"id":"root","parentReference":{"driveId":"driveA"}}""");
        var account = await service.ConnectAsync(auth, client);
        Check(service.Calls[0].Url == "https://login.microsoftonline.com/common/oauth2/v2.0/token"
            && !service.Calls[0].Body.Contains("client_secret") && account.Id.Contains(MicrosoftId)
            && service.Calls[1].Url.StartsWith("https://graph.microsoft.com/v1.0/me/drive/special/approot")
            && !account.Label.Contains(Private), "OneDrive did not bind to the app folder.");
        service.Reply(Renewed);
        service.Reply("""{"id":"root","parentReference":{"driveId":"driveB"}}""");
        var changed = await RejectAsync(() => auth.TokenAsync(account, true));
        Check(changed.RequiresLogin, "A refresh switched OneDrive accounts.");
        foreach (int status in new[] { 302, 403, 429, 503 })
        {
            service.Reply(Private, status);
            var failure = await RejectAsync(() => service.ConnectAsync(auth, client));
            Check(failure.Retryable == (status >= 429), "Unsafe redirect or retry classification.");
        }
        foreach (string invalid in new[] { Renewed, Granted.Replace("first", @"\uD800"), Granted.Replace("first", @"BAD\nvalue"),
            Granted.Replace("id_token", "error"), Granted.Replace("id_token", "scope"),
            Granted.Replace("3600", "0"), Granted.Replace("3600", "3600,\"scope\":{}"),
            Granted.Replace("3600", "3600,\"scope\":null") })
        {
            service.Reply(invalid);
            await RejectAsync(() => service.ConnectAsync(auth, client));
        }
        service.Reply(Granted);
        service.Reply("{}");
        await RejectAsync(() => service.ConnectAsync(auth, client)); // No verified identity.
        service.Reply(Granted);
        service.Reply("""{"id":"fallback-root","createdBy":{"user":{"displayName":"private-fixture\u202Etext"}}}""");
        var fallback = await service.ConnectAsync(auth, client);
        Check(fallback.Id != account.Id && !fallback.Label.Contains(Private), "The verified root ID or safe label was lost.");
        await RejectAsync(() => auth.DisconnectAsync((CloudProvider)99));
        Check(await auth.AccountAsync(client.Provider) == fallback, "An invalid provider cleared OneDrive.");
    }

#if WINDOWS
    private static async Task VerifyWindowsVaultAsync()
    {
        var profile = Directory.CreateTempSubdirectory("CaptureToDrive-Auth-");
        try
        {
            var vault = new WindowsCloudAuthStore(profile.FullName);
            var service = new Service();
            using var http = new HttpClient(service);
            service.Reply(Granted);
            service.Reply(User);
            var client = new CloudAuthClient(CloudProvider.Google, GoogleId, Private);
            var account = await service.ConnectAsync(new CloudAuth(http, vault), client);
            string file = Directory.EnumerateFiles(profile.FullName, "*", SearchOption.AllDirectories).Single();
            byte[] content = File.ReadAllBytes(file);
            Check(content.AsSpan().IndexOf("private-fixture"u8) < 0 && content.AsSpan().IndexOf("access_token"u8) < 0
                && content.AsSpan().IndexOf("example.invalid"u8) < 0, "DPAPI vault left plaintext data in the profile.");
            var restored = new CloudAuth(profile.FullName);
            Check(await restored.AccountAsync(client.Provider) == account && vault.Read(client.Provider)?.Client == client,
                "DPAPI round trip failed.");
            content[0] ^= 1;
            File.WriteAllBytes(file, content);
            await RejectAsync(() => restored.AccountAsync(client.Provider));
            await restored.DisconnectAsync(client.Provider);
            Check(!File.Exists(file), "Disconnect left credentials on disk.");
        }
        finally { profile.Delete(true); }
    }
#endif

    private sealed class MemoryStore : ICloudAuthStore
    {
        private readonly Dictionary<CloudProvider, CloudAuthSession?> _sessions = [];
        public CloudAuthSession? Read(CloudProvider provider) => _sessions.GetValueOrDefault(provider);
        public void Write(CloudProvider provider, CloudAuthSession? session) => _sessions[provider] = session;
    }

    private sealed class Service : HttpMessageHandler
    {
        private readonly Queue<HttpResponseMessage> _replies = new();
        public List<(string Url, string Body, string? Auth)> Calls { get; } = [];
        public Uri? Login { get; private set; }

        public void Reply(string json, int status = 200) =>
            _replies.Enqueue(new HttpResponseMessage((HttpStatusCode)status) { Content = new StringContent(json) });

        public async Task<CloudAccount> ConnectAsync(CloudAuth auth, CloudAuthClient client)
        {
            Task<string>? page = null;
            try
            {
                return await auth.ConnectAsync(client, uri =>
                {
                    Login = uri;
                    page = CallbackAsync(uri);
                }, default);
            }
            finally { if (page is not null) await page; }
        }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            string body = request.Content is null ? "" : await request.Content.ReadAsStringAsync(cancellationToken);
            Calls.Add((request.RequestUri!.AbsoluteUri, body, request.Headers.Authorization?.ToString()));
            return _replies.Dequeue();
        }
    }

    private static async Task<CloudFailure> RejectAsync(Func<Task> action)
    {
        try { await action(); }
        catch (CloudFailure e) when (!e.Message.Contains(Private)) { return e; }
        throw new InvalidOperationException("Expected a safe CloudFailure.");
    }

    private static void Reject(Action action)
    {
        try { action(); }
        catch (CloudFailure e) when (!e.Message.Contains(Private)) { return; }
        throw new InvalidOperationException("Expected a safe CloudFailure.");
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }
}
