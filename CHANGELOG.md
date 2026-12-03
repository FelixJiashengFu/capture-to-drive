# 更新记录

## 1.2.1

- macOS 上按 `⌘Q` 或从 Dock 退出后，菜单栏上传面板和同步队列继续运行。菜单栏选项提供「打开主窗口」和「完全退出截图归档」。

## 1.2.0

- macOS 版新增菜单栏上传面板，可粘贴截图、选择图片或拖入图片，并统一对齐主窗口和菜单栏面板中的上传开关。macOS 26 起支持 Liquid Glass。
- macOS 版新增「不在本机保留」开关：Google Drive 上传完成后，把截图设为仅在线，不占电脑空间。
- 修复新版 Xcode 工具链下 `lipo -verify_arch` 一次只接受一个架构导致打包失败的问题。

## 1.1.0

- 新增 macOS 版，提供通用应用包、`Command + V` 粘贴、原尺寸 PNG 预览和 Google Drive 同步队列。
- 支持自动识别 macOS 上的 Google Drive 串流目录，也可以选择镜像目录或指定账号的文件夹。

## 1.0.0

- 首个 Windows x64 版支持 `Ctrl + V` 粘贴、PNG 保存和 Google Drive 同步。
