<div align="center">

<img src="docs/assets/logo.svg" width="96" alt="Capture to Drive">

# Capture to Drive · 截图归档

**Paste screenshots and files into Google Drive**

Original file formats · Automatic offline retry · macOS menu bar · Windows system tray

[简体中文](README.md) · **English**

[![Release](https://img.shields.io/github/v/release/FelixJiashengFu/capture-to-drive?color=214c3b&label=release)](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)
[![Build desktop apps](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml/badge.svg)](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)
![Platforms](https://img.shields.io/badge/platform-macOS%2013%2B%20%7C%20Windows%20x64-214c3b)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-214c3b)
![.NET](https://img.shields.io/badge/.NET-10%20%C2%B7%20WPF-214c3b)
![Dependencies](https://img.shields.io/badge/third--party%20deps-0-3a7d5c)

[Download](#download) · [Quick start](#quick-start) · [Features](#features) · [How it works](#how-it-works) · [FAQ](#faq) · [Build from source](#build-from-source)

<img src="docs/assets/app-preview.svg" width="880" alt="The macOS main window previews a screenshot, while the Liquid Glass menu bar panel shows two pasted files">

<sub>macOS interface illustration. Click the viewfinder in the menu bar to open the upload panel. It shares the main window's upload settings.</sub>

</div>

---

## What it is

Capture to Drive hands screenshots and files to the **Google Drive for desktop** app already signed in on your computer. Files copied in Finder or File Explorer keep their original format and content. Screenshots pasted as images are saved as full-resolution, lossless PNGs.

---

## Download

Get the builds from the **[Releases page](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)**. Neither needs an installer:

| System | Download | Package | How to open |
| --- | --- | --- | --- |
| macOS 13 or later, Apple Silicon and Intel | [`CaptureToDrive-macOS-universal.zip`](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive-macOS-universal.zip) | about 0.5 MB | Unzip, then open `CaptureToDrive.app` |
| Windows x64 | [`CaptureToDrive.exe`](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive.exe) | Runtime included | Double-click |

> **First launch**
> The Mac build is ad hoc signed and not yet notarized by Apple, so macOS blocks the first launch. Go to System Settings → Privacy & Security and click "Open Anyway"; see [Apple's guide](https://support.apple.com/guide/mac-help/mh40616/mac). If Windows shows a SmartScreen prompt, click "More info → Run anyway".

---

## Quick start

Start Google Drive for desktop and sign in, then open Capture to Drive. Take a screenshot or copy one or more files in Finder or File Explorer. Switch to Capture to Drive and use the shortcut below or click “粘贴截图或文件” (Paste screenshot or files).

| System | Screenshot to clipboard | Paste |
| --- | --- | --- |
| macOS 13 or later, Apple Silicon and Intel | `Control + Shift + Command + 4` | `Command + V` |
| Windows x64 | `Win + Shift + S` | `Ctrl + V` |

The tool finds “My Drive” and places screenshots and files in a folder named `截图归档` inside it. With several accounts or a mirrored sync folder, choose the destination folder in the app.

On macOS, click the viewfinder in the menu bar to paste a screenshot or files, choose an image, or drop one image from Finder. Both views share the same right-aligned upload and online-only switches. Liquid Glass is available on macOS 26 and later.

Pressing `⌘Q` or choosing Quit from the Dock removes the main window and Dock icon while the menu bar panel and queue keep running. Use Open Main Window (打开主窗口) in the panel to bring the window back. Choose Quit Capture to Drive Completely (完全退出截图归档) to stop the menu bar app and queue.

On Windows, minimizing or closing the window sends it to the system tray and keeps the queue running. Double-click the tray icon to restore the window, or right-click and choose “退出截图归档” (Quit Capture to Drive). The icon may appear under the taskbar’s “^” arrow.

Automatic upload (导入后自动上传 on macOS, 粘贴后自动上传 on Windows) is on by default. Turn it off to review the file names or screenshot preview and then click “上传文件” (Upload files) or “上传这张截图” (Upload this screenshot). If the sync folder is unavailable, submitted items wait locally and are retried once it returns. Check cloud progress in Google Drive for desktop or on the Drive website.

[Downloads](https://github.com/FelixJiashengFu/capture-to-drive/releases) · [Apple screenshot shortcuts](https://support.apple.com/guide/mac-help/mh26782/mac) · [Google Drive for desktop](https://support.google.com/drive/answer/10838124)

---

## Features

| | Feature | Details |
| --- | --- | --- |
| 📋 | **Paste to archive** | Paste a clipboard screenshot or one or more files copied in Finder or File Explorer. |
| ⬆️ | **macOS menu bar uploads** | Paste screenshots or files, choose an image, or drop one image into the panel. |
| 🖼️ | **Preview before upload** | See screenshot thumbnails and pixel dimensions, or the names of the files you pasted. |
| 🔎 | **Finds Drive automatically** | Detects "My Drive" from Google Drive for desktop, including its Simplified Chinese, Traditional Chinese, English, Japanese and Korean folder names. |
| 📁 | **Choose the destination** | Several accounts, a mirrored folder, or simply a different place: pick any sync folder by hand. |
| ⏯️ | **Two upload modes** | Automatic upload by default, with an option to preview first and upload on click. |
| 🔁 | **Local queue with retry** | Submitted items wait locally while the sync folder is unavailable. The app retries every 12 seconds while running and continues after a restart. |
| 🛡️ | **Keeps existing files** | Adds a suffix when a pasted file has the same name as an existing file with different content. |
| 🚦 | **Clear status** | A status bar shows progress and changes colour when it needs you. The side panel shows whether Drive is available and how many items are pending. |
| 🔗 | **Shortcuts** | Open the sync folder, the Drive website or Google Drive for desktop in one click. |
| 🪟 | **Windows system tray** | The queue keeps running after you minimize or close the window. |

---

## How it works

```mermaid
flowchart LR
    A["<b>System screenshot</b><br/>⌃⇧⌘4 / Win+Shift+S"] --> B["<b>Clipboard</b>"]
    H["<b>Finder or File Explorer</b><br/>copy one or more files"] --> B
    B -->|"⌘V / Ctrl+V"| C["<b>Capture to Drive</b><br/>preview and submit<br/>PNG screenshots · original file formats"]
    M["<b>macOS menu bar</b><br/>choose or drop an image"] --> C
    C --> D["<b>Local pending folder</b><br/>Items wait here while the<br/>sync folder is unavailable<br/>retried every 12 s"]
    D -->|"sync folder available"| E["<b>Drive sync folder</b><br/>My Drive / 截图归档"]
    E --> F["<b>Google Drive for desktop</b><br/>does the upload"]
    F --> G["<b>Cloud</b>"]
```

The tool's only job is to place each file in the sync folder **complete, once, and without loss**. The upload itself belongs to Google Drive for desktop. That means no Google sign-in, no API quota, and no fighting with Drive's own sync logic.

<details>
<summary><b>Reliability details</b></summary>

- Screenshots use `Screenshot-yyyy-MM-dd_HHmmss-<12 random hex digits>.png`. Pasted files keep their original name and extension.
- Each file is written under a temporary name in the destination folder. Once the write completes, the app renames it and clears the local queue entry.
- Identical files with the same name count as already submitted. When the content differs, a pasted file receives a suffix. A conflict with an automatically named screenshot stays in the queue and shows a message.
- The app retries the queue every 12 seconds while running, immediately when you click “重试” (Retry), and again at the next launch.

</details>

<details>
<summary><b>How the Drive folder is found</b></summary>

| System | Where it looks |
| --- | --- |
| macOS | Account folders starting with `GoogleDrive` under `~/Library/CloudStorage`, plus the legacy mount points `/Volumes/GoogleDrive` and `/Volumes/Google Drive` |
| Windows | Disks whose volume label contains "Google Drive" (or its Simplified Chinese, Traditional Chinese, Japanese or Korean name) |

Inside those it looks for the "My Drive" folder (`My Drive`, `我的云端硬盘`, `我的雲端硬碟`, `我的雲端硬盤`, `マイドライブ`, `내 드라이브`) and uses a `截图归档` subfolder there, creating it if needed.

- One match: used automatically and remembered.
- Several accounts: you are asked to choose.
- A folder you choose by hand: captures go directly into it, with no extra subfolder.

</details>

---

## FAQ

<details>
<summary><b>Do I need to sign in to Google? Do captures pass through another server?</b></summary>

No to both. The tool contains no networking code. It reads the clipboard and writes files on your machine. Uploading is done by the Google Drive for desktop app you are already signed in to. Buttons such as "Drive on the web" only open that location in your default browser or system app.

</details>

<details>
<summary><b>It says “待连接” (waiting for a connection) or that items are saved locally and waiting</b></summary>

Open Google Drive for desktop and check that it is running and signed in, or choose the sync folder by hand. The app submits queued items automatically once the folder is available.

</details>

<details>
<summary><b>It reports a same-name file with different content</b></summary>

A different file with that name already exists in the destination, and the tool will not overwrite it. Choose another sync folder and retry. The queued captures are safe.

</details>

<details>
<summary><b>It says there is no screenshot or file on the clipboard</b></summary>

Select the files in Finder or File Explorer and use Copy, then paste them. For a screenshot, use the shortcut in the table above to put an image on the clipboard.

</details>

<details>
<summary><b>How do I know it reached the cloud?</b></summary>

"已写入 Drive 同步文件夹" in the status bar means the file has been handed to Google Drive for desktop. Check cloud progress there or on the Drive website, where you can search by file name.

</details>

## Local pending folder

- macOS: `~/Library/Application Support/CaptureToDrive/Pending`
- Windows: `%LOCALAPPDATA%\CaptureToDrive\Pending`

Settings (sync folder, automatic upload) are stored in `UserDefaults` under `com.felixjiashengfu.capturetodrive` on macOS and in `%LOCALAPPDATA%\CaptureToDrive\settings.json` on Windows.

---

## Build from source

<details open>
<summary><b>macOS</b></summary>

Install Xcode or the Xcode Command Line Tools, then run the following from the repository root. Build with the macOS 26 SDK or later to enable Liquid Glass. The `.app` and ZIP are written to `dist` with an ad hoc signature.

```bash
swift test --package-path macos
bash macos/scripts/build-app.sh dist
```

The script builds `arm64` and `x86_64`, merges them into a universal binary, generates the icon, signs, and packages `CaptureToDrive-macOS-universal.zip`.

</details>

<details open>
<summary><b>Windows</b></summary>

The Windows version uses the .NET 10 SDK. Run the following from the repository root to produce a portable x64 `.exe`.

```powershell
dotnet publish .\windows\CaptureToDrive\CaptureToDrive.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o .\dist\windows
```

Windows-specific notes (in Chinese): [windows/CaptureToDrive/README.md](windows/CaptureToDrive/README.md).

</details>

## Project layout

```text
capture-to-drive/
├── macos/                          Swift package, SwiftUI app (macOS 13+)
│   ├── Sources/CaptureCore/        Pending queue and Drive discovery, UI-free and testable
│   ├── Sources/CaptureToDrive/     Interface, clipboard reading, state
│   ├── Tests/CaptureCoreTests/     Unit tests for the queue and discovery
│   ├── Resources/                  Info.plist and app icon
│   └── scripts/build-app.sh        Universal build, signing, packaging
├── windows/CaptureToDrive/         WPF app (.NET 10, single-file x64 publish)
├── windows/CaptureToDrive.SmokeTests/  Windows clipboard, queue and tray tests
├── .github/workflows/              Builds, tests and launch checks for both platforms
├── docs/assets/                    Images for this page
└── CHANGELOG.md                    Release notes (Chinese)
```

The macOS app uses Swift, SwiftUI, and AppKit. The Windows app uses C# and WPF. Both share the same local queue and file naming rules and require no third-party dependencies.

## Verification status

| Item | Status |
| --- | --- |
| macOS 26 | Queue and destination discovery unit tests, universal build, app launch |
| Windows Server 2025 x64 | File paste, offline queue, restoring from the tray, standalone app launch |

[GitHub Actions runs](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)

## Changelog

**v1.3.0** adds file pasting and the Windows system tray. See [CHANGELOG.md](CHANGELOG.md).
