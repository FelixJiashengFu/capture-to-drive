using System.Drawing;
using System.Windows.Forms;

namespace CaptureToDrive;

internal sealed class TrayIcon : IDisposable
{
    private readonly Icon? _image;
    private readonly ContextMenuStrip _menu = new();
    private readonly NotifyIcon _icon;

    public TrayIcon(Action restore, Action exit)
    {
        _image = Environment.ProcessPath is { } executable ? Icon.ExtractAssociatedIcon(executable) : null;
        _menu.Items.Add("打开截图归档", null, (_, _) => restore());
        _menu.Items.Add("退出截图归档", null, (_, _) => exit());
        _icon = new NotifyIcon
        {
            Icon = _image ?? SystemIcons.Application,
            Text = "截图归档",
            ContextMenuStrip = _menu,
            Visible = true
        };
        _icon.MouseDoubleClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left) restore();
        };
    }

    public void Dispose()
    {
        _icon.Visible = false;
        _icon.Dispose();
        _menu.Dispose();
        _image?.Dispose();
    }
}
