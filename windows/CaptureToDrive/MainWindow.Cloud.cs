using System.Windows;
using System.Windows.Controls;
using Microsoft.Win32;

namespace CaptureToDrive;

public partial class MainWindow
{
    private IReadOnlyList<Connection> _connections = [];

    private sealed record Connection(CloudProvider Provider, string State, CloudAccount? Account, bool NeedsLogin = false)
    {
        public string Name => CloudArchive.Name(Provider);
        public bool Connected => Account is not null;
        public string Location => Provider == CloudProvider.Google
            ? "我的云端硬盘 / 截图归档" : "应用专用文件夹（Apps / 应用名）";
        public string ConnectText => Connected ? "重连" : "连接";
        public string ConnectName => ConnectText + Name;
        public string DisconnectName => "断开" + Name;
        public Visibility DisconnectVisibility => Connected ? Visibility.Visible : Visibility.Collapsed;
    }

    private async void Mode_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (!IsLoaded || !Enum.TryParse(ModePicker.SelectedValue as string, out ArchiveMode mode)
            || mode == _settings.Mode) return;
        await RunAsync(async () =>
        {
            await SaveSettingsAsync(_settings with { Mode = mode });
            SetStatus("已更改归档目标", _capture is { Submitted: false } ? "当前预览尚未提交，请手动确认。" : null);
            await RefreshSelectedAsync();
        });
    }

    private void ClearWebLinks()
    {
        GoogleWeb.Tag = OneWeb.Tag = null;
        GoogleWeb.Content = "Google Drive 网页版";
        OneWeb.Content = "OneDrive 网页版";
    }

    private async Task RefreshSelectedAsync()
    {
        ClearWebLinks();
        if (_settings.Mode == ArchiveMode.Folder || _settings.Mode.IsSync())
        {
            _connections = [];
            Connections.ItemsSource = null;
            if (_settings.Mode == ArchiveMode.Folder) await RefreshDriveAsync();
            else
            {
                await CheckSyncFolderAsync();
                _remaining = await Task.Run(_store.CountPending);
            }
            return;
        }

        var rows = new List<Connection>();
        foreach (var provider in CloudArchive.Providers(_settings.Mode))
        {
            try
            {
                var account = await _archive.AccountAsync(provider);
                string state = account is not null ? $"已连接 · {account.Label}"
                    : _auth.IsConfigured(provider) ? "未连接 · 在浏览器中登录"
                    : provider == CloudProvider.Google ? "未配置 · 连接时导入桌面应用 JSON"
                    : "未配置 · 连接时输入 Microsoft 客户端 ID";
                rows.Add(new Connection(provider, state, account));
            }
            catch (CloudFailure error) { rows.Add(new Connection(provider, error.Message, null)); }
        }
        Connections.ItemsSource = _connections = rows;
        _remaining = await Task.Run(_store.CountPending);
    }

    private async void Connect_Click(object sender, RoutedEventArgs e) => await RunAsync(async () =>
    {
        if (_archive.Sending) return;
        var row = (Connection)((Button)sender).DataContext;
        SetStatus($"正在连接 {row.Name}", "请在系统浏览器中完成登录。");
        await _auth.ConnectAsync(this, row.Provider);
        await RefreshSelectedAsync();
        SetStatus($"已连接 {row.Name}", "之前的预览不会自动提交。待处理项目可手动重试。");
    });

    private async void Disconnect_Click(object sender, RoutedEventArgs e) => await RunAsync(async () =>
    {
        if (_archive.Sending) return;
        var row = (Connection)((Button)sender).DataContext;
        await _auth.DisconnectAsync(row.Provider);
        await RefreshSelectedAsync();
        SetStatus($"已断开 {row.Name}", "未完成的上传仍需原账号才能重试。");
    });

    private async void Copy_Click(object sender, RoutedEventArgs e)
    {
        bool enabled = CopyToggle.IsChecked == true;
        await RunAsync(enabled ? ChooseCopyAsync : async () =>
        {
            await SaveSettingsAsync(_settings with { CopyFolder = null });
            SetStatus("已关闭本地副本", "只影响之后的提交，不删除已有文件。");
        });
    }

    private async void ChangeCopy_Click(object sender, RoutedEventArgs e) => await RunAsync(ChooseCopyAsync);

    private async Task ChooseCopyAsync()
    {
        var dialog = new OpenFolderDialog { Title = "选择本地副本文件夹" };
        if (dialog.ShowDialog(this) != true || _exitPending) return;
        string folder = dialog.FolderName;
        if (await Task.Run(() => _store.GetCopyFolderError(folder)) is { } error)
            throw new CloudFailure(error);
        await SaveSettingsAsync(_settings with { CopyFolder = folder });
        SetStatus("已开启本地副本", "之后提交的内容还会保存在指定文件夹。");
    }

    private async Task QueueCloudAsync(Preview capture)
    {
        bool sync = _settings.Mode.IsSync();
        if (sync) SetStatus("正在检查同步文件夹");
        else SetStatus("正在准备上传", "正在核对所选账号和可用容量。");
        CloudImport result;
        try
        {
            if (sync) await CheckSyncFolderAsync();
            if (_connections.FirstOrDefault(row => row.NeedsLogin) is { } expired)
                throw new CloudFailure($"请重新连接 {expired.Name}，再手动提交预览。");
            result = await _archive.EnqueueAsync(_settings, capture.Sources,
                capture.Entry.Image is { } image ? output => ClipboardCapture.WritePng(image, output) : null);
        }
        catch (CloudFailure failure)
        {
            SetStatus("仅预览，尚未提交", failure.Message, attention: true);
            return;
        }
        capture.Submission = result;
        capture.Submitted = result.Accepted > 0;
        if (result.Failed.Count > 0)
        {
            SetPreview(new ClipboardEntry(null, result.Failed.Select(s => s.Path).ToArray()), result.Failed);
            string accepted = result.Accepted == 0 ? "" : $"已提交 {result.Accepted} 个，";
            SetStatus($"{accepted}{result.Failed.Count} 个文件未提交", result.Error, attention: true);
            return;
        }
        if (sync) SetStatus($"正在写入{_settings.Mode.SyncName()}同步文件夹");
        else SetStatus("正在上传", "待处理内容仅在内存中，尚未收到网盘回执。");
    }

    private async void CloudRetry_Click(object sender, RoutedEventArgs e)
    {
        _archive.RetryFailed();
        await DrainCloudAsync();
    }

    // Do not hold the window busy during a network round trip or reactivate a hidden window.
    private async Task DrainCloudAsync()
    {
        while (!_isBusy && !_exitPending && !_archive.Sending && _archive.Count > 0)
        {
            var sending = _archive.SendNextAsync();
            if (_archive.Sending) Connections.IsEnabled = SyncPanel.IsEnabled = CloudRetryButton.IsEnabled = false;
            if (await sending is not { } report) break;
            Connections.IsEnabled = SyncPanel.IsEnabled = !_isBusy;
            UpdatePending();
            if (_exitPending)
            {
                ExitFromTray();
                return;
            }
            if (report.Targets.Any(t => t.RequiresLogin && _connections.Any(c => t.Matches(c.Account))))
            {
                ClearWebLinks();
                Connections.ItemsSource = _connections = _connections.Select(c =>
                    report.Targets.Any(t => t.RequiresLogin && t.Matches(c.Account))
                        ? c with { State = $"需要重连 · {c.Account?.Label}", NeedsLogin = true } : c).ToArray();
                UpdateBadge();
            }
            // A retry can restore the current folder while a different paste is still in preview.
            if (!_isBusy && report.Targets.FirstOrDefault(t => t.SyncMode == _settings.Mode
                && SyncDrive.SameFolder(t.Destination, _settings.SyncFolder(_settings.Mode))) is { } sync)
            {
                SetSyncAvailability(sync.SavedName is not null, sync.Error);
                UpdateSyncControls();
                UpdateBadge();
            }
            if (!_isBusy && report.BelongsTo(_capture?.Submission, _connections.Select(c => c.Account).ToArray(), _settings))
                ShowReceipt(report);
        }
    }

    private void ShowReceipt(CloudReport report)
    {
        ClearWebLinks();
        int total = _capture?.Submission?.Accepted ?? 1;
        if (total > 1 && _capture?.Submission is { } submission)
        {
            // A later successful file must not hide an earlier failure from this paste.
            var remaining = _archive.Pending.Where(r => submission.Ids.Contains(r.Id)).ToArray();
            if (remaining.Length > 0)
            {
                var failed = remaining.FirstOrDefault(r => r.Targets.Any(t => t.Error is not null));
                var current = failed ?? remaining[0];
                SetStatus($"已完成 {total - remaining.Length}/{total} 个文件" + (failed is null ? "" : " · 部分任务未完成"),
                    $"{current.FileName} · {Describe(current, false)}", attention: failed is not null);
                return;
            }
        }
        string batch = total > 1 ? $"{total} 个文件" : "";
        if (report.Targets.FirstOrDefault(t => t.SyncMode is not null) is { SyncMode: { } mode } sync)
        {
            if (sync.SavedName is { } saved)
                SetStatus($"{batch}已写入{mode.SyncName()}同步文件夹", $"{saved} · 请在客户端查看云端同步进度。");
            else
                SetStatus("仅在内存中，尚未写入同步文件夹", $"{report.FileName} · {Describe(report, false)}", attention: true);
            return;
        }
        var uploaded = new List<string>();
        foreach (var target in report.Targets)
        {
            if (target.Provider is not { } provider || target.SavedName is null) continue;
            string name = CloudArchive.Name(provider);
            uploaded.Add(name);
            var button = provider == CloudProvider.Google ? GoogleWeb : OneWeb;
            button.Tag = target.WebUrl is { IsAbsoluteUri: true, Scheme: "https" } link ? link : null;
            button.Content = button.Tag is null ? $"{name} 网页版" : $"在 {name} 查看文件";
        }
        string title = uploaded.Count > 0 ? batch + "已上传到 " + string.Join(" 和 ", uploaded)
            : report.Targets.Any(t => t.SavedName is not null) ? "本地副本已保存，尚未上传"
            : "仅在内存中，尚未上传";
        SetStatus(title, $"{report.FileName} · {Describe(report, false)}", !report.Complete);
    }

    private static string Describe(CloudReport report, bool detailed) => string.Join(detailed ? "\n" : " · ",
        report.Targets.Select(t =>
        {
            string label = t.SyncMode is { } mode ? mode.SyncName() + "同步文件夹"
                : t.Provider is { } p ? CloudArchive.Name(p) : "本地副本";
            if (detailed) label += $"（{t.Destination}）";
            string status = t.Error is not null ? t.Error + (t.AutoRetry ? " 将自动重试。" : "")
                : t.SavedName is null ? "待完成" : t.Provider is null ? "已保存" : "已上传";
            if (t.SavedName is { } name && name != report.FileName) status += $" · {name}";
            return $"{label}：{status}";
        }));

    private void UpdatePending()
    {
        CloudPendingPanel.Visibility = _archive.Count == 0 ? Visibility.Collapsed : Visibility.Visible;
        CloudPendingText.Text = $"{_archive.Count} 项待完成";
        CloudPendingDetail.Text = string.Join("\n\n", _archive.Pending.Select(r => $"{r.FileName}\n{Describe(r, true)}"));
        CloudRetryButton.IsEnabled = !_isBusy && !_archive.Sending
            && _archive.Pending.Any(r => r.Targets.Any(t => t.Error is not null));
    }

    private void UpdateSubmitLabel()
    {
        string action = _settings.Mode == ArchiveMode.Folder || _settings.Mode.IsSync() ? "保存" : "上传";
        UploadButton.Content = action + (_capture?.Entry.Files.Count > 0 ? "文件" : "这张截图");
    }

    private void UpdateCloudControls(bool folder)
    {
        bool sync = _settings.Mode.IsSync();
        bool direct = !folder && !sync;
        UpdateSubmitLabel();
        UpdatePending();
        if (!_isBusy) ModePicker.SelectedValue = _settings.Mode.ToString();
        ModePicker.IsEnabled = CopyToggle.IsEnabled = ChangeCopyButton.IsEnabled = !_isBusy;
        Connections.IsEnabled = !_isBusy && !_archive.Sending;
        FolderPanel.Visibility = folder ? Visibility.Visible : Visibility.Collapsed;
        LegacyPanel.Visibility = !folder && _remaining > 0 ? Visibility.Visible : Visibility.Collapsed;
        LegacyQueueButton.Content = $"查看原文件夹队列（{_remaining}）";
        AutomaticToggle.Content = direct ? "粘贴后自动上传" : "粘贴后自动保存";
        CopyToggle.Visibility = direct ? Visibility.Visible : Visibility.Collapsed;
        CopyToggle.IsChecked = _settings.CopyFolder is not null;
        CopyDetails.Visibility = direct && CopyToggle.IsChecked == true ? Visibility.Visible : Visibility.Collapsed;
        CopyPath.Text = _settings.CopyFolder ?? "";
        var providers = CloudArchive.Providers(_settings.Mode);
        GoogleWeb.Visibility = folder || providers.Contains(CloudProvider.Google) ? Visibility.Visible : Visibility.Collapsed;
        OneWeb.Visibility = providers.Contains(CloudProvider.OneDrive) ? Visibility.Visible : Visibility.Collapsed;
        string targets = string.Join(" 和 ", providers.Select(CloudArchive.Name));
        ArchiveSummary.Text = folder ? "仅保存到文件夹" : sync ? $"{_settings.Mode.SyncName()} · 客户端同步"
            : targets + (_settings.CopyFolder is null ? " · 仅云端" : " · 保留本地副本");
        UpdateSyncControls();
        UpdateBadge();
    }

    private void UpdateBadge()
    {
        bool ready;
        if (_settings.Mode.IsSync())
        {
            ready = _syncFolderReady;
            ConnectionText.Text = ready ? "目录可用" : _settings.SyncFolder(_settings.Mode) is null ? "待选择" : "请检查";
        }
        else
        {
            bool folder = _settings.Mode == ArchiveMode.Folder;
            ready = folder ? _targetAvailable : _connections.Count > 0 && _connections.All(c => c.Connected && !c.NeedsLogin);
            ConnectionText.Text = ready ? folder ? "可用" : "已连接" : "待连接";
        }
        ConnectionBadge.Background = BrushFor(ready ? "SoftAccent" : "SoftAttention");
        ConnectionText.Foreground = BrushFor(ready ? "Accent" : "Attention");
    }
}
