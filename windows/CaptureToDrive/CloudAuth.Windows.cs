using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Reflection;
using System.Security;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Microsoft.Win32;

namespace CaptureToDrive;

internal sealed partial class CloudAuth
{
    private static readonly HttpClient LoginHttp = new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
    {
        Timeout = TimeSpan.FromSeconds(30), MaxResponseContentBufferSize = 64 * 1024
    };

    public CloudAuth() : this(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "CaptureToDrive")) { }
    internal CloudAuth(string profile) : this(LoginHttp, new WindowsCloudAuthStore(profile)) { }

    private static CloudAuthClient? Configured(CloudProvider provider) =>
        CloudAuthClient.Configured(provider, Environment.GetEnvironmentVariable, key =>
            typeof(CloudAuth).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().FirstOrDefault(a => a.Key == key)?.Value);

    public bool IsConfigured(CloudProvider provider)
    {
        try { return Configured(provider) is not null; }
        catch (Exception e) when (e is CloudFailure or SecurityException) { return false; }
    }

    public async Task<CloudAccount> ConnectAsync(Window owner, CloudProvider provider)
    {
        CloudAuthClient client;
        try
        {
            client = Configured(provider) ?? (provider == CloudProvider.Google ? ImportGoogle(owner) : AskMicrosoft(owner));
        }
        catch (Exception e) when (e is IOException or SecurityException or UnauthorizedAccessException or NotSupportedException)
        {
            throw new CloudFailure("无法读取登录配置，请确认桌面应用设置或文件权限。");
        }

        using var cancellation = new CancellationTokenSource();
        string service = provider == CloudProvider.Google ? "Google Drive" : "OneDrive";
        var dialog = Prompt(owner, $"连接 {service}", "请在系统浏览器中选择账号并授权。若已关闭浏览器，可取消后重试。", out var panel);
        var cancel = ActionButton("取消授权", false);
        cancel.Click += (_, _) => dialog.Close();
        panel.Children.Add(cancel);
        dialog.Closed += (_, _) => cancellation.Cancel();
        dialog.Show();
        try { return await ConnectAsync(client, OpenBrowser, cancellation.Token); }
        finally { if (!cancellation.IsCancellationRequested) dialog.Close(); }
    }

    private static void OpenBrowser(Uri uri)
    {
        try { using var process = Process.Start(new ProcessStartInfo(uri.AbsoluteUri) { UseShellExecute = true }); }
        catch (Exception e) when (e is Win32Exception or InvalidOperationException or NotSupportedException or SecurityException)
        {
            throw new CloudFailure("无法打开系统浏览器，请检查 Windows 默认浏览器设置后重试。");
        }
    }

    private static CloudAuthClient ImportGoogle(Window owner)
    {
        var picker = new OpenFileDialog
        {
            Title = "连接 Google Drive · 选择从 Google Cloud 下载的“桌面应用”OAuth 客户端 JSON",
            Filter = "Google 桌面应用客户端 (*.json)|*.json", CheckFileExists = true, AddToRecent = false
        };
        if (picker.ShowDialog(owner) != true) throw new CloudFailure("已取消导入 Google Drive 配置。");
        using var file = picker.OpenFile();
        long length = file.Length;
        if (length is <= 0 or > 64 * 1024) throw new CloudFailure("请选择有效的 Google 桌面应用客户端 JSON 文件。");
        byte[] json = new byte[length];
        try
        {
            file.ReadExactly(json);
            return CloudAuthClient.InstalledJson(json);
        }
        finally { CryptographicOperations.ZeroMemory(json); }
    }

    private static CloudAuthClient AskMicrosoft(Window owner)
    {
        var dialog = Prompt(owner, "连接 OneDrive", "请输入 Microsoft Entra 应用注册中的“应用程序(客户端) ID”。" +
            "桌面应用的重定向 URI 应设为 http://localhost。不要输入密码或令牌。", out var panel);
        var input = new TextBox { Padding = new Thickness(8), MaxLength = 64 };
        AutomationProperties.SetName(input, "Microsoft 应用程序（客户端）ID");
        panel.Children.Add(input);
        var error = new TextBlock { Visibility = Visibility.Collapsed, TextWrapping = TextWrapping.Wrap };
        error.SetResourceReference(TextBlock.ForegroundProperty, "Attention");
        panel.Children.Add(error);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        actions.Children.Add(ActionButton("取消", false));
        var next = ActionButton("在浏览器中登录", true);
        CloudAuthClient? registration = null;
        next.Click += (_, _) =>
        {
            try { registration = CloudAuthClient.Microsoft(input.Text); }
            catch (CloudFailure failure)
            {
                error.Text = failure.Message;
                error.Visibility = Visibility.Visible;
                input.Focus();
                input.SelectAll();
                return;
            }
            dialog.DialogResult = true;
        };
        actions.Children.Add(next);
        panel.Children.Add(actions);
        dialog.Loaded += (_, _) => input.Focus();
        if (dialog.ShowDialog() != true || registration is null) throw new CloudFailure("已取消连接 OneDrive。");
        return registration;
    }

    private static Window Prompt(Window owner, string title, string text, out StackPanel panel)
    {
        panel = new StackPanel { Margin = new Thickness(20) };
        panel.Children.Add(new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 12) });
        var dialog = new Window
        {
            Owner = owner, Title = title, Content = panel, Width = 432, SizeToContent = SizeToContent.Height,
            ResizeMode = ResizeMode.NoResize, WindowStartupLocation = WindowStartupLocation.CenterOwner,
            FontFamily = owner.FontFamily, FontSize = 14, ShowInTaskbar = false
        };
        dialog.SetResourceReference(Control.BackgroundProperty, "Surface");
        dialog.SetResourceReference(Control.ForegroundProperty, "Ink");
        return dialog;
    }

    private static Button ActionButton(string label, bool primary)
    {
        var button = new Button
        {
            Content = label, IsDefault = primary, IsCancel = !primary, MinWidth = 88,
            HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(8, 12, 0, 0)
        };
        button.SetResourceReference(FrameworkElement.StyleProperty, primary ? "PrimaryAction" : "Action");
        return button;
    }
}

// https://learn.microsoft.com/en-us/dotnet/api/system.security.cryptography.protecteddata?view=windowsdesktop-10.0
internal sealed class WindowsCloudAuthStore(string profile) : ICloudAuthStore
{
    private string RecordPath(CloudProvider provider)
    {
        if (!Path.IsPathFullyQualified(profile)) throw new CloudFailure("无法访问 Windows 本机应用数据目录。");
        string directory = Path.Combine(profile, "CloudAccounts");
        if (Directory.Exists(directory) && File.GetAttributes(directory).HasFlag(FileAttributes.ReparsePoint))
            throw new CloudFailure("登录信息目录不应指向其他位置，请检查 Windows 应用数据目录。");
        return Path.Combine(directory, provider == CloudProvider.Google ? "google.dpapi" : "onedrive.dpapi");
    }

    private static byte[] Entropy(CloudProvider provider) => Encoding.UTF8.GetBytes($"CaptureToDrive/{provider}/v1");

    public CloudAuthSession? Read(CloudProvider provider)
    {
        try
        {
            using var file = File.OpenRead(RecordPath(provider));
            long length = file.Length;
            if (length is <= 0 or > 256 * 1024) throw new CryptographicException();
            byte[] encrypted = new byte[length];
            file.ReadExactly(encrypted);
            byte[] plain = ProtectedData.Unprotect(encrypted, Entropy(provider), DataProtectionScope.CurrentUser);
            try { return JsonSerializer.Deserialize<CloudAuthSession>(plain) ?? throw new JsonException(); }
            finally { CryptographicOperations.ZeroMemory(plain); }
        }
        catch (Exception e) when (e is FileNotFoundException or DirectoryNotFoundException) { return null; }
        catch (Exception e) when (e is IOException or CryptographicException or UnauthorizedAccessException or JsonException or SecurityException)
        {
            throw new CloudFailure("无法读取当前 Windows 用户的登录信息，请检查权限或重新连接。", requiresLogin: true);
        }
    }

    public void Write(CloudProvider provider, CloudAuthSession? session)
    {
        try
        {
            string path = RecordPath(provider);
            if (session is null)
            {
                try { File.Delete(path); }
                catch (DirectoryNotFoundException) { }
                return;
            }
            byte[] plain = JsonSerializer.SerializeToUtf8Bytes(session);
            byte[] encrypted;
            try { encrypted = ProtectedData.Protect(plain, Entropy(provider), DataProtectionScope.CurrentUser); }
            finally { CryptographicOperations.ZeroMemory(plain); }

            // Replace the previous complete record only after the protected bytes are ready.
            string directory = Directory.CreateDirectory(Path.GetDirectoryName(path)!).FullName;
            string temporary = Path.Combine(directory, Path.GetRandomFileName());
            var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None);
            try
            {
                using (file) { file.Write(encrypted); file.Flush(flushToDisk: true); }
                File.Move(temporary, path, overwrite: true);
            }
            finally { File.Delete(temporary); }
        }
        catch (Exception e) when (e is IOException or CryptographicException or UnauthorizedAccessException or JsonException or SecurityException)
        {
            throw new CloudFailure(session is null ? "无法清除登录信息，请检查 Windows 文件权限。" : "未能安全保存登录信息，请检查 Windows 文件权限。");
        }
    }
}
