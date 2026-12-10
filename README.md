<div align="center">

<img src="docs/assets/logo.svg" width="96" alt="截图归档 Capture to Drive">

# 截图归档 · Capture to Drive

**把截图和文件归档到 Google Drive 同步文件夹**

**简体中文** · [English](README.en.md)

[![Release](https://img.shields.io/github/v/release/FelixJiashengFu/capture-to-drive?color=214c3b&label=release)](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)
[![Build desktop apps](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml/badge.svg)](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)

[下载](#下载) · [三分钟上手](#三分钟上手) · [功能指南](#功能指南) · [排查与恢复](#排查与恢复) · [构建与验证](#构建与验证)

<img src="docs/assets/app-preview.svg" width="880" alt="macOS 主窗口和菜单栏面板的界面示意图">

<sub>v1.3.0 的 macOS 界面示意。当前源码的操作和设置见下文。</sub>

</div>

「截图归档」读取剪贴板，将截图或文件写进你指定的文件夹。**Google Drive 桌面版**负责把同步文件夹中的内容上传到你的账号。归档工具本身无需 Google 授权或 API 密钥，也可以配合普通本机文件夹使用。

## 下载

| 平台 | 下载 | 安装和打开 |
| --- | --- | --- |
| macOS 13 及以上，Apple Silicon 和 Intel | [CaptureToDrive-macOS-universal.zip](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive-macOS-universal.zip) | 解压，按需将 `CaptureToDrive.app` 移到「应用程序」，然后打开。 |
| 支持 .NET 10 的 Windows x64 桌面系统 | [CaptureToDrive.exe](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive.exe) | 下载后双击。自包含发布包内含 .NET 运行时。 |

发布页成品截至 **v1.3.0**。本页还说明当前源码中的改动，最新下载包的功能请以该版本的更新记录为准。 [所有版本](https://github.com/FelixJiashengFu/capture-to-drive/releases) · [更新记录](CHANGELOG.md)

macOS 发布包采用 ad hoc 签名，Apple Gatekeeper 可能在首次打开时提示无法验证开发者。确认下载来源后，可按 Apple 指南从「系统设置 → 隐私与安全性」处理。Windows 如果显示 SmartScreen 提示，请先确认文件来自本仓库的 Releases 页面。 [Apple 打开安全性设置指南](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac) · [微软的 .NET 10 Windows 支持范围](https://learn.microsoft.com/dotnet/core/install/windows)

## 三分钟上手

1. 打开 Google Drive 桌面版并登录。若只想保存到本机，可跳过这一步并在归档工具里选择已有的本机文件夹。 [安装 Google Drive 桌面版](https://support.google.com/drive/answer/10838124?hl=zh-Hans)
2. 打开「截图归档」。查看右侧显示的目标路径。自动发现唯一的「我的云端硬盘」时，应用使用其中的 `截图归档` 子文件夹。多个账号或镜像同步时，点「选择同步文件夹」并选择账号下你要用的目录。
3. 截图或从文件管理器复制文件，切回「截图归档」按粘贴快捷键，也可以直接点「粘贴截图或文件」。

   | 平台 | 区域截图到剪贴板 | 在归档工具内粘贴 |
   | --- | --- | --- |
   | macOS | `Control + Shift + Command + 4` 后框选 | `Command + V` |
   | Windows | `Win + Shift + S` 后框选 | `Ctrl + V` |

4. 自动提交默认开启。看到「已写入 Drive 同步文件夹」一类提示时，可以打开目标目录查看文件。需要确认云端副本时，等 Google Drive 桌面版同步结束，再在正确账号的 Drive 网页中搜索文件名。

把已经保存在磁盘上的截图按文件归档时，直接在 Finder 或文件资源管理器选中该文件并复制即可。 [Apple 截图快捷键](https://support.apple.com/zh-cn/guide/mac-help/mh26782/mac)

## 功能指南

### 按内容选择导入方式

| 你手上有 | 怎么操作 | 归档结果 |
| --- | --- | --- |
| 剪贴板里的截图或图片 | 聚焦主窗口后粘贴，或打开 macOS 菜单栏面板粘贴 | 以原像素尺寸保存为 PNG。 |
| Finder 或文件资源管理器中选中的一个或多个文件 | 使用「复制」，再粘贴到应用 | 可读的普通文件按原文件名和字节内容保存。同名异内容可能增加后缀。 |
| macOS 上想快速转换成 PNG 的图片文件 | 在主窗口或菜单栏面板点「选择图片」，或拖入一张图片 | 作为图片导入并生成截图式文件名。需要保留原格式、文件名或文件内的原始元数据时，使用上一行的文件粘贴方式。 |

文件归档以普通文件为单位。要传一整个文件夹，可先在系统文件管理器中压缩为 ZIP，然后复制该 ZIP。

### 提交前先看一眼

关闭 macOS 的「导入后自动上传」或 Windows 的「粘贴后自动上传」。粘贴后，截图预览会显示像素尺寸，文件预览会列出文件名。确认后点「上传这张截图」或「上传文件」。点按钮后，工具先在本机保存待处理副本，随后尝试写入目标。

手动模式的预览在提交前留在当前会话。复制文件后到提交成功前，留着原文件并避免改名或移动。归档失败的文件可在同一预览中重试。需要防止重复提交时，查看目标目录和待处理数量后再重新粘贴截图，每次提交截图都会生成新的名字。

### 用菜单栏或托盘后台归档

- **macOS** 点击菜单栏的取景框图标。面板支持粘贴、选择图片和拖入单张图片。macOS 26 配合相应 SDK 构建时，面板可使用 Liquid Glass。关闭主窗口后，队列与菜单栏继续运行。正常前台使用时，`Command + Q` 或 Dock 的「退出」可收起主窗口与 Dock 图标。面板中的「打开主窗口」可返回主界面，「完全退出截图归档」会结束进程。
- **Windows** 最小化或关闭主窗口后，应用留在系统托盘继续处理队列。双击托盘图标恢复，右键可打开窗口或退出。找不到图标时点任务栏右端的「^」。 [Windows 专用指南](windows/CaptureToDrive/README.md)

完全退出、系统休眠和关机都会中断后台处理。重新运行应用后，它会恢复磁盘上已经保存的队列。退出前可以等「正在保存」提示消失，以免正在导入的内容尚未进入队列。

### 多账号、镜像同步与纯本机归档

- 多账号时在文件夹选择器里确认账号和路径。若希望沿用默认布局，先在正确账号的「我的云端硬盘」里建好 `截图归档`，再选择该文件夹。
- 镜像同步时直接选择 Google Drive 桌面版设置中的实际镜像文件夹，或其中已建好的子目录。
- 纯本机归档时选择一个已有的普通文件夹。应用仍会写入该路径，文件是否同步取决于该文件夹对应的同步服务设置。
- macOS 的「重新自动查找」会清除当前目标并重新扫描。找到唯一候选时会立即用它处理队列。
- 切换目标前先查看待处理数量。磁盘上的待处理文件使用当前目标重试。换到另一个账号后，仍在队列的项目可能写进新账号，已经写进旧目录的文件仍留在那里。

### 管理 macOS 上的本机空间

Google Drive 的串流模式和 Finder 中的离线访问选项决定 Drive 副本何时占用本机空间。此前的「不在本机保留」调用的是 Apple 的 iCloud 文件释放 API，因此当前源码已移除该开关。管理 Drive 文件的本机占用时，请在 Google Drive 桌面版选择串流模式，并按需在 Finder 调整离线访问。 [串流与镜像模式](https://support.google.com/drive/answer/13401938?hl=zh-Hans) · [Apple 文件释放 API](https://developer.apple.com/documentation/foundation/filemanager/evictubiquitousitem(at:))

## 文件在哪里

```mermaid
flowchart LR
    A["剪贴板或图片导入"] --> B["预览与提交"]
    B --> C["本机 Pending 队列"]
    C --> D["所选同步文件夹"]
    D --> E["Google Drive 桌面版"]
    E --> F["Drive 云端"]
```

| 状态 | 文件所在位置 | 如何确认 |
| --- | --- | --- |
| 正在保存 | 正从预览写成本机副本 | 等保存操作完成。 |
| 已保存在本机、等待上传 | 应用数据目录的 `Pending` | 查看待处理数量，检查目标是否可用。 |
| 已写入 Drive 同步文件夹 | 目标目录 | 打开同步文件夹检查文件。 |
| 已同步到云端 | Google Drive 账号 | 查看 Drive 桌面版同步进度，或在正确账号的网页端搜索文件名。 |

- **截图命名**采用 `Screenshot-yyyy-MM-dd_HHmmss-<12 位随机十六进制>.png`，使用本机时间。普通文件尽量保留原名和扩展名。
- **同名处理**先比较同名文件的内容。内容相同可视为已提交。普通文件内容不同时，尝试使用带队列标识的后缀名。遇到无法解决的冲突或损坏条目，应用保留相关项目并继续处理其他可用文件。同名比对可能让串流提供方读取或下载已有文件。
- **队列写入**先在对应目录写临时文件，再用完成的文件发布正式名称。写入目标或确认目标已存在同内容文件后，应用清理本机队列条目。应用运行时大约每 12 秒检查一次，也可点「重试」。睡眠、磁盘或网络卷响应时间会影响这个间隔。
- **数据范围**包括读取的剪贴板内容、被选文件和本机应用数据。归档工具负责本机文件操作。云端同步、保留和分享由同步提供方及账号设置决定。

## 排查与恢复

### 目标显示「待连接」或路径错误

1. 打开 Google Drive 桌面版，检查账号登录状态、串流卷是否挂载、同步是否暂停。
2. 在 Finder 或文件资源管理器打开应用显示的路径。若磁盘路径或镜像位置已变，更改同步文件夹，然后点「重试」。
3. 用临时普通目录测试本机归档时，先确认队列里的所有待处理文件都可以写到临时目录。需要继续自动同步时，测试后再切回原目录。

<details>
<summary>查看自动发现范围</summary>

- **macOS** 检查 `~/Library/CloudStorage` 中名为 `GoogleDrive` 或以 `GoogleDrive-` 开头的目录，以及 `/Volumes/GoogleDrive`、`/Volumes/Google Drive`。
- **Windows** 检查卷标匹配 Google Drive 的已就绪卷，详见 [Windows 专用指南](windows/CaptureToDrive/README.md)。
- 两端识别 `My Drive`、`我的云端硬盘`、`我的雲端硬碟`、`我的雲端硬盤`、`マイドライブ` 和 `내 드라이브`。唯一候选会保存为目标，上传时创建 `截图归档` 子文件夹。手工选择的目录直接充当目标。

</details>

### 从待处理目录取回文件

| 平台 | 待处理路径 | 设置位置 |
| --- | --- | --- |
| macOS | `~/Library/Application Support/CaptureToDrive/Pending` | 系统偏好设置，应用标识 `com.felixjiashengfu.capturetodrive`。 |
| Windows | `%LOCALAPPDATA%\CaptureToDrive\Pending` | `%LOCALAPPDATA%\CaptureToDrive\settings.json`。 |

有待处理项目时，macOS 可点「打开待上传目录」，Windows 可点「打开本机待上传文件夹」。也可把上表路径输入 Finder 的「前往文件夹」或文件资源管理器地址栏。建议先把需要恢复的条目**复制**到另一个目录。普通文件以 `File-…` 目录保存，`payload` 是文件内容，`name` 记录原文件名。把 `payload` 复制出来后，按 `name` 记录补回合适的名字和扩展名。截图条目是普通 PNG。处置损坏的队列条目前先完全退出应用并备份整个 `Pending`。操作完成后重启，再核对目标目录与待处理数量。

### 粘贴失败、只保存部分文件或云端找不到

| 现象 | 检查 |
| --- | --- |
| 剪贴板里没有截图或文件 | 用系统截图快捷键，或在文件管理器中用「复制」复制实际文件。把窗口或面板置于前台再粘贴。 |
| 一批文件只成功了一部分 | 检查失败的文件仍可读取、源位置仍在线、本机有空间。当前预览保留失败项，可修正后重试。 |
| 同名冲突或无法写入 | 检查目标的剩余空间与写权限。保留冲突双方，以备用目录或手动改名处理后重试。处理前查看是否还有其他项目会一并写入新目标。 |
| 目标目录有文件，Drive 网页找不到 | 检查目标路径是否受 Drive 同步、是否进入了正确账户、同步是否暂停、账号是否有空间。在 Drive 桌面版确认相应文件的同步状态。 |
| Windows 文件路径太长 | 可用较短的同步目录或缩短文件名，再从原位置重新导入有问题的文件。 |

## 构建与验证

### macOS

使用 macOS、Swift 5.9 或更新版本及相应的 Xcode 或 Command Line Tools。在仓库根目录运行以下命令。

```bash
swift test --package-path macos
bash macos/scripts/build-app.sh dist
```

打包脚本生成 `dist/CaptureToDrive.app` 和 `dist/CaptureToDrive-macOS-universal.zip`，包含 `arm64` 和 `x86_64`，使用 ad hoc 签名。再次打包时可指定一个新的输出目录。启用 Liquid Glass 需要支持该 API 的 macOS 26 SDK。 在 Linux 上也可用 Swift 运行核心队列测试。图形界面的编译、启动和交互需要 macOS。

### Windows

使用 Windows x64 和 .NET 10 SDK。在仓库根目录用 PowerShell 运行以下命令。

```powershell
dotnet run --project windows/CaptureToDrive.SmokeTests -c Release
dotnet publish windows/CaptureToDrive/CaptureToDrive.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o dist/windows
```

输出为 `dist/windows/CaptureToDrive.exe`。剪贴板和托盘检查需要 Windows 桌面会话。

### 验证范围

GitHub Actions 在 macOS 26 和 Windows Server 2025 x64 上执行自动测试、打包与应用启动检查。创建拉取请求、推送到 `main` 或手动触发均可启动检查。成功运行的构建产物在对应运行页保留 14 天。单元测试与启动检查的结果请对应到 Actions 运行页的提交。还有两类验证依赖真实环境，分别是终端用户系统的手动交互，以及 Google Drive 账号的实际云端同步。 [GitHub Actions](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml) · [复验指南](docs/verification.md)

| 路径 | 职责 |
| --- | --- |
| `macos/Sources/CaptureCore` | 本机队列、目录发现与目标校验 |
| `macos/Sources/CaptureToDrive` | SwiftUI/AppKit 界面、菜单栏、剪贴板读入 |
| `macos/Tests/CaptureCoreTests` | macOS 核心逻辑回归测试 |
| `windows/CaptureToDrive` | .NET 10/WPF 应用、队列、Drive 发现和系统托盘 |
| `windows/CaptureToDrive.SmokeTests` | Windows 桌面场景与文件队列验证 |
| `.github/workflows/build-macos.yml` | 两个平台的自动测试和打包 |
