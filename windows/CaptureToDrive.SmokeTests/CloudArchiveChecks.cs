using System.IO;
using System.Text.Json;

namespace CaptureToDrive;

internal static class CloudArchiveChecks
{
    public static async Task RunAsync()
    {
        var root = Directory.CreateTempSubdirectory("CaptureToDrive-Cloud-");
        try
        {
            VerifySettingsAndLegacyData(root.FullName);
            await VerifySyncDrivesAsync(root.FullName);
            await VerifyReceiptOwnershipAsync(root.FullName);
            await VerifyCloudOnlyAsync(root.FullName);
            await VerifyLocalCopyAndReauthenticationAsync(root.FullName);
            await VerifyDualRecoveryAsync(root.FullName);
            await VerifyImportAsync(root.FullName);
        }
        finally
        {
            root.Delete(recursive: true);
        }
    }

    private static void VerifySettingsAndLegacyData(string root)
    {
        string profile = Path.Combine(root, "old-profile");
        var store = new CaptureStore(profile);
        Require(store.ReadSettings() is { Mode: ArchiveMode.Google, CopyFolder: null, AutoUpload: true },
            "New settings must start on Google Drive without a local copy.");
        var target = new DriveTarget(Directory.CreateDirectory(Path.Combine(root, "legacy")).FullName, false);
        string queued = store.EnqueueScreenshot(stream => stream.WriteByte(123));
        string retired = Directory.CreateDirectory(Path.Combine(store.PendingFolder, $".CaptureToDrive-{Guid.NewGuid():N}.done")).FullName;
        File.WriteAllText(Path.Combine(retired, "payload"), "untouched");
        string settingsPath = Path.Combine(profile, "settings.json");
        File.WriteAllText(settingsPath, JsonSerializer.Serialize(new { Target = target, AutoUpload = false }));
        CaptureSettings upgraded = store.ReadSettings();
        Require(upgraded == new CaptureSettings(target, AutoUpload: false, Mode: ArchiveMode.Google, CopyFolder: null),
            "The previous sync folder must never authorize a cloud copy or change the auto-upload preference.");
        string copyFolder = Directory.CreateDirectory(Path.Combine(root, "selected-copy")).FullName;
        var both = upgraded with { Mode = ArchiveMode.Both, CopyFolder = copyFolder };
        store.SaveSettings(both);
        Require(store.ReadSettings() == both && store.CountPending() == 1
            && File.ReadAllBytes(Path.Combine(store.PendingFolder, queued)).Single() == 123
            && File.ReadAllText(Path.Combine(retired, "payload")) == "untouched"
            && !Directory.EnumerateFileSystemEntries(target.Root).Any(),
            "Saving cloud settings or checking old queue size must not publish, move or delete legacy items.");
        Require(store.GetCopyFolderError(store.PendingFolder) is not null,
            "A local copy must not end up in the app profile or legacy queue.");
        Console.WriteLine("Passed cloud defaults, opt-in copy, settings migration and legacy isolation.");
    }

    private static readonly CaptureSettings Both = new(Mode: ArchiveMode.Both);
    private static CloudAccount Account(CloudProvider provider) => new(provider, provider + "-A", "A");

    private static async Task VerifyImportAsync(string root)
    {
        var store = new CaptureStore(Path.Combine(root, "import"));
        bool oneDrive = false;
        var archive = new CloudArchive(store, provider => Task.FromResult<CloudAccount?>(
            provider == CloudProvider.OneDrive && !oneDrive ? null : Account(provider)),
            (_, _) => throw new InvalidOperationException(), (_, _, _) => throw new InvalidOperationException(), _ => { });
        bool wrote = false;
        try
        {
            await archive.EnqueueAsync(Both, [], output => wrote = true);
            throw new InvalidOperationException("Missing OneDrive did not prevent dual-cloud submission.");
        }
        catch (CloudFailure failure) when (failure.Message.Contains("OneDrive")) { }
        Require(!wrote && archive.Count == 0, "Do not even encode the PNG before both accounts are connected.");
        oneDrive = true;
        string source = Path.Combine(root, "文件.bin");
        File.WriteAllBytes(source, [1, 2, 3]);
        CloudSource before = CloudSource.Inspect(source);
        File.WriteAllBytes(source, [9, 10]);
        CloudImport mixed = await archive.EnqueueAsync(Both, [before, CloudSource.Inspect(root), CloudSource.Inspect(source)]);
        Require(mixed is { Accepted: 1, Failed.Count: 2 } && archive.Count == 1,
            "Reject changed or non-file inputs without blocking later files in the same batch.");
        string large = Path.Combine(root, "oversized.bin");
        using (FileStream file = File.Create(large)) file.SetLength(128L * 1024 * 1024);
        var limit = await archive.EnqueueAsync(Both, [CloudSource.Inspect(large)]);
        Require(limit.Accepted == 0 && limit.Error?.Contains("128 MiB") == true && archive.Count == 1,
            "Count previously frozen bytes against the 128 MiB cap before reading a large file.");
        try
        {
            await archive.EnqueueAsync(Both, [], output => output.SetLength(128L * 1024 * 1024));
            throw new InvalidOperationException("PNG encoding must respect the remaining byte budget.");
        }
        catch (CloudFailure failure) when (failure.Message.Contains("128 MiB")) { }
        var many = await archive.EnqueueAsync(Both, Enumerable.Repeat(CloudSource.Inspect(source), 64).ToArray());
        Require(many is { Accepted: 63, Failed.Count: 1 } && many.Error?.Contains("64") == true
            && archive.Count == 64 && !Directory.Exists(store.ProfileFolder),
            "Do not evict older files or fall back to disk at the 64 item cap.");
        Console.WriteLine("Passed account preflight, changed files, bounded batches and PNG memory limits.");
    }

    private sealed class Clock : TimeProvider
    {
        public DateTimeOffset Now { get; set; } = DateTimeOffset.UnixEpoch;
        public override DateTimeOffset GetUtcNow() => Now;
    }

    private static async Task VerifySyncDrivesAsync(string root)
    {
        var store = new CaptureStore(Path.Combine(root, "personal-profile"));
        string old = store.EnqueueScreenshot(output => output.WriteByte(11));
        string copy = Directory.CreateDirectory(Path.Combine(root, "unused-copy")).FullName;
        var settings = new CaptureSettings(new DriveTarget(copy, false), CopyFolder: copy);
        var clock = new Clock();
        var archive = new CloudArchive(store, _ => throw new InvalidOperationException("Unexpected sign-in"),
            (_, _) => throw new InvalidOperationException(), (_, _, _) => throw new InvalidOperationException(), _ => { }, clock);
        var modes = new[] { ArchiveMode.BaiduPan, ArchiveMode.AliyunDrive, ArchiveMode.Weiyun };
        string input = Path.Combine(root, "化学笔记.txt");
        File.WriteAllText(input, "从剪贴板复制");
        Require((int)ArchiveMode.Folder == 3 && store.GetSyncFolderError(store.PendingFolder) is not null
            && store.GetSyncFolderError("relative") is not null, "Keep existing mode IDs and reject unsafe folders.");
        foreach (var mode in modes)
        {
            settings = settings with { Mode = mode };
            try
            {
                await archive.EnqueueAsync(settings, [], _ => throw new InvalidOperationException("Encoded unbound paste"));
                throw new InvalidOperationException("Missing sync mapping did not stop submission.");
            }
            catch (CloudFailure failure) when (failure.Message.Contains(mode.SyncName())) { }
            string folder = Directory.CreateDirectory(Path.Combine(root, mode.SyncName())).FullName;
            settings = settings.WithSyncFolder(mode, folder);
            store.SaveSettings(settings);
            Require(store.ReadSettings() == settings && store.GetSyncFolderError(folder) is null, "Settings did not persist.");
            string existing = Path.Combine(folder, Path.GetFileName(input));
            File.WriteAllText(existing, "旧文件");
            var job = await archive.EnqueueAsync(settings, [CloudSource.Inspect(input)]);
            var result = await archive.SendNextAsync();
            Require(result is { Complete: true } && result.Targets.Single().SyncMode == mode
                && result.Targets.Single().WebUrl is null && result.BelongsTo(job, [], settings)
                && !result.BelongsTo(job, [], settings with { Mode = ArchiveMode.Folder })
                && !result.BelongsTo(job, [], settings.WithSyncFolder(mode, copy))
                && File.ReadAllText(existing) == "旧文件"
                && File.ReadAllText(Directory.GetFiles(folder, "化学笔记 (*).txt").Single()) == File.ReadAllText(input),
                "Folder receipts must be scoped to the exact original paste and mapping, with no overwrite.");
        }

        string missing = Path.Combine(root, "unmounted");
        var original = settings.WithSyncFolder(ArchiveMode.Weiyun, missing);
        store.SaveSettings(original);
        await archive.EnqueueAsync(original, [], buffer => buffer.WriteByte(123));
        Require((await archive.SendNextAsync())?.Targets.Single() is { AutoRetry: true, SavedName: null }
            && !Directory.Exists(missing), "Never recreate a missing mount point.");
        Directory.CreateDirectory(missing);
        store.SaveSettings(original with { Mode = ArchiveMode.BaiduPan });
        clock.Now = clock.Now.AddMinutes(1);
        Require(await archive.SendNextAsync() is { Complete: true }
            && File.ReadAllBytes(Directory.GetFiles(missing).Single()).Single() == 123,
            "After a mode change, automatic recovery must still write to the original folder.");

        await archive.EnqueueAsync(original, [], buffer => buffer.WriteByte(99));
        archive.PauseSync(ArchiveMode.Weiyun, null);
        clock.Now = clock.Now.AddMinutes(10);
        Require(await archive.SendNextAsync() is null && archive.Count == 1,
            "Unlink and immediate restore must still require an explicit retry.");
        foreach (string? changed in new[] { copy, null })
        {
            store.SaveSettings(original.WithSyncFolder(ArchiveMode.Weiyun, changed));
            archive.RetryFailed();
            Require((await archive.SendNextAsync())?.Targets.Single() is { AutoRetry: false, SavedName: null, Error: not null }
                && Directory.GetFiles(missing).Length == 1, "Changing or unlinking the folder must pause old work.");
        }
        store.SaveSettings(original);
        archive.RetryFailed();
        Require(await archive.SendNextAsync() is { Complete: true } && Directory.GetFiles(missing).Length == 2
            && !Directory.EnumerateFileSystemEntries(copy).Any() && store.CountPending() == 1
            && File.ReadAllBytes(Path.Combine(store.PendingFolder, old)).Single() == 11,
            "Do not reuse the direct-upload copy folder or touch old pending items.");
        string suggestion = Directory.CreateDirectory(Path.Combine(root, "BaiduSyncdisk")).FullName;
        Require(SyncDrive.SuggestFolder(ArchiveMode.BaiduPan, [root]) == suggestion
            && SyncDrive.SuggestFolder(ArchiveMode.Weiyun, [root]) is null
            && !Directory.EnumerateFileSystemEntries(suggestion).Any(), "Suggestions must be provider-specific and read-only.");
        string alias = Path.Combine(root, "redirected");
        try { Directory.CreateSymbolicLink(alias, copy); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            Console.WriteLine("Windows symbolic link creation unavailable. Skipping the redirect case.");
        }
        if (Directory.Exists(alias))
        {
            Require(original.WithSyncFolder(ArchiveMode.Weiyun, alias).WeiyunFolder == copy,
                "Resolve a link when the user selects it.");
            var redirected = original with { WeiyunFolder = alias };
            store.SaveSettings(redirected);
            await archive.EnqueueAsync(redirected, [], buffer => buffer.WriteByte(55));
            Require((await archive.SendNextAsync())?.Targets.Single() is { AutoRetry: false, SavedName: null }
                && !Directory.EnumerateFileSystemEntries(copy).Any(), "Reject a redirected folder on delivery.");
        }
        Console.WriteLine("Passed three sync folders, settings isolation, conflict handling, offline recovery and unlinking.");
    }

    private static async Task VerifyDualRecoveryAsync(string root)
    {
        foreach (CloudProvider failed in Enum.GetValues<CloudProvider>())
        {
            var clock = new Clock();
            var sent = new List<(CloudProvider Provider, Guid Id, byte[] Bytes)>();
            var forgotten = new List<Guid>();
            CloudAccount current = Account(failed);
            bool online = false;
            var store = new CaptureStore(Path.Combine(root, "retry-profile"));
            var archive = new CloudArchive(store, p => Task.FromResult<CloudAccount?>(p == failed ? current : Account(p)),
                (_, _) => Task.FromResult("test"), (file, account, _) =>
                {
                    sent.Add((account.Provider, file.Id, file.Data.ToArray()));
                    if (account.Provider == failed && !online) throw new CloudFailure("offline", retryable: true);
                    return Task.FromResult(new CloudReceipt("ok", file.Name));
                }, forgotten.Add, clock);
            string source = Path.Combine(root, "frozen.bin");
            byte[] original = [255, 46];
            File.WriteAllBytes(source, original);
            await archive.EnqueueAsync(Both, [CloudSource.Inspect(source)]);
            File.WriteAllBytes(source, [8]);
            var partial = await archive.SendNextAsync();
            Require(partial is { Complete: false } && partial.Targets.Single(t => t.Provider == failed).Error == "offline"
                && partial.Targets.Single(t => t.Provider != failed).SavedName == "frozen.bin"
                && sent.Count == 2 && archive.Count == 1 && forgotten.Count == 0,
                "A cloud failure must not block or claim success on behalf of its peer.");
            clock.Now = clock.Now.AddSeconds(1);
            Require(await archive.SendNextAsync() is null, "A transient error should back off before retrying.");
            clock.Now = clock.Now.AddMinutes(1);
            online = true;
            current = current with { Id = "B" };
            Require(await archive.SendNextAsync() is { Complete: false } && sent.Count == 2,
                "The pending branch must reject a different account with the same display label.");
            clock.Now = clock.Now.AddHours(1);
            current = Account(failed) with { Label = "Renamed" };
            Require(await archive.SendNextAsync() is null, "Reconnect alone must not resume a login failure.");
            archive.RetryFailed();
            Require(await archive.SendNextAsync() is { Complete: true } && archive.Count == 0
                && sent.Count == 3 && sent.Last().Provider == failed && forgotten.Single() == sent[0].Id
                && sent.All(s => s.Id == sent[0].Id && s.Bytes.SequenceEqual(original)),
                "Retry only the incomplete branch using the original snapshot, provider and stable ID.");
        }
        Console.WriteLine("Passed dual-cloud partial failures in either order, frozen data, backoff and account changes.");
    }

    private static async Task VerifyLocalCopyAndReauthenticationAsync(string root)
    {
        var store = new CaptureStore(Path.Combine(root, "copy-profile"));
        bool reject = false;
        bool invalidReceipt = false;
        var tokens = new List<bool>();
        var archive = new CloudArchive(store, p => Task.FromResult<CloudAccount?>(Account(p)),
            (_, forced) => { tokens.Add(forced); return Task.FromResult("test"); },
            (file, _, _) => reject ? throw new CloudFailure("sign in", requiresLogin: true)
                : Task.FromResult(new CloudReceipt(invalidReceipt ? "" : "ok", file.Name)), _ => { });
        string folder = Path.Combine(root, "copies");
        string source = Path.Combine(root, "author.txt");
        File.WriteAllText(source, "original");
        var settings = new CaptureSettings(Mode: ArchiveMode.OneDrive, CopyFolder: folder);
        await archive.EnqueueAsync(settings, [CloudSource.Inspect(source)]);
        var report = await archive.SendNextAsync();
        Require(report is { Complete: false } && report.Targets.Single(t => t.Provider is null).Error is not null
            && report.Targets.Single(t => t.Provider == CloudProvider.OneDrive).SavedName == "author.txt",
            "An unavailable copy directory must not stop OneDrive.");
        Directory.CreateDirectory(folder);
        string existing = Path.Combine(folder, "author.txt");
        File.WriteAllText(existing, "do not overwrite");
        archive.RetryFailed();
        Require(await archive.SendNextAsync() is { Complete: true } && tokens.Count == 1
            && File.ReadAllText(existing) == "do not overwrite"
            && File.ReadAllText(Directory.GetFiles(folder, "author (*).txt").Single()) == "original",
            "On retry only copy the missing file, under a non-conflicting name.");

        reject = true;
        await archive.EnqueueAsync(settings, [CloudSource.Inspect(source)]);
        Require(await archive.SendNextAsync() is { Complete: false } && tokens.SequenceEqual([false, false, true])
            && Directory.GetFiles(folder).Length == 3, "Refresh once after 401 and keep the completed copy.");
        reject = false;
        invalidReceipt = true;
        archive.RetryFailed();
        Require(await archive.SendNextAsync() is { Complete: false }, "An empty receipt is not success.");
        invalidReceipt = false;
        archive.RetryFailed();
        Require(await archive.SendNextAsync() is { Complete: true } && Directory.GetFiles(folder).Length == 3,
            "Retrying the cloud must not repeat a successful copy.");
        await archive.EnqueueAsync(settings with { CopyFolder = null }, [CloudSource.Inspect(source)]);
        Require(await archive.SendNextAsync() is { Complete: true } && Directory.GetFiles(folder).Length == 3
            && !Directory.Exists(store.PendingFolder), "Disabling copies must not touch old files or Pending.");
        Console.WriteLine("Passed independent copy retries, no overwrite, refresh-once and receipt validation.");
    }

    private static async Task VerifyCloudOnlyAsync(string root)
    {
        string sandbox = Directory.CreateDirectory(Path.Combine(root, "cloud-only")).FullName;
        var store = new CaptureStore(Path.Combine(sandbox, "profile"));
        // Keep fixture creation outside the watch root: FSEvents may report pre-start writes.
        string source = Path.Combine(root, "document.txt");
        File.WriteAllText(source, "hello");
        var clock = new Clock();
        var finish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var started = new List<string>();
        var forgotten = new List<Guid>();
        int intactPng = 0;
        byte[] png = Convert.FromBase64String(
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGPwrqgDAAJTAUIf/F35AAAAAElFTkSuQmCC");
        var archive = new CloudArchive(store, p => Task.FromResult<CloudAccount?>(Account(p)),
            (_, _) => Task.FromResult("test"), async (file, _, _) =>
            {
                started.Add(file.Name);
                if (file.ContentType == "image/png" && file.Data.SequenceEqual(png)) intactPng++;
                await finish.Task;
                if (started.Count == 1) throw new CloudFailure("offline", retryable: true);
                if (file.Name == "document.txt") throw new CloudFailure("test rejection");
                return new CloudReceipt("ok", file.Name);
            }, forgotten.Add, clock);

        var barrier = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var unexpected = new System.Collections.Concurrent.ConcurrentQueue<string>();
        using var writes = new FileSystemWatcher(sandbox) { IncludeSubdirectories = true };
        void Observe(object sender, FileSystemEventArgs e)
        {
            if (e.Name == "barrier") barrier.TrySetResult();
            else unexpected.Enqueue($"{e.ChangeType}: {e.Name}");
        }
        writes.Created += Observe;
        writes.Changed += Observe;
        writes.Renamed += Observe;
        writes.Deleted += Observe;
        writes.Error += (_, e) => barrier.TrySetException(e.GetException());
        writes.EnableRaisingEvents = true;

        var settings = new CaptureSettings();
        await archive.EnqueueAsync(settings, [], stream => stream.Write(png));
        await archive.EnqueueAsync(settings, [CloudSource.Inspect(source)]);
        var first = archive.SendNextAsync();
        Require(await archive.SendNextAsync() is null && started.Count == 1 && archive.Count == 2,
            "Simultaneous workers must not submit a second file.");
        finish.SetResult();
        Require(await first is { Complete: false } && await archive.SendNextAsync() is { Complete: false },
            "A blocked first file should not prevent the next from running.");
        clock.Now = clock.Now.AddMinutes(1);
        Require(await archive.SendNextAsync() is { Complete: true } && started.Count == 3 && intactPng == 2
            && started[0] == started[2] && started[0].EndsWith(".png") && archive.Count == 1,
            "A transient error should retry automatically without resending a permanent failure.");
        archive.DiscardPending();
        Require(forgotten.Distinct().Count() == 2 && archive.Count == 0,
            "Completed and explicitly abandoned files must release transfer state.");
        File.WriteAllText(Path.Combine(sandbox, "barrier"), "test-only watcher barrier");
        await barrier.Task.WaitAsync(TimeSpan.FromSeconds(8));
        Require(File.ReadAllText(source) == "hello", "Cloud submissions must never change the original file.");
        Require(unexpected.IsEmpty && !Directory.Exists(store.ProfileFolder),
            "Unexpected file activity in cloud-only mode: " + string.Join(", ", unexpected));
        Console.WriteLine("Passed write monitoring, automatic recovery, serialized files and explicit discard.");
    }

    private static async Task VerifyReceiptOwnershipAsync(string root)
    {
        var account = Account(CloudProvider.Google);
        var archive = new CloudArchive(new CaptureStore(Path.Combine(root, "receipt-profile")),
            _ => Task.FromResult<CloudAccount?>(account), (_, _) => Task.FromResult("test"),
            (file, _, _) => Task.FromResult(new CloudReceipt("ok", file.Name)), _ => { });
        string path = Path.Combine(root, "same-name.txt");
        File.WriteAllText(path, "first snapshot");
        var first = await archive.EnqueueAsync(new(), [CloudSource.Inspect(path)]);
        File.WriteAllText(path, "second snapshot");
        var second = await archive.EnqueueAsync(new(), [CloudSource.Inspect(path)]);
        var report = await archive.SendNextAsync();
        Require(report is not null && report.BelongsTo(first, [account with { Label = "renamed" }])
            && !report.BelongsTo(second, [account]) && !report.BelongsTo(first, [account with { Id = "other" }])
            && !report.BelongsTo(first, [account with { Provider = CloudProvider.OneDrive }])
            && !report.BelongsTo(first, []),
            "Do not attach stale web links or status to a new preview, provider or identity.");
        Console.WriteLine("Passed receipt scoping to both the active import and original account.");
    }

    private static void Require(bool condition, string explanation)
    {
        if (!condition) throw new InvalidOperationException(explanation);
    }
}
