import Foundation

public enum CloudOutput: Sendable, Equatable {
    case cloud(CloudAccount)
    case copy(URL)
    case sync(CloudDestination, URL)

    public var title: String {
        switch self {
        case .cloud(let account): return account.provider.title
        case .copy: return "本地副本"
        case .sync(let mode, _): return mode.title + "同步文件夹"
        }
    }
}

/// Built at submission time, never reconstructed from mutable preferences on retry.
public struct CloudPlan: Sendable {
    fileprivate let outputs: [CloudOutput]

    public init(destination: CloudDestination, accounts: [CloudProvider: CloudAccount], copyFolder: URL? = nil,
                syncFolder: URL? = nil) throws {
        guard destination != .folder else { throw CloudFailure("请使用文件夹归档。") }
        if destination.isSync {
            guard let syncFolder, syncFolder.isFileURL else {
                throw CloudFailure("请先选择 \(destination.title) 的同步或备份文件夹，再提交预览中的内容。")
            }
            // No OAuth destination or optional direct-upload copy applies to a sync folder.
            outputs = [.sync(destination, syncFolder.standardizedFileURL)]
            return
        }
        var targets: [CloudOutput] = try destination.providers.map { provider in
            guard let account = accounts[provider], account.provider == provider, !account.id.isEmpty else {
                throw CloudFailure("请先连接 \(provider.title)，再提交预览中的内容。", requiresLogin: true)
            }
            return .cloud(account)
        }
        if let copyFolder {
            guard copyFolder.isFileURL else { throw CloudFailure("请重新选择本地副本文件夹。") }
            targets.append(.copy(copyFolder.standardizedFileURL))
        }
        outputs = targets
    }
}

/// Contains display metadata only, never the payload or a token.
public struct CloudProgress: Sendable, Identifiable {
    public struct Part: Sendable {
        public enum State: Sendable {
            case waiting, sending, saved(CloudReceipt), failed(CloudFailure)
        }

        public let output: CloudOutput
        public fileprivate(set) var state: State = .waiting
        fileprivate var attempts = 0
        fileprivate var retryAfter: Date?

        public var succeeded: Bool {
            if case .saved = state { return true }
            return false
        }

        fileprivate func ready(manual: Bool, now: Date) -> Bool {
            switch state {
            case .waiting: return true
            case .failed: return manual || (retryAfter.map { $0 <= now } ?? false)
            case .sending, .saved: return false
            }
        }

        fileprivate mutating func finish(_ result: Result<CloudReceipt, CloudFailure>, now: Date) {
            attempts += 1
            switch result {
            case .success(let receipt): state = .saved(receipt)
            case .failure(let failure):
                state = .failed(failure)
                let delay = min(300, 12 * (1 << min(5, attempts - 1)))
                retryAfter = failure.retryable ? now.addingTimeInterval(TimeInterval(delay)) : nil
            }
        }
    }

    public let id: UUID
    public let name: String
    public fileprivate(set) var parts: [Part]
    public var complete: Bool { parts.allSatisfy(\.succeeded) }
}

/// Only state transitions occur on the main actor. I/O runs in the transfer tasks.
@MainActor
public final class CloudArchive {
    public typealias Send = @Sendable (CloudFile, CloudOutput) async throws -> CloudReceipt

    private final class Item {
        let file: CloudFile
        var progress: CloudProgress

        init(_ file: CloudFile, plan: CloudPlan) {
            self.file = file
            progress = CloudProgress(id: file.id, name: file.name, parts: plan.outputs.map { .init(output: $0) })
        }
    }

    private var items: [Item] = []
    private let maxBytes: Int
    private let clock: () -> Date
    public private(set) var running = false
    public var pending: [CloudProgress] { items.map(\.progress) }
    public var bytesAvailable: Int { items.reduce(maxBytes) { $0 - $1.file.data.count } }
    public var hasSpace: Bool { items.count < 64 }

    public init(maxBytes: Int = 128 * 1024 * 1024, clock: @escaping () -> Date = Date.init) {
        self.maxBytes = maxBytes
        self.clock = clock
    }

    public func enqueue(_ file: CloudFile, plan: CloudPlan) throws {
        guard hasSpace, file.data.count <= bytesAvailable else {
            throw CloudFailure("内存队列已满或文件过大（最多 64 项，共 128 MiB）。请稍后重试或使用文件夹模式。")
        }
        guard !items.contains(where: { $0.file.id == file.id }) else { throw CloudFailure("该项目已在队列中。") }
        items.append(Item(file, plan: plan))
    }

    public func discardAll() -> [UUID] {
        guard !running else { return [] }
        let ids = items.map(\.file.id)
        items.removeAll()
        return ids
    }

    /// Pause immediately so unlinking and restoring before the next timer tick still needs manual confirmation.
    public func pauseSync(_ mode: CloudDestination, currentFolder: URL?) {
        guard !running else { return }
        for item in items {
            for index in item.progress.parts.indices {
                let part = item.progress.parts[index]
                guard case .sync(let service, let folder) = part.output, service == mode,
                      folder.path != currentFolder?.path, !part.succeeded else { continue }
                item.progress.parts[index].finish(.failure(CloudFailure("同步文件夹已更改，请恢复原目录并手动重试。")),
                                                  now: clock())
            }
        }
    }

    public func drain(manual: Bool = false, accounts: [CloudProvider: CloudAccount],
                      syncFolders: [CloudDestination: URL] = [:], send: @escaping Send,
                      changed: @MainActor (CloudProgress) async -> Void = { _ in }) async {
        guard !running else { return }
        running = true
        defer { running = false }

        // Iterate IDs: avoid retaining released bytes for the lifetime of a long-running batch.
        for id in items.map(\.file.id) {
            guard !Task.isCancelled, let item = items.first(where: { $0.file.id == id }) else { return }
            let indices = item.progress.parts.indices.filter {
                item.progress.parts[$0].ready(manual: manual, now: clock())
            }
            if indices.isEmpty { continue }
            for index in indices { item.progress.parts[index].state = .sending }
            await changed(item.progress)
            let file = item.file
            await withTaskGroup(of: (Int, Result<CloudReceipt, CloudFailure>).self) { group in
                for index in indices {
                    let output = item.progress.parts[index].output
                    group.addTask {
                        if case let .cloud(account) = output, !account.matches(accounts[account.provider]) {
                            return (index, .failure(CloudFailure("请重新连接原账号后重试。", requiresLogin: true)))
                        }
                        if case let .sync(mode, folder) = output,
                           syncFolders[mode]?.standardizedFileURL.path != folder.path {
                            return (index, .failure(CloudFailure("请重新选择 \(mode.title) 提交时的原文件夹后手动重试。")))
                        }
                        do {
                            let receipt = try await send(file, output)
                            let name: String
                            if case .cloud = output { name = receipt.name.trimmingCharacters(in: .whitespacesAndNewlines) }
                            else { name = receipt.name }
                            guard !receipt.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !name.isEmpty else {
                                throw CloudFailure("未能核实文件回执，请重试。")
                            }
                            return (index, .success(receipt))
                        } catch let error as CloudFailure {
                            return (index, .failure(error))
                        } catch {
                            return (index, .failure(CloudFailure("传输中断，请重试。", retryable: true)))
                        }
                    }
                }
                for await (index, result) in group {
                    item.progress.parts[index].finish(result, now: clock())
                    if item.progress.complete { items.removeAll { $0.file.id == id } }
                    await changed(item.progress)
                }
            }
        }
    }
}
