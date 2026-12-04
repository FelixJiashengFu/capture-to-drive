using System.IO;
using System.Threading;
using System.Windows;

namespace CaptureToDrive;

public partial class App : Application
{
    private Mutex? _instance;

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        _instance = new Mutex(false, @"Local\CaptureToDrive.Desktop", out bool isFirstInstance);
        if (!isFirstInstance)
        {
            MessageBox.Show("截图归档已经打开。请从任务栏或右下角的系统托盘打开现有窗口。", "截图归档");
            Shutdown();
            return;
        }

        string localData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        if (string.IsNullOrEmpty(localData))
        {
            MessageBox.Show("无法访问 Windows 本机应用数据目录。", "截图归档",
                MessageBoxButton.OK, MessageBoxImage.Error);
            Shutdown(1);
            return;
        }

        MainWindow = new MainWindow(new CaptureStore(Path.Combine(localData, "CaptureToDrive")));
        MainWindow.Show();
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _instance?.Dispose();
        base.OnExit(e);
    }
}
