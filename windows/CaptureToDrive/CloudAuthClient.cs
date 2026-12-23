using System.Text.Json;

namespace CaptureToDrive;

internal sealed record CloudAuthClient(CloudProvider Provider, string ClientId, string? Secret = null)
{
    private const string GoogleScope = "https://www.googleapis.com/auth/drive.file";
    private const string OneDriveScope = "Files.ReadWrite.AppFolder";
    internal string Scope => Provider == CloudProvider.Google ? GoogleScope : "offline_access " + OneDriveScope;

    internal bool HasFileAccess(string? granted) => granted?.Split(' ').Any(scope => Provider == CloudProvider.Google
        ? scope == GoogleScope : scope == OneDriveScope || scope == "https://graph.microsoft.com/" + OneDriveScope) == true;

    // Never include the imported desktop secret in diagnostic string representations.
    public override string ToString() => Provider.ToString();

    public static CloudAuthClient? Configured(CloudProvider provider, Func<string, string?> environment,
        Func<string, string?> metadata)
    {
        if (provider is not (CloudProvider.Google or CloudProvider.OneDrive))
            throw new CloudFailure("不支持的云盘服务。");
        bool google = provider == CloudProvider.Google;
        string? id = environment(google ? "CAPTURE_TO_DRIVE_GOOGLE_CLIENT_ID" : "CAPTURE_TO_DRIVE_MICROSOFT_CLIENT_ID");
        if (string.IsNullOrWhiteSpace(id))
            id = metadata(google ? "GoogleDriveClientID" : "OneDriveClientID");
        if (string.IsNullOrWhiteSpace(id)) return null;

        return google ? Google(id, environment("CAPTURE_TO_DRIVE_GOOGLE_CLIENT_SECRET")) : Microsoft(id);
    }

    public static CloudAuthClient Microsoft(string value)
    {
        if (!Guid.TryParseExact(value.Trim(), "D", out Guid id) || id == Guid.Empty)
            throw new CloudFailure("请使用 Microsoft Entra 应用注册中的“应用程序(客户端) ID”（带连字符的 GUID）。");
        return new(CloudProvider.OneDrive, id.ToString("D"));
    }

    public static CloudAuthClient InstalledJson(ReadOnlyMemory<byte> json)
    {
        try
        {
            // Only read the registration; never take endpoints or redirects from this file.
            using var doc = JsonDocument.Parse(json, new JsonDocumentOptions { AllowDuplicateProperties = false, MaxDepth = 12 });
            JsonElement installed = doc.RootElement.GetProperty("installed");
            return Google(installed.GetProperty("client_id").GetString(),
                installed.TryGetProperty("client_secret", out var secret) ? secret.GetString() : null);
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or KeyNotFoundException)
        {
            throw new CloudFailure("请选择从 Google Cloud 下载的“桌面应用”OAuth 客户端 JSON，而不是网页应用或服务账号文件。");
        }
    }

    private static CloudAuthClient Google(string? id, string? secret)
    {
        const string suffix = ".apps.googleusercontent.com";
        id = id?.Trim();
        secret = secret?.Trim();
        if (string.IsNullOrEmpty(id) || id.Length > 255 || !id.EndsWith(suffix, StringComparison.Ordinal)
            || id.Length == suffix.Length || id[..^suffix.Length].Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('-' or '_'))
            || secret is { Length: > 1024 } || secret?.Any(c => c is < '!' or > '~') == true)
            throw new CloudFailure("Google Drive 的客户端配置无效。请检查桌面应用的客户端 ID 或重新导入 JSON。");
        return new(CloudProvider.Google, id, string.IsNullOrEmpty(secret) ? null : secret);
    }
}
