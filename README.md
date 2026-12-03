# 截图归档 · Capture to Drive

在桌面工具里粘贴截图，并以原始分辨率的 PNG 保存到 Google Drive。文件通过电脑上已登录的 Google Drive 桌面版同步。

| 系统 | 截图到剪贴板 | 粘贴 |
| --- | --- | --- |
| macOS 13 及以上，Apple Silicon 和 Intel | `Control + Shift + Command + 4` | `Command + V` |
| Windows x64 | `Win + Shift + S` | `Ctrl + V` |

先启动 Google Drive 桌面版并登录，再打开「截图归档」。工具会自动查找「我的云端硬盘」，并把截图交给其中的「截图归档」文件夹同步。使用多个账号或镜像同步目录时，可以在应用里选择目标文件夹。

「粘贴后自动上传」默认开启。关闭后，可以先预览，再点「上传这张截图」。同步目录暂时不可用时，已经提交的截图会保存在本机，恢复后自动重试。文件的云端同步状态可在 Google Drive 桌面版或网页查看。

[下载页](https://github.com/FelixJiashengFu/capture-to-drive/releases) · [Apple 截图快捷键](https://support.apple.com/zh-cn/guide/mac-help/mh26782/mac) · [Google Drive 桌面版](https://support.google.com/drive/answer/10838124?hl=zh-Hans)

## 从源码构建

在 macOS 上安装 Xcode 或 Xcode Command Line Tools，然后在仓库根目录执行以下命令。生成的 `.app` 和 ZIP 位于 `dist`，使用 ad hoc 签名。

```bash
swift test --package-path macos
bash macos/scripts/build-app.sh dist
```

Windows 版使用 .NET 10 SDK。在仓库根目录运行以下命令，生成免安装的 x64 `.exe`。

```powershell
dotnet publish .\windows\CaptureToDrive\CaptureToDrive.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o .\dist\windows
```

## 本机待上传目录

- macOS 在 `~/Library/Application Support/CaptureToDrive/Pending`。
- Windows 在 `%LOCALAPPDATA%\CaptureToDrive\Pending`。
