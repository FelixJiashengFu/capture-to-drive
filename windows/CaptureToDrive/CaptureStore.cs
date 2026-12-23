using System.ComponentModel;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Win32.SafeHandles;

namespace CaptureToDrive;

// Values 0–3 are persisted by v2.0. Keep the old folder queue at 3.
internal enum ArchiveMode { Google = 0, OneDrive = 1, Both = 2, Folder = 3, BaiduPan, AliyunDrive, Weiyun }

internal sealed record CaptureSettings(DriveTarget? Target = null, [property: JsonRequired] bool AutoUpload = true,
    ArchiveMode Mode = ArchiveMode.Google, string? CopyFolder = null,
    string? BaiduPanFolder = null, string? AliyunDriveFolder = null, string? WeiyunFolder = null);

internal sealed record SyncResult(int Remaining, IReadOnlyList<string> Submitted, string? Error = null,
    bool TargetAvailable = false);
internal sealed record EnqueueResult(IReadOnlyList<string> Saved, IReadOnlyList<string> Failed);

internal sealed class CaptureStore(string profile)
{
    private static readonly JsonSerializerOptions SettingsJson = new() { AllowDuplicateProperties = false };
    private readonly string _settingsPath = Path.Combine(profile, "settings.json");
    public string ProfileFolder => profile;
    public string PendingFolder { get; } = Path.Combine(profile, "Pending");

    private const string InternalDestinationMessage =
        "请选择应用数据目录之外的同步文件夹，避免归档文件写回本机队列。";
    private const string WriteError =
        "暂时无法读取或写入部分待上传项目。请检查本机文件和同步文件夹的权限。";

    private sealed record PendingItem(string Entry, string Source, string Name)
    {
        public bool IsCopiedFile => Entry != Source;
        public string OrderKey => Path.GetFileName(Entry).Split('-', 2)[1];
    }

    private static string CollisionName(string name, string id)
    {
        string ending = $" ({id})" + Path.GetExtension(name);
        string stem = Path.GetFileNameWithoutExtension(name);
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

    public CaptureSettings ReadSettings()
    {
        // File.Exists also returns false for access errors. Only a missing file is a first launch.
        string json;
        try { json = File.ReadAllText(_settingsPath); }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException)
        {
            return new CaptureSettings();
        }
        var settings = JsonSerializer.Deserialize<CaptureSettings>(json, SettingsJson)
            ?? throw new JsonException("The settings file is empty.");
        if (!Enum.IsDefined(settings.Mode) || settings.CopyFolder is { } folder && !SyncDrive.ValidPath(folder)
            || SyncDrive.Modes.Any(m => settings.SyncFolder(m) is { } path && !SyncDrive.ValidPath(path)))
            throw new JsonException("The archive destination is invalid.");
        if (settings.Target is { } target)
        {
            try
            {
                if (string.IsNullOrWhiteSpace(target.Root) || !Path.IsPathFullyQualified(target.Root))
                    throw new JsonException("The sync folder path is invalid.");
                settings = settings with { Target = target with { Root = Path.GetFullPath(target.Root) } };
            }
            catch (Exception exception) when (exception is ArgumentException or NotSupportedException)
            {
                throw new JsonException("The sync folder path is invalid.", exception);
            }
        }
        return settings;
    }

    public void SaveSettings(CaptureSettings settings)
    {
        if (settings.Mode == ArchiveMode.Folder && settings.Target is { } target && GetDestinationError(target) is { } error)
            throw new InvalidOperationException(error);
        if (!settings.Mode.IsSync() && settings.Mode != ArchiveMode.Folder && settings.CopyFolder is { } folder
            && GetCopyFolderError(folder) is { } copyError)
            throw new InvalidOperationException(copyError);
        if (settings.Mode.IsSync() && settings.SyncFolder(settings.Mode) is { } path
            && (!SyncDrive.ValidPath(path) || IsInternalDestination(path)))
            throw new InvalidOperationException(InternalDestinationMessage);

        Directory.CreateDirectory(profile);
        WriteFile(_settingsPath, file => JsonSerializer.Serialize(file, settings), overwrite: true);
    }

    // Unlike SubmitPending, inspection must not even clean up retired queue entries.
    public int CountPending() => !Directory.Exists(PendingFolder) ? 0
        : Directory.EnumerateFileSystemEntries(PendingFolder, "Screenshot-*.png").Count()
        + Directory.EnumerateFileSystemEntries(PendingFolder, "File-*").Count();

    public string? GetCopyFolderError(string path) =>
        !SyncDrive.ValidPath(path) || IsInternalDestination(path)
            ? "请选择应用数据目录之外的本地副本文件夹。" : null;

    public string? GetSyncFolderError(string path)
    {
        if (!SyncDrive.ValidPath(path) || IsInternalDestination(path)) return InternalDestinationMessage;
        return Directory.Exists(path) ? null : "同步文件夹不可用，请检查客户端或挂载位置。";
    }

    // Re-check the original service's binding even if the picker now shows a different service.
    public string SaveToSyncFolder(CloudFile file, ArchiveMode mode, string folder)
    {
        if (!mode.IsSync()) throw new ArgumentOutOfRangeException(nameof(mode));
        if (!SyncDrive.SameFolder(folder, ReadSettings().SyncFolder(mode)))
            throw new CloudFailure($"请重新关联原来的{mode.SyncName()}同步文件夹后重试。");
        if (!SyncDrive.ValidPath(folder) || IsInternalDestination(folder))
            throw new CloudFailure(InternalDestinationMessage);
        if (!Directory.Exists(folder))
            throw new CloudFailure($"{mode.SyncName()}同步文件夹暂不可用，内容仍在内存中。", retryable: true);
        if (!SyncDrive.SameFolder(folder, ResolveFolder(folder)))
            throw new CloudFailure("同步目录的实际位置已改变，请恢复原目录后重试。");
        return SaveCopy(file, folder);
    }

    public string SaveCopy(CloudFile file, string folder)
    {
        if (GetCopyFolderError(folder) is { } error) throw new CloudFailure(error);
        if (!IsFileName(file.Name) || !Directory.Exists(folder)) throw new IOException();
        string name = Path.Exists(Path.Combine(folder, file.Name))
            ? CollisionName(file.Name, file.Id.ToString("N")[..12]) : file.Name;
        WriteFile(Path.Combine(folder, name), output => output.Write(file.Data), overwrite: false);
        return name;
    }

    public string EnqueueScreenshot(Action<Stream> writePng)
    {
        Directory.CreateDirectory(PendingFolder);
        string fileName = $"Screenshot-{NewIdentifier()}.png";
        WriteFile(Path.Combine(PendingFolder, fileName), writePng, overwrite: false);
        return fileName;
    }

    public EnqueueResult EnqueueFiles(IReadOnlyList<string> sources) =>
        EnqueuePreview(sources.Select(CloudSource.Inspect).ToArray());

    public EnqueueResult EnqueuePreview(IReadOnlyList<CloudSource> sources)
    {
        List<string> saved = [];
        List<string> failed = [];
        foreach (var source in sources)
        {
            try { saved.Add(EnqueueFile(source)); }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException
                or ArgumentException or NotSupportedException)
            {
                failed.Add(source.Path);
            }
        }
        return new EnqueueResult(saved, failed);
    }

    private string EnqueueFile(CloudSource preview)
    {
        // A file missing on the original paste may become available on manual retry.
        var source = preview.Length < 0 ? CloudSource.Inspect(preview.Path) : preview;
        using var input = source.OpenVerified();
        string name = Path.GetFileName(source.Path);

        Directory.CreateDirectory(PendingFolder);
        string staging = Path.Combine(PendingFolder, $".CaptureToDrive-{Guid.NewGuid():N}.tmp");
        Directory.CreateDirectory(staging);
        try
        {
            WriteFile(Path.Combine(staging, "payload"), file => input.CopyTo(file), overwrite: false);
            source.VerifyRead(input);
            File.WriteAllText(Path.Combine(staging, "name"), name);
            Directory.Move(staging, Path.Combine(PendingFolder, $"File-{NewIdentifier()}"));
        }
        finally
        {
            DeleteDirectoryIfPresent(staging);
        }
        return name;
    }

    internal static string NewIdentifier()
    {
        string stamp = DateTime.Now.ToString("yyyy-MM-dd_HHmmss", CultureInfo.InvariantCulture);
        return $"{stamp}-{Guid.NewGuid().ToString("N")[..12]}";
    }

    public SyncResult SubmitPending(DriveTarget? target)
    {
        (PendingItem[] pending, int invalid) = ReadPendingItems();
        int total = pending.Length + invalid;
        List<string> submitted = [];
        List<string> errors = [];
        bool targetAvailable = false;
        if (invalid > 0)
            errors.Add($"有 {invalid} 个队列项目缺少内容或无法读取，仍保留在本机队列中。");

        SyncResult Report() => new(total - submitted.Count, submitted,
            errors.Count == 0 ? null : string.Join(" ", errors), targetAvailable);

        if (target is null)
            return Report();

        string folder;
        try
        {
            if (!target.IsAvailable)
            {
                if (total > 0)
                    errors.Add("Drive 同步文件夹暂时不可用，文件已保留在本机。");
                return Report();
            }

            folder = target.Folder;
            if (GetDestinationError(target) is { } error)
            {
                errors.Add(error);
                return Report();
            }
            targetAvailable = true;
            if (pending.Length == 0)
                return Report();

            if (target.UseArchiveSubfolder)
                CreateArchiveFolder(folder);
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            errors.Add(WriteError);
            return Report();
        }

        int conflicts = 0;
        bool hadWriteError = false;
        foreach (PendingItem item in pending)
        {
            try
            {
                string? destination = PublishItem(item, folder);
                if (destination is null)
                {
                    conflicts++;
                    continue;
                }

                if (item.IsCopiedFile)
                {
                    // Retire the entry atomically so a failed cleanup cannot break the next retry.
                    string retired = Path.Combine(PendingFolder, $".CaptureToDrive-{Guid.NewGuid():N}.done");
                    Directory.Move(item.Entry, retired);
                    CleanRetiredEntry(retired);
                }
                else
                {
                    File.Delete(item.Entry);
                }
                submitted.Add(Path.GetFileName(destination));
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
            {
                hadWriteError = true;
            }
        }

        if (conflicts > 0)
            errors.Add($"有 {conflicts} 个项目遇到无法复用的同名文件，仍保留在本机队列中。");
        if (hadWriteError)
            errors.Add(WriteError);
        return Report();
    }

    private static string? PublishItem(PendingItem item, string folder)
    {
        string destination = Path.Combine(folder, item.Name);
        string? alternate = item.IsCopiedFile
            ? Path.Combine(folder, CollisionName(item.Name, Path.GetFileName(item.Entry)[^12..])) : null;
        if (alternate is not null && HaveSameContent(item.Source, alternate))
            return alternate;
        if (Path.Exists(destination))
        {
            if (HaveSameContent(item.Source, destination))
                return destination;
            if (alternate is null || Path.Exists(alternate))
                return null;
            destination = alternate;
        }

        WriteFile(destination, file => CopyFileTo(item.Source, file), overwrite: false);
        return destination;
    }

    private (PendingItem[] Items, int Invalid) ReadPendingItems()
    {
        if (!Directory.Exists(PendingFolder))
            return ([], 0);

        // A prior run may have stopped between retiring an entry and removing its local copy.
        const string prefix = ".CaptureToDrive-";
        const string suffix = ".done";
        foreach (string entry in Directory.EnumerateDirectories(PendingFolder, prefix + "*" + suffix))
        {
            string name = Path.GetFileName(entry);
            if (name.Length == prefix.Length + 32 + suffix.Length
                && Guid.TryParseExact(name.AsSpan(prefix.Length, 32), "N", out _))
                CleanRetiredEntry(entry);
        }

        int invalid = 0;
        List<PendingItem> pending = [];
        foreach (string screenshot in Directory.EnumerateFileSystemEntries(PendingFolder, "Screenshot-*.png"))
        {
            try
            {
                var file = new FileInfo(screenshot);
                if (file.Exists && file.LinkTarget is null)
                {
                    pending.Add(new PendingItem(screenshot, screenshot, Path.GetFileName(screenshot)));
                    continue;
                }
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException) { }
            invalid++;
        }

        foreach (string entry in Directory.EnumerateFileSystemEntries(PendingFolder, "File-*"))
        {
            try
            {
                string key = Path.GetFileName(entry);
                string source = Path.Combine(entry, "payload");
                var nameFile = new FileInfo(Path.Combine(entry, "name"));
                if (key.Length >= 18 && new DirectoryInfo(entry).LinkTarget is null
                    && File.Exists(source) && new FileInfo(source).LinkTarget is null
                    && nameFile.Exists && nameFile.LinkTarget is null && nameFile.Length <= 1024
                    && !Directory.EnumerateFileSystemEntries(entry).Skip(2).Any())
                {
                    string name = File.ReadAllText(nameFile.FullName);
                    if (IsFileName(name))
                    {
                        pending.Add(new PendingItem(entry, source, name));
                        continue;
                    }
                }
            }
            catch (Exception exception) when (exception is IOException or UnauthorizedAccessException) { }
            invalid++;
        }
        return (pending.OrderBy(item => item.OrderKey, StringComparer.Ordinal).ToArray(), invalid);
    }

    internal static bool IsFileName(string name)
    {
        if (string.IsNullOrEmpty(name) || name.Length > 255 || name.EndsWith(' ') || name.EndsWith('.')
            || name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
            return false;

        string stem = name.Split('.', 2)[0].TrimEnd(' ').ToUpperInvariant();
        return stem is not ("CON" or "PRN" or "AUX" or "NUL")
            && !(stem.Length == 4 && (stem.StartsWith("COM", StringComparison.Ordinal)
                || stem.StartsWith("LPT", StringComparison.Ordinal)) && "123456789¹²³".Contains(stem[3]));
    }

    public string? GetDestinationError(DriveTarget target) =>
        IsInternalDestination(target.Folder) ? InternalDestinationMessage : null;

    private bool IsInternalDestination(string path)
    {
        if (IsWithin(Path.TrimEndingDirectorySeparator(Path.GetFullPath(profile)),
            Path.TrimEndingDirectorySeparator(Path.GetFullPath(path))))
            return true;

        string folder = ResolveFolder(path);
        return IsWithin(ResolveFolder(profile), folder) || IsWithin(ResolveFolder(PendingFolder), folder);
    }

    private static bool IsWithin(string parent, string path) =>
        path.Equals(parent, StringComparison.OrdinalIgnoreCase)
        || path.StartsWith(Path.EndsInDirectorySeparator(parent) ? parent : parent + Path.DirectorySeparatorChar,
            StringComparison.OrdinalIgnoreCase);

    internal static string ResolveFolder(string path)
    {
        var folder = new DirectoryInfo(Path.GetFullPath(path));
        if (folder.Parent is not { } parent)
            return NativeFolderPath(folder.FullName) ?? folder.FullName;

        if (NativeFolderPath(folder.FullName) is { } native)
            return native;

        var resolved = new DirectoryInfo(Path.Combine(ResolveFolder(parent.FullName), folder.Name));
        return resolved.Exists && resolved.ResolveLinkTarget(returnFinalTarget: true)?.FullName is { } target
            ? Path.TrimEndingDirectorySeparator(target)
            : resolved.FullName;
    }

    private static string? NativeFolderPath(string path)
    {
        if (!OperatingSystem.IsWindows())
            return null;

        // A directory handle resolves junctions, symbolic links and mapped drive aliases.
        const uint backupSemantics = 0x02000000;
        using SafeFileHandle handle = CreateFileW(path, 0, FileShare.ReadWrite | FileShare.Delete,
            IntPtr.Zero, FileMode.Open, backupSemantics, IntPtr.Zero);
        if (handle.IsInvalid)
            return null;

        uint length = GetFinalPathNameByHandleW(handle, null, 0, 0);
        if (length == 0)
            return null;
        var result = new StringBuilder(checked((int)length));
        uint written = GetFinalPathNameByHandleW(handle, result, length, 0);
        if (written == 0 || written >= length)
            return null;

        string final = result.ToString();
        if (final.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase))
            final = @"\\" + final[8..];
        else if (final.StartsWith(@"\\?\", StringComparison.Ordinal) && final.Length >= 7 && final[5] == ':')
            final = final[4..];
        return Path.TrimEndingDirectorySeparator(final);
    }

    // FILE_ID_INFO distinguishes replacements that preserve length and last-write time.
    // Some mounted providers have no file IDs. Preserve the size/time checks in that case.
    [StructLayout(LayoutKind.Sequential)]
    internal readonly record struct FileIdentity(ulong Volume, Guid FileId);

    internal static FileIdentity? IdentifyFile(string path)
    {
        if (!OperatingSystem.IsWindows()) return null;
        using var handle = CreateFileW(path, 0, FileShare.ReadWrite | FileShare.Delete,
            IntPtr.Zero, FileMode.Open, 0, IntPtr.Zero);
        return IdentifyFile(handle);
    }

    internal static FileIdentity? IdentifyFile(SafeFileHandle handle)
    {
        const int fileIdInfo = 0x12;
        return !handle.IsInvalid && GetFileInformationByHandleEx(handle, fileIdInfo,
            out var identity, Marshal.SizeOf<FileIdentity>()) ? identity : null;
    }

    [DllImport("kernel32.dll", ExactSpelling = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetFileInformationByHandleEx(SafeFileHandle file, int infoClass,
        out FileIdentity identity, int size);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern SafeFileHandle CreateFileW(string path, uint access, FileShare share,
        IntPtr security, FileMode creation, uint flags, IntPtr template);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern uint GetFinalPathNameByHandleW(SafeFileHandle handle, StringBuilder? path, uint length, uint flags);

    private static void CreateArchiveFolder(string folder)
    {
        if (Directory.Exists(folder))
            return;

        // Create only the archive child. The volume or My Drive folder might have disappeared.
        if (!CreateDirectoryW(folder, IntPtr.Zero))
        {
            var error = new Win32Exception(Marshal.GetLastPInvokeError());
            if (!Directory.Exists(folder))
                throw new IOException(error.Message, error);
        }
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CreateDirectoryW(string folder, IntPtr securityAttributes);

    private static void DeleteDirectoryIfPresent(string path)
    {
        try { Directory.Delete(path, recursive: true); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    private static void CleanRetiredEntry(string path)
    {
        try
        {
            if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0 ||
                Directory.EnumerateFileSystemEntries(path).Any(child => Path.GetFileName(child) is not ("payload" or "name")))
                return;
            File.Delete(Path.Combine(path, "payload"));
            File.Delete(Path.Combine(path, "name"));
            Directory.Delete(path);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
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
        if (!File.Exists(destination) || new FileInfo(destination).LinkTarget is not null)
            return false;
        using FileStream local = File.OpenRead(source);
        using FileStream saved = File.OpenRead(destination);
        return local.Length == saved.Length && SHA256.HashData(local).AsSpan()
            .SequenceEqual(SHA256.HashData(saved));
    }
}
