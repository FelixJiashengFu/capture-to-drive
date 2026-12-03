# 截图归档

Windows 截图上传工具。双击 `CaptureToDrive.exe` 打开。成品内含运行时，支持 Windows x64。

1. 启动 Google Drive 桌面版，确认目标账号已经登录。
2. 按 `Win + Shift + S` 截图，回到「截图归档」按 `Ctrl + V`。
3. 截图预览后以原始分辨率保存为 PNG。自动检测到一个 Drive 盘时，保存到「我的云端硬盘」里的「截图归档」。也可以选择已有的 Drive 同步文件夹。

「粘贴后自动上传」默认开启。关闭后，粘贴截图，再点「上传这张截图」。Google Drive 桌面版负责将同步文件夹里的文件上传到云端。可在 Drive 网页版用文件名查找截图。

同步文件夹不可用时，已提交的截图先保存在 `%LOCALAPPDATA%\CaptureToDrive\Pending`。同步文件夹恢复后，工具会在保持打开或再次启动时重试。设置保存在同一应用数据目录中。

## 从源码构建

安装 .NET 10 SDK。在源码目录打开终端运行以下命令，成品位于 `release`。

```powershell
dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o release
```
