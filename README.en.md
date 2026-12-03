<div align="center">

<img src="docs/assets/logo.svg" width="96" alt="Capture to Drive">

# Capture to Drive · 截图归档

**Screenshot, paste, archived in Google Drive**

Full-resolution PNG · Automatic offline retry · macOS menu bar uploads · No in-app sign-in

[简体中文](README.md) · **English**

[![Release](https://img.shields.io/github/v/release/FelixJiashengFu/capture-to-drive?color=214c3b&label=release)](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)
[![Build macOS app](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml/badge.svg)](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)
![Platforms](https://img.shields.io/badge/platform-macOS%2013%2B%20%7C%20Windows%20x64-214c3b)
![Swift](https://img.shields.io/badge/Swift-SwiftUI%20%2B%20AppKit-214c3b)
![.NET](https://img.shields.io/badge/.NET-10%20%C2%B7%20WPF-214c3b)
![Dependencies](https://img.shields.io/badge/third--party%20deps-0-3a7d5c)

[Download](#download) · [Quick start](#quick-start) · [Features](#features) · [How it works](#how-it-works) · [FAQ](#faq) · [Build from source](#build-from-source)

<img src="docs/assets/app-preview.svg" width="880" alt="Illustration of the macOS main window and menu bar upload panel, both with right-aligned Liquid Glass switches">

<sub>macOS interface illustration. Click the viewfinder in the menu bar to open the upload panel. It shares the main window's upload settings.</sub>

</div>

---

## What it is

Capture to Drive is a small desktop tool: paste a screenshot into it and it is saved to Google Drive as a full-resolution PNG. Files sync through the **Google Drive for desktop** app already signed in on your computer, so the tool itself never needs your Google account and never goes online.

It does one thing and does it carefully:

- **The original image**: always saved as lossless PNG with the same pixels and resolution as the clipboard capture. No scaling, no lossy compression.
- **Nothing lost offline**: every capture lands in a local pending folder first, then goes to the Drive sync folder. If the sync folder is unavailable the capture stays on your machine and is retried automatically.
- **Never overwrites**: file names carry a timestamp and a random suffix. If a name still collides with different content, the tool stops and tells you.

---

## Download

Get the builds from the **[Releases page](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)**. Neither needs an installer:

| System | Download | Size | How to open |
| --- | --- | --- | --- |
| macOS 13 or later, Apple Silicon and Intel | [`CaptureToDrive-macOS-universal.zip`](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive-macOS-universal.zip) | about 0.5 MB | Unzip, then open `CaptureToDrive.app` |
| Windows x64 | [`CaptureToDrive.exe`](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive.exe) | about 62 MB (runtime included) | Double-click |

> **First launch**
> The Mac build is ad hoc signed and not yet notarized by Apple, so macOS blocks the first launch. Go to System Settings → Privacy & Security and click "Open Anyway"; see [Apple's guide](https://support.apple.com/guide/mac-help/mh40616/mac). If Windows shows a SmartScreen prompt, click "More info → Run anyway".

---

## Quick start

**① Start Google Drive for desktop and sign in** → **② Open Capture to Drive** → **③ Take a screenshot, switch back and paste**.

| System | Screenshot to clipboard | Paste |
| --- | --- | --- |
| macOS 13 or later, Apple Silicon and Intel | `Control + Shift + Command + 4` | `Command + V` |
| Windows x64 | `Win + Shift + S` | `Ctrl + V` |

The tool finds "My Drive" by itself and hands captures to a folder named `截图归档` inside it. With several accounts or a mirrored sync folder, choose the destination folder in the app.

On macOS, click the viewfinder in the menu bar to paste a screenshot, choose an image, or drop one image from Finder. Both views share the same right-aligned upload and online-only switches. Liquid Glass is available on macOS 26 and later.

Pressing `⌘Q` or choosing Quit from the Dock removes the main window and Dock icon while the menu bar panel and queue keep running. Use Open Main Window (打开主窗口) in the panel to bring the window back. Choose Quit Capture to Drive Completely (完全退出截图归档) to stop the menu bar app and queue.

"Upload after import" (导入后自动上传 on macOS, 粘贴后自动上传 on Windows) is on by default. Turn it off to preview first and then click "Upload this capture" (上传这张截图). When the sync folder is temporarily unavailable, submitted captures are kept locally and retried once it returns. Cloud sync status is shown by Google Drive for desktop or the Drive website.

[Downloads](https://github.com/FelixJiashengFu/capture-to-drive/releases) · [Apple screenshot shortcuts](https://support.apple.com/guide/mac-help/mh26782/mac) · [Google Drive for desktop](https://support.google.com/drive/answer/10838124)

---

## Features

| | Feature | Details |
| --- | --- | --- |
| 📋 | **Paste to archive** | One paste and the capture is in the Drive sync folder. There is also a "Paste" button in the window. |
| ⬆️ | **macOS menu bar uploads** | Paste, choose, or drop one image and change the upload mode directly from the panel. |
| 🖼️ | **Full-size preview** | The preview appears right after pasting, labelled `PNG · width × height`. |
| 🔎 | **Finds Drive automatically** | Detects "My Drive" from Google Drive for desktop, including its Simplified Chinese, Traditional Chinese, English, Japanese and Korean folder names. |
| 📁 | **Choose the destination** | Several accounts, a mirrored folder, or simply a different place: pick any sync folder by hand. |
| ⏯️ | **Two upload modes** | Automatic upload by default, with an option to preview first and upload on click. |
| 🔁 | **Local queue with retry** | Captures wait locally while the sync folder is unavailable. The app retries every 12 seconds while open and continues after a restart. |
| 🛡️ | **No overwriting** | Writes a temporary file and renames it into place. Stops with a message on a same-name file with different content. |
| 🚦 | **Clear status** | A status bar shows progress and changes colour when it needs you. The side panel shows whether Drive is available and how many captures are pending. |
| 🔗 | **Shortcuts** | Open the sync folder, the Drive website or Google Drive for desktop in one click. |
| 🪟 | **Single instance** | Opening it twice does not create a second window. |

---

## How it works

```mermaid
flowchart LR
    A["<b>System screenshot</b><br/>⌃⇧⌘4 / Win+Shift+S"] --> B["<b>Clipboard</b>"]
    B -->|"⌘V / Ctrl+V"| C["<b>Capture to Drive</b><br/>read image · preview<br/>encode as PNG"]
    M["<b>macOS menu bar</b><br/>choose or drop an image"] --> C
    C --> D["<b>Local pending folder</b><br/>Pending<br/>captures wait here while the<br/>sync folder is unavailable<br/>retried every 12 s"]
    D -->|"sync folder available"| E["<b>Drive sync folder</b><br/>My Drive / 截图归档"]
    E --> F["<b>Google Drive for desktop</b><br/>does the upload"]
    F --> G["<b>Cloud</b>"]
```

The tool's only job is to place each file in the sync folder **complete, once, and without loss**. The upload itself belongs to Google Drive for desktop. That means no Google sign-in, no API quota, and no fighting with Drive's own sync logic.

<details>
<summary><b>Reliability details</b></summary>

- **File names**: `Screenshot-yyyy-MM-dd_HHmmss-<12 random hex digits>.png`, for example `Screenshot-2026-12-03_101530-3f9a1c0b7d2e.png`. They sort by time, and the suffix avoids collisions.
- **Atomic writes**: the file is written as `.CaptureToDrive-<random>.tmp` in the destination folder and renamed once complete, so Drive never syncs a half-written image.
- **Disk first**: each capture is written to the local pending folder and removed from the queue only after it has been copied to the sync folder.
- **Same-name files**: an existing file with the same name is compared by content. Identical content counts as already submitted. Different content stops the queue with a message and nothing is overwritten.
- **Retry timing**: every 12 seconds while the app is open, immediately when you click "Retry" (重试), and again at the next launch.
- **In order**: the queue is processed sorted by file name.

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
<summary><b>It says "待连接" (not connected) or that captures are saved locally and waiting</b></summary>

No usable Drive sync folder was found. Open Google Drive for desktop and check that it is running and signed in, or choose the sync folder by hand. The queued captures are submitted automatically afterwards. There is no need to paste again.

</details>

<details>
<summary><b>It reports a same-name file with different content</b></summary>

A different file with that name already exists in the destination, and the tool will not overwrite it. Choose another sync folder and retry. The queued captures are safe.

</details>

<details>
<summary><b>It says there is no image on the clipboard</b></summary>

Take the screenshot again. On macOS use the shortcut that includes `Control`, which copies to the clipboard instead of saving a file to the desktop. Then paste into the tool.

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
├── .github/workflows/              macOS build, tests and launch check
├── docs/assets/                    Images for this page
└── CHANGELOG.md                    Release notes (Chinese)
```

The macOS app uses Swift, SwiftUI, and AppKit. The Windows app uses C# and WPF. Both share the same local queue and file naming rules and require no third-party dependencies.

## Verification status

| Item | Status |
| --- | --- |
| Native macOS build (GitHub Actions, `macos-15`) | Passing |
| 3 macOS unit tests: the queue survives a reopen and submits when Drive returns, a retry never overwrites a different file with the same name, discovery finds both current and legacy Drive mounts | Passing |
| macOS launch check | Passing |
| Apple notarization | Not done yet, ad hoc signature only |
| Automated Windows tests | None in the repository, verified by hand |

## Changelog

Current version **v1.1.0**: adds the macOS app. See [CHANGELOG.md](CHANGELOG.md).
