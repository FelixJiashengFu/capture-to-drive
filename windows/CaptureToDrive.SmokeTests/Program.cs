using System.Collections.Specialized;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using CaptureToDrive;

internal static class Program
{
    [STAThread]
    private static int Main()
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
                await VerifyAsync();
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

    private static async Task VerifyAsync()
    {
        var root = Directory.CreateTempSubdirectory("CaptureToDrive-");
        try
        {
            VerifyOfflineAndCollision(root.FullName);
            VerifyQueueIsolation(root.FullName);
            VerifyPublishedAlternateRetry(root.FullName);
            await VerifyClipboardAndTrayAsync(root.FullName);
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
        string destination = Directory.CreateDirectory(Path.Combine(root, "isolation-drive")).FullName;
        string conflictDestination = Path.Combine(destination, conflictName);
        File.WriteAllBytes(conflictDestination, [99]);

        SyncResult report = store.SubmitPending(new DriveTarget(destination, false));
        Require(report is { Remaining: 2, Error: not null } && report.Submitted.SequenceEqual([validName]),
            "An older conflicting or malformed queue entry must not block a later healthy entry.");
        Require(File.ReadAllBytes(Path.Combine(destination, validName)).SequenceEqual(bytes)
            && File.ReadAllBytes(conflictDestination).SequenceEqual(new byte[] { 99 })
            && File.Exists(conflictPending) && Directory.Exists(corrupt),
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

        SyncResult report = store.SubmitPending(new DriveTarget(destination, false));
        Require(report.Remaining == 0 && report.Submitted.SequenceEqual([alternate])
            && Directory.EnumerateFiles(destination).Count() == 1 && !Directory.Exists(entry),
            "A retry must recognize the previously published alternate when the original name is now free.");
        Console.WriteLine("Passed repeat submission after publication and before queue cleanup.");
    }

    private static async Task VerifyClipboardAndTrayAsync(string root)
    {
        string destination = Path.Combine(root, "ui-drive");
        Directory.CreateDirectory(destination);
        var store = new CaptureStore(Path.Combine(root, "ui-profile"));
        store.SaveSettings(new CaptureSettings(new DriveTarget(destination, false), AutoUpload: false));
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

    private static async Task VerifyTrayExitDuringWorkAsync(string root)
    {
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var finish = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var store = new CaptureStore(Path.Combine(root, "exit-profile"));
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
