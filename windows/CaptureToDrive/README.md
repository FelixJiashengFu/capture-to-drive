# 截图归档

Windows 截图和文件归档工具。双击 `CaptureToDrive.exe` 打开。成品内含运行时，支持 Windows x64。

1. 启动 Google Drive 桌面版，确认目标账号已经登录。
2. 按 `Win + Shift + S` 截图，或在文件资源管理器中选中一个或多个文件并复制。
3. 回到「截图归档」按 `Ctrl + V`。截图以原始分辨率保存为 PNG，复制的文件保留原格式和内容。自动检测到一个 Drive 盘时，保存到「我的云端硬盘」里的「截图归档」。也可以选择已有的 Drive 同步文件夹。

「粘贴后自动上传」默认开启。关闭后，先确认预览，再点「上传文件」或「上传这张截图」。Google Drive 桌面版负责将同步文件夹里的文件上传到云端，可在 Drive 网页版用文件名查找。

同步文件夹不可用时，已提交的项目先保存在 `%LOCALAPPDATA%\CaptureToDrive\Pending`。同步文件夹恢复后，工具会在运行期间或再次启动时重试。设置保存在同一应用数据目录中。

最小化或关闭窗口会收进右下角系统托盘，队列会继续处理文件。双击托盘图标恢复窗口，右键选择「退出截图归档」结束应用。图标也可能在任务栏的「^」里。

## 从源码构建

安装 .NET 10 SDK。在源码目录打开终端运行以下命令，成品位于 `release`。

```powershell
dotnet publish -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o release
```
