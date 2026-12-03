using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation.Peers;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;

namespace CaptureToDrive;

public partial class MainWindow : Window
{
    private readonly CaptureStore _store;
    private readonly Func<IReadOnlyList<DriveTarget>> _discover;
    private readonly SemaphoreSlim _operations = new(1, 1);
    private readonly DispatcherTimer _refreshTimer = new() { Interval = TimeSpan.FromSeconds(12) };
    private CaptureSettings _settings;
    private Preview? _capture;
    private bool _requiresFolderChoice;
    private bool _targetAvailable;
    private bool _multipleTargets;
    private int _remaining;

    private sealed class Preview(BitmapSource image)
    {
        public BitmapSource Image { get; } = image;
        public bool Submitted { get; set; }
    }

    internal MainWindow(CaptureStore store, Func<IReadOnlyList<DriveTarget>>? discover = null)
    {
        _store = store;
        _discover = discover ?? DriveDesktop.Discover;
        InitializeComponent();

        try
        {
            _settings = _store.ReadSettings();
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException or JsonException)
        {
            _settings = new CaptureSettings(AutoUpload: false);
            _requiresFolderChoice = true;
            SetStatus("请选择同步文件夹以恢复设置", "本机待上传的截图仍然保留。", attention: true);
        }

        AutomaticToggle.IsChecked = _settings.AutoUpload;
        AutomaticToggle.IsEnabled = !_requiresFolderChoice;
        Loaded += async (_, _) =>
        {
            _refreshTimer.Start();
            await RunAsync(RefreshDriveAsync);
        };
        _refreshTimer.Tick += async (_, _) =>
        {
            if (_operations.CurrentCount > 0)
                await RunAsync(RefreshDriveAsync);
        };
        Closed += (_, _) => _refreshTimer.Stop();
    }

    private async void Window_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key != Key.V || Keyboard.Modifiers != ModifierKeys.Control)
            return;

        e.Handled = true;
        if (!e.IsRepeat)
            await RunUiActionAsync(PasteAsync);
    }

    private async void Paste_Click(object sender, RoutedEventArgs e) => await RunUiActionAsync(PasteAsync);

    private async void Upload_Click(object sender, RoutedEventArgs e) => await RunUiActionAsync(QueueCaptureAsync);

    private async void Retry_Click(object sender, RoutedEventArgs e) => await RunAsync(RefreshDriveAsync);

    private async void Automatic_Click(object sender, RoutedEventArgs e) => await RunAsync(async () =>
    {
        await SaveSettingsAsync(_settings with { AutoUpload = AutomaticToggle.IsChecked == true });
    });

    private async void ChooseFolder_Click(object sender, RoutedEventArgs e)
    {
        var dialog = new OpenFolderDialog { Title = "选择 Google Drive 同步文件夹" };
        if (_targetAvailable && _settings.Target is { } existing)
            dialog.InitialDirectory = existing.Root;
        if (dialog.ShowDialog(this) != true)
            return;

        await RunAsync(async () =>
        {
            await SaveSettingsAsync(_settings with { Target = new DriveTarget(dialog.FolderName, false) });
            _requiresFolderChoice = false;
            SetStatus("同步文件夹已设置");
            await RefreshDriveAsync();
        });
    }

    private async Task PasteAsync()
    {
        BitmapSource? image;
        try
        {
            image = await ClipboardCapture.ReadImageAsync();
        }
        catch (ExternalException)
        {
            SetStatus("暂时无法读取剪贴板", "再按一次 Ctrl + V。", attention: true);
            return;
        }

        await AcceptPastedImageAsync(image);
    }

    private async Task AcceptPastedImageAsync(BitmapSource? image)
    {
        if (image is null)
        {
            SetStatus("剪贴板里没有图片", "用 Win + Shift + S 截图后，再按 Ctrl + V。", attention: true);
            return;
        }

        _capture = new Preview(image);
        PreviewImage.Source = image;
        PreviewImage.Visibility = Visibility.Visible;
        EmptyPreview.Visibility = Visibility.Collapsed;
        ImageSizeText.Text = $"PNG  ·  {image.PixelWidth} × {image.PixelHeight}";
        if (_settings.AutoUpload)
            await QueueCaptureAsync();
        else
            SetStatus("截图已就绪", "点击“上传这张截图”开始保存。");
    }

    private async Task QueueCaptureAsync()
    {
        if (_capture is not { Submitted: false } capture)
            return;

        capture.Submitted = true;
        UpdateControls();
        SetStatus("正在保存截图");
        string queuedName;
        try
        {
            queuedName = await Task.Run(() => _store.Enqueue(capture.Image));
        }
        catch
        {
            capture.Submitted = false;
            throw;
        }

        if (capture == _capture)
            SetStatus("截图已保存在本机", queuedName);

        await RunAsync(RefreshDriveAsync);
    }

    private async Task RefreshDriveAsync()
    {
        if (_settings.Target is null && !_requiresFolderChoice)
        {
            IReadOnlyList<DriveTarget> found = await Task.Run(_discover);
            _multipleTargets = found.Count > 1;
            if (found.Count == 1)
                await SaveSettingsAsync(_settings with { Target = found[0] });
        }

        DriveTarget? target = _settings.Target;
        _targetAvailable = target is not null && await Task.Run(() => target.IsAvailable);
        SyncResult sync = await Task.Run(() => _store.SubmitPending(_targetAvailable ? target : null));
        _remaining = sync.Remaining;

        if (sync.Error is not null)
        {
            SetStatus("仍有截图待上传", sync.Error, attention: true);
        }
        else if (sync.Submitted.Count > 0)
        {
            string caption = sync.Submitted.Count == 1
                ? sync.Submitted[0]
                : $"已提交 {sync.Submitted.Count} 张截图。可在 Drive 桌面版查看同步进度。";
            SetStatus("已写入 Drive 同步文件夹", caption);
        }
        else if (sync.Remaining > 0)
        {
            string detail = target is null
                ? "选择 Google Drive 同步文件夹后会自动继续。"
                : "同步文件夹恢复后会自动继续。";
            SetStatus("截图已保存在本机，等待上传", detail, attention: true);
        }
    }

    private async Task SaveSettingsAsync(CaptureSettings settings)
    {
        await Task.Run(() => _store.SaveSettings(settings));
        _settings = settings;
    }

    private async Task RunAsync(Func<Task> action)
    {
        await _operations.WaitAsync();
        try
        {
            await RunUiActionAsync(action);
        }
        finally
        {
            _operations.Release();
        }
    }

    private async Task RunUiActionAsync(Func<Task> action)
    {
        try { await action(); }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException
            or FormatException or InvalidOperationException or ExternalException or NotSupportedException)
        {
            SetStatus("未能完成保存操作", "请检查同步文件夹和本机剩余空间，然后重试。", attention: true);
            StatusBar.ToolTip = exception.Message;
        }
        finally
        {
            UpdateControls();
        }
    }

    private void UpdateControls()
    {
        AutomaticToggle.IsChecked = _settings.AutoUpload;
        AutomaticToggle.IsEnabled = !_requiresFolderChoice;
        UploadButton.IsEnabled = _capture is { Submitted: false };
        PendingText.Text = $"{_remaining} 张待上传";
        PendingPanel.Visibility = _remaining > 0 ? Visibility.Visible : Visibility.Collapsed;

        ConnectionBadge.Background = BrushFor(_targetAvailable ? "SoftAccent" : "SoftAttention");
        ConnectionText.Foreground = BrushFor(_targetAvailable ? "Accent" : "Attention");
        ConnectionText.Text = _targetAvailable ? "可用" : "待连接";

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

    private void OpenWeb_Click(object sender, RoutedEventArgs e) =>
        OpenCompanion(() => DriveDesktop.Open(DriveDesktop.WebDrive));

    private void OpenDrive_Click(object sender, RoutedEventArgs e) => OpenCompanion(DriveDesktop.OpenDesktop);

    private void OpenFolder_Click(object sender, RoutedEventArgs e)
    {
        if (_settings.Target is { } target)
            OpenCompanion(() => DriveDesktop.Open(Directory.Exists(target.Folder) ? target.Folder : target.Root));
    }

    private void OpenCompanion(Action launch)
    {
        try { launch(); }
        catch (Exception exception) when (exception is Win32Exception or IOException
            or UnauthorizedAccessException or InvalidOperationException)
        {
            SetStatus("无法打开此位置", "请确认 Google Drive 桌面版或默认浏览器可用。", attention: true);
        }
    }
}
