using System.Diagnostics;
using System.IO;
using System.Text.Json.Serialization;

namespace CaptureToDrive;

internal sealed record DriveTarget(string Root, bool UseArchiveSubfolder)
{
    [JsonIgnore]
    public string Folder => UseArchiveSubfolder ? Path.Combine(Root, "截图归档") : Root;

    [JsonIgnore]
    public bool IsAvailable => Directory.Exists(Root) && (!UseArchiveSubfolder
        || (Path.GetPathRoot(Root) is { Length: 3 } drive && drive[1] == ':'
            && DriveDesktop.IsGoogleVolume(new DriveInfo(drive))));
}

internal static class DriveDesktop
{
    public const string WebDrive = "https://drive.google.com/drive/my-drive";
    private const string DesktopHelp = "https://support.google.com/drive/answer/10838124?hl=zh-Hans";
    private static readonly string[] MyDriveNames =
        ["My Drive", "我的云端硬盘", "我的雲端硬碟", "我的雲端硬盤", "マイドライブ", "내 드라이브"];

    public static IReadOnlyList<DriveTarget> Discover()
    {
        List<DriveTarget> found = [];
        foreach (DriveInfo drive in DriveInfo.GetDrives())
        {
            if (!IsGoogleVolume(drive))
                continue;

            string? root = MyDriveNames.Select(name => Path.Combine(drive.Name, name))
                .FirstOrDefault(Directory.Exists);
            if (root is not null)
                found.Add(new DriveTarget(root, UseArchiveSubfolder: true));
        }
        return found;
    }

    public static bool IsGoogleVolume(DriveInfo drive)
    {
        try
        {
            if (drive.DriveType is not (DriveType.Fixed or DriveType.Ram) || !drive.IsReady)
                return false;

            string label = drive.VolumeLabel;
            return label.Contains("Google Drive", StringComparison.OrdinalIgnoreCase)
                || label.Contains("Google 云端硬盘", StringComparison.OrdinalIgnoreCase)
                || label.Contains("Google 雲端硬碟", StringComparison.OrdinalIgnoreCase)
                || label.Contains("Google ドライブ", StringComparison.OrdinalIgnoreCase)
                || label.Contains("Google 드라이브", StringComparison.OrdinalIgnoreCase);
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    public static void OpenDesktop()
    {
        string[] installRoots =
        [
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86)
        ];

        foreach (string installRoot in installRoots.Where(path => path.Length > 0))
        {
            string root = Path.Combine(installRoot, "Google", "Drive File Stream");
            if (!Directory.Exists(root))
                continue;

            string? executable = Directory.EnumerateDirectories(root)
                .Select(path => (Path: path, Version: Version.TryParse(Path.GetFileName(path), out var v) ? v : null))
                .Where(install => install.Version is not null)
                .OrderByDescending(install => install.Version)
                .Select(install => Path.Combine(install.Path, "GoogleDriveFS.exe"))
                .FirstOrDefault(File.Exists);

            if (executable is not null)
            {
                Open(executable);
                return;
            }
        }

        Open(DesktopHelp);
    }

    public static void Open(string target)
    {
        using Process? process = Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });
    }
}
