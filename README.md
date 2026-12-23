<div align="center">

<img src="docs/assets/logo.svg" width="96" alt="截图归档 Capture to Drive">

# 截图归档 · Capture to Drive

**截图和文件可直传 Google Drive、OneDrive，也可通过百度网盘、阿里云盘或腾讯微云的客户端同步**

**简体中文** · [English](README.en.md)

[![Release](https://img.shields.io/github/v/release/FelixJiashengFu/capture-to-drive?color=214c3b&label=release)](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)
[![Build desktop apps](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml/badge.svg)](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)

[下载](#下载) · [首次连接云盘](#首次连接云盘) · [日常使用](#日常使用) · [隐私与队列机制](#隐私与队列机制) · [排查与恢复](#排查与恢复) · [构建与验证](#构建与验证)

<img src="docs/assets/app-preview.svg" width="880" alt="macOS 主窗口和菜单栏面板的界面示意图">

<sub>示意图来自 v1.3.0。新加入的国内网盘设置见下方「个人网盘同步」。</sub>

</div>

打开「归档到」即可切换目标。**Google Drive**（默认）和 **OneDrive** 可单独或同时直传，默认不留本地副本。**百度网盘、阿里云盘、腾讯微云** 使用各自的[同步文件夹](#个人网盘同步)。也可选择「仅保存到文件夹」使用原有本地队列。

## 下载

| 平台 | 下载 | 安装和打开 |
| --- | --- | --- |
| macOS 13 及以上，Apple Silicon 和 Intel | [CaptureToDrive-macOS-universal.zip](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive-macOS-universal.zip) | 解压，按需将 `CaptureToDrive.app` 移到「应用程序」，然后打开。 |
| 支持 .NET 10 的 Windows x64 桌面系统 | [CaptureToDrive.exe](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive.exe) | 下载后双击。自包含发布包内含 .NET 运行时。 |

**[v2.1.0](https://github.com/FelixJiashengFu/capture-to-drive/releases/tag/v2.1.0)** 新增三家国内个人网盘的客户端同步，调亮开关，并修复预览文件变更、批量失败提示和直传回执核对问题。[所有版本](https://github.com/FelixJiashengFu/capture-to-drive/releases) · [更新记录](CHANGELOG.md) · [直传规格说明](docs/SPEC-cloud-archive.md)

macOS 应用包采用 ad hoc 签名，首次打开时 Apple Gatekeeper 可能提示无法验证开发者。确认来源后，可按 Apple 指南在「系统设置 → 隐私与安全性」中放行。Windows 若出现 SmartScreen 提示，请先确认程序来自可信构建或本仓库 Releases。 [Apple 打开安全性设置指南](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac) · [微软的 .NET 10 Windows 支持范围](https://learn.microsoft.com/dotnet/core/install/windows)

## 个人网盘同步

1. 在网盘客户端登录目标账号，选一个已启用同步或自动备份的文件夹。也可使用已挂载且可写的网盘目录。具体功能取决于客户端版本、系统和账号。
2. 在「归档到」选择对应的网盘，点击「选择同步文件夹」，确认上一步的目录。应用会分别记住三条路径。候选目录只用于帮助定位。
3. 粘贴截图或文件。开启「自动保存」时会直接写入所选目录，关闭后可先预览再点保存。看到「已写入…同步文件夹」后，在网盘客户端查看上传进度，或点顶部的网盘名称到网页版确认。

| 目标 | 客户端及目录选择 |
| --- | --- |
| [百度网盘](https://pan.baidu.com/download) | 选择客户端正在同步或自动备份的目录，避免误选下载目录。 |
| [阿里云盘](https://www.alipan.com/download) | 选择已设为备份来源的文件夹或可写的挂载目录。 |
| [腾讯微云](https://www.weiyun.com/download.html) | 使用「同步助手」关联本机目录，然后在应用里选中同一目录。 |

**这三种模式会写入文件。** 应用无需网盘登录凭据，也无法核实客户端当前的账号或云端回执。普通本地目录不会自动开启云同步。切换客户端账号后请重新确认目标。若客户端未提供同步、备份或可写挂载，需在网盘中手动上传。

原目录暂时不可用时，任务留在内存中自动重试。切换目标不会改投其他目录。更改或取消关联会暂停该网盘的未完成任务，选回原目录并点击「重试」可继续。取消关联保留现有文件。完全退出会丢弃内存中未完成的任务。

## 首次连接云盘

应用使用桌面 **OAuth 授权码 + PKCE（S256）**，通过系统浏览器和临时本机回环端口直接与 Google / Microsoft 官方接口通信，**不经过任何中转服务器**，也**不要求整盘权限**。

| 服务 | 申请权限（最小范围） | 云端目标位置 | 首次连接准备 |
| --- | --- | --- | --- |
| **Google Drive**（默认） | `https://www.googleapis.com/auth/drive.file` | `我的云端硬盘 / 截图归档`（应用私有标记识别） | Google Cloud 桌面应用 OAuth 客户端 JSON |
| **OneDrive** | `offline_access Files.ReadWrite.AppFolder` | OneDrive 应用专属文件夹（`Apps / <应用名>`） | Microsoft Entra 应用程序（客户端）ID（GUID） |

### 1. 准备 Google Drive 桌面应用配置

若你使用的安装包尚未预置客户端配置，只需注册一次桌面应用 OAuth 客户端：

1. 打开 [Google Cloud Console](https://console.cloud.google.com/)，选择或新建项目，在「API 和服务 → 库」中启用 **Google Drive API**。
2. 在「Google Auth Platform / OAuth 同意屏幕」中配置应用名称；若应用处于测试状态，把要登录的 Google 账号加入「测试用户」。
3. 在「凭据 → 创建凭据 → OAuth 客户端 ID」中，应用类型选择 **桌面应用（Desktop app）**，创建后下载客户端 JSON（文件内含 `installed` 节点）。
4. 在「截图归档」右侧点 Google Drive 旁的 **连接**，选择刚才下载的 JSON 文件，随后在系统浏览器完成授权。授权回调仅使用本机随机回环地址 `http://127.0.0.1:<随机端口>/`。

> **提示**：应用只读取该 JSON 中的 `client_id` 与 `client_secret`（Google 桌面应用 OAuth 令牌接口需要这两项），忽略其中的端点字段，并将其连同刷新凭据加密保存在本机安全存储中；**请勿**将该 JSON 提交到任何代码仓库。

### 2. 准备 OneDrive（Microsoft Entra）客户端 ID

1. 打开 [Microsoft Entra 管理中心](https://entra.microsoft.com/)（或 Azure 门户 → 应用注册），点击 **新注册**。
2. 填写应用名称；「支持的账户类型」按实际需求选择（支持个人与组织账户对应 `/common` 端点）。
3. 在「重定向 URI」平台选择 **移动和桌面应用程序（Mobile and desktop applications）**，填入 `http://localhost`（应用会在授权时自动绑定本机随机端口 `http://localhost:<随机端口>/`）。
4. 注册完成后复制 **应用程序（客户端）ID**（带连字符的 GUID，**不需要**创建客户端密码）。
5. 在「截图归档」中将「归档到」切为 `OneDrive` 或双云模式，点击 OneDrive 旁的 **连接**，粘贴该 GUID 并在系统浏览器中完成授权。

### 3. 开发者与发布者可选配置方式

除了在界面首次连接时导入 JSON / 输入 GUID，两端还支持以下配置来源（优先级：环境变量 > 构建元数据 > 界面交互导入）：

| 配置项 | 环境变量 | 构建/应用元数据键 | 说明 |
| --- | --- | --- | --- |
| Google 客户端 ID | `CAPTURE_TO_DRIVE_GOOGLE_CLIENT_ID` | macOS `Info.plist` / Windows MSBuild `GoogleDriveClientID` | 格式为 `*.apps.googleusercontent.com` |
| Google 桌面客户端密钥 | `CAPTURE_TO_DRIVE_GOOGLE_CLIENT_SECRET` | 不建议写入公开仓库 | 配合 Google 桌面应用 OAuth 令牌接口使用 |
| Microsoft 客户端 ID | `CAPTURE_TO_DRIVE_MICROSOFT_CLIENT_ID` | macOS `Info.plist` / Windows MSBuild `OneDriveClientID` | 标准 GUID；OneDrive 公共客户端不接受密钥 |

Windows 发布时可通过 MSBuild 参数注入公开客户端 ID：`-p:OneDriveClientID=<GUID>`（以及需要时的 `-p:GoogleDriveClientID=<ID>`）。

## 日常使用

1. 打开「截图归档」，在右侧 **归档到** 中选择目标：
   - **Google Drive**（默认）
   - **OneDrive**
   - **双云 · Google Drive + OneDrive**
   - **百度网盘、阿里云盘、腾讯微云**（每次选择一家，通过客户端同步）
   - **仅保存到文件夹**（沿用 v1.4.0 的本机/同步目录与磁盘队列）
2. 直传前确认所选网盘已连接（双云模式需两端均已连接）。客户端同步只需确认已关联的文件夹。
3. 截图或从文件管理器复制文件，切回应用粘贴：

   | 平台 | 区域截图到剪贴板 | 在归档工具内粘贴 |
   | --- | --- | --- |
   | macOS | `Control + Shift + Command + 4` 后框选 | `Command + V` |
   | Windows | `Win + Shift + S` 后框选 | `Ctrl + V` |

4. 自动上传默认开启；只有收到所选服务的最终文件回执后，状态栏才会提示「已上传到 Google Drive」或「已上传到 OneDrive」，并可点击顶部按钮在对应网盘网页中查看。

### 按内容选择导入方式

| 你手上有 | 怎么操作 | 归档结果 |
| --- | --- | --- |
| 剪贴板里的截图或图片 | 聚焦主窗口后粘贴，或打开 macOS 菜单栏面板粘贴 | 以原像素尺寸编码为 PNG，按所选模式上传或保存。 |
| Finder 或文件资源管理器中选中的一个或多个文件 | 使用「复制」，再粘贴到应用 | 提交时读取可读普通文件的原始字节，保留原文件名。同名异内容会自动加后缀避免覆盖。 |
| macOS 上想快速转为 PNG 的图片文件 | 在主窗口或菜单栏面板点「选择图片…」，或拖入一张图片 | 作为图片导入并生成 `Screenshot-…png`。如需保留原格式和文件名，请用文件粘贴方式。 |

要上传整个文件夹，请先在系统文件管理器压缩为 ZIP 后再复制粘贴。

### 预览、本地副本与双云独立重试

- **提交前先看一眼**：关闭 macOS 的「导入后自动上传」或 Windows 的「粘贴后自动上传」。粘贴后仅停留在预览状态；在未授权、切换模式、登录或换号时，应用**不会**自动发送先前留在预览中的内容。
- **双云同时上传**：提交前确认 Google Drive 和 OneDrive 均已连接。同一份内存快照并发上传到两端，分别核对回执；如果仅一端成功，另一端保留在内存队列中等待自动退避或手动「重试」，**不会重传已经成功的那一端**。
- **同时保留本地副本**：仅在直传模式下显示，默认为关闭。开启时必须单独选择一个本机目录（不能是应用数据目录，也与旧版同步目录完全分开）。云端和本地副本分别结算；关闭开关只影响之后的提交，不清理历史文件。
- **菜单栏与系统托盘**：
  - **macOS**：点击菜单栏取景框图标可快速粘贴、选图、拖图或切换目标。关闭主窗口、`Command + Q` 或 Dock「退出」会收起主窗口，后台队列继续运行；点菜单里的「完全退出截图归档」才会结束进程。
  - **Windows**：最小化或关闭主窗口后留在系统托盘继续传输；双击托盘图标恢复，右键选择「退出截图归档」结束进程。详见 [Windows 专用指南](windows/CaptureToDrive/README.md)。
  - **退出前提醒**：若内存队列中仍有未完成的上传，主动完全退出前会弹窗告知未传项数并允许取消继续运行；若确认退出，内存中的未传内容会被丢弃且无法恢复。

## 隐私与队列机制

```mermaid
flowchart LR
    A["剪贴板截图 / 选定文件"] --> B["预览与提交"]
    B --> C["进程内不可变内存快照<br/>(≤64项 / ≤128MiB)"]
    C --> D["Google Drive v3<br/>我的云端硬盘 / 截图归档"]
    C --> E["Microsoft Graph<br/>OneDrive 应用专属文件夹"]
    C --> G["百度网盘 / 阿里云盘 / 腾讯微云<br/>写入所选目录，由客户端同步"]
    C -. "仅显式开启本地副本" .-> F["用户指定的本地副本目录"]
```

- **默认不写归档内容到磁盘**：仅云端模式下，截图 PNG 和文件快照只在内存中流转，不创建本地副本、临时截图文件或磁盘队列，并关闭网络响应缓存。系统自身的截图另存、剪贴板历史、虚拟内存交换及源文件本身不由本应用控制。
- **内存队列上限与断网恢复**：每进程最多保留 **64 个待处理项、总载荷 128 MiB**。断网、限流（429）或 5xx 时，待传项留在内存并以指数退避（12 秒起步，最长 5 分钟）重试；超过上限会阻止新提交并说明原因，不会丢弃旧项或自动写盘。崩溃、强制退出或断电无法恢复仅存内存的项目。
- **防重与防覆盖**：Google Drive 预先申请文件 ID 并以私有 `captureId` 核对回执，响应丢失时先按 ID 查证再决定是否继续；OneDrive 对大于单次限制或分片的文件使用上传会话并以 `conflictBehavior=fail` 建文件，回执丢失时用内容哈希（SHA-1 / QuickXorHash）核验，不覆盖已有不同内容文件。
- **直传账号绑定**　每个直传任务在提交时固定所选服务、账号唯一标识、目标位置与副本路径。客户端同步任务只绑定服务和目录。
- **从 v1.4.0 升级**：升级后默认切到 Google Drive 仅云端直传，但原有 `Pending` 磁盘队列与原同步目录设置独立保留，**不会**自动直传，也不会把旧同步目录当作本地副本目录。主界面会提示原待处理目录，切到「仅保存到文件夹」后可继续按旧方式处理。
- **凭据安全存储**：
  - macOS：当前用户**登录钥匙串**（服务名 `com.felixjiashengfu.capturetodrive.oauth`，不同步到 iCloud）。
  - Windows：`%LOCALAPPDATA%\CaptureToDrive\CloudAccounts\*.dpapi`（使用 Windows DPAPI `CurrentUser` 加密）。

## 排查与恢复

| 现象 | 检查与处理 |
| --- | --- |
| 粘贴后提示「尚未上传 / 仅预览，尚未提交」 | 检查所选网盘是否均已连接；双云模式下两边都需要处于已连接状态。 |
| 授权失效或提示需要重新连接原账号 | 点击对应服务的「重连」，登录**提交该任务时的同一账号**后再点「重试」。如果确认不再上传，可在任务列表点「放弃未完成部分…」（Windows 退出确认时可放弃）。 |
| 提示内存队列已满（64 项 / 128 MiB） | 等待当前上传完成、网络恢复后点「重试」，或改用「仅保存到文件夹」模式处理超大文件。 |
| Google 登录提示「应用未经过验证」或 403 | 自行创建的 Google Cloud OAuth 客户端在测试阶段，需在 Google Cloud OAuth 同意屏幕将当前 Google 账号加入「测试用户」，并确认已启用 Drive API。 |
| OneDrive 登录报重定向 URI 不匹配 | 确认 Microsoft Entra 应用注册中已添加平台 **移动和桌面应用程序**，重定向 URI 设为 `http://localhost`。 |
| 找不到已上传的 OneDrive 文件 | 应用使用 `Files.ReadWrite.AppFolder` 最小权限，文件位于 OneDrive 根目录下的 `应用 / <你注册的应用名>`（英文界面为 `Apps / <App Name>`）。 |
| 提示原文件已变更或不可读 | 文件在预览后、提交前被修改或移走，请重新复制并粘贴，避免悄悄上传错误版本。 |

### 本机设置与旧版队列位置

| 平台 | 旧版待处理目录（文件夹模式） | 设置与加密凭据位置 |
| --- | --- | --- |
| macOS | `~/Library/Application Support/CaptureToDrive/Pending` | 偏好设置：`com.felixjiashengfu.capturetodrive`；凭据：登录钥匙串 `com.felixjiashengfu.capturetodrive.oauth` |
| Windows | `%LOCALAPPDATA%\CaptureToDrive\Pending` | 设置：`%LOCALAPPDATA%\CaptureToDrive\settings.json`；凭据：`%LOCALAPPDATA%\CaptureToDrive\CloudAccounts\*.dpapi` |

旧版文件夹模式下的 `Pending` 恢复方式与 v1.4.0 一致：普通文件保存在 `File-…` 目录的 `payload`（原名记录在 `name`），截图为普通 PNG；手动处理损坏条目前请先完全退出应用并备份 `Pending`。

## 构建与验证

### macOS

需要 macOS 13+ 与 Swift 5.9+（运行 `swift test` 需包含 XCTest 的完整 Xcode；仅安装 Command Line Tools 时可编译应用并执行独立离线检查）。在仓库根目录执行：

```bash
swift build --package-path macos --product CaptureToDrive
swift test --package-path macos
bash macos/scripts/build-app.sh dist
```

打包脚本会在 `dist/` 生成 ad hoc 签名的通用应用 `dist/CaptureToDrive.app` 与 `dist/CaptureToDrive-macOS-universal.zip`（包含 `arm64` 与 `x86_64`）。再次打包时请指定一个空输出目录。启用 Liquid Glass 需要 macOS 26 SDK。

### Windows

需要 Windows x64 与 .NET 10 SDK。在仓库根目录用 PowerShell 执行：

```powershell
dotnet build windows/CaptureToDrive/CaptureToDrive.csproj -c Release
dotnet run --project windows/CaptureToDrive.SmokeTests -c Release
dotnet publish windows/CaptureToDrive/CaptureToDrive.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o dist/windows
```

如需在发布包内预置公开客户端 ID，可追加 `-p:OneDriveClientID=<GUID>` 或 `-p:GoogleDriveClientID=<ID>`。在非 Windows 主机上可使用 `-p:EnableWindowsTargeting=true` 进行交叉编译（不执行 WPF 桌面交互）。

### 验证范围

模拟测试（OAuth 回调、刷新轮换、账号隔离、双云分片续传、128 MiB 载荷、响应丢失核验、仅云端零落盘监测、可选副本及旧队列兼容）不能替代真实网盘联调与终端系统的手动交互复验。完整的桌面与真实云端验收清单见 [复验指南](docs/verification.md) · [GitHub Actions](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)。

| 路径 | 职责 |
| --- | --- |
| `macos/Sources/CaptureCore` | 双云 OAuth/PKCE、Drive/Graph 直传协议、内存队列与旧版磁盘队列 |
| `macos/Sources/CaptureToDrive` | SwiftUI/AppKit 主窗口、菜单栏面板、钥匙串存储与退出确认 |
| `macos/Tests/CaptureCoreTests` | 旧版队列回归与双云授权/上传/内存队列检查 |
| `windows/CaptureToDrive` | .NET 10/WPF 应用、DPAPI 凭据、双云直传、内存队列、托盘与旧版队列 |
| `windows/CaptureToDrive.SmokeTests` | Windows 桌面剪贴板/托盘场景及双云离线回归 |
| `docs/SPEC-cloud-archive.md` | 已确认的双云直传行为与隐私边界规格（方案 B） |
| `.github/workflows/build-macos.yml` | 双平台自动测试、打包与启动检查 |
