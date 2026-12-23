using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using CaptureToDrive;

internal static partial class Program
{
    // Always inject a synthetic paste. None of these recovery cases needs a real clipboard or cloud.
    private static async Task VerifyDesktopRecoveryAsync(string root)
    {
        string first = Path.Combine(root, "第一份.txt");
        string second = Path.Combine(root, "第二份.txt");
        File.WriteAllText(first, "original");
        File.WriteAllText(second, "keep");
        // Atomic saves by editors and sync clients can preserve every visible metadata field.
        var previous = CloudSource.Inspect(first);
        string replacement = first + ".new";
        File.WriteAllText(replacement, "replaced");
        File.SetLastWriteTimeUtc(replacement, previous.Modified);
        File.Move(replacement, first, overwrite: true);
        if (CaptureStore.IdentifyFile(first) is not null)
        {
            try
            {
                previous.Snapshot(1024);
                throw new InvalidOperationException("Same-size replacement passed the preview check.");
            }
            catch (IOException) { }
        }
        var issues = new List<string>();
        foreach (string scenario in new[] { "unreadable", "invalid-copy", "incomplete", "changed", "partial" })
        {
            var store = new CaptureStore(Directory.CreateDirectory(Path.Combine(root, scenario)).FullName);
            string settings = Path.Combine(store.ProfileFolder, "settings.json");
            string destination = Directory.CreateDirectory(Path.Combine(store.ProfileFolder + "-output")).FullName;
            switch (scenario)
            {
                case "unreadable": Directory.CreateDirectory(settings); break;
                case "invalid-copy": File.WriteAllText(settings, """{"AutoUpload":true,"CopyFolder":"C:\\bad\u0000folder"}"""); break;
                case "incomplete": File.WriteAllText(settings, "{}"); break;
                case "changed": store.SaveSettings(new CaptureSettings(new DriveTarget(destination, false), false, ArchiveMode.Folder)); break;
                default: store.SaveSettings(new CaptureSettings()); break;
            }

            int attempts = 0;
            var archive = new CloudArchive(store, p => Task.FromResult<CloudAccount?>(new CloudAccount(p, "id", "test")),
                (_, _) => Task.FromResult("test"), (file, _, _) =>
                {
                    if (++attempts == 1 && scenario == "partial") throw new CloudFailure("测试文件未上传");
                    return Task.FromResult(new CloudReceipt("id", file.Name, new Uri("https://drive.google.com/file/d/test/view")));
                }, _ => { });
            var window = new MainWindow(store, () => [], archive, _ => true,
                () => Task.FromResult<ClipboardEntry?>(new(null, [first, second])))
            {
                ShowActivated = false, ShowInTaskbar = false, WindowStartupLocation = WindowStartupLocation.Manual,
                Left = -10000, Top = -10000
            };
            window.Show();
            try
            {
                var paste = (Button)window.FindName("PasteButton");
                var upload = (Button)window.FindName("UploadButton");
                var title = (TextBlock)window.FindName("StatusTitle");
                var detail = (TextBlock)window.FindName("StatusDetail");
                await UntilAsync(() => paste.IsEnabled, "recovery startup");
                paste.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                await UntilAsync(() => paste.IsEnabled && !archive.Sending, "test file paste");
                if (scenario == "changed")
                {
                    File.WriteAllText(first, "unexpected replacement");
                    upload.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    await UntilAsync(() => paste.IsEnabled, "checked folder save");
                    if (!upload.IsEnabled || File.Exists(Path.Combine(destination, Path.GetFileName(first)))
                        || File.ReadAllText(Path.Combine(destination, Path.GetFileName(second))) != "keep"
                        || ((TextBlock)window.FindName("FileNames")).Text != Path.GetFileName(first))
                        issues.Add("A changed file was staged or an unchanged sibling was lost.");
                }
                else if (scenario == "partial")
                {
                    var retry = (Button)window.FindName("CloudRetryButton");
                    var web = (Button)window.FindName("GoogleWeb");
                    if (attempts != 2 || !retry.IsEnabled || !title.Text.Contains("1/2")
                        || !detail.Text.Contains(Path.GetFileName(first)) || web.Tag is not null)
                        issues.Add("A successful last file hid the first file's failure. " + title.Text);
                    retry.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                    await UntilAsync(() => !archive.Sending && archive.Count == 0, "retry only the failed file");
                    if (attempts != 3 || !title.Text.Contains("2 个文件") || !title.Text.Contains("Google Drive"))
                        issues.Add("A completed batch did not acknowledge both files. " + title.Text);
                }
                else if (attempts != 0 || !upload.IsEnabled || ((ToggleButton)window.FindName("AutomaticToggle")).IsChecked != false)
                    issues.Add($"Invalid settings ({scenario}) did not leave the paste in manual preview.");
            }
            finally { window.ExitFromTray(); }
        }
        Require(issues.Count == 0, string.Join(Environment.NewLine, issues));
        Console.WriteLine("Passed unreadable or incomplete settings, changed preview files and partial batch recovery.");
    }
}
