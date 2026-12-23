using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;

namespace CaptureToDrive;

internal static class CloudUploadChecks
{
    private const int Chunk = 5 * 1024 * 1024;
    private const string StartDrive = "https://www.googleapis.com/upload/drive/v3/files";
    private const string DriveUrl = StartDrive + "?uploadType=resumable&upload_id=do-not-expose";
    private const string OneUrl = "https://test.up.1drv.com/up/do-not-expose";
    private const string Drive = "https://www.googleapis.com/drive/v3/files";
    private const string FolderType = "application/vnd.google-apps.folder";
    private static readonly CloudAccount Google = new(CloudProvider.Google, "client:google", "Google");
    private const string Graph = "https://graph.microsoft.com/v1.0/me/drive/";
    private const string OnePath = Graph + "items/app:/";
    private const string Fail = ":/content?@microsoft.graph.conflictBehavior=fail";
    private static readonly CloudAccount One = new(CloudProvider.OneDrive, "client:one", "One");
    private static readonly CloudFile File = new(Guid.NewGuid(), "归档 #1.bin", "application/octet-stream", [0, 5, 255]);

    public static async Task RunAsync()
    {
        await CheckFailuresAsync();
        await CheckEmptyOneDriveAsync();
        await CheckOneDriveRetriesAsync();
        await CheckOneDriveHashesAsync();
        await CheckGoogleFolderAsync();
        await CheckResumableAsync();
        await CheckLateConflictAsync();
        await CheckNonNameConflictsAsync();
        await CheckServerGuardsAsync();
        Console.WriteLine("Passed cloud upload protocol checks (mock HTTP only).");
    }

    private static async Task CheckServerGuardsAsync()
    {
        await CheckAsync(async uploader =>
        {
            Require((await FailureAsync(uploader, Google)).RequiresLogin, "401 must trigger a caller refresh.");
            var receipt = await uploader.UploadAsync(File, Google, "renewed");
            Require(receipt.Id == "file-id", "A Drive 409 needs the existing receipt.");
        }, Archive, Generate("file-id"), request =>
        {
            CheckMetadata(request, File);
            return Reply(401);
        }, request =>
        {
            Is(request, "GET", Drive + "/file-id" + request.RequestUri!.Query, "renewed");
            return Reply(404);
        }, _ => Reply(200, new { files = new[] { new { id = "folder-id", name = "截图归档", mimeType = FolderType,
            appProperties = new { captureToDrive = "archive-v1" } } } }), request =>
        {
            Is(request, "POST", StartDrive + request.RequestUri!.Query, "renewed");
            CheckMetadata(request, File);
            return Reply(409);
        }, request =>
        {
            Is(request, "GET", Drive + "/file-id" + request.RequestUri!.Query, "renewed");
            return Reply(200, DriveItem(File));
        });

        await CheckAsync(async uploader => await FailureAsync(uploader),
            _ => Reply(200, new { id = "untrusted", folder = new { }, specialFolder = new { name = "other" } }));
        await CheckAsync(async uploader => await FailureAsync(uploader, Google),
            _ => Reply(200, new { nextPageToken = "loop", files = Array.Empty<object>() }),
            _ => Reply(200, new { nextPageToken = "loop", files = Array.Empty<object>() }));
        await CheckAsync(async uploader => await FailureAsync(uploader, Google), Archive, Generate("not/an/id"));
        await CheckAsync(async uploader =>
        {
            var item = File with { Name = ".example" };
            var receipt = await uploader.UploadAsync(item, One, "test");
            Require(receipt.Name.EndsWith(".example"), "Dot file extension not retained.");
        }, Root, _ => Reply(409, new { error = new { code = "nameAlreadyExists" } }), request =>
        {
            string path = Uri.UnescapeDataString(request.RequestUri!.AbsolutePath);
            string name = path.Split(":/")[1];
            return Reply(201, new { id = "alt", name, size = 3, file = new { } });
        });

        var large = File with { Data = new byte[Chunk + 1] };
        await CheckAsync(async uploader => await FailureAsync(uploader, One, large), Root,
            _ => Reply(200, new { uploadUrl = "https://bad.up.1drv.com.example.org/do-not-expose" }));
        foreach (var url in new[] { DriveUrl.Replace("https:", "http:"), DriveUrl.Replace("www.", "user@www."),
            DriveUrl.Replace("googleapis.com", "googleapis.com.evil.example") })
            await CheckAsync(async uploader => await FailureAsync(uploader, Google), Archive, Generate("file-id"),
                _ => Location(url));

        await CheckAsync(async uploader => await FailureAsync(uploader, Google), Archive, Generate("file-id"),
            _ => Location(DriveUrl), _ => Reply(200, DriveItem(File with { Id = Guid.NewGuid() })));
        await CheckAsync(async uploader => await FailureAsync(uploader, Google), Archive, Generate("file-id"),
            _ => Location(DriveUrl), _ => Reply(308));
        await CheckAsync(async uploader => await FailureAsync(uploader), Root, _ => Reply(201, new { id = "not-a-file" }));
        await CheckAsync(async uploader =>
        {
            var receipt = await uploader.UploadAsync(File, One, "test");
            Require(receipt.WebUrl == null, "An upload session was exposed as a web link.");
        }, Root, _ => Reply(201, new { id = "ok", name = File.Name, size = 3, file = new { },
            webUrl = "https://example.sharepoint.com/_api/v2.0/uploadSession?tempauth=do-not-expose" }));
    }

    private static async Task CheckNonNameConflictsAsync()
    {
        foreach (var status in new[] { 409, 412 })
            await CheckAsync(async uploader =>
            {
                Require((await FailureAsync(uploader)).Retryable, "A state conflict must not trigger a rename.");
                var receipt = await uploader.UploadAsync(File, One, "test");
                Require(receipt.Name == File.Name, "A rejected write must retain its original name on retry.");
            }, Root, _ => Reply(status, new { error = new { code = "resourceModified", message = "do-not-expose" } }),
            Root, request =>
            {
                Is(request, "PUT", OnePath + Uri.EscapeDataString(File.Name) + Fail);
                return Reply(201, new { id = "ok", name = File.Name, size = File.Data.Length, file = new { } });
            });

        var large = File with { Data = new byte[Chunk + 1] };
        await CheckAsync(async uploader =>
            Require((await FailureAsync(uploader, One, large)).Retryable, "Ambiguous session conflict must not rename."),
            Root, _ => Reply(409));
    }

    private static async Task CheckLateConflictAsync()
    {
        var large = File with { Data = new byte[Chunk + 1] };
        string? newName = null;
        await CheckAsync(async uploader =>
        {
            var receipt = await uploader.UploadAsync(large, One, "test");
            Require(receipt.Name != File.Name && receipt.Name.EndsWith(".bin"), "Lost extension on commit conflict.");
        }, Root, _ => Reply(200, new { uploadUrl = OneUrl }),
        _ => Reply(202, new { nextExpectedRanges = new[] { $"{Chunk}-" } }),
        _ => Reply(409, new { error = new { code = "nameAlreadyExists" } }), request =>
        {
            var item = Body(request).GetProperty("item");
            newName = item.GetProperty("name").GetString();
            Is(request, "POST", OnePath + Uri.EscapeDataString(newName!) + ":/createUploadSession");
            Require(item.GetProperty("@microsoft.graph.conflictBehavior").GetString() == "fail", "Late conflict overwrite.");
            return Reply(200, new { uploadUrl = OneUrl + "2" });
        }, request =>
        {
            VerifyChunk(request, OneUrl + "2", large, 0);
            return Reply(202, new { nextExpectedRanges = new[] { $"{Chunk}-" } });
        }, _ => Reply(201, new { id = "ok", name = newName, size = large.Data.Length, file = new { } }));
    }

    private static async Task CheckResumableAsync()
    {
        var large = File with { Name = "屏幕.png", ContentType = "image/png", Data = new byte[Chunk + 3] };
        large.Data[Chunk] = 127;
        await CheckAsync(async uploader =>
        {
            Require((await FailureAsync(uploader, Google, large)).Retryable, "Interrupted Google chunk.");
            var receipt = await uploader.UploadAsync(large, Google, "test");
            Require(receipt.Id == "file-id", "Drive resume failed.");
        }, Archive, Generate("file-id"), request =>
        {
            IsApi(request, "POST", StartDrive);
            CheckMetadata(request, large);
            var headers = request.Headers.Concat(request.Content!.Headers).ToDictionary(h => h.Key, h => h.Value.Single());
            Require(request.RequestUri!.Query.Contains("uploadType=resumable")
                && headers["X-Upload-Content-Type"] == "image/png"
                && headers["X-Upload-Content-Length"] == large.Data.Length.ToString(), "Incorrect Drive initiation.");
            return Location(DriveUrl);
        }, request =>
        {
            VerifyChunk(request, DriveUrl, large, 0);
            return Reply(503);
        }, request =>
        {
            IsApi(request, "GET", Drive + "/file-id");
            return Reply(404);
        }, Archive, request =>
        {
            Is(request, "PUT", DriveUrl, null);
            Require(request.Content!.Headers.ContentRange?.ToString() == $"bytes */{large.Data.Length}"
                && request.Content.Headers.ContentLength == 0, "Not a resumable status probe.");
            var ack = Reply(308);
            ack.Headers.TryAddWithoutValidation("Range", $"bytes=0-{Chunk - 1}");
            return ack;
        }, request =>
        {
            VerifyChunk(request, DriveUrl, large, Chunk);
            return Reply(200, DriveItem(large));
        });

        await CheckAsync(async uploader =>
        {
            Require((await FailureAsync(uploader, One, large)).Retryable, "Interrupted Graph chunk.");
            var receipt = await uploader.UploadAsync(large, One, "test");
            Require(receipt.Id == "done", "Graph resume failed.");
        }, Root, request =>
        {
            Is(request, "POST", OnePath + Uri.EscapeDataString(large.Name) + ":/createUploadSession");
            var item = Body(request).GetProperty("item");
            Require(item.GetProperty("@microsoft.graph.conflictBehavior").GetString() == "fail"
                && item.GetProperty("name").GetString() == large.Name, "Graph may overwrite a concurrent file.");
            return Reply(200, new { uploadUrl = OneUrl });
        }, request =>
        {
            VerifyChunk(request, OneUrl, large, 0);
            throw new HttpRequestException("do-not-expose");
        }, Root, request =>
        {
            Is(request, "GET", OneUrl, null);
            return Reply(200, new { nextExpectedRanges = new[] { $"{Chunk}-" } });
        }, request =>
        {
            VerifyChunk(request, OneUrl, large, Chunk);
            return Reply(201, new { id = "done", file = new { }, name = large.Name, size = large.Data.Length });
        });
    }

    private static void VerifyChunk(HttpRequestMessage request, string url, CloudFile file, int start)
    {
        Is(request, "PUT", url, null);
        int length = Math.Min(file.Data.Length - start, Chunk);
        Require(request.Content!.Headers.ContentRange?.ToString() == $"bytes {start}-{start + length - 1}/{file.Data.Length}"
            && request.Content.Headers.ContentLength == length
            && request.Content.ReadAsByteArrayAsync().Result.AsSpan().SequenceEqual(file.Data.AsSpan(start, length)),
            "Wrong uploaded range or bytes.");
    }

    private static HttpResponseMessage Archive(HttpRequestMessage request)
    {
        IsApi(request, "GET", Drive);
        return Reply(200, new { files = new[] { new { id = "folder-id", name = "截图归档", mimeType = FolderType,
            appProperties = new { captureToDrive = "archive-v1" } } } });
    }

    private static HttpResponseMessage Location(string url)
    {
        var reply = Reply(200);
        reply.Headers.Location = new Uri(url);
        return reply;
    }

    private static async Task CheckGoogleFolderAsync()
    {
        var empty = File with { Data = [] };
        await CheckAsync(async uploader =>
        {
            Require((await FailureAsync(uploader, Google, empty)).Retryable, "Drive response lost.");
            var receipt = await uploader.UploadAsync(empty, Google, "test");
            Require(receipt.Id == "file-id" && receipt.WebUrl?.Host == "drive.google.com",
                "Drive did not recover the original result.");
        }, request =>
        {
            IsApi(request, "GET", Drive);
            string query = Uri.UnescapeDataString(request.RequestUri!.Query);
            Require(query.Contains("'root' in parents") && query.Contains("appProperties has")
                && query.Contains("captureToDrive") && query.Contains("archive-v1") && query.Contains("trashed"),
                "Drive must search the root for an application-owned folder.");
            return Reply(200, new { files = new[] { new { id = "foreign", name = "截图归档", mimeType = FolderType } } });
        }, Generate("folder-id"), request =>
        {
            IsApi(request, "POST", Drive);
            var folder = Body(request);
            Require(folder.GetProperty("id").GetString() == "folder-id"
                && folder.GetProperty("name").GetString() == "截图归档"
                && folder.GetProperty("mimeType").GetString() == FolderType
                && folder.GetProperty("parents")[0].GetString() == "root"
                && folder.GetProperty("appProperties").GetProperty("captureToDrive").GetString() == "archive-v1",
                "An unmarked folder with the same name was used.");
            return Reply(200, folder);
        }, Generate("file-id"), request =>
        {
            IsApi(request, "POST", Drive);
            CheckMetadata(request, empty);
            throw new TaskCanceledException("do-not-expose");
        }, request =>
        {
            IsApi(request, "GET", Drive + "/file-id");
            return Reply(200, DriveItem(empty));
        });

        foreach (string reason in new[] { "userRateLimitExceeded", "storageQuotaExceeded" })
            await CheckAsync(async uploader =>
            {
                var error = await FailureAsync(uploader, Google);
                Require(error.Retryable == (reason == "userRateLimitExceeded"), "Wrong 403 retry policy.");
                if (!error.Retryable) Require(error.Message.Contains("空间"), "Wrong quota hint.");
            }, _ => Reply(403, new { error = new { errors = new[] { new { reason } } } }));
    }

    private static void IsApi(HttpRequestMessage request, string method, string url)
    {
        Is(request, method, url + request.RequestUri!.Query);
    }

    private static Response Generate(string id) => request =>
    {
        IsApi(request, "GET", Drive + "/generateIds");
        Require(request.RequestUri!.Query.Contains("count=1"), "Need one reserved ID per intention.");
        return Reply(200, new { ids = new[] { id } });
    };

    private static JsonElement Body(HttpRequestMessage request) =>
        JsonSerializer.Deserialize<JsonElement>(request.Content!.ReadAsByteArrayAsync().Result);

    private static object DriveItem(CloudFile file) => new
    {
        id = "file-id", name = file.Name, size = file.Data.Length.ToString(), parents = new[] { "folder-id" },
        appProperties = new { captureId = file.Id }, webViewLink = "https://drive.google.com/open?id=file-id"
    };

    private static void CheckMetadata(HttpRequestMessage request, CloudFile file)
    {
        var json = Body(request);
        Require(json.GetProperty("name").GetString() == file.Name && json.GetProperty("id").GetString() == "file-id"
            && json.GetProperty("parents")[0].GetString() == "folder-id"
            && json.GetProperty("appProperties").GetProperty("captureId").GetGuid() == file.Id,
            "Drive metadata is not bound to the original intent and destination.");
    }

    private static async Task CheckFailuresAsync()
    {
        foreach (int code in new[] { 401, 403, 408, 416, 429, 503, 507, 307 })
        {
            await CheckAsync(async uploader =>
            {
                CloudFailure failure = await FailureAsync(uploader);
                Require(failure.RequiresLogin == (code == 401), "Wrong login handling.");
                Require(failure.Retryable == (code is 408 or 416 or 429 or 503), "Wrong retry handling.");
                if (code == 507) Require(failure.Message.Contains("空间"), "Missing quota guidance.");
            }, _ => Reply(code, new { error = new { message = "do-not-expose" } }));
        }
        await CheckAsync(async uploader => Require((await FailureAsync(uploader)).Retryable, "Lost network."),
            _ => throw new HttpRequestException("do-not-expose"));
    }

    private static Task CheckEmptyOneDriveAsync()
    {
        var empty = File with { Data = [] };
        return CheckAsync(async uploader =>
        {
            CloudReceipt uploaded = await uploader.UploadAsync(empty, One, "test");
            Require(uploaded.Id == "created" && uploaded.Name == File.Name && uploaded.WebUrl is null,
                "Only trusted web links should be returned.");
        }, Root, request =>
        {
            Is(request, "PUT", OnePath + Uri.EscapeDataString(empty.Name) + Fail);
            Require(request.Content?.Headers.ContentLength == 0, "Expected a zero-byte file.");
            return Reply(201, new { id = "created", name = empty.Name, size = 0, file = new { },
                webUrl = "https://onedrive.live.com.example.org/x" });
        });
    }

    private static async Task CheckOneDriveHashesAsync()
    {
        // Work/school drives can return quickXorHash without sha1Hash, including for an empty file.
        foreach ((byte[] bytes, string quickXorHash) in new (byte[], string)[]
        {
            ([], "AAAAAAAAAAAAAAAAAAAAAAAAAAA="),
            (Enumerable.Range(0, 256).Select(i => (byte)i).ToArray(), "QkGEfSisZcA7k+FCh71r2dbCayY=")
        })
        {
            var source = File with { Data = bytes };
            await CheckAsync(async uploader =>
            {
                await FailureAsync(uploader, One, source);
                Require((await uploader.UploadAsync(source, One, "test")).Id == "original", "Lost Graph result.");
            }, Root, _ => Reply(503), Root, _ => Reply(200, new { id = "original", name = source.Name,
                size = bytes.Length, file = new { hashes = new { quickXorHash } } }));
        }

        foreach (object metadata in new object[]
        {
            new { id = "x", name = File.Name, size = 3, file = new { } },
            new { id = "x", name = File.Name }
        })
            await CheckAsync(async uploader =>
            {
                await FailureAsync(uploader);
                await FailureAsync(uploader);
            }, Root, _ => Reply(503), Root, _ => Reply(200, metadata));

        await CheckAsync(async uploader => await FailureAsync(uploader), Root, _ => Reply(201, new
        {
            id = "wrong", name = File.Name, size = 3, file = new { hashes = new { sha1Hash = new string('0', 40) } }
        }));
    }

    private static async Task CheckOneDriveRetriesAsync()
    {
        string alternate = $"归档 #1 ({File.Id.ToString("N")[..12]}).bin";
        var saved = new { id = "published", name = alternate, size = 3, webUrl = "https://onedrive.live.com/x",
            file = new { hashes = new { sha1Hash = Convert.ToHexString(System.Security.Cryptography.SHA1.HashData(File.Data)) } } };
        await CheckAsync(async uploader =>
        {
            Require((await FailureAsync(uploader)).Retryable, "Lost the last PUT response.");
            await FailureAsync(uploader, One with { Id = "different" });
            var receipt = await uploader.UploadAsync(File, One, "test");
            Require(receipt.Name == alternate && receipt.WebUrl?.Host == "onedrive.live.com",
                "Expected the verified alternate, not another copy.");
            uploader.Forget(File.Id);
            await FailureAsync(uploader);
        }, Root, request =>
        {
            Is(request, "PUT", OnePath + Uri.EscapeDataString(File.Name) + Fail);
            return Reply(409, new { error = new { code = "nameAlreadyExists" } });
        }, request =>
        {
            Is(request, "PUT", OnePath + Uri.EscapeDataString(alternate) + Fail);
            Require(request.Content!.ReadAsByteArrayAsync().Result.SequenceEqual(File.Data), "Wrong upload bytes.");
            throw new HttpRequestException("do-not-expose");
        }, Root, request =>
        {
            Is(request, "GET", OnePath + Uri.EscapeDataString(alternate));
            return Reply(200, saved);
        }, Root, request =>
        {
            Is(request, "PUT", OnePath + Uri.EscapeDataString(File.Name) + Fail);
            return Reply(202, saved);
        });

        // An unrelated file of exactly the same size must never be reported as ours.
        await CheckAsync(async uploader =>
        {
            await FailureAsync(uploader);
            var receipt = await uploader.UploadAsync(File, One, "test");
            Require(receipt.Id == "published", "Same size is not proof of publication.");
        }, Root, _ => Reply(503), Root,
            _ => Reply(200, new { id = "foreign", name = File.Name, size = 3,
                file = new { hashes = new { sha1Hash = new string('0', 40) } } }),
            request =>
            {
                Is(request, "PUT", OnePath + Uri.EscapeDataString(alternate) + Fail);
                return Reply(201, saved);
            });
    }

    private static HttpResponseMessage Root(HttpRequestMessage request)
    {
        Is(request, "GET", Graph + "special/approot");
        return Reply(200, new { id = "app", folder = new { }, specialFolder = new { name = "approot" } });
    }

    private static async Task<CloudFailure> FailureAsync(CloudUploader uploader, CloudAccount? account = null,
        CloudFile? source = null)
    {
        try { await uploader.UploadAsync(source ?? File, account ?? One, "test"); }
        catch (CloudFailure error)
        {
            Require(!error.ToString().Contains("do-not-expose"), "A provider secret escaped.");
            return error;
        }
        throw new Exception("An incomplete upload was reported as successful.");
    }

    private delegate HttpResponseMessage Response(HttpRequestMessage request);

    private sealed class Script(Response[] steps) : HttpMessageHandler
    {
        public int Calls { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token)
        {
            Require(Calls < steps.Length, "Unexpected cloud request.");
            return Task.FromResult(steps[Calls++](request));
        }
    }

    private static async Task CheckAsync(Func<CloudUploader, Task> check, params Response[] steps)
    {
        var script = new Script(steps);
        using var client = new HttpClient(script);
        await check(new CloudUploader(client));
        Require(script.Calls == steps.Length, "Missing cloud request.");
    }

    private static void Is(HttpRequestMessage request, string method, string url, string? bearer = "test")
    {
        Require(request.Method.Method == method && request.RequestUri?.AbsoluteUri == url, "Wrong endpoint.");
        Require(request.Headers.Authorization?.ToString() == (bearer is null ? null : "Bearer " + bearer),
            "Missing or misplaced bearer token.");
    }

    private static HttpResponseMessage Reply(int status, object? value = null) => new((HttpStatusCode)status)
    {
        Content = new StringContent(value is null ? "" : JsonSerializer.Serialize(value), Encoding.UTF8, "application/json")
    };

    private static void Require(bool condition, string reason)
    {
        if (!condition) throw new Exception(reason);
    }
}
