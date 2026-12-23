using System.IO;

namespace CaptureToDrive;

// A client-managed directory is neither a verified cloud account nor the legacy disk queue.
internal static class SyncDrive
{
    public static readonly IReadOnlyList<ArchiveMode> Modes =
        [ArchiveMode.BaiduPan, ArchiveMode.AliyunDrive, ArchiveMode.Weiyun];

    public static bool IsSync(this ArchiveMode mode) => Modes.Contains(mode);

    public static string SyncName(this ArchiveMode mode) => mode switch
    {
        ArchiveMode.BaiduPan => "百度网盘",
        ArchiveMode.AliyunDrive => "阿里云盘",
        ArchiveMode.Weiyun => "腾讯微云",
        _ => throw new ArgumentOutOfRangeException(nameof(mode))
    };

    public static string? SyncFolder(this CaptureSettings settings, ArchiveMode mode) => mode switch
    {
        ArchiveMode.BaiduPan => settings.BaiduPanFolder,
        ArchiveMode.AliyunDrive => settings.AliyunDriveFolder,
        ArchiveMode.Weiyun => settings.WeiyunFolder,
        _ => null
    };

    public static CaptureSettings WithSyncFolder(this CaptureSettings settings, ArchiveMode mode, string? path)
    {
        if (path is not null)
        {
            if (!ValidPath(path)) throw new CloudFailure("请重新选择有效的同步文件夹。");
            path = Path.TrimEndingDirectorySeparator(CaptureStore.ResolveFolder(path));
            if (!ValidPath(path)) throw new CloudFailure("无法确认同步文件夹的位置，请选择其他目录。");
        }
        return mode switch
        {
            ArchiveMode.BaiduPan => settings with { BaiduPanFolder = path },
            ArchiveMode.AliyunDrive => settings with { AliyunDriveFolder = path },
            ArchiveMode.Weiyun => settings with { WeiyunFolder = path },
            _ => throw new ArgumentOutOfRangeException(nameof(mode))
        };
    }

    internal static bool ValidPath(string path) => Path.IsPathFullyQualified(path)
        && path.IndexOfAny(Path.GetInvalidPathChars()) < 0
        && !path.StartsWith(@"\\?\", StringComparison.Ordinal)
        && !path.StartsWith(@"\\.\", StringComparison.Ordinal);

    internal static bool SameFolder(string original, string? current) =>
        string.Equals(original, current, StringComparison.OrdinalIgnoreCase);

    // A suggestion only seeds the folder picker. A name alone cannot prove that sync is enabled.
    public static string? SuggestFolder(ArchiveMode mode) => SuggestFolder(mode,
        [Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
         Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments)]);

    internal static string? SuggestFolder(ArchiveMode mode, IEnumerable<string> roots)
    {
        string[] names = mode switch
        {
            ArchiveMode.BaiduPan => ["百度网盘同步空间", "BaiduSyncdisk", "BaiduSync"],
            ArchiveMode.AliyunDrive => ["阿里云盘", "AliyunDrive", "Alipan"],
            ArchiveMode.Weiyun => ["微云同步盘", "微云网盘", "WeiyunSync", "Weiyun"],
            _ => []
        };
        return roots.Where(Path.IsPathFullyQualified).SelectMany(root => names.Select(name => Path.Combine(root, name)))
            .FirstOrDefault(Directory.Exists);
    }
}
