<div align="center">

<img src="docs/assets/logo.svg" width="96" alt="Capture to Drive">

# Capture to Drive · 截图归档

**Archive screenshots and files in a Google Drive sync folder**

[简体中文](README.md) · **English**

[![Release](https://img.shields.io/github/v/release/FelixJiashengFu/capture-to-drive?color=214c3b&label=release)](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)
[![Build desktop apps](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml/badge.svg)](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)

[Download](#download) · [Quick start](#quick-start) · [Feature guide](#feature-guide) · [Troubleshooting](#troubleshooting-and-recovery) · [Build](#build-and-verify)

<img src="docs/assets/app-preview.svg" width="880" alt="Illustration of the macOS main window and menu bar panel">

<sub>macOS interface illustration for v1.3.0.</sub>

</div>

Capture to Drive reads the clipboard and saves screenshots and files to a folder you choose. **Google Drive for desktop** syncs that folder to your account. Capture to Drive itself needs no Google authorization or API key, and it also works with an ordinary local folder. The desktop controls are labeled in Chinese.

## Download

| System | Download | How to run |
| --- | --- | --- |
| macOS 13 or later, Apple Silicon and Intel | [CaptureToDrive-macOS-universal.zip](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive-macOS-universal.zip) | Unzip and open `CaptureToDrive.app`. You can move it to Applications. |
| Windows x64 desktop with .NET 10 support | [CaptureToDrive.exe](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive.exe) | Double-click the portable executable. It includes the .NET runtime. |

The latest released build is **v1.3.0**. This page also covers changes in the current source. Check the release notes to see what shipped with a particular download. [Releases](https://github.com/FelixJiashengFu/capture-to-drive/releases) · [Changelog](CHANGELOG.md)

The Mac bundle uses an ad hoc signature. If Gatekeeper prompts on first launch, confirm where you downloaded it and follow Apple's steps in Privacy & Security. If SmartScreen prompts on Windows, verify that the executable came from this repository's Releases page. [Apple's guide](https://support.apple.com/guide/mac-help/mh40616/mac) · [Windows versions supported by .NET 10](https://learn.microsoft.com/dotnet/core/install/windows)

## Quick start

1. Open Google Drive for desktop and sign in. For local archiving, you can instead choose an existing folder in Capture to Drive. [Install Google Drive for desktop](https://support.google.com/drive/answer/10838124)
2. Open Capture to Drive and check the destination path. When the app finds exactly one My Drive location, it uses a subfolder named `截图归档`. For multiple accounts or a mirrored folder, click “选择同步文件夹” (Choose sync folder) and select the exact destination.
3. Copy one or more files in Finder or File Explorer, or take a screenshot. Focus the app and paste or click “粘贴截图或文件” (Paste screenshot or files).

   | System | Capture an area to clipboard | Paste in app |
   | --- | --- | --- |
   | macOS | `Control + Shift + Command + 4` | `Command + V` |
   | Windows | `Win + Shift + S` | `Ctrl + V` |

4. Automatic submission is enabled by default. Once the app reports that it wrote to the sync folder, you can open the folder and view the result. For a cloud copy, wait for Google Drive for desktop to sync it, then search by filename in the right Drive account.

To keep an existing screenshot's filename and file format, copy the file from Finder or File Explorer. [Apple screenshot shortcuts](https://support.apple.com/guide/mac-help/mh26782/mac)

## Feature guide

### Import the right way for the content you have

| Input | What to do | What gets saved |
| --- | --- | --- |
| An image on the clipboard | Paste from the main window or Mac menu bar panel | PNG at the original pixel dimensions. |
| One or more files in Finder or File Explorer | Copy the actual files and paste in the app | Readable regular files keep their bytes and names. A same-name conflict can add a filename suffix. |
| An image on disk you want to turn into a PNG on Mac | Click “选择图片” (Choose image) or drop one image into the main window or menu bar panel | A PNG with a screenshot-style name. Use file paste to retain the original format, name, and embedded metadata. |

For a folder of files, make a ZIP in your system file manager and copy the ZIP.

### Review before submitting

Turn off “导入后自动上传” on macOS or “粘贴后自动上传” on Windows. Paste to see the image dimensions or file names, then click “上传这张截图” (Upload screenshot) or “上传文件” (Upload files). Submission saves a local pending copy first and then tries the destination.

A manual preview lives in the current session until submitted. Keep copied files readable at their original paths until the app finishes saving them. For a partial batch failure, check the remaining files in the preview and retry them. Each screenshot submission gets a fresh filename, so check the target and the pending count before pasting again to avoid duplicates.

### Keep it running in the background

- **macOS.** Click the viewfinder in the menu bar to paste or import an image. The panel can use Liquid Glass on macOS 26 with the corresponding SDK. Closing the main window leaves the app running. In normal foreground use, `Command + Q` or Quit from the Dock can dismiss the main window and Dock icon. Use “打开主窗口” (Open main window) to restore it or “完全退出截图归档” to end the process.
- **Windows.** Minimize or close the main window to keep it in the tray. Double-click the icon to restore the window, or right-click to open or quit the app. Look in the taskbar overflow if you cannot see the icon. [Windows guide in Chinese](windows/CaptureToDrive/README.md)

A full quit, sleep, or shutdown stops background processing. The next launch resumes entries already saved to disk. If the app is still saving an import, wait until that status clears before quitting.

### Pick or switch a destination

For multiple accounts, use the folder chooser to select the destination under the right account. To use the default folder layout, choose the `截图归档` folder inside that account's My Drive. For mirroring, select the actual mirror folder or an existing subfolder. For a local archive, choose an ordinary folder.

On macOS, “重新自动查找” (Detect again) clears the current target and scans for Drive. A single match starts receiving pending files immediately. Before switching folders, check the pending count. Pending files use the current destination when retried, so switching accounts can send pending files to the new account. Files already written remain in the original folder.

### Manage local disk space on Mac

Google Drive's streaming and offline-availability controls govern which Drive copies occupy local space. The source version removes the old “不在本机保留” switch, which called Apple's iCloud eviction API. To manage local Drive storage, use Stream files in Google Drive for desktop and adjust offline access in Finder. [Google Drive streaming and mirroring](https://support.google.com/drive/answer/13401938) · [Apple eviction API](https://developer.apple.com/documentation/foundation/filemanager/evictubiquitousitem(at:))

## Where files go

| Status | Meaning |
| --- | --- |
| Saving | The app is still writing the local copy. |
| Saved locally, waiting | The app has stored the item under `Pending` and will retry the configured destination. |
| Written to the sync folder | The file is in the chosen destination. |
| Synced to the cloud | Google Drive for desktop finished syncing. Check Drive itself for confirmation. |

Screenshots use `Screenshot-yyyy-MM-dd_HHmmss-<12 random hex digits>.png` in local time. An existing same-name file with identical content can count as submitted. A copied file with different content gets a suffix when possible. Unresolved or damaged entries stay in the queue while other entries are processed. Comparing existing files can cause a streaming provider to read or download them. The app stages completed writes before publishing names and clears the pending entry after writing or confirming the corresponding destination file.

Retry checks happen roughly every 12 seconds while the app is running. Click “重试” (Retry) to check now. Disk, network volume, and sleep state affect timing.

On macOS, detection checks GoogleDrive folders under `~/Library/CloudStorage` and the legacy mount points `/Volumes/GoogleDrive` and `/Volumes/Google Drive`. On Windows it looks for ready volumes with a recognized Google Drive label. Both look for `My Drive` and its supported Chinese, Japanese, or Korean names. A single match is remembered, and its `截图归档` subfolder is created on demand. A folder chosen manually is used directly.

## Troubleshooting and recovery

| Symptom | What to check |
| --- | --- |
| Waiting for a destination | Check that Google Drive for desktop is running, the right account is signed in, and the shown path is accessible. If the mount or mirror moved, choose the right folder and retry. |
| Paste shows no screenshot or file | Copy actual files in the file manager or take a clipboard screenshot. Focus the window or Mac panel and paste again. |
| A batch saved only some files | Check that the remaining source files are readable and local storage has space. Retry the failed entries in the preview. |
| Same-name conflict or write failure | Check permissions and space. Preserve both copies and resolve the filename conflict or select a different destination. Check the whole pending queue before changing destinations. |
| File is visible locally but missing on drive.google.com | Check that the path is synchronized, the correct account is open, sync is active, and the account has space. |
| Windows reports a path issue | Try a shorter destination path or import the file under a shorter name. |

| Platform | Pending folder | Settings |
| --- | --- | --- |
| macOS | `~/Library/Application Support/CaptureToDrive/Pending` | UserDefaults, bundle identifier `com.felixjiashengfu.capturetodrive` |
| Windows | `%LOCALAPPDATA%\CaptureToDrive\Pending` | `%LOCALAPPDATA%\CaptureToDrive\settings.json` |

When there are pending items, use “打开待上传目录” on macOS or “打开本机待上传文件夹” on Windows to open the queue. You can also paste the appropriate path into Finder's Go to Folder dialog or File Explorer's address bar. Copy any item you need to recover to a separate folder. A screenshot entry is a PNG. For a `File-…` directory, copy `payload` and use the filename recorded in `name`. Fully quit the app and back up the whole `Pending` folder before modifying damaged entries.

## Build and verify

On **macOS**, use Swift 5.9 or later and the matching Xcode or Command Line Tools. The macOS 26 SDK is required to build with Liquid Glass.

```bash
swift test --package-path macos
bash macos/scripts/build-app.sh dist
```

The script produces an ad hoc signed universal app and ZIP under `dist`. Choose a new output folder for a repeat build. The core queue tests also run with Swift on Linux. Building and exercising the graphical app requires macOS.

On **Windows x64**, use the .NET 10 SDK. Run the smoke tests from a Windows desktop session to exercise the clipboard and tray.

```powershell
dotnet run --project windows/CaptureToDrive.SmokeTests -c Release
dotnet publish windows/CaptureToDrive/CaptureToDrive.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o dist/windows
```

The portable executable is `dist/windows/CaptureToDrive.exe`.

GitHub Actions runs native tests, packaging, and launch checks on macOS 26 and Windows Server 2025 x64. Pull requests, pushes to `main`, and manual dispatch trigger the workflow. Build artifacts are kept on successful run pages for 14 days. Match the run to the commit you are using. End-user shell interaction and live Google Drive uploads also need manual verification. [GitHub Actions](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml) · [Verification checklist in Chinese](docs/verification.md)

| Path | Purpose |
| --- | --- |
| `macos/Sources/CaptureCore` | Pending queue, sync folder discovery and destination validation |
| `macos/Sources/CaptureToDrive` | SwiftUI/AppKit views, menu bar and clipboard input |
| `macos/Tests/CaptureCoreTests` | macOS core regression tests |
| `windows/CaptureToDrive` | .NET 10/WPF app, queue, Drive discovery and tray |
| `windows/CaptureToDrive.SmokeTests` | Windows desktop and queue smoke tests |
| `.github/workflows/build-macos.yml` | Native test and packaging jobs for both platforms |
