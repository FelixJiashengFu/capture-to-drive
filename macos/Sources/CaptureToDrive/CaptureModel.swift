import AppKit
import CaptureCore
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
        enum Content { case image(CaptureImage), files([URL]) }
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
    @Published private(set) var pending = 0
    @Published private(set) var status = Status(title: "等待导入")
    @Published var autoUpload: Bool {
        didSet { preferences.set(autoUpload, forKey: Self.automaticKey) }
    }
    @Published var onlineOnly: Bool {
        didSet {
            preferences.set(onlineOnly, forKey: Self.onlineOnlyKey)
            if !onlineOnly { awaitingRelease = [] }
        }
    }

    private let queue: CaptureQueue
    private let preferences: UserDefaults
    private var checking = false
    private var checkAgain = false
    private var awaitingRelease: [String] {
        didSet { preferences.set(awaitingRelease, forKey: Self.releaseKey) }
    }

    private static let targetKey = "driveTarget"
    private static let automaticKey = "autoUpload"
    private static let onlineOnlyKey = "onlineOnly"
    private static let releaseKey = "awaitingRelease"

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        queue = CaptureQueue(profile: support.appendingPathComponent("CaptureToDrive", isDirectory: true))
        preferences = .standard
        autoUpload = preferences.object(forKey: Self.automaticKey) as? Bool ?? true
        onlineOnly = preferences.bool(forKey: Self.onlineOnlyKey)
        awaitingRelease = preferences.stringArray(forKey: Self.releaseKey) ?? []
        target = preferences.data(forKey: Self.targetKey).flatMap {
            try? JSONDecoder().decode(DriveTarget.self, from: $0)
        }
    }

    var destinationLabel: String {
        if let target { return target.folder.path(percentEncoded: false) }
        if multipleTargets { return "找到多个 Drive 账号，请选择要使用的同步文件夹。" }
        if firstCheck { return "正在查找 Drive 同步文件夹…" }
        return "打开 Google Drive 桌面版，或选择已有的同步文件夹。"
    }

    var preview: CaptureImage? {
        if case let .image(image)? = selection?.content { return image }
        return nil
    }

    var selectedFiles: [URL] {
        if case let .files(files)? = selection?.content { return files }
        return []
    }

    var canUpload: Bool { selection != nil && !currentQueued && !readingImage }

    var uploadTitle: String { selectedFiles.isEmpty ? "上传这张截图" : "上传文件" }

    func paste() {
        guard !readingImage else { return }
        let board = NSPasteboard.general
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty {
            setSelection(.files(urls))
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
        currentQueued = true
        status = Status(title: selectedFiles.isEmpty ? "正在保存截图" : "正在保存文件")
        Task {
            switch selection.content {
            case let .image(capture): await saveImage(capture.payload, for: selection.id)
            case let .files(urls): await saveFiles(urls, for: selection.id)
            }
        }
    }

    private func saveImage(_ payload: CaptureImage.Payload, for id: UUID) async {
        do {
            let png = try await Task.detached(priority: .userInitiated) { try payload.encodedPNG() }.value
            let name = try await queue.enqueue(png)
            if selection?.id == id { status = Status(title: "截图已保存在本机", detail: name) }
            await refresh()
        } catch {
            guard selection?.id == id else { return }
            currentQueued = false
            status = Status(title: "暂时无法保存截图", detail: "请确认本机有足够空间，然后重试。", needsAttention: true)
        }
    }

    private func saveFiles(_ urls: [URL], for id: UUID) async {
        let report = await queue.enqueue(files: urls)
        if selection?.id == id, !report.saved.isEmpty {
            status = Status(title: "文件已保存在本机", detail: report.saved.count == 1 ? report.saved[0] : "共 \(report.saved.count) 个文件。")
        }
        if !report.saved.isEmpty { await refresh() }
        guard selection?.id == id, !report.failed.isEmpty else { return }
        selection = Selection(content: .files(report.failed))
        currentQueued = false
        let hint = "请确认复制的是可读文件，并检查本机剩余空间。"
        let detail = report.saved.isEmpty ? hint : "已保存 \(report.saved.count) 个。" + hint
        status = Status(title: "\(report.failed.count) 个文件未能保存", detail: detail, needsAttention: true)
    }

    func chooseFolder() {
        let picker = NSOpenPanel()
        picker.title = "选择 Google Drive 同步文件夹"
        picker.prompt = "选择"
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.allowsMultipleSelection = false
        picker.directoryURL = target?.root
        guard picker.runModal() == .OK, let folder = picker.url else { return }

        select(DriveTarget(root: folder, useArchiveSubfolder: false))
        status = Status(title: "同步文件夹已设置")
        Task { await refresh() }
    }

    func pollWhileRunning() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(12))
        }
    }

    func refresh() async {
        guard !checking else {
            checkAgain = true
            return
        }
        checking = true
        defer { checking = false }
        repeat {
            checkAgain = false
            await refreshOnce()
        } while checkAgain
    }

    private func refreshOnce() async {
        if target == nil {
            let candidates = await Task.detached(priority: .utility) { DriveDiscovery.find() }.value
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
            if active == target { targetAvailable = report.available }
            describe(report)
            if onlineOnly { awaitingRelease += report.submitted }
            if let active, !awaitingRelease.isEmpty {
                let names = awaitingRelease
                let waiting = await Task.detached(priority: .utility) {
                    LocalCopy.release(names, in: active.folder)
                }.value
                if onlineOnly { awaitingRelease = waiting + awaitingRelease.filter { !names.contains($0) } }
            }
        } catch {
            status = Status(title: "暂时无法读取待上传队列", detail: "请在本机空间恢复后重试。", needsAttention: true)
        }
    }

    private func describe(_ result: SyncResult) {
        switch result.problem {
        case .nameConflict:
            status = Status(title: "仍有项目待上传", detail: "同步文件夹里有内容不同的同名文件。请选择其他同步文件夹后重试。", needsAttention: true)
        case .writeFailed:
            status = Status(title: "仍有项目待上传", detail: "暂时无法写入同步文件夹。请检查 Google Drive 后重试。", needsAttention: true)
        case nil where !result.submitted.isEmpty:
            let detail = result.submitted.count == 1 ? result.submitted[0] : "已提交 \(result.submitted.count) 个项目。"
            status = Status(title: onlineOnly ? "已写入 Drive，上传后不在本机保留" : "已写入 Drive 同步文件夹", detail: detail)
        case nil where result.remaining > 0:
            let detail = target == nil ? "选择 Google Drive 同步文件夹后会自动继续。" : "同步文件夹恢复后会自动继续。"
            status = Status(title: "已保存在本机，等待上传", detail: detail, needsAttention: true)
        case nil:
            break
        }
    }

    private func select(_ destination: DriveTarget) {
        target = destination
        if let encoded = try? JSONEncoder().encode(destination) {
            preferences.set(encoded, forKey: Self.targetKey)
        }
    }

    func openWebDrive() {
        NSWorkspace.shared.open(URL(string: "https://drive.google.com/drive/my-drive")!)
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
}
