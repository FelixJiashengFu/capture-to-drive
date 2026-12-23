import CaptureCore
import SwiftUI

private typealias SuggestionState = SwiftUI.State<[URL]>

@MainActor
struct SyncFolderControls: View {
    @ObservedObject var model: CaptureModel
    @SuggestionState private var suggestions: [URL] = []

    private var destination: CloudDestination { model.cloud.options.destination }
    private var folder: URL? { model.cloud.options.syncFolder }

    private var instructions: String {
        switch destination {
        case .baiduPan: return "请选择百度网盘已启用自动备份或同步的文件夹。"
        case .aliPan: return "请选择阿里云盘已启用备份的文件夹或可写的挂载目录。"
        case .weiyun: return "请先在微云同步助手中关联文件夹，再在这里选中它。"
        default: return ""
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let folder {
                let path = folder.path(percentEncoded: false)
                Label(path, systemImage: "folder")
                    .lineLimit(2).truncationMode(.middle)
                    .textSelection(.enabled).help(path)
            } else {
                Text(instructions)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(folder == nil ? "选择同步文件夹…" : "更改文件夹…", action: model.chooseFolder)
                if folder != nil {
                    Button("取消关联", action: model.unlinkSyncFolder)
                        .help("仅清除本应用的文件夹设置，已有文件和网盘同步设置不变。")
                } else if !suggestions.isEmpty {
                    Menu("候选目录") {
                        ForEach(suggestions, id: \.self) { url in
                            Button(url.path(percentEncoded: false)) { model.chooseSyncFolder(startingAt: url) }
                        }
                    }
                    .fixedSize()
                    .help("打开文件夹选择器，确认要使用的目录。")
                }
            }
            .disabled(model.readingImage || model.cloud.busy)
            Text("文件会写入所选目录。请在网盘客户端确认同步状态，普通目录不会自动上传。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let download = destination.downloadPage {
                Link(destination == .weiyun ? "下载微云同步助手" : "下载\(destination.title)客户端", destination: download)
                    .font(.caption)
            }
        }
        .font(.callout)
        .task(id: folder) {
            guard folder == nil else { return }
            let mode = destination
            let found = await Task.detached(priority: .utility) { DriveDiscovery.suggestions(for: mode) }.value
            if !Task.isCancelled, mode == destination { suggestions = found }
        }
    }
}
