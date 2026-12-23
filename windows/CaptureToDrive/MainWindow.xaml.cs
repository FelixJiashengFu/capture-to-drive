using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;

namespace CaptureToDrive;

public partial class MainWindow : Window
{
    private readonly CaptureStore _store;
    private readonly Func<IReadOnlyList<DriveTarget>> _discover;
    private readonly Func<Task<ClipboardEntry?>> _readClipboard;
    private readonly DispatcherTimer _refreshTimer = new() { Interval = TimeSpan.FromSeconds(12) };
    private readonly TrayIcon _trayIcon;
    private readonly CloudAuth _auth;
    private readonly CloudArchive _archive;
    private readonly Func<int, bool> _confirmExit;
    private CaptureSettings _settings;
    private Preview? _capture;
    private bool _requiresFolderChoice;
    private bool _targetAvailable;
    private bool _multipleTargets;
    private int _remaining;
    private bool _isBusy;
    private bool _exitPending;
    private bool _exitRequested;
    private WindowState _restoredState = WindowState.Normal;

    private sealed class Preview(ClipboardEntry entry, IReadOnlyList<CloudSource> sources)
    {
        public ClipboardEntry Entry { get; } = entry;
        public IReadOnlyList<CloudSource> Sources { get; } = sources;
        public CloudImport? Submission { get; set; }
        public bool Submitted { get; set; }
    }

    internal MainWindow(CaptureStore store, Func<IReadOnlyList<DriveTarget>>? discover = null,
        CloudArchive? archive = null, Func<int, bool>? confirmExit = null,
        Func<Task<ClipboardEntry?>>? readClipboard = null)
    {
        _store = store;
        _discover = discover ?? DriveDesktop.Discover;
        _readClipboard = readClipboard ?? ClipboardCapture.ReadAsync;
        _auth = new CloudAuth(store.ProfileFolder);
        var uploader = new CloudUploader();
        _archive = archive ?? new CloudArchive(store, _auth.AccountAsync, _auth.TokenAsync, uploader.UploadAsync, uploader.Forget);
        _confirmExit = confirmExit ?? ConfirmExit;
        InitializeComponent();
        _trayIcon = new TrayIcon(RestoreFromTray, ExitFromTray);

        try
        {
            _settings = _store.ReadSettings();
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException or JsonException)
        {
            _settings = new CaptureSettings(AutoUpload: false);
            _requiresFolderChoice = true;
            SetStatus("无法读取设置，请重新选择归档目标", "已关闭自动上传，原文件夹队列仍然保留。", attention: true);
        }

        UpdateControls();
        Loaded += async (_, _) =>
        {
            _refreshTimer.Start();
            await RunAsync(RefreshSelectedAsync);
        };
        _refreshTimer.Tick += async (_, _) =>
        {
            if (_settings.Mode == ArchiveMode.Folder) await RunAsync(RefreshDriveAsync);
            else await DrainCloudAsync();
        };
    }

    protected override void OnStateChanged(EventArgs e)
    {
        base.OnStateChanged(e);
        if (WindowState == WindowState.Minimized)
            HideToTray();
        else
            _restoredState = WindowState;
    }

    protected override void OnClosing(CancelEventArgs e)
    {
        base.OnClosing(e);
        if (_exitRequested)
            return;

        e.Cancel = true;
        // WPF cannot hide a window until its Closing event has finished.
        Dispatcher.BeginInvoke(HideToTray);
    }

    protected override void OnClosed(EventArgs e)
    {
        _exitRequested = true;
        _refreshTimer.Stop();
        _trayIcon.Dispose();
        base.OnClosed(e);
    }

    private void HideToTray()
    {
        if (_exitRequested)
            return;
        Hide();
        ShowInTaskbar = false;
    }

    internal void RestoreFromTray()
    {
        ShowInTaskbar = true;
        WindowState = _restoredState;
        Show();
        Activate();
    }

    internal void ExitFromTray()
    {
        if (_exitRequested)
            return;

        _exitPending = true;
        _refreshTimer.Stop();
        if (_isBusy || _archive.Sending)
        {
            SetStatus("正在完成当前操作，随后确认退出");
            return;
        }
        if (_archive.Count > 0 && !_confirmExit(_archive.Count))
        {
            _exitPending = false;
            _refreshTimer.Start();
            UpdateControls();
            SetStatus("已取消退出", "未完成的项目仍在内存队列中。", attention: true);
            return;
        }
        _exitRequested = true;
        _archive.DiscardPending();
        Close();
    }

    private static bool ConfirmExit(int count) => MessageBox.Show(
        $"还有 {count} 个项目未完成上传或保存。队列仅保存在内存中，退出后无法恢复。\n\n放弃未完成的操作并退出？",
        "退出截图归档", MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) == MessageBoxResult.Yes;

    private async void Window_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.V || Keyboard.Modifiers != ModifierKeys.Control)
            return;

        e.Handled = true;
        if (!e.IsRepeat)
            await RunAsync(PasteAsync);
    }

    private async void Paste_Click(object sender, RoutedEventArgs e) => await RunAsync(PasteAsync);

    private async void Upload_Click(object sender, RoutedEventArgs e) => await RunAsync(QueueCaptureAsync);

    private async void Retry_Click(object sender, RoutedEventArgs e) => await RunAsync(RefreshDriveAsync);

    private async void Automatic_Click(object sender, RoutedEventArgs e)
    {
        bool autoUpload = AutomaticToggle.IsChecked == true;
        await RunAsync(() => SaveSettingsAsync(_settings with { AutoUpload = autoUpload }));
    }

    private async void ChooseFolder_Click(object sender, RoutedEventArgs e) => await RunAsync(async () =>
    {
        var dialog = new OpenFolderDialog { Title = "选择 Google Drive 同步文件夹" };
        if (_targetAvailable && _settings.Target is { } existing)
            dialog.InitialDirectory = existing.Root;
        if (dialog.ShowDialog(this) != true || _exitPending)
            return;

        var target = new DriveTarget(dialog.FolderName, false);
        string? error = await Task.Run(() => _store.GetDestinationError(target));
        if (error is not null)
        {
            SetStatus("无法使用此同步文件夹", error, attention: true);
            return;
        }

        await SaveSettingsAsync(_settings with { Target = target });
        _requiresFolderChoice = false;
        SetStatus("同步文件夹已设置");
        await RefreshDriveAsync();
    });

    private async Task PasteAsync()
    {
        ClipboardEntry? entry;
        try
        {
            entry = await _readClipboard();
        }
        catch (ExternalException)
        {
            SetStatus("暂时无法读取剪贴板", "再按一次 Ctrl + V。", attention: true);
            return;
        }

        if (entry is null)
        {
            SetStatus("剪贴板里没有截图或文件", "先截图，或从资源管理器复制文件，再按 Ctrl + V。", attention: true);
            return;
        }

        var sources = await Task.Run(() => entry.Files.Select(CloudSource.Inspect).ToArray());
        SetPreview(entry, sources);
        if (_settings.AutoUpload)
            await QueueCaptureAsync();
        else
            SetStatus("仅预览，尚未提交", $"点击“{UploadButton.Content}”提交到所选位置。");
    }

    private void SetPreview(ClipboardEntry entry, IReadOnlyList<CloudSource> sources)
    {
        ClearWebLinks();
        _capture = new Preview(entry, sources);
        PreviewImage.Source = entry.Image;
        bool isImage = entry.Image is not null;
        PreviewImage.Visibility = isImage ? Visibility.Visible : Visibility.Collapsed;
        FilePreview.Visibility = isImage ? Visibility.Collapsed : Visibility.Visible;
        EmptyPreview.Visibility = Visibility.Collapsed;
        ImageSizeText.Text = entry.Image is { } image
            ? $"PNG  ·  {image.PixelWidth} × {image.PixelHeight}"
            : $"{entry.Files.Count} 个文件";
        FileNames.Text = string.Join(Environment.NewLine, entry.Files.Take(5).Select(Path.GetFileName));
        if (entry.Files.Count > 5)
            FileNames.Text += $"{Environment.NewLine}另有 {entry.Files.Count - 5} 个文件";
        UpdateSubmitLabel();
    }

    private async Task QueueCaptureAsync()
    {
        if (_capture is not { Submitted: false } capture)
            return;
        if (_settings.Mode != ArchiveMode.Folder)
        {
            await QueueCloudAsync(capture);
            return;
        }

        capture.Submitted = true;
        SetStatus(capture.Entry.Image is null ? "正在保存文件" : "正在保存截图");
        EnqueueResult report;
        try
        {
            report = await Task.Run(() => capture.Entry.Image is { } image
                ? new EnqueueResult([_store.EnqueueScreenshot(file => ClipboardCapture.WritePng(image, file))], [])
                : _store.EnqueueFiles(capture.Entry.Files));
        }
        catch
        {
            capture.Submitted = false;
            throw;
        }

        // Keep the unsaved selection retryable even if the subsequent Drive refresh fails.
        if (report.Failed.Count > 0)
            SetPreview(new ClipboardEntry(null, report.Failed), capture.Sources.Where(s => report.Failed.Contains(s.Path)).ToArray());

        if (report.Saved.Count > 0)
        {
            SetStatus("已保存在本机", report.Saved.Count == 1 ? report.Saved[0] : $"共 {report.Saved.Count} 个文件。");
            await RefreshDriveAsync();
        }

        if (report.Failed.Count > 0)
        {
            const string hint = "请确认复制的是可读文件，并检查本机剩余空间。";
            string detail = report.Saved.Count == 0 ? hint : $"已保存 {report.Saved.Count} 个。{hint}";
            SetStatus($"{report.Failed.Count} 个文件未能保存", detail, attention: true);
        }
    }

    private async Task RefreshDriveAsync()
    {
        if (_settings.Mode != ArchiveMode.Folder) return;
        if (_settings.Target is null && !_requiresFolderChoice)
        {
            IReadOnlyList<DriveTarget> found = await Task.Run(_discover);
            _multipleTargets = found.Count > 1;
            if (found.Count == 1)
                await SaveSettingsAsync(_settings with { Target = found[0] });
        }

        DriveTarget? target = _settings.Target;
        SyncResult sync = await Task.Run(() => _store.SubmitPending(target));
        _targetAvailable = sync.TargetAvailable;
        _remaining = sync.Remaining;

        if (sync.Error is not null)
        {
            SetStatus(sync.Remaining > 0 ? "仍有项目待上传" : "请检查同步文件夹", sync.Error, attention: true);
        }
        else if (sync.Submitted.Count > 0)
        {
            string caption = sync.Submitted.Count == 1
                ? sync.Submitted[0]
                : $"已提交 {sync.Submitted.Count} 个项目。可在 Drive 桌面版查看同步进度。";
            SetStatus("已写入 Drive 同步文件夹", caption);
        }
        else if (sync.Remaining > 0)
        {
            string detail = target is null
                ? "选择 Google Drive 同步文件夹后会自动继续。"
                : "同步文件夹恢复后会自动继续。";
            SetStatus("已保存在本机，等待上传", detail, attention: true);
        }
    }

    private async Task SaveSettingsAsync(CaptureSettings settings)
    {
        await Task.Run(() => _store.SaveSettings(settings));
        _settings = settings;
    }

    private async Task RunAsync(Func<Task> action)
    {
        if (_isBusy || _exitPending)
            return;

        _isBusy = true;
        UpdateControls();
        try { await action(); }
        catch (CloudFailure failure)
        {
            SetStatus("未能完成操作", failure.Message, attention: true);
        }
        catch (OperationCanceledException) { SetStatus("操作已取消"); }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException
            or FormatException or InvalidOperationException or ExternalException or NotSupportedException or ArgumentException)
        {
            SetStatus("未能完成操作", "请检查源文件、目标位置和本机读写权限后重试。", attention: true);
        }
        finally
        {
            _isBusy = false;
            UpdateControls();
            if (_exitPending)
                ExitFromTray();
            else
                await DrainCloudAsync();
        }
    }

    private void UpdateControls()
    {
        bool folder = _settings.Mode == ArchiveMode.Folder;
        UpdateCloudControls(folder);
        AutomaticToggle.IsChecked = _settings.AutoUpload;
        AutomaticToggle.IsEnabled = (!folder || !_requiresFolderChoice) && !_isBusy;
        UploadButton.IsEnabled = !_isBusy && _capture is { Submitted: false };
        PasteButton.IsEnabled = !_isBusy;
        ChooseFolderButton.IsEnabled = !_isBusy;
        RetryButton.IsEnabled = !_isBusy;
        PendingText.Text = $"{_remaining} 个待上传";
        PendingPanel.Visibility = folder && _remaining > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (!folder) return;

        DriveTarget? target = _settings.Target;
        DestinationText.Text = target?.Folder ?? (_multipleTargets
            ? "检测到多个 Drive 位置，请选择要使用的同步文件夹。"
            : "打开 Google Drive 桌面版，或选择已有的同步文件夹。");
        DestinationText.ToolTip = target?.Folder;
        ChooseFolderButton.Content = target is null ? "选择同步文件夹" : "更改同步文件夹";
        OpenDriveButton.Visibility = _targetAvailable ? Visibility.Collapsed : Visibility.Visible;
        OpenFolderButton.Visibility = _targetAvailable ? Visibility.Visible : Visibility.Collapsed;
    }

    private void SetStatus(string title, string? detail = null, bool attention = false)
    {
        bool changed = StatusTitle.Text != title;
        StatusTitle.Text = title;
        StatusDetail.Text = detail ?? "";
        StatusDetail.Visibility = detail is null ? Visibility.Collapsed : Visibility.Visible;
        StatusDot.Fill = BrushFor(attention ? "Attention" : "Accent");
        StatusBar.ToolTip = null;
        if (changed)
            UIElementAutomationPeer.FromElement(StatusTitle)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    private Brush BrushFor(string key) => (Brush)FindResource(key);

    private void OpenWeb_Click(object sender, RoutedEventArgs e)
    {
        var button = sender == OneWeb ? OneWeb : GoogleWeb;
        string home = button == OneWeb ? "https://onedrive.live.com/" : DriveDesktop.WebDrive;
        OpenCompanion(() => DriveDesktop.Open((button.Tag as Uri)?.AbsoluteUri ?? home), "请检查默认浏览器是否可用。");
    }

    private void OpenDrive_Click(object sender, RoutedEventArgs e) => OpenCompanion(DriveDesktop.OpenDesktop);

    private void OpenFolder_Click(object sender, RoutedEventArgs e)
    {
        if (_settings.Target is { } target)
            OpenCompanion(() => DriveDesktop.Open(Directory.Exists(target.Folder) ? target.Folder : target.Root));
    }

    private void OpenPending_Click(object sender, RoutedEventArgs e) =>
        OpenCompanion(() => DriveDesktop.Open(_store.PendingFolder), "请检查本机待上传文件夹能否访问。");

    private void OpenCompanion(Action launch, string? hint = null)
    {
        try { launch(); }
        catch (Exception exception) when (exception is Win32Exception or IOException
            or UnauthorizedAccessException or InvalidOperationException)
        {
            SetStatus("无法打开此位置", hint ?? "请确认 Google Drive 桌面版或默认浏览器可用。", attention: true);
        }
    }
}
