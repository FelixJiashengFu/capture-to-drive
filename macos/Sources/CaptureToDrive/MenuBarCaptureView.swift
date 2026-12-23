import CaptureCore
import SwiftUI

// Select the property wrapper when the SDK also exports a State macro.
private typealias DropTargetState = SwiftUI.State<Bool>

@MainActor
struct MenuBarCaptureView: View {
    @ObservedObject var model: CaptureModel
    let openMainWindow: () -> Void
    let chooseImage: () -> Void
    let chooseFolder: () -> Void
    let quitCompletely: () -> Void
    @DropTargetState private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            preview
            HStack(spacing: 8) {
                if model.canUpload {
                    secondary(pasteButton)
                } else {
                    prominent(pasteButton)
                }
                secondary(Button(action: chooseImage) {
                    Label("选择图片…", systemImage: "folder").frame(maxWidth: .infinity)
                })
            }
            .disabled(model.readingImage)
            if model.canUpload {
                prominent(Button(action: model.uploadCurrent) {
                    Label(model.uploadTitle, systemImage: "arrow.up").frame(maxWidth: .infinity)
                })
            }
            Divider()
            DestinationPicker(model: model).controlSize(.regular)
            if model.isSync && !model.cloud.ready {
                Button("选择同步文件夹…", action: chooseFolder)
                    .disabled(model.readingImage || model.cloud.busy)
                    .controlSize(.regular)
            } else if !model.needsDestination && !model.isFolder && !model.cloud.ready {
                Button("在主窗口连接云盘…", action: openMainWindow)
                    .controlSize(.regular)
            }
            UploadModeControls(model: model).font(.callout)
            Divider()
            status
        }
        .controlSize(.large)
        .padding(16)
        .frame(width: 344)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "viewfinder")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Color(red: 0.13, green: 0.30, blue: 0.23), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("截图归档").font(.headline).accessibilityAddTraits(.isHeader)
                Label {
                    Text(model.needsDestination ? "待选择归档目标"
                         : model.isSync ? syncStatus
                         : model.isFolder ? (model.targetAvailable ? "文件夹可用" : "文件夹待连接")
                         : model.cloud.options.copyFolder == nil ? "仅传云端" : "直传并保留本地副本")
                } icon: {
                    Image(systemName: model.isFolder || model.isSync ? "folder" : "icloud.and.arrow.up")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .help(model.isFolder ? model.destinationLabel : model.cloud.options.confirmedDestination?.title ?? "请选择归档目标")
            }
            Spacer()
            options
        }
    }

    private var syncStatus: String {
        guard let folder = model.cloud.options.syncFolder else { return "待选择同步文件夹" }
        let failed = model.cloud.pending.contains { item in
            guard let part = item.parts.first, case .failed = part.state,
                  case .sync(let destination, let location) = part.output,
                  destination == model.cloud.options.destination, location.path == folder.path else { return false }
            return true
        }
        return failed ? "同步文件夹写入未完成" : "已关联同步文件夹"
    }

    private var options: some View {
        Menu {
            Button(action: openMainWindow) {
                Label("打开主窗口", systemImage: "macwindow")
            }
            if model.isFolder {
                Button(action: chooseFolder) {
                    Label("选择文件夹…", systemImage: "folder.badge.gearshape")
                }
                .disabled(model.readingImage)
                if model.canRediscover {
                    Button(action: model.rediscoverFolder) {
                        Label("重新自动查找", systemImage: "arrow.clockwise")
                    }
                    .disabled(model.readingImage)
                }
                if model.targetAvailable {
                    Button(action: model.openFolder) {
                        Label("打开文件夹", systemImage: "folder")
                    }
                } else {
                    Button(action: model.openDesktopDrive) {
                        Label("打开 Drive 桌面版", systemImage: "externaldrive")
                    }
                }
            } else if model.isSync {
                Button(model.cloud.ready ? "更改同步文件夹…" : "选择同步文件夹…", action: chooseFolder)
                    .disabled(model.readingImage || model.cloud.busy)
                if model.cloud.ready {
                    Button("打开同步文件夹", action: model.openFolder)
                }
                if let website = model.cloud.options.destination.website {
                    Link("打开\(model.cloud.options.destination.title)网页版", destination: website)
                }
            } else if !model.needsDestination {
                ForEach(model.cloud.options.destination.providers, id: \.self) { provider in
                    Button("打开 \(provider.title)") { model.openWeb(provider) }
                }
            }
            if model.hasFolderItems {
                Button(action: model.openPendingFolder) {
                    Label("打开待上传目录", systemImage: "folder")
                }
            }
            Divider()
            Button("完全退出截图归档", action: quitCompletely)
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 19))
                .frame(width: 28, height: 28)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("截图归档选项")
    }

    private var preview: some View {
        ZStack {
            let shape = RoundedRectangle(cornerRadius: 14)
            shape.fill(dropTargeted ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.045))
            shape.strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.45),
                               style: StrokeStyle(lineWidth: 1, dash: model.preview == nil && model.selectedFiles.isEmpty ? [4, 4] : []))
            if let capture = model.preview {
                Image(decorative: capture.preview, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .padding(9)
                    .accessibilityLabel("当前截图预览，\(capture.preview.width) × \(capture.preview.height) 像素")
            } else if !model.selectedFiles.isEmpty {
                CaptureFilePreview(files: model.selectedFiles).padding(12)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                        .padding(.bottom, 3)
                    Text("拖入一张图片").font(.subheadline.weight(.semibold))
                }
            }
        }
        .frame(height: 104)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            model.importImageFiles(urls)
        } isTargeted: { dropTargeted = $0 }
    }

    private var pasteButton: some View {
        Button(action: model.paste) {
            Label("粘贴截图或文件", systemImage: "document.on.clipboard").frame(maxWidth: .infinity)
        }
        .keyboardShortcut("v", modifiers: .command)
        .help("粘贴截图或文件（⌘V）")
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                statusRow(model.displayStatus)
                Spacer(minLength: 0)
                if model.canRetry {
                    Button("重试（\(model.retryCount)）") { Task { await model.refresh(manual: true) } }
                        .disabled(model.cloud.sending)
                        .help("重试未完成的目标")
                } else if model.isFolder && !model.firstCheck && model.target == nil {
                    Button("选择文件夹…", action: chooseFolder)
                }
            }
            if let extra = model.extraStatus { statusRow(extra) }
        }
        .controlSize(.small)
    }

    private func statusRow(_ status: CaptureModel.Status) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: status.needsAttention ? "exclamationmark.circle" : "info.circle")
                .foregroundStyle(status.needsAttention ? Color.orange : Color.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(status.title).font(.caption.weight(.semibold))
                if let detail = status.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private func prominent(_ button: some View) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderedProminent)
        }
        #else
        button.buttonStyle(.borderedProminent)
        #endif
    }

    @ViewBuilder
    private func secondary(_ button: some View) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            button.buttonStyle(.glass)
        } else {
            button.buttonStyle(.bordered)
        }
        #else
        button.buttonStyle(.bordered)
        #endif
    }
}
