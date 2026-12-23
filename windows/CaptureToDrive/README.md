# 截图归档 · Windows 指南

`CaptureToDrive.exe` 是面向 Windows x64 的 .NET 10 WPF 桌面应用。它支持 Google Drive 和 OneDrive 直传、国内个人网盘客户端同步和仅保存到文件夹。 [主文档](../../README.md) · [直传规格](../../docs/SPEC-cloud-archive.md)

## 个人网盘同步

选择「百度网盘」「阿里云盘」或「腾讯微云」，点「选择同步文件夹」，指定网盘客户端已经同步、自动备份或挂载的可写目录。三个目录独立保存。粘贴时，打开亮绿色的「粘贴后自动保存」开关可直接写入，关闭后可先预览。普通目录不会自动同步。应用只能确认文件写入，云端进度请到对应客户端或网页版查看。详见[个人网盘同步](../../README.md#个人网盘同步)。

## 首次连接与日常操作

1. 选择云端直传时，在右侧「归档到」中选择 `Google Drive`（默认）、`OneDrive` 或 `双云 · Google Drive + OneDrive`。
2. 首次连接云盘时点击对应服务旁的 **连接**：
   - **Google Drive**：若构建时未注入客户端配置，会弹出文件选择框，导入在 Google Cloud 下载的「桌面应用（Desktop app）」OAuth 客户端 JSON，然后在系统浏览器完成授权。文件上传到 `我的云端硬盘 / 截图归档`。
   - **OneDrive**：若构建时未注入客户端配置，会弹出输入框，填入在 Microsoft Entra 注册的「应用程序（客户端）ID」（带连字符的 GUID，重定向 URI 设为 `http://localhost`），然后在系统浏览器完成授权。文件上传到 OneDrive 应用专用文件夹（`Apps / <应用名>`）。
   - 完整注册步骤见 [主文档 · 首次连接云盘](../../README.md#首次连接云盘)。
3. 按 `Win + Shift + S` 截图，或在文件资源管理器复制文件，切回应用按 `Ctrl + V`。
4. 默认自动上传，且「同时保留本地副本」默认关闭。勾选「同时保留本地副本」后需单独选择一个副本目录，与旧版同步目录相互独立。关闭「粘贴后自动上传」时只停留在预览，切换模式或重新登录后不会自动发送旧预览。
5. 收到所选网盘的最终文件回执后，顶部按钮可直达网页端查看最近上传的文件。

## 系统托盘与退出确认

最小化或关闭主窗口时，应用留在任务栏右下方的系统托盘继续处理队列（图标也可能收在「^」折叠区）。双击托盘图标或右键选择「打开截图归档」恢复窗口；右键选择「退出截图归档」触发完全退出：

- 若正在执行导入或上传，应用会等待当前单次操作完成后再处理退出。
- 若内存队列中仍有未完成的上传或本地副本，会弹出确认对话框告知未传项数；选择取消可留在托盘继续重试，选择确认则会丢弃内存中的未传内容并结束进程。

## 本地数据、凭据与旧版队列

| 路径 | 用途 |
| --- | --- |
| `%LOCALAPPDATA%\CaptureToDrive\CloudAccounts\google.dpapi` | Google Drive 授权与刷新凭据（Windows DPAPI `CurrentUser` 加密） |
| `%LOCALAPPDATA%\CaptureToDrive\CloudAccounts\onedrive.dpapi` | OneDrive 授权与刷新凭据（Windows DPAPI `CurrentUser` 加密） |
| `%LOCALAPPDATA%\CaptureToDrive\settings.json` | 归档模式、自动开关、各家网盘的同步目录、本地副本目录及旧版同步目录设置 |
| `%LOCALAPPDATA%\CaptureToDrive\Pending` | 仅在「仅保存到文件夹」模式下使用的本机磁盘队列 |

从 v1.4.0 升级后，原有 `Pending` 队列不会自动直传到云端，界面会显示「查看原文件夹队列（N）」；切换到「仅保存到文件夹」后可继续按原同步目录逻辑处理。旧版文件夹模式的自动发现范围与恢复步骤见 [主文档](../../README.md#排查与恢复)。

## 构建、注入配置与测试

安装 .NET 10 SDK 后，在仓库根目录打开 PowerShell 执行以下命令。冒烟测试会使用当前 Windows 桌面会话的剪贴板并拉起 WPF 窗口，运行前请先保存剪贴板中的重要内容：

```powershell
dotnet build windows/CaptureToDrive/CaptureToDrive.csproj -c Release
dotnet run --project windows/CaptureToDrive.SmokeTests -c Release
dotnet publish windows/CaptureToDrive/CaptureToDrive.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o dist/windows
```

- 在日常使用的桌面上可用 `dotnet run --project windows/CaptureToDrive.SmokeTests -c Release -- --no-clipboard` 跳过系统剪贴板和托盘测试。新网盘的窗口测试注入合成截图，使用临时目录。
- 发布产物为 `dist/windows/CaptureToDrive.exe`（自包含单文件）。
- 如需在构建期嵌入公开客户端 ID，可附加 `-p:OneDriveClientID=<GUID>`（以及需要时的 `-p:GoogleDriveClientID=<ID>`）；也支持运行时环境变量 `CAPTURE_TO_DRIVE_GOOGLE_CLIENT_ID`、`CAPTURE_TO_DRIVE_GOOGLE_CLIENT_SECRET`、`CAPTURE_TO_DRIVE_MICROSOFT_CLIENT_ID`。
- 在 macOS / Linux 上可附加 `-p:EnableWindowsTargeting=true` 验证编译，但 WPF 界面、剪贴板、系统托盘和 DPAPI 真实凭据读写必须在 Windows 桌面环境复验。详见 [桌面验证指南](../../docs/verification.md)。
