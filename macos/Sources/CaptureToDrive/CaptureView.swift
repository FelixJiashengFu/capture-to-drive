import CaptureCore
import SwiftUI

@MainActor
struct CaptureView: View {
    @ObservedObject var model: CaptureModel

    private let green = Color(red: 0.13, green: 0.30, blue: 0.23)
    private let panel = Color(nsColor: .controlBackgroundColor)

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header

            HStack(alignment: .top, spacing: 16) {
                previewPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                ScrollView {
                    VStack(spacing: 12) {
                        destinationPanel
                        uploadPanel
                    }
                    .padding(1)
                }
                .frame(width: 304)
            }

            statusBar
        }
        .padding(22)
        .frame(minWidth: 770, minHeight: 550)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "viewfinder")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(green, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("截图归档").font(.system(size: 25, weight: .semibold))
                Text(model.needsDestination ? "请选择归档目标" :
                     model.isSync ? "截图和文件 · 通过网盘客户端同步" :
                     model.isFolder ? "归档到本机或同步文件夹" : "截图和文件 · 直接上传到云盘")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if model.isFolder {
                Button("打开文件夹", action: model.openFolder).disabled(!model.targetAvailable)
            } else if model.isSync {
                Button("打开同步文件夹", action: model.openFolder)
                    .disabled(model.cloud.options.syncFolder == nil)
                if let website = model.cloud.options.destination.website {
                    Link(destination: website) {
                        Label(model.cloud.options.destination.title, systemImage: "arrow.up.right")
                    }
                    .help("打开网盘网页版")
                }
            } else if !model.needsDestination {
                ForEach(model.cloud.options.destination.providers, id: \.self) { provider in
                    Button { model.openWeb(provider) } label: {
                        Label(provider.title, systemImage: "arrow.up.right")
                    }
                    .help(model.cloud.recentLink(for: provider) == nil ? "打开网页版" : "查看最近上传的文件")
                }
            }
        }
    }

    private var previewPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("归档预览").font(.headline)
                Spacer()
                if let image = model.preview?.preview {
                    Text("PNG  ·  \(image.width) × \(image.height)")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
            }

            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(nsColor: .windowBackgroundColor))
                if let image = model.preview?.preview {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .padding(12)
                        .accessibilityLabel("当前截图预览")
                } else if !model.selectedFiles.isEmpty {
                    CaptureFilePreview(files: model.selectedFiles).padding(16)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                        .padding(10)
                    VStack(spacing: 10) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 25, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 54, height: 54)
                            .background(green.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
                            .accessibilityHidden(true)
                        Text("粘贴截图或文件").font(.title3.weight(.semibold))
                        Text("截图或从 Finder 复制文件后粘贴，也可以拖入一张图片。")
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(16)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .dropDestination(for: URL.self, action: { urls, _ in
                model.importImageFiles(urls)
            })

            HStack(spacing: 10) {
                Button("粘贴截图或文件", action: model.paste)
                    .disabled(model.readingImage)
                    .buttonStyle(.borderedProminent)
                    .tint(green)
                    .controlSize(.large)
                    .help("⌘V")
                Text("⌘V")
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(.secondary)
                Button("选择图片…", action: model.chooseImage)
                    .disabled(model.readingImage)
            }
        }
        .padding(16)
        .background(panel, in: RoundedRectangle(cornerRadius: 11))
    }

    private var destinationPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("归档到").font(.headline)
            DestinationPicker(model: model).labelsHidden().controlSize(.large)
            if model.isFolder {
                Text(model.destinationLabel)
                    .font(.callout).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                Button(model.target == nil ? "选择文件夹…" : "更改文件夹…", action: model.chooseFolder)
                    .disabled(model.readingImage)
                if model.canRediscover {
                    Button("重新自动查找", action: model.rediscoverFolder)
                        .disabled(model.readingImage)
                }
                if !model.targetAvailable {
                    Button("打开 Google Drive 桌面版", action: model.openDesktopDrive)
                }
            } else if model.isSync {
                SyncFolderControls(model: model)
                    .id(model.cloud.options.destination)
            } else if !model.needsDestination {
                CloudControls(model: model)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(panel, in: RoundedRectangle(cornerRadius: 11))
    }

    private var uploadPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.isSync || model.isFolder ? "保存方式" : "上传方式").font(.headline)
            UploadModeControls(model: model)
            Button(model.uploadTitle, action: model.uploadCurrent)
                .disabled(!model.canUpload)
            PendingControls(model: model)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(panel, in: RoundedRectangle(cornerRadius: 11))
    }

    private var statusBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            statusRow(model.displayStatus)
            if let extra = model.extraStatus { statusRow(extra) }
        }
        .padding(12)
        .background(panel, in: RoundedRectangle(cornerRadius: 8))
    }

    private func statusRow(_ status: CaptureModel.Status) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(status.needsAttention ? Color.orange : Color.green)
                .frame(width: 8, height: 8)
                .padding(.top, 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(status.title).font(.callout.weight(.semibold))
                if let detail = status.detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }
}

struct CaptureFilePreview: View {
    let files: [URL]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Label("\(files.count) 个文件", systemImage: "doc.on.doc")
                .font(.subheadline.weight(.semibold))
            ForEach(Array(files.prefix(3).enumerated()), id: \.offset) { item in
                Text(item.element.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if files.count > 3 { Text("另有 \(files.count - 3) 个文件") }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
