import AppKit
import CaptureCore
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class CaptureModel: ObservableObject {
    struct Status {
        let title: String
        var detail: String? = nil
        var needsAttention = false
    }

    private struct Selection {
        enum Content { case image(CaptureImage), files([CloudSource]) }
        let id = UUID()
        let content: Content
    }

    @Published private var selection: Selection?
    @Published private(set) var readingImage = false
    @Published private var currentQueued = false
    @Published private(set) var target: DriveTarget?
    @Published private(set) var targetAvailable = false
    @Published private(set) var multipleTargets = false
    @Published private(set) var firstCheck = true
    @Published private var invalidSavedTarget = false
    @Published private(set) var pending = 0
    @Published private(set) var status = Status(title: "等待导入") {
        didSet { showingReceipt = false }
    }
    @Published private(set) var queueStatus: Status?
    @Published var autoUpload: Bool {
        didSet { preferences.set(autoUpload, forKey: Self.automaticKey) }
    }

    private let queue: CaptureQueue
    private let pendingFolder: URL
    private let preferences: UserDefaults
    private var checking = false
    private var checkAgain = false
    private static let targetKey = "driveTarget"
    private static let automaticKey = "autoUpload"

    let cloud: CloudSession
    private var cloudEvents: AnyCancellable?
    @Published private var showingReceipt = false

    init(profile: URL? = nil, preferences: UserDefaults = .standard) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let profile = profile ?? support.appendingPathComponent("CaptureToDrive", isDirectory: true)
        queue = CaptureQueue(profile: profile)
        pendingFolder = profile.appendingPathComponent("Pending", isDirectory: true)
        self.preferences = preferences
        cloud = CloudSession(preferences: preferences, storage: queue, auth: CloudAuth(), uploader: CloudUploader())
        autoUpload = preferences.object(forKey: Self.automaticKey) as? Bool ?? true
        let savedTarget = preferences.data(forKey: Self.targetKey).flatMap {
            try? JSONDecoder().decode(DriveTarget.self, from: $0)
        }
        if let savedTarget, queue.permitsDestination(savedTarget) {
            target = savedTarget
        } else if preferences.object(forKey: Self.targetKey) != nil {
            invalidSavedTarget = true
        }
        cloudEvents = cloud.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    var destinationLabel: String {
        if let target { return target.folder.path(percentEncoded: false) }
        if invalidSavedTarget { return "保存的同步文件夹无法使用，请重新选择或自动查找。" }
        if multipleTargets { return "找到多个 Drive 账号，请选择要使用的同步文件夹。" }
        if firstCheck { return "正在查找 Drive 同步文件夹…" }
        return "打开 Google Drive 桌面版，或选择已有的同步文件夹。"
    }

    var canRediscover: Bool { target != nil || invalidSavedTarget }

    var preview: CaptureImage? {
        if case let .image(image)? = selection?.content { return image }
        return nil
    }

    var selectedFiles: [URL] {
        if case let .files(files)? = selection?.content { return files.map(\.url) }
        return []
    }

    var canUpload: Bool { selection != nil && !currentQueued && !readingImage }

    var isFolder: Bool { cloud.options.destination == .folder }
    var waitingInMemory: Int { cloud.pending.count + (!isFolder && readingImage ? 1 : 0) }
    var hasFolderItems: Bool { pending > 0 || queueStatus?.needsAttention == true }
    var canRetry: Bool { !cloud.pending.isEmpty || (isFolder && hasFolderItems) }

    var displayStatus: Status {
        if showingReceipt, let report = cloud.pending.first ?? cloud.latest {
            return report.status(count: cloud.pending.count)
        }
        return status
    }

    var extraStatus: Status? {
        if !showingReceipt, let waiting = cloud.pending.first { return waiting.status(count: cloud.pending.count) }
        return isFolder ? queueStatus : nil
    }

    var retryCount: Int { cloud.pending.count + (isFolder ? pending : 0) }

    var uploadTitle: String {
        if isFolder { return selectedFiles.isEmpty ? "保存这张截图" : "保存文件" }
        return selectedFiles.isEmpty ? "上传这张截图" : "上传文件"
    }

    func chooseDestination(_ mode: CloudDestination) {
        guard !readingImage, cloud.connecting == nil, mode != cloud.options.destination else { return }
        cloud.options.select(mode)
        showingReceipt = false
        queueStatus = nil
        status = Status(title: "归档到 · \(mode.title)", detail: canUpload ? "预览尚未提交，请确认后手动提交。" : nil)
        Task { await refresh() }
    }

    func paste() {
        guard !readingImage, cloud.connecting == nil else { return }
        let board = NSPasteboard.general
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty {
            readingImage = true
            status = Status(title: "正在读取文件信息")
            Task {
                let files = await Task.detached(priority: .userInitiated) { urls.map(CloudSource.init) }.value
                readingImage = false
                setSelection(.files(files))
            }
            return
        }
        guard let capture = CaptureImage.read(from: board) else {
            status = Status(title: "剪贴板里没有截图或文件", detail: "先截图，或从 Finder 复制文件，再按 ⌘V。", needsAttention: true)
            return
        }
        setSelection(.image(capture))
    }

    func chooseImage() {
        guard !readingImage else { return }
        let picker = NSOpenPanel()
        picker.title = "选择要归档的图片"
        picker.prompt = "导入"
        picker.allowedContentTypes = [.image]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        guard picker.runModal() == .OK, let url = picker.url else { return }
        importImageFiles([url])
    }

    @discardableResult
    func importImageFiles(_ urls: [URL]) -> Bool {
        guard !readingImage, !urls.isEmpty else { return false }
        guard urls.count == 1, let url = urls.first, url.isFileURL else {
            status = Status(title: "请一次拖入一张图片", needsAttention: true)
            return false
        }
        readingImage = true
        status = Status(title: "正在读取图片")
        Task {
            do {
                let capture = try await Task.detached(priority: .userInitiated) { try CaptureImage.read(file: url) }.value
                readingImage = false
                setSelection(.image(capture))
            } catch {
                readingImage = false
                status = Status(title: "无法读取图片", detail: "请试试 PNG、JPEG 或 HEIC 图片。", needsAttention: true)
            }
        }
        return true
    }

    private func setSelection(_ content: Selection.Content) {
        showingReceipt = false
        selection = Selection(content: content)
        currentQueued = false
        if autoUpload {
            uploadCurrent()
        } else {
            status = Status(title: "已就绪", detail: "点击“\(uploadTitle)”开始保存。")
        }
    }

    func uploadCurrent() {
        guard let selection, canUpload else { return }
        if !isFolder {
            do {
                let plan = try cloud.makePlan()
                currentQueued = true
                readingImage = true
                status = Status(title: "正在准备直传")
                Task { await stage(selection.content, for: plan) }
            } catch {
                status = Status(title: "尚未上传", detail: (error as? CloudFailure)?.message ?? "请检查云盘连接。", needsAttention: true)
            }
            return
        }
        currentQueued = true
        status = Status(title: selectedFiles.isEmpty ? "正在保存截图" : "正在保存文件")
        Task {
            switch selection.content {
            case let .image(capture): await saveImage(capture.payload, for: selection.id)
            case let .files(files): await saveFiles(files, for: selection.id)
            }
        }
    }

    private func stage(_ content: Selection.Content, for plan: CloudPlan) async {
        var errorMessage: String?
        var failed = [CloudSource]()
        switch content {
        case .image(let capture):
            do {
                let payload = capture.payload
                let png = try await Task.detached(priority: .userInitiated) { try payload.encodedPNG() }.value
                try cloud.enqueue(.screenshot(png), plan: plan)
            } catch {
                errorMessage = (error as? CloudFailure)?.message ?? "无法将图片转换为 PNG。"
            }
        case .files(let files):
            for source in files {
                do { try await cloud.enqueueFile(source, plan: plan) }
                catch {
                    failed.append(source)
                    errorMessage = (error as? CloudFailure)?.message ?? "部分文件无法读取。"
                }
            }
            if !failed.isEmpty { selection = Selection(content: .files(failed)) }
        }
        readingImage = false
        if let errorMessage {
            currentQueued = false
            status = Status(title: failed.isEmpty ? "截图未提交" : "\(failed.count) 个文件未提交",
                            detail: errorMessage, needsAttention: true)
        } else {
            status = Status(title: "已提交 · \(cloud.options.destination.title)")
            showingReceipt = true
        }
        await cloud.flush()
    }

    private func saveImage(_ payload: CaptureImage.Payload, for id: UUID) async {
        do {
            let png = try await Task.detached(priority: .userInitiated) { try payload.encodedPNG() }.value
            let name = try await queue.enqueue(png)
            if selection?.id == id { status = Status(title: "截图已加入待上传队列", detail: name) }
            await refresh()
        } catch {
            guard selection?.id == id else { return }
            currentQueued = false
            status = Status(title: "暂时无法保存截图", detail: "请确认本机有足够空间，然后重试。", needsAttention: true)
        }
    }

    private func saveFiles(_ files: [CloudSource], for id: UUID) async {
        let report = await queue.enqueue(files: files.map(\.url))
        if selection?.id == id {
            if report.failed.isEmpty {
                status = Status(title: "文件已加入待上传队列",
                                detail: report.saved.count == 1 ? report.saved[0] : "共 \(report.saved.count) 个文件。")
            } else {
                let failed = Set(report.failed)
                selection = Selection(content: .files(files.filter { failed.contains($0.url) }))
                currentQueued = false
                let hint = "请确认选择的是可读文件，并检查本机剩余空间。"
                let detail = report.saved.isEmpty ? hint : "已保存 \(report.saved.count) 个。" + hint
                status = Status(title: "\(report.failed.count) 个文件未能保存", detail: detail, needsAttention: true)
            }
        }
        if !report.saved.isEmpty { await refresh() }
    }

    func chooseCopyFolder() {
        let picker = NSOpenPanel()
        picker.title = "选择本地副本文件夹"
        picker.prompt = "保留副本"
        picker.message = "请选择非同步目录，避免网盘桌面版再次上传。"
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.directoryURL = cloud.options.copyFolder
        guard picker.runModal() == .OK, let url = picker.url else { return }
        let folder = url.resolvingSymlinksInPath()
        guard queue.permitsDestination(DriveTarget(root: folder, useArchiveSubfolder: false)) else {
            showingReceipt = false
            status = Status(title: "请勿将本地副本写入应用数据目录。", needsAttention: true)
            return
        }
        cloud.options.setCopyFolder(folder)
    }

    func discardUploads() {
        guard !cloud.busy, !readingImage, !cloud.pending.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "放弃 \(cloud.pending.count) 项未完成的归档？"
        alert.informativeText = "只清空内存里的待处理内容，不删除已上传的文件、本地副本或旧版队列。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "放弃未完成部分")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        Task {
            await cloud.discardPending()
            showingReceipt = false
            status = Status(title: "已放弃未完成部分")
        }
    }

    func chooseFolder() {
        let picker = NSOpenPanel()
        picker.title = "选择本机或同步文件夹"
        picker.prompt = "选择"
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.directoryURL = target?.root
        guard picker.runModal() == .OK, let folder = picker.url else { return }

        let destination = DriveTarget(root: folder, useArchiveSubfolder: false)
        guard queue.permitsDestination(destination) else {
            status = Status(title: "同步文件夹无法使用", detail: "请选择应用数据目录之外的文件夹。", needsAttention: true)
            return
        }
        select(destination)
        status = Status(title: "同步文件夹已设置")
        Task { await refresh() }
    }

    func rediscoverFolder() {
        preferences.removeObject(forKey: Self.targetKey)
        target = nil
        targetAvailable = false
        multipleTargets = false
        firstCheck = true
        invalidSavedTarget = false
        queueStatus = nil
        Task { await refresh() }
    }

    func pollWhileRunning() async {
        await cloud.restore()
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(12))
        }
    }

    func refresh(manual: Bool = false) async {
        async let cloudRefresh: Void = cloud.flush(manual: manual)
        await refreshFolders()
        await cloudRefresh
    }

    private func refreshFolders() async {
        guard !checking else {
            checkAgain = true
            return
        }
        checking = true
        defer { checking = false }
        repeat {
            checkAgain = false
            if isFolder {
                await refreshOnce()
            } else {
                // No folder discovery, cleanup or submission of v1 payloads while in cloud mode.
                do { pending = try await queue.pendingCount() }
                catch { queueStatus = Status(title: "无法读取本机待处理目录", needsAttention: true) }
            }
        } while checkAgain
    }

    private func refreshOnce() async {
        if target == nil, !invalidSavedTarget {
            let candidates = await Task.detached(priority: .utility) { DriveDiscovery.find() }.value
            guard isFolder else { return }
            if target == nil {
                multipleTargets = candidates.count > 1
                if candidates.count == 1 { select(candidates[0]) }
            }
        }
        firstCheck = false

        do {
            let active = target
            let report = try await queue.submit(to: active)
            pending = report.remaining
            if isFolder, active == target {
                targetAvailable = report.available
                describe(report)
            }
        } catch {
            queueStatus = Status(title: "暂时无法读取待上传队列",
                                 detail: "请检查待上传目录是否存在并可读取。", needsAttention: true)
        }
    }

    private func describe(_ result: SyncResult) {
        let unreadable = result.unreadable > 0 ? "有 \(result.unreadable) 个队列项目无法读取，请打开待上传目录检查。" : nil
        switch result.problem {
        case .invalidDestination:
            queueStatus = Status(title: "同步文件夹无法使用",
                                 detail: "请选择应用数据目录之外的文件夹，并确认自动归档目录是普通文件夹。" + (unreadable ?? ""),
                                 needsAttention: true)
        case .nameConflict:
            queueStatus = Status(title: "仍有 \(result.remaining) 个项目待上传",
                                 detail: "同步文件夹存在同名冲突。移走冲突文件或更改同步文件夹后重试。" + (unreadable ?? ""),
                                 needsAttention: true)
        case .writeFailed:
            queueStatus = Status(title: "仍有 \(result.remaining) 个项目待上传",
                                 detail: "暂时无法完成队列写入。请检查同步文件夹和本机队列后重试。" + (unreadable ?? ""),
                                 needsAttention: true)
        case nil where result.unreadable > 0:
            queueStatus = Status(title: "有项目留在待上传目录", detail: unreadable, needsAttention: true)
        case nil where !result.submitted.isEmpty:
            let detail = result.submitted.count == 1 ? result.submitted[0] : "已提交 \(result.submitted.count) 个项目。"
            queueStatus = Status(title: "已写入同步文件夹", detail: detail)
        case nil where result.remaining > 0:
            let detail = target == nil ? "选择 Google Drive 同步文件夹后会自动继续。" : "同步文件夹恢复后会自动继续。"
            queueStatus = Status(title: "已保存在本机，等待上传", detail: detail, needsAttention: true)
        case nil:
            if queueStatus?.needsAttention == true { queueStatus = nil }
        }
    }

    private func select(_ destination: DriveTarget) {
        guard target != destination else { return }
        target = destination
        invalidSavedTarget = false
        targetAvailable = false
        queueStatus = nil
        if let encoded = try? JSONEncoder().encode(destination) {
            preferences.set(encoded, forKey: Self.targetKey)
        }
    }

    func openWeb(_ provider: CloudProvider) {
        let page = provider == .google ? "https://drive.google.com/drive/my-drive" : "https://onedrive.live.com/"
        NSWorkspace.shared.open(cloud.recentLink(for: provider) ?? URL(string: page)!)
    }

    func openDesktopDrive() {
        if let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.drivefs") {
            NSWorkspace.shared.openApplication(at: installed, configuration: .init(), completionHandler: nil)
        } else {
            NSWorkspace.shared.open(URL(string: "https://support.google.com/drive/answer/10838124?hl=zh-Hans")!)
        }
    }

    func openFolder() {
        guard let target else { return }
        let folder = FileManager.default.fileExists(atPath: target.folder.path) ? target.folder : target.root
        NSWorkspace.shared.open(folder)
    }

    func openPendingFolder() {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: pendingFolder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            status = Status(title: "待上传目录不可用", detail: pendingFolder.path, needsAttention: true)
            return
        }
        if !NSWorkspace.shared.open(pendingFolder) {
            status = Status(title: "无法打开待上传目录", detail: pendingFolder.path, needsAttention: true)
        }
    }
}
