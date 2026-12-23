import CaptureCore
import SwiftUI

private typealias LoginState = SwiftUI.State<Task<Void, Never>?>

@MainActor
struct DestinationPicker: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        Picker("归档到", selection: Binding<CloudDestination?>(
            get: { model.cloud.options.confirmedDestination },
            set: { if let mode = $0 { model.chooseDestination(mode) } }
        )) {
            if model.cloud.options.confirmedDestination == nil {
                Text("请重新选择归档目标").tag(Optional<CloudDestination>.none)
            }
            ForEach(CloudDestination.allCases, id: \.self) { option in
                Text(option.isSync ? "\(option.title) · 同步文件夹" : option.title).tag(Optional(option))
            }
        }
        .pickerStyle(.menu)
        .disabled(model.readingImage || model.cloud.connecting != nil)
    }
}

@MainActor
struct CloudControls: View {
    @ObservedObject var model: CaptureModel
    private var session: CloudSession { model.cloud }
    @LoginState private var login: Task<Void, Never>? = nil

    var body: some View {
        ForEach(session.options.destination.providers, id: \.self) { provider in
            connection(provider)
        }
        Divider()
        Toggle("同时保留本地副本", isOn: Binding(
            get: { session.options.copyFolder != nil },
            set: { value in
                if value { model.chooseCopyFolder() }
                else { session.options.setCopyFolder(nil) }
            }
        ))
        .toggleStyle(.switch)
        .tint(Color.archiveSwitchOn)
        .controlSize(.small)
        .disabled(model.readingImage)
        if let folder = session.options.copyFolder {
            HStack {
                Text(folder.path(percentEncoded: false))
                    .lineLimit(1).truncationMode(.middle)
                    .help(folder.path).textSelection(.enabled)
                Spacer(minLength: 6)
                Button("更改…", action: model.chooseCopyFolder)
                    .disabled(model.readingImage)
            }
            .font(.caption)
        } else {
            Text("仅传云端。未完成的内容留在内存中，完全退出后无法恢复。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func connection(_ provider: CloudProvider) -> some View {
        let account = session.accounts[provider]
        let issue = session.accountErrors[provider]
        let active = session.connecting == provider
        let connected = account != nil && issue == nil
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: connected ? "checkmark.circle.fill" : "person.crop.circle")
                    .foregroundStyle(connected ? Color.green : Color.secondary)
                    .accessibilityHidden(true)
                Text(provider.title).font(.callout.weight(.semibold))
                Spacer(minLength: 4)
                if active {
                    ProgressView().controlSize(.small)
                    Button("取消") { login?.cancel() }
                } else if session.restoring {
                    ProgressView().controlSize(.small).accessibilityLabel("正在读取登录状态")
                } else {
                    if !connected {
                        Button(issue == nil ? "连接" : "重连") {
                            login = Task { await session.connect(provider) }
                        }
                        .accessibilityLabel("连接 \(provider.title)")
                        .disabled(session.busy || model.readingImage)
                    }
                    if account != nil {
                        Menu(connected ? "已连接" : "管理") {
                            Button("在网页中查看") { model.openWeb(provider) }
                            Divider()
                            Button("断开连接") { Task { await session.disconnect(provider) } }
                                .disabled(session.busy || model.readingImage)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .accessibilityLabel("管理 \(provider.title) 连接")
                    }
                }
            }
            if active {
                Text("请在系统浏览器中完成授权。")
            } else if let issue {
                Text(issue).foregroundStyle(.primary).textSelection(.enabled)
            } else if let account {
                Text(account.label).lineLimit(1).truncationMode(.middle).help(account.label)
            }
            Text(provider == .google ? "我的云端硬盘 / 截图归档" : "OneDrive / 应用专属文件夹")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
}

@MainActor
struct PendingControls: View {
    @ObservedObject var model: CaptureModel

    var body: some View {
        if model.canRetry || model.hasFolderItems {
            Divider()
            if !model.cloud.pending.isEmpty {
                HStack {
                    Text("内存队列 · \(model.cloud.pending.count) 项")
                    Spacer()
                    Button("重试") { Task { await model.cloud.flush(manual: true) } }
                        .disabled(model.cloud.busy)
                }
                DisclosureGroup("查看未完成的任务") {
                    ForEach(model.cloud.pending) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Text(item.status(count: 1).detail ?? "").foregroundStyle(.secondary)
                            if let target = item.syncTarget {
                                let path = target.folder.path(percentEncoded: false)
                                Text(path).font(.caption2).lineLimit(1).truncationMode(.middle)
                                    .textSelection(.enabled).help(path)
                                if model.cloud.options.syncFolders[target.destination]?.path != target.folder.path {
                                    Text("请重新选择原同步文件夹后重试。").foregroundStyle(.secondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .font(.caption)
                        .padding(.vertical, 3)
                    }
                    Button("放弃未完成部分…", role: .destructive, action: model.discardUploads)
                        .disabled(model.cloud.busy || model.readingImage)
                }
            }
            if model.hasFolderItems {
                HStack {
                    Button("本机待处理目录（\(model.pending)）", action: model.openPendingFolder)
                    if model.isFolder {
                        Spacer()
                        Button("重试") { Task { await model.refresh(manual: true) } }
                    }
                }
                if !model.isFolder {
                    Text("旧队列不会直传。切换至“仅保存到文件夹”后可继续处理。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
