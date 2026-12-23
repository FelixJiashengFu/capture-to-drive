import CaptureCore
import Combine
import Foundation

@MainActor
final class CloudSession: ObservableObject {
    @Published var options: ArchiveOptions
    @Published private(set) var accounts: [CloudProvider: CloudAccount] = [:]
    @Published private(set) var accountErrors: [CloudProvider: String] = [:]
    @Published private(set) var connecting: CloudProvider?
    @Published private(set) var restoring = true
    @Published private(set) var sending = false
    @Published private(set) var pending: [CloudProgress] = []
    @Published private var latest: CloudProgress?
    private var submissionIDs = Set<UUID>()

    private let archive = CloudArchive()
    private let storage: CaptureQueue
    private let auth: CloudAuth
    private let uploader: CloudUploader
    private var again = false

    init(preferences: UserDefaults, storage: CaptureQueue, auth: CloudAuth, uploader: CloudUploader) {
        options = ArchiveOptions(preferences: preferences)
        self.storage = storage
        self.auth = auth
        self.uploader = uploader
    }

    var busy: Bool { restoring || sending || connecting != nil }
    var ready: Bool {
        if options.destination.isSync { return options.syncFolder != nil }
        return options.destination.providers.allSatisfy { accounts[$0] != nil && accountErrors[$0] == nil }
    }

    func restore() async {
        guard restoring else { return }
        for provider in CloudProvider.allCases {
            do { accounts[provider] = try await auth.account(provider) }
            catch { accountErrors[provider] = "无法读取登录状态，请重新连接。" }
        }
        restoring = false
    }

    func connect(_ provider: CloudProvider) async {
        guard !busy else { return }
        connecting = provider
        defer { connecting = nil }
        do {
            accounts[provider] = try await auth.connect(provider)
            accountErrors[provider] = nil
        } catch {
            accountErrors[provider] = (error as? CloudFailure)?.message ?? "未完成授权，请重试。"
        }
    }

    func disconnect(_ provider: CloudProvider) async {
        guard !busy else { return }
        connecting = provider
        defer { connecting = nil }
        do {
            try await auth.disconnect(provider)
            accounts[provider] = nil
            accountErrors[provider] = nil
            latest = nil
        } catch {
            accountErrors[provider] = "无法清除本机凭据，请重试断开。"
        }
    }

    func makePlan() throws -> CloudPlan {
        guard !restoring, connecting == nil else { throw CloudFailure("请等账号连接完成后再提交。") }
        return try CloudPlan(destination: options.destination, accounts: accounts.filter { accountErrors[$0.key] == nil },
                             copyFolder: options.destination.isSync ? nil : options.copyFolder, syncFolder: options.syncFolder)
    }

    // An older job for a different destination can finish while this preview is being saved.
    var submissionReport: CloudProgress? {
        pending.first(where: { submissionIDs.contains($0.id) }) ?? latest
    }

    func beginSubmission() {
        submissionIDs.removeAll()
        latest = nil
    }

    func setSyncFolder(_ folder: URL?) {
        guard options.destination.isSync, !busy else { return }
        options.setSyncFolder(folder)
        archive.pauseSync(options.destination, currentFolder: options.syncFolder)
        pending = archive.pending
    }

    func enqueue(_ file: CloudFile, plan: CloudPlan) throws {
        try archive.enqueue(file, plan: plan)
        submissionIDs.insert(file.id)
        pending = archive.pending
    }

    func enqueueFile(_ source: CloudSource, plan: CloudPlan) async throws {
        guard archive.hasSpace else { throw CloudFailure("内存队列已满（64 项），请稍后重试。") }
        let limit = archive.bytesAvailable
        let file = try await Task.detached(priority: .userInitiated) { try source.snapshot(limit: limit) }.value
        try enqueue(file, plan: plan)
    }

    func flush(manual: Bool = false) async {
        guard !pending.isEmpty, !restoring, connecting == nil else { return }
        if sending { again = true; return }
        sending = true
        defer { sending = false }
        var retry = manual
        repeat {
            again = false
            let connected = accounts.filter { accountErrors[$0.key] == nil }
            await archive.drain(manual: retry, accounts: connected, syncFolders: options.syncFolders,
                                send: { [storage, auth, uploader] file, output in
                switch output {
                case .sync(_, let folder):
                    let name = try await storage.saveSync(file, in: folder)
                    return CloudReceipt(id: file.id.uuidString, name: name)
                case .copy(let folder):
                    let name = try await storage.saveCopy(file, in: folder)
                    return CloudReceipt(id: file.id.uuidString, name: name)
                case .cloud(let account):
                    let token = try await auth.token(for: account, forceRefresh: false)
                    do {
                        return try await uploader.upload(file, to: account, token: token)
                    } catch let error as CloudFailure where error.requiresLogin {
                        let refreshed = try await auth.token(for: account, forceRefresh: true)
                        return try await uploader.upload(file, to: account, token: refreshed)
                    }
                }
            }, changed: { report in
                pending = archive.pending
                if report.complete {
                    if submissionIDs.contains(report.id) { latest = report }
                    await uploader.forget(report.id)
                } else {
                    for part in report.parts {
                        guard case .failed(let error) = part.state, error.requiresLogin,
                              case .cloud(let account) = part.output, account.matches(accounts[account.provider]) else { continue }
                        accountErrors[account.provider] = "授权不可用，请重新连接原账号后重试。"
                    }
                }
            })
            retry = false
        } while again
    }

    func discardPending() async {
        guard !busy else { return }
        let ids = archive.discardAll()
        pending = archive.pending
        for id in ids { await uploader.forget(id) }
    }
}
