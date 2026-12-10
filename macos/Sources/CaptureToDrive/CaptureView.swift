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
                .frame(width: 280)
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
                Text("把截图和文件归档到 Google Drive").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: model.openWebDrive) {
                Label("Drive 网页版", systemImage: "arrow.up.right")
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
            HStack {
                Text("Google Drive").font(.headline)
                Spacer()
                Text(model.firstCheck ? "检测中" : (model.targetAvailable ? "路径可用" : "待连接"))
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background((model.targetAvailable ? Color.green : Color.orange).opacity(0.18),
                                in: RoundedRectangle(cornerRadius: 4))
            }
            Text(model.destinationLabel)
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Button(model.target == nil ? "选择同步文件夹" : "更改同步文件夹", action: model.chooseFolder)
            if model.canRediscover {
                Button("重新自动查找", action: model.rediscoverFolder)
            }
            if model.targetAvailable {
                Button("打开同步文件夹", action: model.openFolder)
            } else {
                Button("打开 Drive 桌面版", action: model.openDesktopDrive)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(panel, in: RoundedRectangle(cornerRadius: 11))
    }

    private var uploadPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("上传方式").font(.headline)
            UploadModeControls(model: model)
            Button(model.uploadTitle, action: model.uploadCurrent)
                .disabled(!model.canUpload)
            if model.canRetry {
                Divider()
                HStack {
                    Text(model.pending > 0 ? "\(model.pending) 个待上传" : "待上传队列")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("重试") { Task { await model.refresh() } }
                }
                Button("打开待上传目录", action: model.openPendingFolder)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(panel, in: RoundedRectangle(cornerRadius: 11))
    }

    private var statusBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            statusRow(model.status)
            if let queueStatus = model.queueStatus { statusRow(queueStatus) }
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
