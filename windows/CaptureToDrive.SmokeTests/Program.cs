using System.Collections.Specialized;
using System.Diagnostics;
using System.IO;
using System.Windows;
using System.Windows.Controls;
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
            await VerifyClipboardAndTrayAsync(root.FullName);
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
            paste.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            var preview = (TextBlock)window.FindName("FileNames");
            await UntilAsync(() => upload.IsEnabled && preview.Text.Contains("figures.zip"), "clipboard preview");
            Require(Directory.GetFiles(destination).Length == 0, "Manual mode should wait for the upload button.");
            upload.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            string outFirst = Path.Combine(destination, "notes.txt");
            string outSecond = Path.Combine(destination, "figures.zip");
            await UntilAsync(() => File.Exists(outFirst) && File.Exists(outSecond), "clipboard file submission");
            Require(File.ReadAllText(outFirst) == File.ReadAllText(first) &&
                File.ReadAllBytes(outSecond).SequenceEqual(File.ReadAllBytes(second)), "Clipboard files were modified.");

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
            Require(closed, "The tray exit should close the window.");
            Console.WriteLine("Passed clipboard file paste, tray minimize, background sync, restore and exit.");
        }
        finally
        {
            if (!closed)
                window.ExitFromTray();
            Clipboard.Clear();
        }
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
