# 截图归档 · 云端直传规格（方案 B）

适用范围：基于 v1.4.0（`1d44859`）演进的 v2.0.0 macOS 与 Windows 客户端。

## 用户要完成的事

首次打开，用户选择 Google Drive（默认）、OneDrive 或双云同时上传，在系统浏览器中分别登录所需服务。粘贴截图或文件后，即可在所选网盘查看。不需要安装网盘桌面版或指定同步盘路径，默认不把归档内容写到磁盘。

- **归档到**：Google Drive / OneDrive / 同时上传至两者 / 仅保存到文件夹。记住用户选择，只有显式选择双云时才向两个账号发送。
- **双云同时上传**：提交前确认两边都已连接；同一份内容独立上传，各自显示成功或失败。若仅一端成功，保留另一端待重试，不重传成功端。两端均确认后才显示双云成功。
- **同时保留本地副本**：仅在直传时提供，默认为关。开启时先明确选择目录，与旧同步目录分开设置。关闭只影响后续提交，不清理历史文件。
- **导入后自动上传**：与本地副本独立，延续原有偏好。关闭自动上传时只预览；没有授权时提示连接，不因登录、切换账号或切换模式而自动发送先前的预览。
- **状态与操作**：显示所选服务、连接状态、目标位置、待上传数量和重试入口。仅在收到所选服务的最终文件回执后提示“已上传到 Google Drive”或“已上传到 OneDrive”，可在网盘查看。写入文件夹、进入队列和分片上传中的响应都不算云端成功。

## 隐私、失败和恢复

1. **仅云端**：剪贴板截图以原像素 PNG 从内存上传。普通文件从原文件读取，保留内容和可用的原文件名。应用不生成本地副本、临时截图、磁盘队列载荷或带内容的网络缓存。失败、取消和重试也遵守同一约束。应用设置和受系统保护的登录信息不属于归档内容。
2. **断网**：在当前进程中保留有容量上限的待传项，清楚提示“仅在内存中，尚未上传”。超限时阻止新提交并说明原因，不丢弃旧项或自动写盘。原文件已变更或不可读时要求重新选择，不能悄悄发送不同内容。关闭窗口仍可在菜单栏或托盘继续；主动完全退出前告知未传数量并允许取消。崩溃、强制退出或断电无法恢复仅存内存的截图。
3. **重试与切换**：提交时固定服务、账号、目的地和副本选择。切换服务、断开或重新登录不能把旧任务交给其他账号。可恢复的失败可以重试；授权失效要求重新连接，配额或权限问题明确提示。响应丢失时先核实结果，不盲目重复创建。同名异内容不覆盖，混合批次只重试未完成部分。
4. **开启副本**：授权用户选择的本地目录才可写入。分别报告云端和本地的成功或失败；一边成功、另一边失败时，只补失败的一边。不删除、改名或搬走用户原文件。
5. **升级**：原本机 `Pending` 条目和原目标设置独立保留，提供检查和按原文件夹方式处理的入口。不得在连接任一云盘后自动上传旧待处理内容，或用旧同步目录当作用户同意保留本地副本。
6. **保证范围**：应用不主动写入归档内容，不等于系统绝不产生缓存。系统截图工具另存、剪贴板历史、系统交换空间、既有源文件，以及网盘客户端自行下载的内容不由本应用控制。

## 授权边界

- 由发布者在两个平台各注册一次桌面应用。正式配置完成后，普通用户只需在系统浏览器中授权。缺少配置时明确列出缺少的服务，不伪装成已连接，不自动退回本地存储。
- 使用桌面 OAuth 授权码与 PKCE，校验回调状态并限制为本机回环。仅与授权服务和对应的官方上传服务通信，不经过自建中转站。刷新凭据保存在系统安全存储中，支持断开连接。普通配置、日志、错误提示、仓库及测试数据不出现真实令牌或私有密钥。
- Google Drive：申请 `drive.file`，在“我的云端硬盘”使用应用创建的“截图归档”目录。不得仅凭同名向未知文件夹写入。
- OneDrive：优先限定 `Files.ReadWrite.AppFolder`，使用 OneDrive 为该应用创建的专用目录，显示其真实位置。不因组织策略或接口限制自动扩大授权。

## 验收方式

- 使用模拟授权与上传响应、合成 PNG、普通文件和隔离的临时目录。覆盖两种服务的首次配置、取消授权、失效重连、账号切换、上传成功、响应丢失、断网恢复、同名文件及本地副本失败。
- 监测从提交到完成的文件写入，而非仅在完成后检查目录。仅云端模式在成功和失败路径均无归档内容写入；开启副本时核对内容一致、关闭后无新增文件。
- 用旧设置与离线队列验证升级；回归手动提交、批次部分失败、macOS 菜单栏、Windows 托盘和完全退出。沿用[桌面验证指南](verification.md)中的本机模式回归场景。
- 实际联调使用单独授权的测试账号和无敏感内容的样例，分别在两个网页端核对账号、目录、名称和字节。测试替身通过或工程可编译不等于已完成真实上传。

## 工程约定与命令

`macos/Sources/CaptureCore` 负责 Swift 核心逻辑，`macos/Sources/CaptureToDrive` 负责 SwiftUI/AppKit 界面，测试位于 `macos/Tests/CaptureCoreTests`。沿用 `public actor CaptureQueue` 的隔离方式。Windows 在 `windows/CaptureToDrive` 保持 .NET 10 WPF 和不可变设置风格（如 `_settings with { AutoUpload = autoUpload }`），回归入口为 `windows/CaptureToDrive.SmokeTests`。

macOS 13+，Swift 工具版本 5.9+；运行 XCTest 需具备测试框架的开发环境。从仓库根目录执行：

```sh
swift build --package-path macos --product CaptureToDrive
swift test --package-path macos
bash macos/scripts/build-app.sh dist
```

Windows x64，.NET 10 SDK，在 Windows 桌面执行；最后一条仅供非 Windows 主机交叉编译，不测试 WPF 运行行为：

```powershell
dotnet build windows/CaptureToDrive/CaptureToDrive.csproj -c Release
dotnet run --project windows/CaptureToDrive.SmokeTests -c Release
dotnet build windows/CaptureToDrive.SmokeTests/CaptureToDrive.SmokeTests.csproj -c Release -p:EnableWindowsTargeting=true
```

**始终**验证输入、授权归属和最终回执。**事先确认**新增付费服务、第三方依赖、扩大授权、使用真实账号或发布版本。**不得**收集用户账号密码、提交密钥、清理历史数据、擅自把截图上传到其他账号或弱化现有测试。

## 官方依据

- Google：[桌面 OAuth](https://developers.google.com/identity/protocols/oauth2/native-app?hl=en) · [Drive 权限范围](https://developers.google.com/workspace/drive/api/guides/api-specific-auth) · [上传与断点续传](https://developers.google.com/workspace/drive/api/guides/manage-uploads)
- Microsoft：[授权码与 PKCE](https://learn.microsoft.com/en-us/entra/identity-platform/v2-oauth2-auth-code-flow) · [OneDrive 应用专属目录](https://learn.microsoft.com/en-us/graph/onedrive-sharepoint-appfolder) · [单次上传](https://learn.microsoft.com/en-us/graph/api/driveitem-put-content?view=graph-rest-1.0) · [上传会话与冲突处理](https://learn.microsoft.com/en-us/graph/api/driveitem-createuploadsession?view=graph-rest-1.0)
