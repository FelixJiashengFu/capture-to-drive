using System.Diagnostics.CodeAnalysis;
using System.Globalization;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace CaptureToDrive;

internal sealed record CloudAuthSession(CloudAuthClient Client, CloudAccount Account, string AccessToken,
    string RefreshToken, DateTimeOffset ExpiresAt)
{
    public override string ToString() => Client.Provider.ToString();
}

internal interface ICloudAuthStore
{
    CloudAuthSession? Read(CloudProvider provider);
    void Write(CloudProvider provider, CloudAuthSession? session);
}

internal sealed partial class CloudAuth(HttpClient http, ICloudAuthStore store)
{
    // A refresh must not race a disconnect or overwrite a subsequent sign-in.
    private static readonly SemaphoreSlim GoogleGate = new(1, 1);
    private static readonly SemaphoreSlim OneDriveGate = new(1, 1);

    public Task<CloudAccount?> AccountAsync(CloudProvider provider) =>
        ExclusiveAsync(provider, async () => (await ReadAsync(provider))?.Account);

    public Task DisconnectAsync(CloudProvider provider) => ExclusiveAsync(provider, async () =>
    {
        await Task.Run(() => store.Write(provider, null));
        return true;
    });

    internal Task<CloudAccount> ConnectAsync(CloudAuthClient client, Action<Uri> openBrowser, CancellationToken cancellation) =>
        ExclusiveAsync(client.Provider, async () =>
        {
            var callback = await CloudAuthLoopback.AuthorizeAsync(client, openBrowser, cancellation);
            var form = new Dictionary<string, string>
            {
                ["grant_type"] = "authorization_code", ["code"] = callback.Code,
                ["code_verifier"] = callback.Verifier, ["redirect_uri"] = callback.RedirectUri
            };
            var session = await ExchangeAsync(client, form, null, cancellation);
            return session.Account;
        }, cancellation);

    public Task<string> TokenAsync(CloudAccount account, bool forceRefresh) => ExclusiveAsync(account.Provider, async () =>
    {
        var session = await ReadAsync(account.Provider);
        if (session is null || session.Account.Id != account.Id)
            throw new CloudFailure("请重新连接提交这项任务时使用的账号。", requiresLogin: true);
        if (!forceRefresh && session.ExpiresAt > DateTimeOffset.UtcNow.AddMinutes(1)) return session.AccessToken;

        var form = new Dictionary<string, string>
        {
            ["grant_type"] = "refresh_token", ["refresh_token"] = session.RefreshToken
        };
        var renewed = await ExchangeAsync(session.Client, form, session, default);
        return renewed.AccessToken;
    });

    private Task<CloudAuthSession?> ReadAsync(CloudProvider provider) => Task.Run(() =>
    {
        var session = store.Read(provider);
        if (session is not null && (session.Client?.Provider != provider || session.Account?.Provider != provider
            || string.IsNullOrEmpty(session.Client.ClientId) || string.IsNullOrWhiteSpace(session.Account.Label)
            || session.Account.Id?.StartsWith(session.Client.ClientId + ":", StringComparison.Ordinal) != true
            || !IsToken(session.RefreshToken) || !IsToken(session.AccessToken)))
            throw new CloudFailure("保存的账号信息无效，请重新连接。", requiresLogin: true);
        return session;
    });

    // https://developers.google.com/identity/protocols/oauth2/native-app?hl=en
    // https://learn.microsoft.com/en-us/entra/identity-platform/v2-oauth2-auth-code-flow
    private async Task<CloudAuthSession> ExchangeAsync(CloudAuthClient client, Dictionary<string, string> form,
        CloudAuthSession? previous, CancellationToken cancellation)
    {
        bool google = client.Provider == CloudProvider.Google;
        string endpoint = google ? "https://oauth2.googleapis.com/token"
            : "https://login.microsoftonline.com/common/oauth2/v2.0/token";
        form["client_id"] = client.ClientId;
        if (google && client.Secret is not null) form["client_secret"] = client.Secret;
        if (!google) form["scope"] = client.Scope;
        using var request = new HttpRequestMessage(HttpMethod.Post, endpoint) { Content = new FormUrlEncodedContent(form) };
        var result = await SendAsync(request, cancellation);
        string? access = Text(result, "access_token");
        string? refresh = result.TryGetProperty("refresh_token", out _) ? Text(result, "refresh_token") : previous?.RefreshToken;
        if (!IsToken(access) || !IsToken(refresh) || !string.Equals(Text(result, "token_type"), "Bearer", StringComparison.OrdinalIgnoreCase)
            || Member(result, "expires_in") is not { ValueKind: JsonValueKind.Number } expires
            || !expires.TryGetInt32(out int seconds) || seconds <= 0)
            throw new CloudFailure("未获得有效的离线授权，请重新连接并允许访问。", requiresLogin: true);
        if (result.TryGetProperty("scope", out _) && !client.HasFileAccess(Text(result, "scope")))
            throw new CloudFailure("未获得所需的云盘文件权限，请重新授权。", requiresLogin: true);

        // Use the authenticated resource, never an unverified id_token or a display name.
        var account = await IdentifyAsync(client, access, cancellation);
        if (previous is not null && previous.Account.Id != account.Id)
            throw new CloudFailure("云盘账号与原任务不一致，请重新连接原账号。", requiresLogin: true);
        var session = new CloudAuthSession(client, account, access, refresh, DateTimeOffset.UtcNow.AddSeconds(seconds));
        await Task.Run(() => store.Write(client.Provider, session), cancellation);
        return session;
    }

    private async Task<CloudAccount> IdentifyAsync(CloudAuthClient client, string token, CancellationToken cancellation)
    {
        bool google = client.Provider == CloudProvider.Google;
        string endpoint = google ? "https://www.googleapis.com/drive/v3/about?fields=user(permissionId,emailAddress,displayName)"
            : "https://graph.microsoft.com/v1.0/me/drive/special/approot?$select=id,parentReference,createdBy";
        using var request = new HttpRequestMessage(HttpMethod.Get, endpoint);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        var result = await SendAsync(request, cancellation);
        var user = google ? Member(result, "user") : Member(Member(result, "createdBy"), "user");
        string? identity = google ? Text(user, "permissionId") : Text(Member(result, "parentReference"), "driveId");
        string kind = google ? "user" : "drive";
        if (!google && string.IsNullOrEmpty(identity))
        {
            identity = Text(result, "id");
            kind = "folder";
        }
        if (string.IsNullOrWhiteSpace(identity) || identity.Length > 512 || identity.Any(char.IsControl))
            throw new CloudFailure("无法确认云盘账号，请检查该账号的云盘权限后重新连接。", requiresLogin: true);

        string key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(kind + ":" + identity)));
        string? name = (Text(user, "emailAddress") ?? Text(user, "displayName"))?.Trim();
        if (string.IsNullOrEmpty(name) || name.Length > 80 || name.Any(c => char.GetUnicodeCategory(c) is
            UnicodeCategory.Control or UnicodeCategory.Format or UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator))
            name = google ? "Google Drive" : "OneDrive";
        return new CloudAccount(client.Provider, client.ClientId + ":" + key, $"{name} · {key[..8]}");
    }

    private async Task<JsonElement> SendAsync(HttpRequestMessage request, CancellationToken cancellation)
    {
        using var response = await http.SendAsync(request, cancellation);
        int status = (int)response.StatusCode;
        if (status is >= 300 and < 400) throw new CloudFailure("已阻止登录服务的异常重定向。");
        if (status is 408 or 429 or >= 500) throw new CloudFailure("登录服务暂时不可用，请稍后重试。", retryable: true);
        if (status == 403) throw new CloudFailure("没有云盘访问权限，请检查授权或组织策略。");
        if (!response.IsSuccessStatusCode)
            throw new CloudFailure("授权失效或客户端配置有误，请检查桌面应用注册并重新连接。", requiresLogin: true);
        try
        {
            using var json = JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(cancellation),
                new JsonDocumentOptions { AllowDuplicateProperties = false, MaxDepth = 16 });
            if (json.RootElement.ValueKind != JsonValueKind.Object || json.RootElement.TryGetProperty("error", out _))
                throw new JsonException();
            return json.RootElement.Clone();
        }
        catch (JsonException) { throw InvalidReply(); }
    }

    private static CloudFailure InvalidReply() => new("登录服务返回的信息无效，请重新连接。", requiresLogin: true);
    private static bool IsToken([NotNullWhen(true)] string? value) =>
        value is { Length: > 0 and <= 32768 } && value.All(c => c is >= '!' and <= '~');
    private static JsonElement Member(JsonElement obj, string key) =>
        obj.ValueKind == JsonValueKind.Object && obj.TryGetProperty(key, out var field) ? field : default;

    private static string? Text(JsonElement obj, string key)
    {
        var field = Member(obj, key);
        if (field.ValueKind == JsonValueKind.Undefined) return null;
        try { return field.GetString(); }
        catch (InvalidOperationException) { throw InvalidReply(); }
    }

    private static async Task<T> ExclusiveAsync<T>(CloudProvider provider, Func<Task<T>> action, CancellationToken cancellation = default)
    {
        var gate = provider switch
        {
            CloudProvider.Google => GoogleGate,
            CloudProvider.OneDrive => OneDriveGate,
            _ => throw new CloudFailure("不支持的云盘服务。")
        };
        try
        {
            await gate.WaitAsync(cancellation);
            try { return await action(); }
            finally { gate.Release(); }
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested) { throw new CloudFailure("已取消授权。"); }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException)
        {
            throw new CloudFailure("无法联系登录服务，请检查网络后重试。", retryable: true);
        }
    }
}
