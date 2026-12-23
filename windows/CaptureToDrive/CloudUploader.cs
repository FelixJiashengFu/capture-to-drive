using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Globalization;
using System.IO;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace CaptureToDrive;

internal sealed class CloudUploader
{
    private const string Drive = "https://www.googleapis.com/drive/v3/files";
    private const string FolderType = "application/vnd.google-apps.folder";
    private const string FolderFields = "id,name,mimeType,appProperties,trashed";
    private const string FileFields = "id,name,size,parents,appProperties,trashed,sha256Checksum,webViewLink";
    // A common 5 MiB part is 20 × 256 KiB (Drive) and 16 × 320 KiB (Graph).
    private const int ChunkSize = 5 * 1024 * 1024;
    private const string DriveSession = "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&fields=" + FileFields;
    private const string Graph = "https://graph.microsoft.com/v1.0/me/drive/";

    // SocketsHttpHandler has no disk cache. Never forward a bearer or payload on a redirect.
    private static readonly HttpClient UploadClient = new(new SocketsHttpHandler
    {
        AllowAutoRedirect = false, UseCookies = false, PooledConnectionLifetime = TimeSpan.FromMinutes(5)
    }) { MaxResponseContentBufferSize = 1024 * 1024 };
    private readonly HttpClient _http;

    public CloudUploader() : this(UploadClient) { }
    internal CloudUploader(HttpClient http) => _http = http;

    // Keep intent metadata only; the queue owns the immutable bytes and calls Forget when done.
    private sealed class Transfer(string accountId, string name)
    {
        public string AccountId { get; } = accountId;
        public string Name = name;
        public string? FolderId;
        public string? GoogleId;
        public string? NewFolderId;
        public string? Session;
        public bool Unconfirmed;
        public CloudReceipt? Receipt;
        public readonly SemaphoreSlim Gate = new(1);
    }

    private readonly ConcurrentDictionary<(Guid, CloudProvider), Transfer> _active = new();

    public void Forget(Guid id)
    {
        _active.TryRemove((id, CloudProvider.OneDrive), out _);
        _active.TryRemove((id, CloudProvider.Google), out _);
    }

    public async Task<CloudReceipt> UploadAsync(CloudFile file, CloudAccount account, string token)
    {
        if (string.IsNullOrWhiteSpace(token) || string.IsNullOrWhiteSpace(account.Id))
            throw new CloudFailure("请先连接网盘账号。", requiresLogin: true);
        if (file.Id == Guid.Empty || file.Data.Length > 128 * 1024 * 1024 || string.IsNullOrWhiteSpace(file.Name)
            || file.Name.Length > 255 || file.Name.EndsWith('.') || file.Name.EndsWith(' ')
            || file.Name.IndexOfAny(['/', '\\', ':', '?', '*', '"', '<', '>', '|']) >= 0 || file.Name.Any(char.IsControl))
            throw new CloudFailure("请检查要上传的文件名和大小（最大 128 MiB）。");

        var transfer = _active.GetOrAdd((file.Id, account.Provider), _ => new Transfer(account.Id, file.Name));
        if (account.Id != transfer.AccountId) throw new CloudFailure("请重新连接提交时使用的网盘账号。");
        await transfer.Gate.WaitAsync().ConfigureAwait(false);
        try
        {
            transfer.Receipt ??= account.Provider switch
            {
                CloudProvider.Google => await GoogleAsync(file, transfer, token).ConfigureAwait(false),
                CloudProvider.OneDrive => await OneDriveAsync(file, transfer, token).ConfigureAwait(false),
                _ => throw new CloudFailure("未知网盘服务。")
            };
            transfer.Session = null;
            return transfer.Receipt;
        }
        catch (CloudFailure failure) when (!failure.Retryable)
        {
            transfer.Session = null;
            throw;
        }
        catch (Exception error) when (error is HttpRequestException or IOException or OperationCanceledException or TimeoutException)
        {
            throw new CloudFailure("网盘连接中断，请检查网络后重试。", retryable: true);
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or FormatException or ArgumentException)
        {
            throw InvalidReply();
        }
        finally { transfer.Gate.Release(); }
    }

    // Pre-generated IDs make create idempotent even when a successful response is lost.
    // https://developers.google.com/workspace/drive/api/guides/create-file#generate-ids
    private async Task<CloudReceipt> GoogleAsync(CloudFile file, Transfer transfer, string token)
    {
        if (transfer.GoogleId != null && await GoogleProbeAsync(transfer.GoogleId, token).ConfigureAwait(false) is { } existing)
            return GoogleReceipt(existing, file, transfer);

        transfer.FolderId = await ArchiveAsync(transfer, token).ConfigureAwait(false);
        transfer.GoogleId ??= await ReserveIdAsync(token);
        using var metadata = Json(new
        {
            id = transfer.GoogleId, name = file.Name, mimeType = file.ContentType,
            parents = new[] { transfer.FolderId }, appProperties = new { captureId = file.Id }
        });
        var created = file.Data.Length == 0
            ? await SendAsync(HttpMethod.Post, Drive + "?fields=" + FileFields, token, metadata, 200, 201, 409)
            : await UploadPartsAsync(file, transfer, token, DriveSession, metadata, google: true);
        var result = created.Status is 409 or 412 ? await GoogleProbeAsync(transfer.GoogleId, token) : created.Body;
        if (result == null) throw new CloudFailure("Google Drive 尚未确认文件，请稍后重试。", retryable: true);
        return GoogleReceipt(result, file, transfer);
    }

    private async Task<JsonObject?> GoogleProbeAsync(string id, string token)
    {
        var reply = await SendAsync(HttpMethod.Get, $"{Drive}/{Uri.EscapeDataString(id)}?fields={FileFields}",
            token, null, 200, 404);
        return reply.Status == 404 ? null : reply.Body;
    }

    private async Task<string> ReserveIdAsync(string token)
    {
        var result = await SendAsync(HttpMethod.Get, Drive + "/generateIds?count=1&space=drive", token, null, 200);
        if (result.Body["ids"] is not JsonArray { Count: 1 } ids) throw InvalidReply();
        return Identifier(ids[0]);
    }

    // https://developers.google.com/workspace/drive/api/guides/search-files
    private async Task<string> ArchiveAsync(Transfer transfer, string token)
    {
        const string filter = "'root' in parents and trashed = false and name = '截图归档' and mimeType = '" + FolderType
            + "' and appProperties has { key='captureToDrive' and value='archive-v1' }";
        string search = $"{Drive}?spaces=drive&q={Uri.EscapeDataString(filter)}"
            + $"&fields=nextPageToken,incompleteSearch,files({FolderFields})&orderBy=createdTime";
        var pages = new HashSet<string>();
        string? page = null;
        do
        {
            string url = page == null ? search : search + "&pageToken=" + Uri.EscapeDataString(page);
            var result = (await SendAsync(HttpMethod.Get, url, token, null, 200)).Body;
            if (result["files"] is not JsonArray folders || result["incompleteSearch"]?.GetValue<bool>() == true)
                throw new CloudFailure("暂时无法核对 Google Drive 归档文件夹，请重试。", retryable: true);
            foreach (var folder in folders.OfType<JsonObject>())
                if (IsArchive(folder) && (transfer.FolderId == null || Id(folder) == transfer.FolderId)) return Id(folder);
            page = result["nextPageToken"]?.GetValue<string>();
            if (page != null && (!pages.Add(page) || pages.Count > 32)) throw InvalidReply();
        } while (!string.IsNullOrEmpty(page));

        if (transfer.FolderId != null) throw new CloudFailure("Google Drive 归档目录已变更，请检查原目录后再试。");
        transfer.NewFolderId ??= await ReserveIdAsync(token);
        var create = await SendAsync(HttpMethod.Post, Drive + "?fields=" + FolderFields, token, Json(new
        {
            id = transfer.NewFolderId, name = "截图归档", mimeType = FolderType, parents = new[] { "root" },
            appProperties = new { captureToDrive = "archive-v1" }
        }), 200, 201, 409);
        if (create.Status == 409) throw new CloudFailure("正在核对 Google Drive 归档目录，请稍后重试。", retryable: true);
        if (!IsArchive(create.Body) || Id(create.Body) != transfer.NewFolderId) throw InvalidReply();
        return transfer.NewFolderId;
    }

    private static bool IsArchive(JsonObject item) => item["mimeType"]?.GetValue<string>() == FolderType
        && item["name"]?.GetValue<string>() == "截图归档" && item["trashed"]?.GetValue<bool>() != true
        && item["appProperties"]?["captureToDrive"]?.GetValue<string>() == "archive-v1";

    private static CloudReceipt GoogleReceipt(JsonObject item, CloudFile file, Transfer transfer)
    {
        if (Id(item) != transfer.GoogleId || item["name"]?.GetValue<string>() != file.Name
            || item["size"]?.ToString() != file.Data.Length.ToString(CultureInfo.InvariantCulture)
            || item["trashed"]?.GetValue<bool>() == true || item["parents"] is not JsonArray { Count: 1 } parents
            || parents[0]?.GetValue<string>() != transfer.FolderId
            || item["appProperties"]?["captureId"]?.GetValue<string>() != file.Id.ToString()
            || (item["sha256Checksum"]?.GetValue<string>() is { } hash
                && !Convert.ToHexString(SHA256.HashData(file.Data)).Equals(hash, StringComparison.OrdinalIgnoreCase)))
            throw InvalidReply();
        return new CloudReceipt(Id(item), file.Name, WebLink(item["webViewLink"]?.GetValue<string>(), google: true));
    }

    // https://learn.microsoft.com/en-us/graph/onedrive-sharepoint-appfolder
    private async Task<CloudReceipt> OneDriveAsync(CloudFile file, Transfer transfer, string token)
    {
        var root = (await SendAsync(HttpMethod.Get, Graph + "special/approot", token, null, 200).ConfigureAwait(false)).Body;
        if (root["folder"] is not JsonObject || root["specialFolder"]?["name"]?.GetValue<string>() != "approot")
            throw new CloudFailure("无法确认 OneDrive 的应用专用文件夹。");
        string folder = Id(root);
        transfer.FolderId ??= folder;
        if (folder != transfer.FolderId) throw new CloudFailure("OneDrive 应用文件夹已变更，请检查原账号和目录。");

        while (true)
        {
            string name = transfer.Name;
            string path = $"{Graph}items/{Uri.EscapeDataString(folder)}:/{Uri.EscapeDataString(name)}";
            bool recovering = transfer.Unconfirmed;
            if (recovering)
            {
                var probe = await SendAsync(HttpMethod.Get, path, token, null, 200, 404);
                if (probe.Status == 200)
                {
                    var found = OneReceipt(probe.Body, name, folder, file.Data, probe: true);
                    if (found != null) return found;
                    UseAlternate(file, transfer);
                    continue;
                }
            }

            // The default for PUT is replace. Require the service to enforce creation atomically.
            // https://learn.microsoft.com/en-us/graph/api/resources/driveitem?view=graph-rest-1.0#instance-attributes
            Reply put;
            if (file.Data.Length <= ChunkSize)
            {
                transfer.Unconfirmed = true;
                var bytes = new ByteArrayContent(file.Data);
                bytes.Headers.ContentType = new MediaTypeHeaderValue(file.ContentType);
                put = await SendAsync(HttpMethod.Put, path + ":/content?@microsoft.graph.conflictBehavior=fail",
                    token, bytes, 200, 201, 409, 412);
            }
            else
            {
                using var metadata = Json(new
                {
                    item = new Dictionary<string, string> { ["name"] = name, ["@microsoft.graph.conflictBehavior"] = "fail" }
                });
                put = await UploadPartsAsync(file, transfer, token, path + ":/createUploadSession", metadata, google: false);
            }
            if (put.Status is 200 or 201)
                return OneReceipt(put.Body, name, folder, file.Data, probe: false) ?? throw InvalidReply();
            // A 409 can also mean a concurrent update. Only an explicit name conflict authorizes a rename.
            if (recovering || !put.NameConflict)
            {
                transfer.Unconfirmed = recovering;
                transfer.Session = null;
                throw new CloudFailure("OneDrive 文件状态已改变，请稍后重新核对。", retryable: true);
            }
            UseAlternate(file, transfer);
        }
    }

    private static CloudReceipt? OneReceipt(JsonObject item, string name, string folder, byte[] bytes, bool probe)
    {
        string id = Id(item);
        if (item["file"] is not JsonObject file || item["folder"] != null || item["deleted"] != null
            || item["name"]?.GetValue<string>() != name || item["size"]?.GetValue<long>() is not long size || size < 0
            || (item["parentReference"]?["id"]?.GetValue<string>() is { } parent && parent != folder))
            throw InvalidReply();
        if (size != bytes.Length) return null;

        // A lost PUT can be recovered only with content evidence, never a name/length match alone.
        if (file["hashes"]?["sha1Hash"]?.GetValue<string>() is { } sha1)
        {
            if (sha1.Length != 40 || !sha1.All(Uri.IsHexDigit)) throw InvalidReply();
            if (!Convert.ToHexString(SHA1.HashData(bytes)).Equals(sha1, StringComparison.OrdinalIgnoreCase)) return null;
        }
        else if (file["hashes"]?["quickXorHash"]?.GetValue<string>() is { } quick)
        {
            if (Convert.FromBase64String(quick).Length != 20) throw InvalidReply();
            if (quick != QuickXor(bytes)) return null;
        }
        else if (probe) throw new CloudFailure("无法核对 OneDrive 文件内容，请在网盘检查后重试。");
        return new CloudReceipt(id, name, WebLink(item["webUrl"]?.GetValue<string>()));
    }

    // Graph exposes this change detector across both personal and organization accounts.
    // https://learn.microsoft.com/en-us/onedrive/developer/code-snippets/quickxorhash
    private static string QuickXor(byte[] data)
    {
        byte[] result = new byte[20];
        BinaryPrimitives.WriteInt64LittleEndian(result.AsSpan(12), data.LongLength);
        int bit = 0;
        foreach (byte b in data)
        {
            int index = bit / 8, shifted = b << (bit % 8);
            result[index] ^= (byte)shifted;
            result[(index + 1) % 20] ^= (byte)(shifted >> 8);
            bit = (bit + 11) % 160;
        }
        return Convert.ToBase64String(result);
    }

    private static void UseAlternate(CloudFile file, Transfer transfer)
    {
        if (transfer.Name != file.Name) throw new CloudFailure("OneDrive 已有同名文件，请改名后再上传。");
        string suffix = $" ({file.Id.ToString("N")[..12]})" + Path.GetExtension(file.Name);
        string stem = Path.GetFileNameWithoutExtension(file.Name);
        if (stem.Length == 0) stem = "File";
        int length = Math.Min(stem.Length, 255 - suffix.Length);
        if (length > 0 && char.IsHighSurrogate(stem[length - 1])) length--;
        if (length < 1) throw new CloudFailure("OneDrive 文件名过长，请缩短后再试。");
        transfer.Name = stem[..length] + suffix;
        transfer.Session = null;
        transfer.Unconfirmed = false;
    }

    private static StringContent Json(object value) => new(JsonSerializer.Serialize(value), Encoding.UTF8, "application/json");

    // https://developers.google.com/workspace/drive/api/guides/manage-uploads#resumable
    // https://learn.microsoft.com/en-us/graph/api/driveitem-createuploadsession?view=graph-rest-1.0
    private async Task<Reply> UploadPartsAsync(CloudFile file, Transfer transfer, string token,
        string startUrl, HttpContent metadata, bool google)
    {
        int offset = 0;
        int total = file.Data.Length;
        if (transfer.Session != null)
        {
            // A dropped response does not tell us how many bytes reached the service.
            var status = google
                ? await SendAsync(HttpMethod.Put, transfer.Session, null, new ByteArrayContent([])
                    { Headers = { ContentRange = new ContentRangeHeaderValue(total) } }, 200, 201, 308, 404, 410)
                : await SendAsync(HttpMethod.Get, transfer.Session, null, null, 200, 404, 410);
            if (status.Status is 404 or 410) transfer.Session = null;
            else if (google && status.Status is 200 or 201) return status;
            else offset = NextOffset(status, google, total);
        }
        if (transfer.Session == null)
        {
            if (google)
            {
                metadata.Headers.Add("X-Upload-Content-Type", file.ContentType);
                metadata.Headers.Add("X-Upload-Content-Length", total.ToString(CultureInfo.InvariantCulture));
            }
            var start = await SendAsync(HttpMethod.Post, startUrl, token, metadata, 200, 409, 412);
            if (start.Status != 200) return start;
            string? value = google ? start.Location : start.Body["uploadUrl"]?.GetValue<string>();
            transfer.Session = SessionUrl(value, google);
        }

        // Bound even a malformed server that acknowledges only a byte at a time.
        for (int parts = 0; offset < total && parts < 512; parts++)
        {
            int count = Math.Min(ChunkSize, total - offset);
            var part = new ByteArrayContent(file.Data, offset, count);
            part.Headers.ContentType = new MediaTypeHeaderValue(file.ContentType);
            part.Headers.ContentRange = new ContentRangeHeaderValue(offset, offset + count - 1, total);
            bool last = offset + count == total;
            if (last) transfer.Unconfirmed = true;
            var reply = await SendAsync(HttpMethod.Put, transfer.Session, null, part,
                200, 201, google ? 308 : 202, 404, 409, 410, 412);
            if (reply.Status is 404 or 410)
            {
                transfer.Session = null;
                throw new CloudFailure("上传会话已过期，请稍后重试。", retryable: true);
            }
            if (reply.Status is 409 or 412) return reply;
            if (reply.Status is 200 or 201) return last ? reply : throw InvalidReply();
            int next = NextOffset(reply, google, total);
            if (next <= offset || next > offset + count) throw InvalidReply();
            offset = next;
        }
        throw InvalidReply();
    }

    private static int NextOffset(Reply reply, bool google, int total)
    {
        if (google)
        {
            if (reply.Range == null) return 0;
            if (RangeHeaderValue.TryParse(reply.Range, out var range) && range.Unit == "bytes"
                && range.Ranges.Count == 1 && range.Ranges.First() is { From: 0, To: long end }
                && end < total - 1) return (int)end + 1;
        }
        else if (reply.Body["nextExpectedRanges"] is JsonArray { Count: > 0 } ranges
            && ranges[0]?.GetValue<string>()?.Split('-', 2) is [var first, _]
            && int.TryParse(first, NumberStyles.None, CultureInfo.InvariantCulture, out int offset)
            && offset < total) return offset;
        throw InvalidReply();
    }

    private static string SessionUrl(string? value, bool google)
    {
        if (!Uri.TryCreate(value, UriKind.Absolute, out var url) || !Secure(url) || url.Fragment.Length > 0
            || !(google ? url.IdnHost == "www.googleapis.com" && url.AbsolutePath == "/upload/drive/v3/files"
                : url.IdnHost.EndsWith(".up.1drv.com", StringComparison.Ordinal)
                    || url.IdnHost.EndsWith(".sharepoint.com", StringComparison.Ordinal)))
            throw new CloudFailure("网盘返回的上传地址不受信任，已停止上传。");
        return url.OriginalString;
    }

    private static string Id(JsonObject item) => Identifier(item["id"]);

    private static string Identifier(JsonNode? value)
    {
        string? id = value?.GetValue<string>();
        if (string.IsNullOrWhiteSpace(id) || id.Length > 1024 || id is "." or ".."
            || id.IndexOfAny(['/', '\\', ':', '?', '#']) >= 0 || id.Any(c => char.IsControl(c) || char.IsWhiteSpace(c)))
            throw InvalidReply();
        return id;
    }

    private static bool Secure(Uri url) => url.Scheme == Uri.UriSchemeHttps && url.IsDefaultPort
        && url.UserInfo.Length == 0 && url.IsWellFormedOriginalString();

    private static Uri? WebLink(string? value, bool google = false)
    {
        if (!Uri.TryCreate(value, UriKind.Absolute, out var url) || !Secure(url) || url.Fragment.Length > 0)
            return null;
        bool viewer = google ? url.IdnHost is "drive.google.com" or "docs.google.com"
            : url.IdnHost == "onedrive.live.com" || url.IdnHost.EndsWith(".sharepoint.com", StringComparison.Ordinal);
        if (!viewer || Uri.UnescapeDataString(url.AbsolutePath).Contains("/_api/", StringComparison.OrdinalIgnoreCase))
            return null;
        foreach (string pair in url.Query.TrimStart('?').Split('&'))
        {
            string key = Uri.UnescapeDataString(pair.Split('=', 2)[0]).ToLowerInvariant();
            if (key is "authkey" or "tempauth" or "sig" or "signature" or "upload_id" or "x-goog-signature"
                || key.EndsWith("token", StringComparison.Ordinal)) return null;
        }
        return url;
    }

    private static CloudFailure InvalidReply() => new("网盘未返回有效的文件信息，未确认上传。请检查后重试。");

    private static CloudFailure Forbidden(byte[] data)
    {
        try
        {
            if (JsonNode.Parse(data)?["error"]?["errors"] is JsonArray errors)
                foreach (var problem in errors)
                    switch (problem?["reason"]?.GetValue<string>())
                    {
                        case "storageQuotaExceeded": return new CloudFailure("网盘空间不足，请清理后重试。");
                        case "userRateLimitExceeded":
                        case "rateLimitExceeded": return new CloudFailure("请求次数过多，请稍后重试。", retryable: true);
                    }
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or ArgumentException) { }
        return new CloudFailure("网盘拒绝访问，请检查应用权限或组织策略。");
    }

    private static bool IsNameConflict(byte[] data)
    {
        try
        {
            using var document = JsonDocument.Parse(data);
            var root = document.RootElement;
            return root.ValueKind == JsonValueKind.Object && root.TryGetProperty("error", out var error)
                && error.ValueKind == JsonValueKind.Object && error.TryGetProperty("code", out var code)
                && code.ValueKind == JsonValueKind.String && code.ValueEquals("nameAlreadyExists");
        }
        catch (JsonException) { return false; }
    }

    private sealed record Reply(int Status, JsonObject Body, string? Location, string? Range, bool NameConflict);

    private async Task<Reply> SendAsync(HttpMethod method, string url, string? token, HttpContent? body,
        params int[] expected)
    {
        using var request = new HttpRequestMessage(method, url) { Content = body };
        if (token != null) request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        using var response = await _http.SendAsync(request).ConfigureAwait(false);
        int status = (int)response.StatusCode;
        if (!expected.Contains(status)) throw status switch
        {
            401 => new CloudFailure("网盘授权已失效，请重新连接原账号。", requiresLogin: true),
            403 => Forbidden(await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false)),
            507 => new CloudFailure("网盘空间不足，请清理后重试。"),
            408 or 416 or 423 or 429 or >= 500 and < 600 => new CloudFailure("网盘服务暂时不可用，请稍后重试。", retryable: true),
            >= 300 and < 400 => new CloudFailure("已阻止网盘返回的意外跳转。"),
            _ => new CloudFailure("网盘未能接收文件，请检查文件名和网盘设置。")
        };
        byte[] data = await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
        var json = status >= 300 || data.Length == 0 ? new JsonObject() : JsonNode.Parse(data) as JsonObject ?? throw InvalidReply();
        string? range = response.Headers.TryGetValues("Range", out var ranges) ? ranges.Single() : null;
        return new Reply(status, json, response.Headers.Location?.OriginalString, range,
            status == 409 && data.Length > 0 && IsNameConflict(data));
    }
}
