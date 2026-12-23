import Foundation
@testable import CaptureCore

private struct CheckFailed: Error { let condition: String }

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw CheckFailed(condition: message) }
}

private actor TestDrives {
    private var calls: [String: [UUID]] = [:]
    private var offline: Set<String>

    init(offline: Set<String>) { self.offline = offline }

    func send(_ file: CloudFile, to target: CloudOutput) throws -> CloudReceipt {
        let name = target.title
        calls[name, default: []].append(file.id)
        if offline.remove(name) != nil { throw CloudFailure("断网", retryable: true) }
        return CloudReceipt(id: file.id.uuidString, name: file.name)
    }

    func attempts(_ title: String) -> [UUID] { calls[title] ?? [] }
}

@MainActor
func verifyCloudArchive() async throws {
    try check(CloudDestination(saved: nil) == .google, "new profiles default to Google Drive")
    try check(CloudDestination(saved: "folder") == .folder, "explicit folder selection")
    try check(CloudDestination.google.providers == [.google], "Google only")
    try check(CloudDestination.oneDrive.providers == [.oneDrive], "OneDrive only")
    try check(CloudDestination.both.providers == [.google, .oneDrive], "both")
    try check(CloudDestination.folder.providers.isEmpty, "folder mode must not transmit")

    let google = CloudAccount(provider: .google, id: "google-user", label: "G")
    let ms = CloudAccount(provider: .oneDrive, id: "microsoft-user", label: "M")
    let accounts: [CloudProvider: CloudAccount] = [.google: google, .oneDrive: ms]
    let incomplete: [CloudProvider: CloudAccount] = [.google: google]
    do {
        _ = try CloudPlan(destination: .both, accounts: incomplete)
        throw CheckFailed(condition: "Do not start a dual upload until both accounts are authorized")
    } catch is CloudFailure {}

    let plan = try CloudPlan(destination: .both, accounts: accounts)
    let file = CloudFile(name: "test.png", contentType: "image/png", data: Data([1, 2, 3]))
    for blocked in [google, ms] {
        let drives = TestDrives(offline: [blocked.provider.title])
        let archive = CloudArchive(maxBytes: 3)
        try archive.enqueue(file, plan: plan)
        let send: CloudArchive.Send = { try await drives.send($0, to: $1) }
        await archive.drain(accounts: accounts, send: send)
        try check(archive.pending.count == 1 && archive.bytesAvailable == 0, "hold exactly one immutable payload")
        try check(archive.pending[0].parts.filter(\.succeeded).count == 1, "preserve partial success")
        do {
            try archive.enqueue(CloudFile(name: "x", contentType: "text/plain", data: Data([4])), plan: plan)
            throw CheckFailed(condition: "a full queue must reject, not evict")
        } catch is CloudFailure {}
        await archive.drain(accounts: accounts, send: send)
        try check(await drives.attempts(blocked.provider.title) == [file.id], "respect automatic retry delay")
        var switched = accounts
        switched[blocked.provider] = CloudAccount(provider: blocked.provider, id: "other", label: blocked.label)
        await archive.drain(manual: true, accounts: switched, send: send)
        try check(await drives.attempts(blocked.provider.title) == [file.id], "same label does not grant access")
        await archive.drain(manual: true, accounts: accounts, send: send)
        try check(archive.pending.isEmpty && archive.bytesAvailable == 3, "release on final receipt")
        for provider in CloudProvider.allCases {
            let expected = provider == blocked.provider ? [file.id, file.id] : [file.id]
            try check(await drives.attempts(provider.title) == expected, "only retry the missing destination")
        }
        try check(await drives.attempts("本地副本").isEmpty, "no local delivery in either cloud-only path")
    }
    try verifyCloudDefaults()
    try await verifyFiles(accounts)
    try await verifyRetryClock(accounts)
    try await verifySyncFolders()
}

@MainActor
private func verifySyncFolders() async throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try fs.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fs.removeItem(at: root) }
    let suite = "SyncTests." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else { throw CheckFailed(condition: "test suite missing") }
    defer { defaults.removePersistentDomain(forName: suite) }
    var options = ArchiveOptions(preferences: defaults)
    let copy = root.appendingPathComponent("direct-copy")
    options.setCopyFolder(copy)
    let profile = root.appendingPathComponent("profile")
    let storage = CaptureQueue(profile: profile)
    let legacy = try await storage.enqueue(Data([8]))
    let transfer: CloudArchive.Send = { file, output in
        guard case let .sync(_, folder) = output else { throw CheckFailed(condition: "unexpected destination") }
        let name = try await storage.saveSync(file, in: folder)
        return CloudReceipt(id: file.id.uuidString, name: name)
    }
    var now = Date(timeIntervalSince1970: 25_000)
    let archive = CloudArchive(clock: { now })
    let modes: [CloudDestination] = [.baiduPan, .aliPan, .weiyun]
    for mode in modes {
        options.select(mode)
        try check(mode.isSync && mode.providers.isEmpty && options.syncFolder == nil, "requires its own folder")
        try check(mode.website?.scheme == "https" && mode.downloadPage?.host == mode.website?.host, "vendor links")
        do {
            _ = try CloudPlan(destination: mode, accounts: [:], copyFolder: copy)
            throw CheckFailed(condition: "no silent fallback to direct uploads or copies")
        } catch is CloudFailure {}
        let folder = root.appendingPathComponent(mode.title, isDirectory: true)
        try fs.createDirectory(at: folder, withIntermediateDirectories: false)
        options.setSyncFolder(folder)
        let saved = ArchiveOptions(preferences: defaults)
        try check(saved.destination == mode && saved.syncFolder?.path == folder.path, "restore sync destination")
        let plan = try CloudPlan(destination: mode, accounts: [:], copyFolder: copy, syncFolder: saved.syncFolder)
        let file = CloudFile(name: "中文 #1.txt", contentType: "text/plain", data: Data(mode.title.utf8))
        try archive.enqueue(file, plan: plan)
        let parts = archive.pending[0].parts
        guard parts.count == 1, case .sync(let service, let target) = parts[0].output,
              service == mode, target.path == folder.path else { throw CheckFailed(condition: "one explicit sync output") }
        await archive.drain(accounts: [:], syncFolders: saved.syncFolders, send: transfer)
        try check(archive.pending.isEmpty, "sync only requires local write, no OAuth account")
        try check(try Data(contentsOf: folder.appendingPathComponent(file.name)) == file.data, "original bytes")
        let conflict = try await storage.saveSync(file, in: folder)
        try check(conflict != file.name, "never overwrite an existing filename")
    }
    try check(options.syncFolders.count == 3 && !fs.fileExists(atPath: copy.path), "preserve independent settings")
    try check(try Data(contentsOf: profile.appendingPathComponent("Pending/" + legacy)) == Data([8]), "v1 untouched")

    let original = root.appendingPathComponent("offline", isDirectory: true)
    options.setSyncFolder(original)
    let plan = try CloudPlan(destination: .weiyun, accounts: [:], syncFolder: options.syncFolder)
    let shot = CloudFile.screenshot(Data([0, 1]))
    try archive.enqueue(shot, plan: plan)
    await archive.drain(accounts: [:], syncFolders: options.syncFolders, send: transfer)
    try check(archive.pending.count == 1 && !fs.fileExists(atPath: original.path), "do not recreate an absent root")
    try fs.createDirectory(at: original, withIntermediateDirectories: false)
    options.select(.baiduPan)
    now.addTimeInterval(15)
    await archive.drain(accounts: [:], syncFolders: options.syncFolders, send: transfer)
    try check(archive.pending.isEmpty && fs.fileExists(atPath: original.appendingPathComponent(shot.name).path),
              "automatic retry stays with the original provider after switching modes")

    let other = root.appendingPathComponent("other", isDirectory: true)
    try fs.createDirectory(at: other, withIntermediateDirectories: false)
    options.select(.weiyun)
    try archive.enqueue(.screenshot(Data([3])), plan: plan)
    archive.pauseSync(.weiyun, currentFolder: nil)
    await archive.drain(accounts: [:], syncFolders: options.syncFolders, send: transfer)
    try check(archive.pending.count == 1, "rapid unlink and restore still requires explicit retry")
    await archive.drain(manual: true, accounts: [:], syncFolders: options.syncFolders, send: transfer)
    try check(archive.pending.isEmpty, "resume a paused write at its original location")
    options.setSyncFolder(other)
    let retry = CloudFile.screenshot(Data([2, 3]))
    try archive.enqueue(retry, plan: plan)
    await archive.drain(manual: true, accounts: [:], syncFolders: options.syncFolders, send: transfer)
    try check(archive.pending.count == 1, "a replacement folder pauses pending work")
    try check(try fs.contentsOfDirectory(atPath: other.path).isEmpty, "never redirect a pending write")
    options.setSyncFolder(original)
    now.addTimeInterval(600)
    await archive.drain(accounts: [:], syncFolders: options.syncFolders, send: transfer)
    try check(archive.pending.count == 1, "restoring a changed folder requires manual retry")
    await archive.drain(manual: true, accounts: [:], syncFolders: options.syncFolders, send: transfer)
    try check(archive.pending.isEmpty, "resume the original task")
    options.setSyncFolder(nil)
    let restored = ArchiveOptions(preferences: defaults)
    try check(restored.syncFolder == nil && restored.syncFolders.count == 2 && restored.copyFolder?.path == copy.path,
              "forget one sync target without disturbing other settings")
    let link = root.appendingPathComponent("link")
    try fs.createSymbolicLink(at: link, withDestinationURL: other)
    for unsafe in [profile.appendingPathComponent("Pending"), link] {
        do {
            _ = try await storage.saveSync(shot, in: unsafe)
            throw CheckFailed(condition: "invalid sync directory")
        } catch is CloudFailure {}
    }
}

@MainActor
private func verifyFiles(_ accounts: [CloudProvider: CloudAccount]) async throws {
    let fs = FileManager.default
    let root = fs.temporaryDirectory.appendingPathComponent("cloud-check-" + UUID().uuidString, isDirectory: true)
    try fs.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fs.removeItem(at: root) }
    let source = root.appendingPathComponent("中文资料.png")
    let bytes = Data([0, 55, 249])
    try bytes.write(to: source)
    let copyFolder = root.appendingPathComponent("copy", isDirectory: true)
    let profile = root.appendingPathComponent("profile", isDirectory: true)
    let storage = CaptureQueue(profile: profile)
    let selection = CloudSource(source)
    let file = try selection.snapshot(limit: 3)
    try check(file.name == "中文资料.png" && file.data == bytes, "preserve filename and original bytes")
    for invalid in [root, root.appendingPathComponent("missing"), source] {
        do {
            _ = try CloudSource(invalid).snapshot(limit: 2)
            throw CheckFailed(condition: "reject missing, directory and oversized input")
        } catch is CloudFailure {}
    }
    let shot = CloudFile.screenshot(bytes)
    try check(shot.name.hasPrefix("Screenshot-") && shot.name.hasSuffix(".png") && shot.contentType == "image/png",
              "screenshot naming and content type")
    try check(try await storage.pendingCount() == 0 && !fs.fileExists(atPath: profile.path), "no disk queue on inspection")
    let archive = CloudArchive()
    let drives = TestDrives(offline: [])
    let plan = try CloudPlan(destination: .both, accounts: accounts, copyFolder: copyFolder)
    try archive.enqueue(file, plan: plan)
    let transfer: CloudArchive.Send = { current, target in
        if case .copy(let folder) = target {
            let name = try await storage.saveCopy(current, in: folder)
            return CloudReceipt(id: current.id.uuidString, name: name)
        }
        return try await drives.send(current, to: target)
    }
    try Data([9]).write(to: source)
    do {
        _ = try selection.snapshot(limit: 4)
        throw CheckFailed(condition: "do not send a file that changed between preview and submission")
    } catch is CloudFailure {}
    await archive.drain(accounts: accounts, send: transfer)
    try check(archive.pending.first?.parts.filter(\.succeeded).count == 2, "cloud is independent of backup")
    try check(!fs.fileExists(atPath: copyFolder.path) && !fs.fileExists(atPath: profile.path), "no fallback folder")
    try fs.createDirectory(at: copyFolder, withIntermediateDirectories: false)
    let existing = copyFolder.appendingPathComponent(file.name)
    try Data([8]).write(to: existing)
    await archive.drain(manual: true, accounts: accounts, send: transfer)
    try check(archive.pending.isEmpty, "copy can finish later")
    let entries = try fs.contentsOfDirectory(at: copyFolder, includingPropertiesForKeys: nil)
    try check(entries.count == 2 && (try Data(contentsOf: existing)) == Data([8]), "existing file is untouched")
    guard let other = entries.first(where: { $0.lastPathComponent != file.name }) else { throw CheckFailed(condition: "missing backup") }
    try check(try Data(contentsOf: other) == bytes, "backup uses original snapshot after source changes")
    for cloud in CloudProvider.allCases {
        try check(await drives.attempts(cloud.title) == [file.id], "do not repeat upload for failed backup")
    }
    let legacy = try await storage.enqueue(Data([7]))
    try check(try await storage.pendingCount() == 1, "reading old count must not submit it")
    do {
        _ = try await storage.saveCopy(file, in: profile.appendingPathComponent("Pending"))
        throw CheckFailed(condition: "backup should never use legacy queue")
    } catch is CloudFailure {}
    try check(try Data(contentsOf: profile.appendingPathComponent("Pending/" + legacy)) == Data([7]), "old payload intact")
}

@MainActor
private func verifyRetryClock(_ accounts: [CloudProvider: CloudAccount]) async throws {
    var timestamp = Date(timeIntervalSince1970: 10_000)
    let queue = CloudArchive(clock: { timestamp })
    let item = CloudFile.screenshot(Data([4, 5, 6]))
    let plan = try CloudPlan(destination: .google, accounts: accounts)
    let drives = TestDrives(offline: [CloudProvider.google.title])
    let transfer: CloudArchive.Send = { try await drives.send($0, to: $1) }
    try queue.enqueue(item, plan: plan)
    await queue.drain(accounts: accounts, send: transfer)
    timestamp.addTimeInterval(15)
    var renamed = accounts
    renamed[.google] = CloudAccount(provider: .google, id: "google-user", label: "Renamed")
    await queue.drain(accounts: renamed, send: transfer)
    try check(queue.pending.isEmpty, "retry uses provider + stable account ID rather than a display name")
    try check(await drives.attempts(CloudProvider.google.title) == [item.id, item.id], "retry after delay")
    try queue.enqueue(item, plan: plan)
    await queue.drain(accounts: accounts, send: { _, _ in throw CloudFailure("权限不足") })
    timestamp.addTimeInterval(3600)
    await queue.drain(accounts: accounts, send: transfer)
    try check(queue.pending.count == 1, "permission failure waits for manual retry")
    try check(queue.discardAll() == [item.id] && queue.pending.isEmpty, "discard volatile items without side effects")
    try queue.enqueue(item, plan: plan)
    await queue.drain(accounts: accounts, send: { _, _ in CloudReceipt(id: "ok", name: " ") })
    try check(queue.pending.count == 1, "a receipt without a usable filename cannot release the payload")
    await queue.drain(manual: true, accounts: accounts, send: transfer)
    try check(queue.pending.isEmpty, "a valid receipt can finish a failed upload")
    for _ in 0..<64 { try queue.enqueue(CloudFile.screenshot(Data()), plan: plan) }
    do {
        try queue.enqueue(item, plan: plan)
        throw CheckFailed(condition: "item limit also applies to empty inputs")
    } catch is CloudFailure {}
    try check(queue.pending.count == 64, "do not discard older items at capacity")
}

@MainActor
private func verifyCloudDefaults() throws {
    let suite = "CaptureTests." + UUID().uuidString
    guard let defaults = UserDefaults(suiteName: suite) else { throw CheckFailed(condition: "test suite missing") }
    defer { defaults.removePersistentDomain(forName: suite) }
    let old = DriveTarget(root: URL(fileURLWithPath: "/old"), useArchiveSubfolder: false)
    let bytes = try JSONEncoder().encode(old)
    defaults.set(bytes, forKey: "driveTarget")
    defaults.set(false, forKey: "autoUpload")
    var options = ArchiveOptions(preferences: defaults)
    try check(options.destination == .google && options.copyFolder == nil, "old path is not consent to making new copies")
    let selected = URL(fileURLWithPath: "/selected", isDirectory: true)
    options.select(.both)
    options.setCopyFolder(selected)
    let after = ArchiveOptions(preferences: defaults)
    try check(after.destination == .both && after.copyFolder?.path == selected.path, "persist explicit opt-in only")
    options.setCopyFolder(nil)
    try check(ArchiveOptions(preferences: defaults).copyFolder == nil, "turn off all further copies")
    try check(defaults.data(forKey: "driveTarget") == bytes && !defaults.bool(forKey: "autoUpload"),
              "cloud choices must not disturb the old local target or upload preference")
    defaults.set("future-drive", forKey: "archiveDestination")
    var unrecognized = ArchiveOptions(preferences: defaults)
    try check(unrecognized.confirmedDestination == nil, "unknown saved destination must not authorize automatic Google upload")
    let connected = [CloudProvider.google: CloudAccount(provider: .google, id: "connected", label: "Google")]
    do {
        _ = try unrecognized.makePlan(accounts: connected)
        throw CheckFailed(condition: "unknown saved target cannot silently send to a connected account")
    } catch is CloudFailure {}
    unrecognized.select(.google)
    _ = try unrecognized.makePlan(accounts: connected)
    try check(ArchiveOptions(preferences: defaults).confirmedDestination == .google, "explicit selection restores the target")
}
