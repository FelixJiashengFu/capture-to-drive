# 截图归档 · Windows 指南

发布页的 `CaptureToDrive.exe` 是 Windows x64 自包含程序。它从剪贴板接收截图和文件，写入指定目录。目标在 Google Drive 中时，已登录的 Google Drive 桌面版继续完成云端同步。 [下载](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest) · [主文档](../../README.md)

## 日常操作

1. 在 Google Drive 桌面版确认账号和目标路径。打开归档工具，在右侧确认目标。
2. 按 `Win + Shift + S` 截图，或在文件资源管理器使用「复制」复制文件。切回归档工具按 `Ctrl + V`。
3. 默认自动提交。需要先预览时关闭「粘贴后自动上传」，检查文件名或分辨率后点上传按钮。
4. 使用「打开同步文件夹」检查本机目标。要确认云端副本，等 Google Drive 桌面版同步完成，再到网页端查找。

最小化或关闭窗口时，应用继续留在任务栏右下方的托盘中。图标也可能在「^」展开菜单里。双击图标或右键选择「打开截图归档」恢复窗口。右键选择「退出截图归档」结束应用。

## 哪些目录会被识别

自动发现检查已就绪的固定卷或 RAM 卷。卷标须包含 `Google Drive`、`Google 云端硬盘`、`Google 雲端硬碟`、`Google ドライブ` 或 `Google 드라이브`，并能找到受支持的「我的云端硬盘」目录。只有一个候选时自动选用，归档时在其下创建 `截图归档`。

镜像模式、卷标变化和多个账号时，使用「选择同步文件夹」直接指定目标。手动选择的目录会直接接收文件。改目录前先确认队列中的项目都允许写进新位置。

## 本机恢复和测试

队列位于 `%LOCALAPPDATA%\CaptureToDrive\Pending`。设置位于 `%LOCALAPPDATA%\CaptureToDrive\settings.json`。如果设置损坏，重新选择正确的同步文件夹。若需恢复某个文件，可点「打开本机待上传文件夹」查看，操作前先复制备份。普通文件条目的 `payload` 存放文件内容，`name` 记录原名。完整退出后再处理受到损坏的条目。 [恢复步骤](../../README.md#从待处理目录取回文件)

安装 .NET 10 SDK 后，在仓库根目录打开 PowerShell 执行以下命令。烟雾测试使用桌面会话的剪贴板，开始前请保存剪贴板里需要保留的内容。

```powershell
dotnet run --project windows/CaptureToDrive.SmokeTests -c Release
dotnet publish windows/CaptureToDrive/CaptureToDrive.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o dist/windows
```

发布产物为 `dist/windows/CaptureToDrive.exe`。更多手动场景见 [桌面验证指南](../../docs/verification.md)。
