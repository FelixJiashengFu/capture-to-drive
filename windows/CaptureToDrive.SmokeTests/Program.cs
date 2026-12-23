using System.Collections.Specialized;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using CaptureToDrive;

internal static partial class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.Resources.MergedDictionaries.Add(new ResourceDictionary
        {
            Source = new Uri("pack://application:,,,/CaptureToDrive;component/Theme.xaml", UriKind.Absolute)
        });
        app.Startup += async (_, _) =>
        {
            try
            {
                await VerifyAsync(useClipboard: !args.Contains("--no-clipboard"));
                app.Shutdown();
            }
            catch (Exception error)
            {
                Console.Error.WriteLine(error);
                app.Shutdown(1);
            }
        };
        return app.Run();
    }

    private static async Task VerifyAsync(bool useClipboard)
    {
        var root = Directory.CreateTempSubdirectory("CaptureToDrive-");
        try
        {
            await VerifyDesktopRecoveryAsync(root.FullName);
            await CloudArchiveChecks.RunAsync();
            await CloudAuthChecks.RunAsync();
            await CloudUploadChecks.RunAsync();
            await VerifySyncWindowAsync(root.FullName);
            VerifyOfflineAndCollision(root.FullName);
            VerifyQueueIsolation(root.FullName);
            VerifyPublishedAlternateRetry(root.FullName);
            if (!useClipboard)
            {
                Console.WriteLine("Skipping system clipboard and tray scenarios (--no-clipboard).");
                return;
            }
            await VerifyCloudPreviewAndTrayExitAsync(root.FullName);
            await VerifyClipboardAndTrayAsync(root.FullName);
            await VerifyRetryAfterDiscoveryFailureAsync(root.FullName);
            await VerifyTrayExitDuringWorkAsync(root.FullName);
        }
        finally
        {
            root.Delete(recursive: true);
        }
    }

    private static void VerifyOfflineAndCollision(string root)
    {
        string profile = Path.Combine(root, "queue");
        string source = Path.Combine(root, "资料.bin");
        string destination = Path.Combine(root, "offline-drive");
        var target = new DriveTarget(destination, false);
        byte[] bytes = [0, 19, 42, 255];
        File.WriteAllBytes(source, bytes);
        var store = new CaptureStore(profile);
        EnqueueResult queued = store.EnqueueFiles([source, root]);
        Require(queued.Saved.SequenceEqual([Path.GetFileName(source)]) && queued.Failed.SequenceEqual([root]),
            "A folder should fail without losing the valid file in the same paste.");
        Require(store.SubmitPending(target).Remaining == 1, "The offline file should remain queued.");
        File.Delete(source);

        Directory.CreateDirectory(destination);
        string existing = Path.Combine(destination, Path.GetFileName(source));
        File.WriteAllBytes(existing, [123]);
        SyncResult sync = new CaptureStore(profile).SubmitPending(target);
        string name = sync.Submitted.Single();
        Require(sync.Remaining == 0 && name.EndsWith(".bin", StringComparison.Ordinal) && name != Path.GetFileName(existing),
            "A copied file should retain its extension under a new name when the original name is used.");
        Require(File.ReadAllBytes(existing).SequenceEqual(new byte[] { 123 }), "The existing file was overwritten.");
        Require(File.ReadAllBytes(Path.Combine(destination, name)).SequenceEqual(bytes), "The persisted file bytes changed.");
        Console.WriteLine("Passed offline queue, restart, partial failure and name collision.");
    }

    private static void VerifyQueueIsolation(string root)
    {
        string profile = Path.Combine(root, "isolation-profile");
        var store = new CaptureStore(profile);
        byte[] bytes = [5, 6, 7];
        string validName = store.EnqueueScreenshot(output => output.Write(bytes));
        string pendingFile = Path.Combine(store.PendingFolder, validName);
        var direct = new DriveTarget(store.PendingFolder, false);
        Require(store.GetDestinationError(new DriveTarget(profile, false)) is not null
            && store.SubmitPending(direct) is { Remaining: 1, TargetAvailable: false, Error: not null }
            && File.ReadAllBytes(pendingFile).SequenceEqual(bytes),
            "An internal destination must never consume the only pending copy.");

        string conflictName = "Screenshot-2000-01-01_000000-0123456789ab.png";
        string conflictPending = Path.Combine(store.PendingFolder, conflictName);
        File.WriteAllBytes(conflictPending, [42]);
        string corrupt = Path.Combine(store.PendingFolder, "File-2000-01-01_000000-0123456789ab");
        Directory.CreateDirectory(corrupt);
        File.WriteAllBytes(Path.Combine(corrupt, "payload"), [255]);
        string unexpected = Directory.CreateDirectory(Path.Combine(store.PendingFolder,
            "File-2000-01-01_000000-fedcba987654")).FullName;
        File.WriteAllText(Path.Combine(unexpected, "name"), "archive.txt");
        File.WriteAllText(Path.Combine(unexpected, "payload"), "queued");
        File.WriteAllText(Path.Combine(unexpected, "recovery.txt"), "keep this too");
        string misplacedFile = Path.Combine(store.PendingFolder, "File-2000-01-01_000000-0123456789cd");
        File.WriteAllText(misplacedFile, "retain");
        string misplacedFolder = Directory.CreateDirectory(Path.Combine(store.PendingFolder, "Screenshot-damaged.png")).FullName;
        string destination = Directory.CreateDirectory(Path.Combine(root, "isolation-drive")).FullName;
        string conflictDestination = Path.Combine(destination, conflictName);
        File.WriteAllBytes(conflictDestination, [99]);

        SyncResult report = store.SubmitPending(new DriveTarget(destination, false));
        Require(report is { Remaining: 5, Error: not null } && report.Submitted.SequenceEqual([validName]),
            "An older conflicting or malformed queue entry must not block a later healthy entry.");
        Require(File.ReadAllBytes(Path.Combine(destination, validName)).SequenceEqual(bytes)
            && File.ReadAllBytes(conflictDestination).SequenceEqual(new byte[] { 99 })
            && File.Exists(conflictPending) && Directory.Exists(corrupt)
            && File.Exists(misplacedFile) && Directory.Exists(misplacedFolder)
            && File.ReadAllText(Path.Combine(unexpected, "recovery.txt")) == "keep this too"
            && !File.Exists(Path.Combine(destination, "archive.txt")),
            "Queue isolation must preserve both blocked input and existing destination bytes.");
        Console.WriteLine("Passed internal destination protection and queue fault isolation.");
    }

    private static void VerifyPublishedAlternateRetry(string root)
    {
        var store = new CaptureStore(Path.Combine(root, "retry-profile"));
        string source = Path.Combine(root, "retry.txt");
        File.WriteAllText(source, "published before queue cleanup");
        Require(store.EnqueueFiles([source]).Saved.Count == 1, "Retry queue setup failed.");
        string entry = Directory.EnumerateDirectories(store.PendingFolder, "File-*").Single();
        string alternate = $"retry ({Path.GetFileName(entry)[^12..]}).txt";
        string destination = Directory.CreateDirectory(Path.Combine(root, "retry-drive")).FullName;
        File.Copy(source, Path.Combine(destination, alternate));
        string retired = Directory.CreateDirectory(Path.Combine(store.PendingFolder,
            $".CaptureToDrive-{Guid.NewGuid():N}.done")).FullName;
        File.Copy(source, Path.Combine(retired, "payload"));
        string other = Directory.CreateDirectory(Path.Combine(store.PendingFolder,
            $".CaptureToDrive-{Guid.NewGuid():N}.done")).FullName;
        File.Copy(source, Path.Combine(other, "payload"));
        File.WriteAllText(Path.Combine(other, "recovery.txt"), "keep");

        SyncResult report = store.SubmitPending(new DriveTarget(destination, false));
        Require(report.Remaining == 0 && report.Submitted.SequenceEqual([alternate])
            && Directory.EnumerateFiles(destination).Count() == 1 && !Directory.Exists(entry)
            && !Directory.Exists(retired) && File.Exists(Path.Combine(other, "payload"))
            && File.ReadAllText(Path.Combine(other, "recovery.txt")) == "keep",
            "A retry must recognize the previously published alternate when the original name is now free.");
        Console.WriteLine("Passed repeat submission after publication and before queue cleanup.");
    }

    private static async Task VerifySyncWindowAsync(string root)
    {
        var store = new CaptureStore(Path.Combine(root, "sync-ui-profile"));
        var settings = new CaptureSettings(Mode: ArchiveMode.BaiduPan);
        foreach (var target in SyncDrive.Modes)
            settings = settings.WithSyncFolder(target, Directory.CreateDirectory(Path.Combine(root, target.ToString())).FullName);
        store.SaveSettings(settings);
        var image = BitmapSource.Create(2, 1, 96, 96, PixelFormats.Bgr24, null, new byte[] { 0, 0, 255, 255, 0, 0 }, 6);
        image.Freeze();
        var window = new MainWindow(store, () => throw new InvalidOperationException("Unexpected Google discovery"),
            confirmExit: _ => true, readClipboard: () => Task.FromResult<ClipboardEntry?>(new(image, [])))
        {
            ShowActivated = false, ShowInTaskbar = false, WindowStartupLocation = WindowStartupLocation.Manual,
            Left = -10000, Top = -10000
        };
        window.Show();
        try
        {
            var picker = (ComboBox)window.FindName("ModePicker");
            var paste = (Button)window.FindName("PasteButton");
            var upload = (Button)window.FindName("UploadButton");
            var web = (Button)window.FindName("SyncWeb");
            var clear = (Button)window.FindName("ClearSyncButton");
            var status = (TextBlock)window.FindName("StatusTitle");
            var automatic = (System.Windows.Controls.Primitives.ToggleButton)window.FindName("AutomaticToggle");
            await UntilAsync(() => paste.IsEnabled && clear.IsVisible, "initial sync mode");
            foreach (var target in SyncDrive.Modes)
            {
                picker.SelectedValue = target.ToString();
                await UntilAsync(() => paste.IsEnabled && store.ReadSettings().Mode == target, "personal drive switch");
                Require(web.IsVisible && web.Content.ToString()!.Contains(target.SyncName())
                    && !((UIElement)window.FindName("CopyToggle")).IsVisible
                    && !((UIElement)window.FindName("GoogleWeb")).IsVisible
                    && !((UIElement)window.FindName("OneWeb")).IsVisible && automatic.IsChecked == true,
                    "Sync targets must show their own controls without OAuth links or copy settings.");
                paste.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                await UntilAsync(() => status.Text.Contains(target.SyncName()) && status.Text.StartsWith("已写入")
                    && clear.IsEnabled, "client folder acknowledgement");
                string png = Directory.GetFiles(settings.SyncFolder(target)!, "Screenshot-*.png").Single();
                using var stream = File.OpenRead(png);
                var decoder = new PngBitmapDecoder(stream, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
                Require(decoder.Frames[0].PixelWidth == 2 && decoder.Frames[0].PixelHeight == 1,
                    "Sync output must preserve original PNG dimensions.");
            }
            clear.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => paste.IsEnabled && !clear.IsVisible, "unlink sync folder");
            paste.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => paste.IsEnabled && upload.IsEnabled, "preview with no associated folder");
            Require(status.Text == "仅预览，尚未提交" && store.ReadSettings().WeiyunFolder is null
                && store.ReadSettings().BaiduPanFolder == settings.BaiduPanFolder
                && Directory.GetFiles(settings.WeiyunFolder!).Length == 1, "Unlinking must preserve existing files.");
            picker.SelectedValue = ArchiveMode.BaiduPan.ToString();
            await UntilAsync(() => paste.IsEnabled && clear.IsVisible, "return to a mapped sync folder");
            Require(upload.IsEnabled && Directory.GetFiles(settings.BaiduPanFolder!).Length == 1,
                "Switching providers must not submit a previous preview.");
            upload.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => Directory.GetFiles(settings.BaiduPanFolder!, "*.png").Length == 2 && clear.IsEnabled,
                "manual save in selected folder");
        }
        finally { window.ExitFromTray(); }
        Console.WriteLine("Passed WPF sync target selection, PNG paste, local receipt, unlink and manual resubmission.");
    }

    private static async Task VerifyCloudPreviewAndTrayExitAsync(string root)
    {
        var store = new CaptureStore(Path.Combine(root, "cloud-ui"));
        string oldFolder = Directory.CreateDirectory(Path.Combine(root, "old-sync")).FullName;
        store.SaveSettings(new CaptureSettings(new DriveTarget(oldFolder, false)));
        store.EnqueueScreenshot(stream => stream.WriteByte(42));
        bool connected = false;
        int calls = 0;
        bool approved = false;
        int warned = 0;
        bool closed = false;
        var finish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var archive = new CloudArchive(store, p => Task.FromResult(connected ? new CloudAccount(p, "id", "test") : null),
            (_, _) => Task.FromResult("test"), async (file, account, _) =>
            {
                using var data = new MemoryStream(file.Data, writable: false);
                var png = new PngBitmapDecoder(data, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
                if (file.ContentType == "image/png" && png.Frames[0].PixelWidth == 2 && png.Frames[0].PixelHeight == 1)
                    calls++;
                await finish.Task;
                if (account.Provider == CloudProvider.OneDrive) throw new CloudFailure("offline");
                return new CloudReceipt("ok", file.Name, new Uri("https://drive.google.com/file/d/test/view"));
            }, _ => { });
        var window = new MainWindow(store, () => throw new InvalidOperationException("No folder discovery in cloud mode"),
            archive, count => { warned = count; return approved; });
        window.Closed += (_, _) => closed = true;
        window.Show();
        try
        {
            var paste = (Button)window.FindName("PasteButton");
            var upload = (Button)window.FindName("UploadButton");
            var mode = (ComboBox)window.FindName("ModePicker");
            var legacy = (Button)window.FindName("LegacyQueueButton");
            await UntilAsync(() => paste.IsEnabled && legacy.IsVisible, "legacy inspection without processing");
            Clipboard.SetImage(BitmapSource.Create(2, 1, 96, 96, PixelFormats.Bgr24, null,
                new byte[] { 0, 0, 255, 255, 0, 0 }, 6));
            paste.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => paste.IsEnabled && upload.IsEnabled, "preview while disconnected");
            Require(((TextBlock)window.FindName("StatusTitle")).Text == "仅预览，尚未提交"
                && ((TextBlock)window.FindName("StatusDetail")).Text.Contains("Google Drive"),
                "A disconnected paste must explicitly remain a preview and identify the missing service.");
            connected = true;
            mode.SelectedValue = ArchiveMode.Both.ToString();
            await UntilAsync(() => paste.IsEnabled && store.ReadSettings().Mode == ArchiveMode.Both, "choice of both services");
            Require(archive.Count == 0 && calls == 0 && upload.IsEnabled && store.CountPending() == 1
                && !Directory.EnumerateFileSystemEntries(oldFolder).Any(),
                "Connecting or switching modes must not submit either the preview or the old disk queue.");
            upload.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            var connections = (ItemsControl)window.FindName("Connections");
            await UntilAsync(() => calls == 2 && archive.Sending, "simultaneous uploads of the same PNG");
            Require(!connections.IsEnabled && paste.IsEnabled, "Changing identities should wait, pasting should not.");
            Require(!upload.IsEnabled && store.CountPending() == 1, "A retry must not submit a second entire capture.");
            var automatic = (System.Windows.Controls.Primitives.ToggleButton)window.FindName("AutomaticToggle");
            automatic.IsChecked = false;
            automatic.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => paste.IsEnabled && !store.ReadSettings().AutoUpload, "manual preview during upload");
            paste.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => paste.IsEnabled && upload.IsEnabled, "second manual preview");
            var status = (TextBlock)window.FindName("StatusTitle");
            string before = status.Text;
            finish.SetResult();
            await UntilAsync(() => !archive.Sending && connections.IsEnabled, "partially successful previous upload");
            Require(status.Text == before && ((Button)window.FindName("GoogleWeb")).Tag is null
                && archive.Count == 1 && calls == 2, "A delayed receipt must not replace the new preview or its links.");
            window.Close();
            await UntilAsync(() => !window.IsVisible && !closed, "hide pending upload in tray");
            window.ExitFromTray();
            Require(warned == 1 && !closed && archive.Count == 1, "Declining exit must keep the in-memory item.");
            Require(((Button)window.FindName("CloudRetryButton")).IsEnabled, "Cancelled exit must leave retry available.");
            approved = true;
            window.ExitFromTray();
            await UntilAsync(() => closed && archive.Count == 0, "confirmed discard on full exit");
        }
        finally
        {
            finish.TrySetResult();
            approved = true;
            if (!closed) window.ExitFromTray();
            Clipboard.Clear();
        }
        Console.WriteLine("Passed disconnected preview, mode switch, cloud PNG and tray cancellation.");
    }

    private static async Task VerifyClipboardAndTrayAsync(string root)
    {
        string destination = Path.Combine(root, "ui-drive");
        Directory.CreateDirectory(destination);
        var store = new CaptureStore(Path.Combine(root, "ui-profile"));
        store.SaveSettings(new CaptureSettings(new DriveTarget(destination, false), AutoUpload: false, Mode: ArchiveMode.Folder));
        string first = Path.Combine(root, "notes.txt");
        string second = Path.Combine(root, "figures.zip");
        File.WriteAllText(first, "clipboard smoke check");
        File.WriteAllBytes(second, [0x50, 0x4B, 1, 2]);

        var window = new MainWindow(store, () => []);
        bool closed = false;
        window.Closed += (_, _) => closed = true;
        window.Show();
        try
        {
            Clipboard.SetFileDropList(new StringCollection { first, second });
            var paste = (Button)window.FindName("PasteButton");
            var upload = (Button)window.FindName("UploadButton");
            await UntilAsync(() => paste.IsEnabled, "initial Drive check");
            paste.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            var preview = (TextBlock)window.FindName("FileNames");
            await UntilAsync(() => upload.IsEnabled && preview.Text.Contains("figures.zip"), "clipboard preview");
            Require(Directory.GetFiles(destination).Length == 0, "Manual mode should wait for the upload button.");
            upload.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            string outFirst = Path.Combine(destination, "notes.txt");
            string outSecond = Path.Combine(destination, "figures.zip");
            await UntilAsync(() => paste.IsEnabled && File.Exists(outFirst) && File.Exists(outSecond),
                "clipboard file submission");
            Require(File.ReadAllText(outFirst) == File.ReadAllText(first) &&
                File.ReadAllBytes(outSecond).SequenceEqual(File.ReadAllBytes(second)), "Clipboard files were modified.");

            var image = BitmapSource.Create(2, 1, 96, 96, PixelFormats.Bgr24, null,
                new byte[] { 0, 0, 255, 255, 0, 0 }, 6);
            Clipboard.SetImage(image);
            paste.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            var previewImage = (Image)window.FindName("PreviewImage");
            await UntilAsync(() => upload.IsEnabled && previewImage.Source is BitmapSource, "screenshot preview");
            upload.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => paste.IsEnabled && Directory.EnumerateFiles(destination, "Screenshot-*.png").Any(),
                "screenshot submission");
            using (FileStream png = File.OpenRead(Directory.EnumerateFiles(destination, "Screenshot-*.png").Single()))
            {
                var decoder = new PngBitmapDecoder(png, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
                Require(decoder.Frames[0].PixelWidth == 2 && decoder.Frames[0].PixelHeight == 1,
                    "The clipboard screenshot should retain its pixel dimensions.");
            }

            window.WindowState = WindowState.Maximized;
            window.WindowState = WindowState.Minimized;
            await UntilAsync(() => !window.IsVisible && !window.ShowInTaskbar, "minimize to tray");
            string background = Path.Combine(root, "while-hidden.txt");
            File.WriteAllText(background, "background queue");
            Require(store.EnqueueFiles([background]).Saved.Count == 1, "Background queue setup failed.");
            await UntilAsync(() => File.Exists(Path.Combine(destination, "while-hidden.txt")), "background queue", 20);
            window.RestoreFromTray();
            Require(window.IsVisible && window.ShowInTaskbar && window.WindowState == WindowState.Maximized,
                "The tray should restore the previous window state.");
            window.Close();
            await UntilAsync(() => !window.IsVisible && !closed, "close to tray");
            window.RestoreFromTray();
            Require(window.IsVisible, "A window closed to the tray should reopen.");
            window.ExitFromTray();
            await UntilAsync(() => closed, "tray exit");
            Console.WriteLine("Passed clipboard file and screenshot paste, tray minimize, background sync, restore and exit.");
        }
        finally
        {
            if (!closed)
                window.ExitFromTray();
            Clipboard.Clear();
        }
    }

    private static async Task VerifyRetryAfterDiscoveryFailureAsync(string root)
    {
        var store = new CaptureStore(Path.Combine(root, "partial-profile"));
        store.SaveSettings(new CaptureSettings(AutoUpload: false, Mode: ArchiveMode.Folder));
        bool discoveryFails = false;
        var window = new MainWindow(store, () => discoveryFails ? throw new IOException("Drive unavailable") : []);
        window.Show();
        try
        {
            var paste = (Button)window.FindName("PasteButton");
            var upload = (Button)window.FindName("UploadButton");
            var files = (TextBlock)window.FindName("FileNames");
            await UntilAsync(() => paste.IsEnabled, "initial discovery");
            string first = Path.Combine(root, "readable.txt");
            string missing = Path.Combine(root, "temporarily-missing.txt");
            File.WriteAllText(first, "ready");
            Clipboard.SetFileDropList(new StringCollection { first, missing });
            paste.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => upload.IsEnabled && files.Text.Contains("readable.txt"), "mixed file preview");
            discoveryFails = true;
            upload.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => paste.IsEnabled, "failed discovery after enqueue");
            Require(upload.IsEnabled && files.Text == Path.GetFileName(missing)
                && store.SubmitPending(null).Remaining == 1,
                "A Drive refresh error must keep only the unsaved files selected for retry.");
            File.WriteAllText(missing, "available again");
            discoveryFails = false;
            upload.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            await UntilAsync(() => paste.IsEnabled, "retry of the previously unavailable file");
            Require(store.SubmitPending(null).Remaining == 2, "Retry must enqueue each file exactly once.");
        }
        finally
        {
            window.ExitFromTray();
            Clipboard.Clear();
        }
        Console.WriteLine("Passed partial enqueue retry after Drive discovery failure.");
    }

    private static async Task VerifyTrayExitDuringWorkAsync(string root)
    {
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var finish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var store = new CaptureStore(Path.Combine(root, "exit-profile"));
        store.SaveSettings(new CaptureSettings(Mode: ArchiveMode.Folder));
        var window = new MainWindow(store, () =>
        {
            entered.SetResult();
            finish.Task.GetAwaiter().GetResult();
            return [];
        });
        bool closed = false;
        window.Closed += (_, _) => closed = true;
        window.Show();
        try
        {
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(8));
            window.ExitFromTray();
            Require(!closed, "Exiting from the tray must allow the current operation to finish.");
            finish.SetResult();
            await UntilAsync(() => closed, "deferred tray exit");
        }
        finally
        {
            finish.TrySetResult();
            if (!closed)
                window.ExitFromTray();
        }
        Console.WriteLine("Passed deferred tray exit while an operation is running.");
    }

    private static async Task UntilAsync(Func<bool> ready, string step, int timeoutSeconds = 8)
    {
        var wait = Stopwatch.StartNew();
        while (!ready())
        {
            if (wait.Elapsed >= TimeSpan.FromSeconds(timeoutSeconds))
                throw new TimeoutException($"Waiting for {step}.");
            await Task.Delay(50);
        }
    }

    private static void Require(bool condition, string explanation)
    {
        if (!condition) throw new InvalidOperationException(explanation);
    }
}
