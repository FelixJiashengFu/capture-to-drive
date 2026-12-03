using System.Globalization;
using System.IO;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows.Media.Imaging;

namespace CaptureToDrive;

internal sealed record CaptureSettings(DriveTarget? Target = null, bool AutoUpload = true);

internal sealed record SyncResult(int Remaining, IReadOnlyList<string> Submitted, string? Error = null);

internal sealed class CaptureStore(string profile)
{
    private readonly string _settingsPath = Path.Combine(profile, "settings.json");
    private readonly string _pendingFolder = Path.Combine(profile, "Pending");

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
        string stamp = DateTime.Now.ToString("yyyy-MM-dd_HHmmss", CultureInfo.InvariantCulture);
        string suffix = Guid.NewGuid().ToString("N")[..12];
        string fileName = $"Screenshot-{stamp}-{suffix}.png";
        WriteFile(Path.Combine(_pendingFolder, fileName), file =>
        {
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(image));
            encoder.Save(file);
        }, overwrite: false);
        return fileName;
    }

    public SyncResult SubmitPending(DriveTarget? target)
    {
        string[] pending = Directory.Exists(_pendingFolder)
            ? Directory.GetFiles(_pendingFolder, "Screenshot-*.png")
            : [];
        if (target is null || pending.Length == 0)
            return new SyncResult(pending.Length, []);

        Array.Sort(pending, StringComparer.Ordinal);
        List<string> submitted = [];
        try
        {
            if (!target.IsAvailable)
                return new SyncResult(pending.Length, [], "Drive 同步文件夹暂时不可用，截图已保留在本机。");

            string folder = target.Folder;
            if (target.UseArchiveSubfolder)
                Directory.CreateDirectory(folder);

            foreach (string source in pending)
            {
                string fileName = Path.GetFileName(source);
                string destination = Path.Combine(folder, fileName);
                if (File.Exists(destination))
                {
                    if (!HaveSameContent(source, destination))
                        return new SyncResult(pending.Length - submitted.Count, submitted,
                            "同步文件夹里有内容不同的同名文件，请调整保存位置后重试。");
                }
                else
                {
                    WriteFile(destination, file =>
                    {
                        using FileStream input = File.OpenRead(source);
                        input.CopyTo(file);
                    }, overwrite: false);
                }

                File.Delete(source);
                submitted.Add(fileName);
            }

            return new SyncResult(0, submitted);
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            return new SyncResult(pending.Length - submitted.Count, submitted,
                "暂时无法写入同步文件夹。请检查 Google Drive 或选择其他同步文件夹。");
        }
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
        using FileStream local = File.OpenRead(source);
        using FileStream saved = File.OpenRead(destination);
        return local.Length == saved.Length && SHA256.HashData(local).AsSpan()
            .SequenceEqual(SHA256.HashData(saved));
    }
}
