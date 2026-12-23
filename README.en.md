<div align="center">

<img src="docs/assets/logo.svg" width="96" alt="Capture to Drive">

# Capture to Drive · 截图归档

**Send screenshots and files directly to Google Drive or OneDrive, or sync them with Baidu Netdisk, Alipan or Tencent Weiyun**

[简体中文](README.md) · **English**

[![Release](https://img.shields.io/github/v/release/FelixJiashengFu/capture-to-drive?color=214c3b&label=release)](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest)
[![Build desktop apps](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml/badge.svg)](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml)

[Download](#download) · [First-time cloud setup](#first-time-cloud-setup) · [Daily usage](#daily-usage) · [Privacy and queue model](#privacy-and-queue-model) · [Troubleshooting](#troubleshooting-and-recovery) · [Build](#build-and-verify)

<img src="docs/assets/app-preview.svg" width="880" alt="Illustration of the macOS main window and menu bar panel">

<sub>macOS interface illustration from v1.3.0. See Personal drive sync below for the new destinations.</sub>

</div>

Capture to Drive reads screenshots and copied files from the clipboard and uploads them directly to **Google Drive** (default), **OneDrive**, or **both at once**. You do not need Google Drive for desktop or OneDrive installed, and by default **no archive files are written to disk**. You can explicitly opt into saving a local copy alongside cloud uploads, or switch back to the v1.4.0 local/sync folder mode. The desktop UI labels are in Chinese.

## Download

| System | Download | How to run |
| --- | --- | --- |
| macOS 13 or later, Apple Silicon and Intel | [CaptureToDrive-macOS-universal.zip](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive-macOS-universal.zip) | Unzip and open `CaptureToDrive.app`. You can move it to Applications. |
| Windows x64 desktop with .NET 10 support | [CaptureToDrive.exe](https://github.com/FelixJiashengFu/capture-to-drive/releases/latest/download/CaptureToDrive.exe) | Double-click the portable executable. It includes the .NET runtime. |

**[v2.1.0](https://github.com/FelixJiashengFu/capture-to-drive/releases/tag/v2.1.0)** adds three personal drive sync options and brighter switches. It also fixes changed files after preview, partial batch reporting and upload receipt checks. [All releases](https://github.com/FelixJiashengFu/capture-to-drive/releases) · [Changelog](CHANGELOG.md) · [Direct-cloud spec (Chinese)](docs/SPEC-cloud-archive.md).

The macOS bundle uses an ad hoc signature. If Gatekeeper prompts on first launch, verify where you obtained the bundle and follow Apple's steps in Privacy & Security. If SmartScreen prompts on Windows, confirm the executable came from a trusted build or this repository's Releases page. [Apple's guide](https://support.apple.com/guide/mac-help/mh40616/mac) · [Windows versions supported by .NET 10](https://learn.microsoft.com/dotnet/core/install/windows)

## Personal drive sync

1. Sign in to [Baidu Netdisk](https://pan.baidu.com/download), [Alipan](https://www.alipan.com/download) or [Tencent Weiyun Sync Assistant](https://www.weiyun.com/download.html). Set up a synced folder, an automatic backup source, or a writable cloud mount. Availability varies by platform, client and account.
2. Under **归档到**, pick **百度网盘**, **阿里云盘** or **腾讯微云**. Click **选择同步文件夹** and confirm that exact folder. Each service remembers its own location. Folder suggestions only help you navigate.
3. Paste a screenshot or files. Turn off automatic saving to preview first. **已写入…同步文件夹** confirms the folder write. Check the sync client or the web link for cloud delivery.

Sync mode writes files to the selected directory. It needs no cloud credentials in this app. The client controls the account and upload. Check the folder again after switching accounts. An ordinary folder without a sync client or mount requires manual upload.

Missing folders are retried from memory. Switching destinations keeps queued items bound to the original service and folder. Changing or unlinking a folder pauses its pending writes and leaves saved files intact. Restore the original folder and click **重试** to resume. Quitting completely discards any unfinished in-memory work.

## First-time cloud setup

Both clients use desktop **OAuth 2.0 Authorization Code + PKCE (S256)** in your system browser with an ephemeral local loopback listener. Traffic goes directly to official Google and Microsoft endpoints with **no relay server** and **no full-drive permissions**.

| Provider | Minimal OAuth scope | Cloud destination | First-time registration needed (if not pre-configured) |
| --- | --- | --- | --- |
| **Google Drive** (default) | `https://www.googleapis.com/auth/drive.file` | `My Drive / 截图归档` (identified by private `appProperties`) | Google Cloud **Desktop app** OAuth client JSON (`installed`) |
| **OneDrive** | `offline_access Files.ReadWrite.AppFolder` | OneDrive app folder (`Apps / <App Name>`) | Microsoft Entra **Application (client) ID** (GUID) |

### 1. Google Drive Desktop OAuth client

1. Open [Google Cloud Console](https://console.cloud.google.com/), create or select a project, and enable the **Google Drive API**.
2. Configure the OAuth consent screen. While the app is in Testing mode, add your Google test account(s) under **Test users**.
3. Under **Credentials → Create Credentials → OAuth client ID**, select **Desktop app**, then download the client JSON file (containing the `installed` object).
4. In Capture to Drive, click **连接** (Connect) next to Google Drive, pick the downloaded JSON file, and finish sign-in in your system browser. The loopback callback uses `http://127.0.0.1:<ephemeral-port>/`.

> The app reads only `client_id` and `client_secret` (required by Google's Desktop OAuth token endpoint) from the JSON, ignores endpoint URLs in the file, and stores the registration together with your refresh token inside OS-protected storage. Never commit the JSON file to git.

### 2. OneDrive (Microsoft Entra) public client

1. Open [Microsoft Entra admin center](https://entra.microsoft.com/) (or Azure Portal → App registrations) and choose **New registration**.
2. Name the app and choose the supported account types you need (personal + work/school accounts match the `/common` authority).
3. Under **Redirect URI**, pick platform **Mobile and desktop applications** and enter `http://localhost` (the app binds an ephemeral port `http://localhost:<port>/` per sign-in).
4. Copy the **Application (client) ID** (hyphenated GUID). Do **not** create or paste a client secret.
5. In Capture to Drive, switch **归档到** (Archive to) to `OneDrive` or dual-cloud mode, click **连接** next to OneDrive, paste the GUID, and complete sign-in in your browser.

### 3. Environment variables and build-time publisher IDs

Configuration precedence is: **environment variables → build/app metadata → interactive prompt on first connect**.

| Setting | Environment variable | App / build metadata key | Notes |
| --- | --- | --- | --- |
| Google client ID | `CAPTURE_TO_DRIVE_GOOGLE_CLIENT_ID` | macOS `Info.plist` / Windows MSBuild `GoogleDriveClientID` | Format `*.apps.googleusercontent.com` |
| Google desktop secret | `CAPTURE_TO_DRIVE_GOOGLE_CLIENT_SECRET` | Keep out of public repos | Required alongside client ID for Google Desktop OAuth token exchange |
| Microsoft client ID | `CAPTURE_TO_DRIVE_MICROSOFT_CLIENT_ID` | macOS `Info.plist` / Windows MSBuild `OneDriveClientID` | Standard GUID; public client takes no secret |

On Windows, public client IDs can be injected during build/publish via `-p:OneDriveClientID=<GUID>` (and `-p:GoogleDriveClientID=<ID>` if needed).

## Daily usage

1. Choose a destination in **归档到** (Archive to):
   - **Google Drive** (default)
   - **OneDrive**
   - **双云 · Google Drive + OneDrive**
   - **百度网盘 / 阿里云盘 / 腾讯微云** (one client-managed sync folder at a time)
   - **仅保存到文件夹** (Folder-only legacy mode)
2. For direct uploads, connect the selected accounts. For client sync, confirm the associated folder.
3. Take a screenshot or copy files in Finder / File Explorer, then paste into Capture to Drive:

   | System | Capture an area to clipboard | Paste in app |
   | --- | --- | --- |
   | macOS | `Control + Shift + Command + 4` | `Command + V` |
   | Windows | `Win + Shift + S` | `Ctrl + V` |

4. Automatic upload is on by default. Only after a provider returns a verified final file receipt does the status bar report “已上传到 Google Drive” / “已上传到 OneDrive” and expose a link to open the item on the web.

### Input modes, preview, optional local copies, and background tray

- **Clipboard image vs. copied files**: Clipboard screenshots encode at full pixel dimensions as PNG straight from memory. Copied regular files are snapshotted into memory at submission time with their original filenames and bytes. On macOS, “选择图片…” or dropping a single image converts it to a screenshot-named PNG. To upload a whole folder, zip it first.
- **Preview before sending**: Turn off “导入后自动上传” (macOS) or “粘贴后自动上传” (Windows). Switching modes, signing in, or switching accounts never auto-submits an earlier preview.
- **Dual-cloud independent settlement**: Both providers receive the same immutable memory snapshot in parallel. If one succeeds and the other fails, only the failed branch remains queued for retry; the succeeded provider is never re-uploaded.
- **Optional local copy (“同时保留本地副本”)**: Off by default and shown only in direct-cloud modes. Turning it on prompts for a dedicated local folder separate from any legacy sync folder. Local copy success/failure is tracked independently from cloud uploads; turning it off only affects future submissions and never deletes existing files.
- **Menu bar & system tray**: Closing the main window (or pressing `Command + Q` in foreground on macOS) keeps the app running in the macOS menu bar or Windows tray. Explicitly choosing full quit (“完全退出截图归档” / tray “退出截图归档”) warns you if in-memory uploads remain and lets you cancel.

## Privacy and queue model

- **Cloud-only by default**: In cloud-only mode, screenshots and file snapshots stay in process memory with ephemeral/cache-disabled HTTP clients — no local archive copies, temporary screenshot files, or on-disk queue payloads are created. (System screenshot auto-save, OS clipboard history, virtual memory swap, and original source files remain outside the app's control.)
- **Bounded memory queue**: Up to **64 pending items / 128 MiB total payload** per process. Network errors, 429 rate limits, and 5xx errors stay in memory with exponential backoff (12s up to 5 min) and manual retry. Exceeding the limit blocks new submissions without dropping older items or spilling to disk. Crashes, force-quits, or power loss cannot recover memory-only items.
- **Idempotency and no overwrites**: Google Drive pre-reserves file IDs and tags `appProperties.captureId`, probing by ID if a final response is lost. OneDrive uses `conflictBehavior=fail`, resumable upload sessions for multi-part uploads, and content hash verification (`sha1Hash` / `quickXorHash`) when recovering lost responses.
- **Account binding** applies to direct uploads. Each submission freezes its providers, stable account IDs, destination and optional copy path. Personal drive sync binds the service and folder only.
- **Upgrading from v1.4.0**: Existing `Pending` disk entries and legacy folder targets are preserved untouched and never auto-uploaded to the cloud or treated as consent for local copies. Switch to **仅保存到文件夹** to resume processing old disk-queued items.
- **Protected credential storage**:
  - macOS: Login Keychain (`com.felixjiashengfu.capturetodrive.oauth`, not synced to iCloud).
  - Windows: `%LOCALAPPDATA%\CaptureToDrive\CloudAccounts\*.dpapi` (DPAPI `CurrentUser`).

## Troubleshooting and recovery

| Symptom | What to check |
| --- | --- |
| Paste stays in preview (“尚未上传 / 仅预览，尚未提交”) | Make sure every selected provider is connected (both providers in dual-cloud mode). |
| Auth expired or original-account mismatch | Click **重连** (Reconnect) and sign back into the **same account** used at submission time, then click **重试**. |
| Memory queue full (64 items / 128 MiB) | Wait for in-flight uploads, retry once online, or switch to **仅保存到文件夹** for larger batches. |
| Google sign-in blocked / unverified app | Add your Google account under **Test users** in Google Cloud OAuth consent screen and ensure Google Drive API is enabled. |
| OneDrive redirect URI mismatch | Verify Microsoft Entra has a **Mobile and desktop applications** redirect URI set to `http://localhost`. |
| Cannot locate uploaded OneDrive files | Because the app requests minimal `Files.ReadWrite.AppFolder` access, check `Apps / <Your App Name>` in OneDrive. |
| Source file changed or unreadable | The copied file changed before submission; copy and paste it again so the app never uploads unintended bytes. |

| Platform | Legacy Pending folder (Folder mode) | Settings & encrypted credentials |
| --- | --- | --- |
| macOS | `~/Library/Application Support/CaptureToDrive/Pending` | UserDefaults `com.felixjiashengfu.capturetodrive`; Keychain `com.felixjiashengfu.capturetodrive.oauth` |
| Windows | `%LOCALAPPDATA%\CaptureToDrive\Pending` | `%LOCALAPPDATA%\CaptureToDrive\settings.json`; `%LOCALAPPDATA%\CaptureToDrive\CloudAccounts\*.dpapi` |

## Build and verify

On **macOS** (13+, Swift 5.9+; full Xcode required for `swift test`, macOS 26 SDK for Liquid Glass):

```bash
swift build --package-path macos --product CaptureToDrive
swift test --package-path macos
bash macos/scripts/build-app.sh dist
```

The packaging script outputs an ad hoc signed universal (`arm64` + `x86_64`) app and ZIP under `dist`. Use a fresh output directory on subsequent runs.

On **Windows x64** (.NET 10 SDK; run SmokeTests inside a Windows desktop session to exercise clipboard, WPF UI, tray, and DPAPI):

```powershell
dotnet build windows/CaptureToDrive/CaptureToDrive.csproj -c Release
dotnet run --project windows/CaptureToDrive.SmokeTests -c Release
dotnet publish windows/CaptureToDrive/CaptureToDrive.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -p:DebugType=None -o dist/windows
```

On non-Windows hosts, add `-p:EnableWindowsTargeting=true` to cross-compile without running desktop WPF checks. Offline/mocked tests do **not** substitute for live cloud-account testing or end-user desktop verification; see [docs/verification.md](docs/verification.md) · [GitHub Actions](https://github.com/FelixJiashengFu/capture-to-drive/actions/workflows/build-macos.yml).

| Path | Purpose |
| --- | --- |
| `macos/Sources/CaptureCore` | Dual-cloud OAuth/PKCE, Drive/Graph upload protocols, memory queue and legacy disk queue |
| `macos/Sources/CaptureToDrive` | SwiftUI/AppKit views, menu bar panel, Keychain store and quit confirmation |
| `macos/Tests/CaptureCoreTests` | Legacy queue regression tests and dual-cloud auth/upload/archive checks |
| `windows/CaptureToDrive` | .NET 10/WPF app, DPAPI store, dual-cloud uploader, memory queue, tray and legacy queue |
| `windows/CaptureToDrive.SmokeTests` | Windows desktop clipboard/tray checks and offline dual-cloud regressions |
| `docs/SPEC-cloud-archive.md` | Confirmed dual-cloud specification and privacy boundaries (Scheme B) |
| `.github/workflows/build-macos.yml` | Automated build, test, packaging and launch checks on both platforms |
