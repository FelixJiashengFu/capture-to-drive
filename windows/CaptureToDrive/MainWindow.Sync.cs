using System.Windows;
using Microsoft.Win32;

namespace CaptureToDrive;

public partial class MainWindow
{
    private bool _syncFolderReady;

    private async Task CheckSyncFolderAsync()
    {
        string? folder = _settings.SyncFolder(_settings.Mode);
        string? error = folder is null ? null : await Task.Run(() => _store.GetSyncFolderError(folder));
        SetSyncAvailability(folder is not null && error is null, error);
    }

    private void SetSyncAvailability(bool ready, string? error)
    {
        _syncFolderReady = ready;
        SyncFolderError.Text = error ?? "";
        SyncFolderError.Visibility = error is null ? Visibility.Collapsed : Visibility.Visible;
    }

    private void UpdateSyncControls()
    {
        var mode = _settings.Mode;
        SyncPanel.Visibility = SyncWeb.Visibility = mode.IsSync() ? Visibility.Visible : Visibility.Collapsed;
        if (!mode.IsSync()) return;

        string name = mode.SyncName();
        string client = mode == ArchiveMode.Weiyun ? "微云同步助手" : name + "客户端";
        string? folder = _settings.SyncFolder(mode);
        SyncPanel.IsEnabled = !_isBusy && !_archive.Sending;
        SyncWeb.IsEnabled = !_isBusy;
        SyncWeb.Content = $"{name}网页版";
        SyncInstructions.Text = folder is not null
            ? $"文件写入所选目录后，请在{client}中查看同步进度。"
            : mode switch
            {
                ArchiveMode.Weiyun => "请先在微云同步助手中关联文件夹，再在这里选中它。文件由同步助手上传。",
                ArchiveMode.AliyunDrive => "请选择阿里云盘已备份的文件夹或可写的挂载目录。普通目录不会自动上传。",
                _ => "请选择已在百度网盘中开启同步或自动备份的文件夹。普通目录不会自动上传。"
            };
        SyncFolderText.Text = folder ?? "";
        SyncFolderText.ToolTip = folder;
        ChooseSyncButton.Content = folder is null ? "选择同步文件夹" : "更改同步文件夹";
        SyncFolderText.Visibility = ClearSyncButton.Visibility = OpenSyncButton.Visibility =
            folder is null ? Visibility.Collapsed : Visibility.Visible;
        OpenSyncButton.Content = _syncFolderReady ? "打开同步文件夹" : "重新检查同步文件夹";
        SyncClientButton.Content = $"获取{client}";
        SyncClientButton.Visibility = _syncFolderReady ? Visibility.Collapsed : Visibility.Visible;
    }

    private async void ChooseSync_Click(object sender, RoutedEventArgs e) => await RunAsync(async () =>
    {
        var mode = _settings.Mode;
        if (!mode.IsSync() || _archive.Sending) return;
        var dialog = new OpenFolderDialog { Title = $"选择{mode.SyncName()}的同步、备份或挂载目录", AddToRecent = false };
        // A detected folder only sets the starting point. It may belong to a different account.
        string? initial = _syncFolderReady ? _settings.SyncFolder(mode) : await Task.Run(() => SyncDrive.SuggestFolder(mode));
        if (initial is not null) dialog.InitialDirectory = initial;
        if (_exitPending) return;
        if (dialog.ShowDialog(this) != true || _exitPending) return;
        string folder = dialog.FolderName;
        if (await Task.Run(() => _store.GetSyncFolderError(folder)) is { } error)
            throw new CloudFailure(error);
        await SetSyncFolderAsync(folder);
    });

    private async void ClearSync_Click(object sender, RoutedEventArgs e) => await RunAsync(async () =>
    {
        if (_settings.Mode.IsSync() && !_archive.Sending) await SetSyncFolderAsync(null);
    });

    private async Task SetSyncFolderAsync(string? folder)
    {
        var mode = _settings.Mode;
        var updated = await Task.Run(() => _settings.WithSyncFolder(mode, folder));
        await SaveSettingsAsync(updated);
        _archive.PauseSync(mode, updated.SyncFolder(mode));
        await CheckSyncFolderAsync();
        bool paused = _archive.Pending.SelectMany(r => r.Targets).Any(t => t.SyncMode == mode);
        string title = folder is null ? $"已取消{mode.SyncName()}文件夹关联" : $"已设置{mode.SyncName()}同步文件夹";
        SetStatus(title, paused ? "旧任务仍在内存中。确认原目录后请点“重试”。"
            : folder is null ? "已有文件不会删除。" : "之前的预览不会自动保存。");
    }

    private async void OpenSync_Click(object sender, RoutedEventArgs e) => await RunAsync(async () =>
    {
        if (_settings.SyncFolder(_settings.Mode) is not { } folder) return;
        bool open = _syncFolderReady;
        await CheckSyncFolderAsync();
        if (open && _syncFolderReady)
            OpenCompanion(() => DriveDesktop.Open(folder), "请检查同步文件夹是否可用。");
    });

    private void OpenSyncSite_Click(object sender, RoutedEventArgs e)
    {
        var (web, download) = _settings.Mode switch
        {
            ArchiveMode.BaiduPan => ("https://pan.baidu.com/", "https://pan.baidu.com/download"),
            ArchiveMode.AliyunDrive => ("https://www.alipan.com/drive", "https://www.alipan.com/download"),
            ArchiveMode.Weiyun => ("https://www.weiyun.com/", "https://www.weiyun.com/download.html"),
            _ => (null, null)
        };
        if ((sender == SyncWeb ? web : download) is { } url)
            OpenCompanion(() => DriveDesktop.Open(url), "请检查默认浏览器是否可用。");
    }
}
