using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows.Media.Imaging;

namespace CaptureToDrive;

internal sealed record CaptureSettings(DriveTarget? Target = null, bool AutoUpload = true);

internal sealed record SyncResult(int Remaining, IReadOnlyList<string> Submitted, string? Error = null);
internal sealed record EnqueueResult(IReadOnlyList<string> Saved, IReadOnlyList<string> Failed);

internal sealed class CaptureStore(string profile)
{
    private readonly string _settingsPath = Path.Combine(profile, "settings.json");
    private readonly string _pendingFolder = Path.Combine(profile, "Pending");

    private sealed record PendingItem(string Entry, string Source, string Name)
    {
        public bool IsCopiedFile => Entry != Source;
        public string OrderKey => Path.GetFileName(Entry).Split('-', 2)[1];

        public string CollisionName()
        {
            string id = Path.GetFileName(Entry)[^12..];
            string ending = $" ({id})" + Path.GetExtension(Name);
            string stem = Path.GetFileNameWithoutExtension(Name);
            int limit = 255 - ending.Length;
            if (limit <= 0 || stem.Length == 0)
                return $"File-{id}";
            if (stem.Length > limit)
            {
                if (char.IsHighSurrogate(stem[limit - 1]))
                    limit--;
                stem = stem[..limit];
            }
            return stem + ending;
        }
    }

    public CaptureSettings ReadSettings()
    {
        if (!File.Exists(_settingsPath))
            return new CaptureSettings();

        var settings = JsonSerializer.Deserialize<CaptureSettings>(File.ReadAllText(_settingsPath))
            ?? throw new JsonException("The settings file is empty.");
        if (settings.Target is { } target && (string.IsNullOrWhiteSpace(target.Root)
            || !Path.IsPathFullyQualified(target.Root)))
            throw new JsonException("The sync folder path is invalid.");
        return settings;
    }

    public void SaveSettings(CaptureSettings settings)
    {
        Directory.CreateDirectory(profile);
        WriteFile(_settingsPath, file => JsonSerializer.Serialize(file, settings), overwrite: true);
    }

    public string Enqueue(BitmapSource image)
    {
        Directory.CreateDirectory(_pendingFolder);
        string fileName = $"Screenshot-{NewIdentifier()}.png";
        WriteFile(Path.Combine(_pendingFolder, fileName), file =>
        {
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(image));
            encoder.Save(file);
        }, overwrite: false);
        return fileName;
    }

    public EnqueueResult EnqueueFiles(IReadOnlyList<string> sources)
    {
        List<string> saved = [];
        List<string> failed = [];
        foreach (string source in sources)
        {
            try { saved.Add(EnqueueFile(source)); }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException
                or ArgumentException or NotSupportedException)
            {
                failed.Add(source);
            }
        }
        return new EnqueueResult(saved, failed);
    }

    private string EnqueueFile(string source)
    {
        if (!Path.IsPathFullyQualified(source) || !File.Exists(source))
            throw new FileNotFoundException("The clipboard entry is not a readable file.");
        string name = Path.GetFileName(source);
        Directory.CreateDirectory(_pendingFolder);
        string staging = Path.Combine(_pendingFolder, $".CaptureToDrive-{Guid.NewGuid():N}.tmp");
        Directory.CreateDirectory(staging);
        try
        {
            WriteFile(Path.Combine(staging, "payload"), file => CopyFileTo(source, file), overwrite: false);
            File.WriteAllText(Path.Combine(staging, "name"), name);
            Directory.Move(staging, Path.Combine(_pendingFolder, $"File-{NewIdentifier()}"));
        }
        finally
        {
            if (Directory.Exists(staging))
            {
                try { Directory.Delete(staging, recursive: true); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
        }
        return name;
    }

    private static string NewIdentifier()
    {
        string stamp = DateTime.Now.ToString("yyyy-MM-dd_HHmmss", CultureInfo.InvariantCulture);
        return $"{stamp}-{Guid.NewGuid().ToString("N")[..12]}";
    }

    public SyncResult SubmitPending(DriveTarget? target)
    {
        PendingItem[] pending = ReadPendingItems();
        if (target is null || pending.Length == 0)
            return new SyncResult(pending.Length, []);

        List<string> submitted = [];
        try
        {
            if (!target.IsAvailable)
                return new SyncResult(pending.Length, [], "Drive 同步文件夹暂时不可用，文件已保留在本机。");

            string folder = target.Folder;
            if (target.UseArchiveSubfolder)
                Directory.CreateDirectory(folder);

            foreach (PendingItem item in pending)
            {
                string destination = Path.Combine(folder, item.Name);
                if (item.IsCopiedFile && Path.Exists(destination) && !HaveSameContent(item.Source, destination))
                    destination = Path.Combine(folder, item.CollisionName());

                if (Path.Exists(destination))
                {
                    if (!HaveSameContent(item.Source, destination))
                        return new SyncResult(pending.Length - submitted.Count, submitted,
                            "同步文件夹里有内容不同的同名文件，请调整保存位置后重试。");
                }
                else
                {
                    WriteFile(destination, file => CopyFileTo(item.Source, file), overwrite: false);
                }

                if (item.IsCopiedFile)
                    Directory.Delete(item.Entry, recursive: true);
                else
                    File.Delete(item.Entry);
                submitted.Add(Path.GetFileName(destination));
            }

            return new SyncResult(0, submitted);
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            return new SyncResult(pending.Length - submitted.Count, submitted,
                "暂时无法写入同步文件夹。请检查 Google Drive 或选择其他同步文件夹。");
        }
    }

    private PendingItem[] ReadPendingItems()
    {
        if (!Directory.Exists(_pendingFolder))
            return [];

        List<PendingItem> pending = Directory.EnumerateFiles(_pendingFolder, "Screenshot-*.png")
            .Select(path => new PendingItem(path, path, Path.GetFileName(path))).ToList();
        foreach (string entry in Directory.EnumerateDirectories(_pendingFolder, "File-*"))
        {
            string key = Path.GetFileName(entry);
            if (key.Length < 18)
                continue;
            string source = Path.Combine(entry, "payload");
            string name = File.ReadAllText(Path.Combine(entry, "name"));
            if (string.IsNullOrEmpty(name) || name is "." or ".." || name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0
                || !File.Exists(source))
                throw new IOException("The pending file entry is invalid.");
            pending.Add(new PendingItem(entry, source, name));
        }
        return pending.OrderBy(item => item.OrderKey, StringComparer.Ordinal).ToArray();
    }

    private static void CopyFileTo(string source, FileStream destination)
    {
        using FileStream input = File.OpenRead(source);
        input.CopyTo(destination);
    }

    private static void WriteFile(string path, Action<FileStream> write, bool overwrite)
    {
        string temporary = Path.Combine(Path.GetDirectoryName(path)!, $".CaptureToDrive-{Guid.NewGuid():N}.tmp");
        var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        try
        {
            using (file)
                write(file);

            File.Move(temporary, path, overwrite);
        }
        finally
        {
            try { File.Delete(temporary); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private static bool HaveSameContent(string source, string destination)
    {
        if (Directory.Exists(destination))
            return false;
        using FileStream local = File.OpenRead(source);
        using FileStream saved = File.OpenRead(destination);
        return local.Length == saved.Length && SHA256.HashData(local).AsSpan()
            .SequenceEqual(SHA256.HashData(saved));
    }
}
