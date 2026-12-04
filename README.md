<div align="center">

<img src="docs/assets/logo.svg" width="96" alt="截图归档 Capture to Drive">

# 截图归档 · Capture to Drive

**把截图和文件粘贴归档到 Google Drive**

原格式文件 · 断线自动重试 · macOS 菜单栏 · Windows 系统托盘

**简体中文** · [English](README.en.md)

[![Release](https://img.shields.io/github/v/release/FelixJiashengFu/capture-to-drive?color=214c3b&label=release)](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)
[![Build desktop apps](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml/badge.svg)](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)
![Platforms](https://img.shields.io/badge/platform-macOS%2013%2B%20%7C%20Windows%20x64-214c3b)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-214c3b)
![.NET](https://img.shields.io/badge/.NET-10%20%C2%B7%20WPF-214c3b)
![Dependencies](https://img.shields.io/badge/%E7%AC%AC%E4%B8%89%E6%96%B9%E4%BE%9D%E8%B5%96-0-3a7d5c)

[下载](#下载) · [快速开始](#快速开始) · [功能特性](#功能特性) · [工作原理](#工作原理) · [常见问题](#常见问题) · [从源码构建](#从源码构建)

<img src="docs/assets/app-preview.svg" width="880" alt="macOS 主窗口预览截图，菜单栏液态玻璃面板展示粘贴的文件">

<sub>macOS 界面示意。点击菜单栏的取景框图标打开上传面板，面板与主窗口共用上传设置。</sub>

</div>

---

## 这是什么

「截图归档」把剪贴板里的截图和文件交给电脑上已登录的 **Google Drive 桌面版**同步。在 Finder 或文件资源管理器里复制的文件保留原格式和内容，直接粘贴的截图以原始分辨率保存为无损 PNG。应用内无需另行登录。

---

## 下载

到 **[Releases 页面](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)** 下载成品，两个版本都免安装：

| 系统 | 下载 | 包说明 | 怎么打开 |
| --- | --- | --- | --- |
| macOS 13 及以上，Apple Silicon 和 Intel | [`CaptureToDrive-macOS-universal.zip`](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive-macOS-universal.zip) | 约 0.5 MB | 解压后打开 `CaptureToDrive.app` |
| Windows x64 | [`CaptureToDrive.exe`](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive.exe) | 内含运行时 | 双击运行 |

> **首次打开的系统提示**
> Mac 包采用 ad hoc 签名，尚未做 Apple 公证，第一次打开时 macOS 会拦一下。到「系统设置 → 隐私与安全性」里点「仍要打开」即可，详见 [Apple 的说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。Windows 如果弹出 SmartScreen 提示，点「更多信息 → 仍要运行」。

---

## 快速开始

启动 Google Drive 桌面版并登录，再打开「截图归档」。截一张图，或在 Finder、文件资源管理器里选中一个或多个文件并复制。回到应用，按下面的快捷键或点击「粘贴截图或文件」。

| 系统 | 截图到剪贴板 | 粘贴 |
| --- | --- | --- |
| macOS 13 及以上，Apple Silicon 和 Intel | `Control + Shift + Command + 4` | `Command + V` |
| Windows x64 | `Win + Shift + S` | `Ctrl + V` |

工具会自动查找「我的云端硬盘」，并把截图和文件交给其中的「截图归档」文件夹同步。使用多个账号或镜像同步目录时，可以在应用里选择目标文件夹。

macOS 上也可以点菜单栏的取景框图标，直接粘贴截图或文件、选择图片或从 Finder 拖入一张图片。主窗口与面板共用「导入后自动上传」和「不在本机保留」设置，两个开关均右对齐。macOS 26 起支持 Liquid Glass。

按 `⌘Q` 或从 Dock 选择「退出」后，主窗口与 Dock 图标会收起，菜单栏面板和同步队列继续运行。通过面板的「打开主窗口」可以恢复窗口，要停止菜单栏和队列则选择「完全退出截图归档」。

Windows 上点击最小化或关闭按钮，窗口会收进右下角系统托盘，已提交的文件继续处理。双击托盘图标恢复窗口，右键选择「退出截图归档」结束应用。图标也可能在任务栏的「^」里。

「导入后自动上传」（Windows 上为「粘贴后自动上传」）默认开启。关闭后，可以先确认文件名或截图预览，再点「上传文件」或「上传这张截图」。同步目录暂时不可用时，已提交的项目留在本机，恢复后自动重试。文件的云端同步状态可在 Google Drive 桌面版或网页查看。

[下载页](https://github.com/FelixJiashengFu/capture-to-drive/releases) · [Apple 截图快捷键](https://support.apple.com/zh-cn/guide/mac-help/mh26782/mac) · [Google Drive 桌面版](https://support.google.com/drive/answer/10838124?hl=zh-Hans)

---

## 功能特性

| | 功能 | 说明 |
| --- | --- | --- |
| 📋 | **粘贴即归档** | 支持剪贴板截图和从文件管理器复制的单个或多个文件。 |
| ⬆️ | **macOS 菜单栏上传** | 点击图标后，可粘贴截图或文件、选择图片或拖入一张图片。 |
| 🖼️ | **上传前预览** | 截图显示缩略图和像素尺寸，文件显示原文件名。 |
| 🔎 | **自动找到 Drive** | 自动识别 Google Drive 桌面版的「我的云端硬盘」，支持简体中文、繁体中文、英文、日文、韩文的目录名。 |
| 📁 | **目标文件夹可选** | 多个账号、镜像同步目录，或者想存到别的位置，都可以手动选择同步文件夹。 |
| ⏯️ | **两种上传方式** | 默认自动上传，也可以先预览再手动提交。 |
| 🔁 | **本机队列与自动重试** | 同步目录不可用时，已提交的项目留在本机，应用运行期间每 12 秒重试一次，重新启动后也会继续。 |
| 🛡️ | **保留已有文件** | 粘贴的文件遇到内容不同的同名文件时，自动加后缀另存。 |
| 🚦 | **状态一目了然** | 底部状态栏显示当前进度，需要你处理时变色提醒；右侧面板显示 Drive「可用 / 待连接」和待上传数量。 |
| 🔗 | **快捷入口** | 一键打开同步文件夹、Drive 网页版或 Google Drive 桌面版。 |
| 🪟 | **Windows 系统托盘** | 最小化或关闭窗口后，队列继续运行。 |

---

## 工作原理

```mermaid
flowchart LR
    A["<b>系统截图</b><br/>⌃⇧⌘4 / Win+Shift+S"] --> B["<b>剪贴板</b>"]
    H["<b>Finder 或文件资源管理器</b><br/>复制一个或多个文件"] --> B
    B -->|"⌘V / Ctrl+V"| C["<b>截图归档</b><br/>预览后提交<br/>截图转为 PNG · 文件保留原格式"]
    M["<b>macOS 菜单栏</b><br/>选择或拖入图片"] --> C
    C --> D["<b>本机待上传目录</b><br/>Pending<br/>同步目录不可用时留在这里<br/>每 12 秒重试"]
    D -->|"同步目录可用"| E["<b>Drive 同步文件夹</b><br/>我的云端硬盘 / 截图归档"]
    E --> F["<b>Google Drive 桌面版</b><br/>负责上传"]
    F --> G["<b>云端</b>"]
```

工具只负责把文件**完整、不重不漏地**放进同步文件夹，真正的上传由 Google Drive 桌面版完成。这样分工有两个好处：不需要 Google 登录授权和 API 配额，也不会和 Drive 自己的同步逻辑打架。

<details>
<summary><b>可靠性细节</b></summary>

- 截图按 `Screenshot-yyyy-MM-dd_HHmmss-<12 位随机十六进制>.png` 命名。从文件管理器复制的文件沿用原文件名和扩展名。
- 应用先在目标目录写临时文件，写完整后改为正式名称，再清除本地队列中的副本。
- 已有同名且内容相同的文件会视为已提交。粘贴的普通文件内容不同时会加后缀另存，自动命名的截图发生冲突时会保留在队列并提示。
- 应用运行期间每 12 秒重试，也可以点「重试」立即检查。队列在重启后继续。

</details>

<details>
<summary><b>Drive 文件夹是怎么找到的</b></summary>

| 系统 | 查找位置 |
| --- | --- |
| macOS | `~/Library/CloudStorage` 下以 `GoogleDrive` 开头的账号目录，以及旧式挂载点 `/Volumes/GoogleDrive`、`/Volumes/Google Drive` |
| Windows | 卷标含「Google Drive」（或其简体中文、繁体中文、日文、韩文名称）的磁盘 |

在这些位置里查找「我的云端硬盘」目录（`My Drive`、`我的云端硬盘`、`我的雲端硬碟`、`我的雲端硬盤`、`マイドライブ`、`내 드라이브`），并在其中使用「截图归档」子文件夹，不存在时自动创建。

- 只找到一个：自动选用并记住。
- 找到多个账号：提示你手动选择。
- 手动选择的文件夹：截图直接保存在该文件夹里，不再另建「截图归档」子文件夹。

</details>

---

## 常见问题

<details>
<summary><b>需要登录 Google 账号吗？截图会经过别的服务器吗？</b></summary>

不需要，也不会。工具没有任何联网代码，只在本机读剪贴板、写文件。上传由你电脑上已登录的 Google Drive 桌面版完成。应用里的「Drive 网页版」等按钮只是用默认浏览器或系统应用打开相应位置。

</details>

<details>
<summary><b>显示「待连接」或「已保存在本机，等待上传」怎么办？</b></summary>

点「打开 Drive 桌面版」确认它已启动并登录，或点「选择同步文件夹」手动指定。目标可用后，工具会自动提交待上传队列。

</details>

<details>
<summary><b>提示「同步文件夹里有内容不同的同名文件」？</b></summary>

目标位置已经有一个同名但内容不同的文件。工具不会覆盖它。换一个同步文件夹后重试即可，队列里的截图不会丢。

</details>

<details>
<summary><b>提示「剪贴板里没有截图或文件」？</b></summary>

在 Finder 或文件资源管理器中选中文件，用「复制」后再粘贴。想粘贴截图时，用上方表格中的截图快捷键把截图放进剪贴板。

</details>

<details>
<summary><b>怎么确认已经传到云端了？</b></summary>

状态栏显示「已写入 Drive 同步文件夹」表示文件已交给 Drive 桌面版。云端同步进度请在 Google Drive 桌面版或网页版查看，可以用文件名搜索。

</details>

## 本机待上传目录

- macOS 在 `~/Library/Application Support/CaptureToDrive/Pending`。
- Windows 在 `%LOCALAPPDATA%\CaptureToDrive\Pending`。

设置（同步文件夹、是否自动上传）在 macOS 上保存于系统偏好设置（`UserDefaults`，标识 `com.felixjiashengfu.capturetodrive`），在 Windows 上保存于 `%LOCALAPPDATA%\CaptureToDrive\settings.json`。

---

## 从源码构建

<details open>
<summary><b>macOS</b></summary>

在 macOS 上安装 Xcode 或 Xcode Command Line Tools，然后在仓库根目录执行以下命令。使用 macOS 26 或更新的 SDK 构建可启用 Liquid Glass。生成的 `.app` 和 ZIP 位于 `dist`，使用 ad hoc 签名。

```bash
swift test --package-path macos
bash macos/scripts/build-app.sh dist
```

构建脚本会分别编译 `arm64` 与 `x86_64`，合并为通用二进制，生成图标、签名并打包为 `CaptureToDrive-macOS-universal.zip`。

</details>

<details open>
<summary><b>Windows</b></summary>

Windows 版使用 .NET 10 SDK。在仓库根目录运行以下命令，生成免安装的 x64 `.exe`。

```powershell
dotnet publish .\windows\CaptureToDrive\CaptureToDrive.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o .\dist\windows
```

Windows 版的单独说明见 [windows/CaptureToDrive/README.md](windows/CaptureToDrive/README.md)。

</details>

## 项目结构

```text
capture-to-drive/
├── macos/                          Swift Package，SwiftUI 应用（macOS 13+）
│   ├── Sources/CaptureCore/        待上传队列与 Drive 目录发现，无界面依赖，可单独测试
│   ├── Sources/CaptureToDrive/     界面、剪贴板读取、状态管理
│   ├── Tests/CaptureCoreTests/     队列与目录发现的单元测试
│   ├── Resources/                  Info.plist 与应用图标
│   └── scripts/build-app.sh        通用二进制构建、签名、打包
├── windows/CaptureToDrive/         WPF 应用（.NET 10，x64 单文件发布）
├── windows/CaptureToDrive.SmokeTests/  Windows 剪贴板、队列与托盘测试
├── .github/workflows/              两端构建、测试与启动检查
├── docs/assets/                    介绍页用图
└── CHANGELOG.md                    更新记录
```

macOS 使用 Swift、SwiftUI 和 AppKit，Windows 使用 C# 和 WPF。两版均沿用相同的本机队列与文件命名规则，无第三方依赖。

## 验证状态

| 项目 | 状态 |
| --- | --- |
| macOS 26 | 队列和目录发现单元测试、通用包构建、应用启动 |
| Windows Server 2025 x64 | 文件粘贴、离线队列、托盘恢复、单文件包启动 |

[GitHub Actions 验证记录](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)

## 更新记录

**v1.3.0** 新增文件粘贴和 Windows 系统托盘。完整记录见 [CHANGELOG.md](CHANGELOG.md)。
