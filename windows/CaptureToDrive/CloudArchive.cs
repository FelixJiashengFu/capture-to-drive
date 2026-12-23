using System.IO;

namespace CaptureToDrive;

// Preview records metadata only. After submission all destinations use the same private byte array.
internal sealed record CloudSource(string Path, long Length, DateTime Modified)
{
    private CaptureStore.FileIdentity? Identity { get; init; }

    public static CloudSource Inspect(string path)
    {
        try
        {
            var info = new FileInfo(path);
            if (System.IO.Path.IsPathFullyQualified(path) && info.Exists && info.LinkTarget is null
                && CaptureStore.IsFileName(info.Name))
                return new(path, info.Length, info.LastWriteTimeUtc) { Identity = CaptureStore.IdentifyFile(path) };
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException
            or ArgumentException or NotSupportedException) { }
        return new(path, -1, default);
    }

    public FileStream OpenVerified()
    {
        if (Length < 0 || this != Inspect(Path)) throw new IOException();
        return File.OpenRead(Path);
    }

    public void VerifyRead(FileStream input)
    {
        if (input.Position != Length || input.Length != Length || this != Inspect(Path)
            || (Identity is { } expected && CaptureStore.IdentifyFile(input.SafeFileHandle) != expected))
            throw new IOException();
    }

    public CloudFile Snapshot(int budget)
    {
        if (Length > budget) throw new CloudFailure(CloudArchive.ByteLimit);
        using var input = OpenVerified();
        if (input.Length != Length) throw new IOException();
        byte[] bytes = new byte[(int)Length];
        input.ReadExactly(bytes);
        VerifyRead(input);
        return new CloudFile(Guid.NewGuid(), System.IO.Path.GetFileName(Path), "application/octet-stream", bytes);
    }
}

internal sealed record CloudImport(IReadOnlyList<Guid> Ids, IReadOnlyList<CloudSource> Failed, string? Error)
{
    public int Accepted => Ids.Count;
}

internal sealed record CloudOutcome(CloudAccount? Account, string Destination, string? SavedName = null,
    Uri? WebUrl = null, string? Error = null, bool AutoRetry = false, bool RequiresLogin = false,
    ArchiveMode? SyncMode = null)
{
    public CloudProvider? Provider => Account?.Provider;
    public bool Matches(CloudAccount? current) => Account is not null
        && current?.Provider == Account.Provider && current.Id == Account.Id;
}

internal sealed record CloudReport(Guid Id, string FileName, IReadOnlyList<CloudOutcome> Targets)
{
    public bool Complete => Targets.All(t => t.SavedName is not null);

    // A delayed receipt belongs to a specific paste and account set, never just a filename.
    public bool BelongsTo(CloudImport? selection, IReadOnlyList<CloudAccount?> accounts, CaptureSettings? settings = null) =>
        selection?.Ids.Contains(Id) == true && Targets.Count(t => t.Account is not null) == accounts.Count
        && Targets.All(target => target.SyncMode is { } mode
            ? settings?.Mode == mode && SyncDrive.SameFolder(target.Destination, settings.SyncFolder(mode))
            : target.Account is null || accounts.Any(target.Matches));
}

internal sealed class CloudArchive
{
    private const int MaxItems = 64;
    private const int MaxBytes = 128 * 1024 * 1024;
    private const string ItemLimit = "内存队列已满（64 项）。请先完成待处理项目。";
    internal const string ByteLimit = "超过内存队列的 128 MiB 上限。请先完成待处理项目或选择较小的文件。";
    private readonly CaptureStore _store;
    private readonly Func<CloudProvider, Task<CloudAccount?>> _account;
    private readonly Func<CloudAccount, bool, Task<string>> _token;
    private readonly Func<CloudFile, CloudAccount, string, Task<CloudReceipt>> _upload;
    private readonly Action<Guid> _forget;
    private readonly TimeProvider _clock;
    private readonly List<Item> _pending = [];

    private sealed class Branch(CloudAccount? account, string destination, ArchiveMode? syncMode = null)
    {
        public CloudOutcome Outcome { get; set; } = new(account, destination, SyncMode: syncMode);
        public DateTimeOffset? Next { get; set; } = DateTimeOffset.MinValue;
        public int Failures { get; set; }
    }

    private sealed record Item(CloudFile File, List<Branch> Branches)
    {
        public CloudReport Report => new(File.Id, File.Name, Branches.Select(b => b.Outcome).ToArray());
    }

    public CloudArchive(CaptureStore store, Func<CloudProvider, Task<CloudAccount?>> account,
        Func<CloudAccount, bool, Task<string>> token, Func<CloudFile, CloudAccount, string, Task<CloudReceipt>> upload,
        Action<Guid> forget, TimeProvider? clock = null)
    {
        _store = store;
        _account = account;
        _token = token;
        _upload = upload;
        _forget = forget;
        _clock = clock ?? TimeProvider.System;
    }

    public int Count => _pending.Count;
    public bool Sending { get; private set; }
    public IEnumerable<CloudReport> Pending => _pending.Select(item => item.Report);

    public static CloudProvider[] Providers(ArchiveMode mode) => mode switch
    {
        ArchiveMode.Google => [CloudProvider.Google],
        ArchiveMode.OneDrive => [CloudProvider.OneDrive],
        ArchiveMode.Both => [CloudProvider.Google, CloudProvider.OneDrive],
        _ => []
    };

    public static string Name(CloudProvider provider) => provider == CloudProvider.Google ? "Google Drive" : "OneDrive";

    public async Task<CloudAccount?> AccountAsync(CloudProvider provider)
    {
        var account = await _account(provider);
        return account?.Provider == provider && !string.IsNullOrWhiteSpace(account.Id) ? account : null;
    }

    // The window serializes imports on the dispatcher. Only encoding / bounded reads leave it.
    public async Task<CloudImport> EnqueueAsync(CaptureSettings settings, IReadOnlyList<CloudSource> files,
        Action<Stream>? encodePng = null)
    {
        CloudProvider[] services = Providers(settings.Mode);
        string? syncFolder = settings.SyncFolder(settings.Mode);
        if (settings.Mode.IsSync() && syncFolder is null)
            throw new CloudFailure($"请先选择{settings.Mode.SyncName()}的同步文件夹，再手动提交预览。");
        if (services.Length == 0 && syncFolder is null) throw new CloudFailure("请选择要上传的网盘。");
        var accounts = new List<CloudAccount>();
        foreach (var provider in services)
        {
            accounts.Add(await AccountAsync(provider)
                ?? throw new CloudFailure($"请先连接 {Name(provider)}，再手动提交预览。"));
        }

        var ids = new List<Guid>();
        int budget = MaxBytes - _pending.Sum(item => item.File.Data.Length);
        void Add(CloudFile file)
        {
            var branches = accounts.Select(a => new Branch(a, a.Label)).ToList();
            if (syncFolder is not null) branches.Add(new Branch(null, syncFolder, settings.Mode));
            else if (settings.CopyFolder is { } folder) branches.Add(new Branch(null, folder));
            _pending.Add(new Item(file, branches));
            ids.Add(file.Id);
            budget -= file.Data.Length;
        }

        if (encodePng is not null)
        {
            if (Count >= MaxItems) throw new CloudFailure(ItemLimit);
            Add(await Task.Run(() =>
            {
                using var png = new PngBuffer(budget);
                encodePng(png);
                return new CloudFile(Guid.NewGuid(), $"Screenshot-{CaptureStore.NewIdentifier()}.png",
                    "image/png", png.ToArray());
            }));
            return new CloudImport(ids, [], null);
        }

        var failed = new List<CloudSource>();
        string? error = null;
        foreach (var source in files)
        {
            try
            {
                if (Count >= MaxItems) throw new CloudFailure(ItemLimit);
                Add(await Task.Run(() => source.Snapshot(budget)));
            }
            catch (CloudFailure failure)
            {
                failed.Add(source);
                error = failure.Message;
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or NotSupportedException)
            {
                failed.Add(source);
                error ??= "文件已改变或无法读取，请重新复制并粘贴。";
            }
        }
        return new CloudImport(ids, failed, error);
    }

    public void RetryFailed()
    {
        foreach (var branch in _pending.SelectMany(item => item.Branches))
            if (branch.Outcome.Error is not null) branch.Next = DateTimeOffset.MinValue;
    }

    // Cancel the automatic retry immediately, even if the original path is re-linked before the next tick.
    public void PauseSync(ArchiveMode mode, string? folder)
    {
        foreach (var branch in _pending.SelectMany(item => item.Branches))
        {
            var outcome = branch.Outcome;
            if (outcome.SyncMode != mode || outcome.SavedName is not null || SyncDrive.SameFolder(outcome.Destination, folder))
                continue;
            branch.Next = null;
            branch.Outcome = outcome with { Error = "同步文件夹已更改，请恢复原目录并手动重试。", AutoRetry = false };
        }
    }

    public void DiscardPending()
    {
        foreach (var item in _pending) _forget(item.File.Id);
        _pending.Clear();
    }

    // At most one file in-flight, even if a timer tick coincides with a manual retry.
    public async Task<CloudReport?> SendNextAsync()
    {
        if (Sending) return null;
        var now = _clock.GetUtcNow();
        var item = _pending.FirstOrDefault(i => i.Branches.Any(b => b.Next <= now));
        if (item is null) return null;
        Sending = true;
        try
        {
            await Task.WhenAll(item.Branches.Where(b => b.Next <= now).Select(b => DeliverAsync(item.File, b)));
            var report = item.Report;
            if (report.Complete && _pending.Remove(item)) _forget(item.File.Id);
            return report;
        }
        finally { Sending = false; }
    }

    private async Task DeliverAsync(CloudFile file, Branch branch)
    {
        var result = new CloudOutcome(branch.Outcome.Account, branch.Outcome.Destination, SyncMode: branch.Outcome.SyncMode);
        branch.Next = null;
        branch.Outcome = result;
        try
        {
            if (result.Account is not { } account)
            {
                string name = await Task.Run(() => result.SyncMode is { } mode
                    ? _store.SaveToSyncFolder(file, mode, result.Destination)
                    : _store.SaveCopy(file, result.Destination));
                branch.Outcome = result with { SavedName = name };
                return;
            }

            var current = await _account(account.Provider);
            if (!result.Matches(current))
                throw new CloudFailure("请重新连接原账号后重试。", requiresLogin: true);
            string token = await _token(account, false);
            CloudReceipt receipt;
            try { receipt = await _upload(file, account, token); }
            catch (CloudFailure error) when (error.RequiresLogin)
            {
                token = await _token(account, true);
                receipt = await _upload(file, account, token);
            }
            if (string.IsNullOrWhiteSpace(receipt.Id) || string.IsNullOrWhiteSpace(receipt.Name))
                throw new CloudFailure("未收到完整的文件回执，请先在网盘核实。");
            branch.Outcome = result with { SavedName = receipt.Name, WebUrl = receipt.WebUrl };
        }
        catch (Exception error)
        {
            var failure = error as CloudFailure;
            bool retry = failure is { Retryable: true, RequiresLogin: false }
                || error is IOException or TimeoutException or System.Net.Http.HttpRequestException;
            if (retry) branch.Next = _clock.GetUtcNow().AddSeconds(Math.Min(300, 12 << Math.Min(5, branch.Failures++)));
            string hint = result.SyncMode is { } mode ? $"请检查{mode.SyncName()}同步文件夹和写入权限。"
                : result.Account is null ? "请检查原副本文件夹和写入权限。" : "请检查网盘连接后重试。";
            branch.Outcome = result with { Error = failure?.Message ?? hint, AutoRetry = retry,
                RequiresLogin = failure?.RequiresLogin == true };
        }
    }

    private sealed class PngBuffer(int budget) : MemoryStream
    {
        private void Check(long size)
        {
            if (size > budget) throw new CloudFailure(ByteLimit);
        }

        public override void SetLength(long value) { Check(value); base.SetLength(value); }
        public override void WriteByte(byte value) { Check(Position + 1); base.WriteByte(value); }
        public override void Write(ReadOnlySpan<byte> data) { Check(Position + data.Length); base.Write(data); }
        public override void Write(byte[] data, int offset, int count)
        {
            Check(Position + count);
            base.Write(data, offset, count);
        }
    }
}
