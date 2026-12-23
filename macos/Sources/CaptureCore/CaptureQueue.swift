import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct SyncResult: Sendable {
    public enum Problem: Sendable, Equatable {
        case writeFailed
        case nameConflict
        case invalidDestination
    }

    public let available: Bool
    public let remaining: Int
    public let submitted: [String]
    public let problem: Problem?
    public let unreadable: Int
}

public actor CaptureQueue {
    private let files = FileManager.default
    private let profile: URL
    private let pending: URL

    private struct PendingItem {
        let entry: URL
        let source: URL
        let name: String

        var isCopiedFile: Bool { entry != source }
        var orderKey: Substring {
            entry.lastPathComponent.dropFirst(isCopiedFile ? "File-".count : "Screenshot-".count)
        }

        var collisionName: String {
            CaptureQueue.alternateName(name, id: entry.lastPathComponent.suffix(12))
        }
    }

    private static func alternateName(_ name: String, id: Substring) -> String {
        let suffix = " (\(id))"
        let ext = (name as NSString).pathExtension
        let ending = ext.isEmpty ? suffix : suffix + "." + ext
        var stem = (name as NSString).deletingPathExtension
        while !stem.isEmpty, stem.utf8.count + ending.utf8.count > 255 { stem.removeLast() }
        return stem.isEmpty ? "File-\(id)" : stem + ending
    }

    private enum FileError: Error { case notAFile, invalidPendingItem, nameConflict }

    public init(profile: URL) {
        self.profile = profile
        pending = profile.appendingPathComponent("Pending", isDirectory: true)
    }

    public nonisolated func permitsDestination(_ target: DriveTarget) -> Bool {
        target.root.isFileURL && !isInsideProfile(target.root) && !isInsideProfile(target.folder)
    }

    public func enqueue(_ png: Data) throws -> String {
        try ensurePendingDirectory()
        let name = "Screenshot-\(Self.newIdentifier()).png"
        let destination = pending.appendingPathComponent(name)
        try writeCompleteItem(to: destination) { try png.write(to: $0, options: .withoutOverwriting) }
        return name
    }

    public func enqueue(files sources: [URL]) -> (saved: [String], failed: [URL]) {
        enqueue(previews: sources.map(CloudSource.init))
    }

    public func enqueue(previews sources: [CloudSource]) -> (saved: [String], failed: [URL]) {
        var saved: [String] = []
        var failed: [URL] = []
        for source in sources {
            do { saved.append(try enqueueFile(source)) }
            catch { failed.append(source.url) }
        }
        return (saved, failed)
    }

    private func enqueueFile(_ preview: CloudSource) throws -> String {
        let url = preview.url
        guard url.isFileURL else { throw FileError.notAFile }
        #if os(macOS)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #endif
        let source = try preview.verifiedForDiskCopy()
        let name = url.lastPathComponent
        guard isSafeFileName(name) else { throw FileError.notAFile }
        try ensurePendingDirectory()
        let entry = pending.appendingPathComponent("File-\(Self.newIdentifier())", isDirectory: true)
        try writeCompleteItem(to: entry) { staging in
            try files.createDirectory(at: staging, withIntermediateDirectories: false)
            let payload = staging.appendingPathComponent("payload")
            try files.copyItem(at: source.url, to: payload)
            _ = try source.verifiedForDiskCopy()
            guard try itemType(at: payload) == .typeRegular else { throw FileError.notAFile }
            try Data(name.utf8).write(to: staging.appendingPathComponent("name"))
        }
        return name
    }

    static func newIdentifier() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        return "\(formatter.string(from: Date()))-\(suffix)"
    }

    /// Inspect legacy entries without retiring, copying or creating anything in cloud mode.
    public func pendingCount() throws -> Int {
        guard let type = try itemType(at: pending) else { return 0 }
        guard type == .typeDirectory else { throw FileError.invalidPendingItem }
        return try files.contentsOfDirectory(atPath: pending.path).filter {
            $0.hasPrefix("File-") || ($0.hasPrefix("Screenshot-") && $0.hasSuffix(".png"))
        }.count
    }

    /// Local copies are an explicit extra destination, never staged in the legacy Pending folder.
    public func saveCopy(_ file: CloudFile, in folder: URL) throws -> String {
        try writeSnapshot(file, in: folder, kind: "本地副本")
    }

    /// A successful write acknowledges the local file only. The provider's client handles synchronization.
    public func saveSync(_ file: CloudFile, in folder: URL) throws -> String {
        guard folder.resolvingSymlinksInPath().standardizedFileURL.path == folder.standardizedFileURL.path else {
            throw CloudFailure("同步目录的实际位置已改变，请恢复原目录后重试。")
        }
        return try writeSnapshot(file, in: folder, kind: "同步")
    }

    private func writeSnapshot(_ file: CloudFile, in folder: URL, kind: String) throws -> String {
        let target = DriveTarget(root: folder, useArchiveSubfolder: false)
        guard isSafeFileName(file.name), permitsDestination(target),
              (try? itemType(at: target.folder)) == .typeDirectory else {
            throw CloudFailure("\(kind)目录不可用，请恢复原目录后重试。", retryable: true)
        }
        let suffix = file.id.uuidString.lowercased().suffix(12)
        let candidates = [file.name, Self.alternateName(file.name, id: suffix)]
        do {
            for name in candidates {
                let destination = target.folder.appendingPathComponent(name)
                guard try itemType(at: destination) == nil else { continue }
                try writeCompleteItem(to: destination) { try file.data.write(to: $0, options: .withoutOverwriting) }
                return name
            }
        } catch {
            throw CloudFailure("\(kind)目录写入失败，请检查原目录的空间和权限。", retryable: true)
        }
        throw CloudFailure("\(kind)目录有同名文件，未覆盖。请移走冲突文件后重试。")
    }

    public func submit(to target: DriveTarget?) throws -> SyncResult {
        let (waiting, unreadable) = try pendingFiles()
        var submitted: [String] = []
        func result(available: Bool, problem: SyncResult.Problem? = nil) -> SyncResult {
            SyncResult(available: available, remaining: waiting.count + unreadable - submitted.count,
                       submitted: submitted, problem: problem, unreadable: unreadable)
        }

        guard let target, target.isAvailable else { return result(available: false) }
        let folder = target.folder
        guard permitsDestination(target) else {
            return result(available: false, problem: .invalidDestination)
        }
        do {
            if target.useArchiveSubfolder {
                let type = try itemType(at: folder)
                if type == nil {
                    guard !waiting.isEmpty else { return result(available: true) }
                    // The detected root must exist. Never recreate an unmounted sync root.
                    try files.createDirectory(at: folder, withIntermediateDirectories: false)
                } else if type != .typeDirectory {
                    return result(available: false, problem: .invalidDestination)
                }
            }
        } catch {
            return result(available: target.isAvailable, problem: .writeFailed)
        }
        guard !waiting.isEmpty else { return result(available: true) }

        var problem: SyncResult.Problem?
        for item in waiting {
            do {
                let name = try submit(item, to: folder)
                try retire(item)
                submitted.append(name)
            } catch FileError.nameConflict {
                if problem == nil { problem = .nameConflict }
            } catch {
                problem = .writeFailed
            }
        }
        return result(available: target.isAvailable, problem: problem)
    }

    private func submit(_ item: PendingItem, to folder: URL) throws -> String {
        let original = folder.appendingPathComponent(item.name)
        if item.isCopiedFile {
            let renamed = folder.appendingPathComponent(item.collisionName)
            // A previous attempt may have published the suffixed file before clearing Pending.
            let renamedType = try itemType(at: renamed)
            if matches(item, at: renamed, type: renamedType) { return item.collisionName }
            let originalType = try itemType(at: original)
            if originalType == nil { return try publish(item, to: original, type: nil) }
            if matches(item, at: original, type: originalType) { return item.name }
            return try publish(item, to: renamed, type: renamedType)
        }
        return try publish(item, to: original, type: itemType(at: original))
    }

    private func matches(_ item: PendingItem, at destination: URL, type: FileAttributeType?) -> Bool {
        type == .typeRegular && files.contentsEqual(atPath: item.source.path, andPath: destination.path)
    }

    private func publish(_ item: PendingItem, to destination: URL, type: FileAttributeType?) throws -> String {
        if type == nil {
            try writeCompleteItem(to: destination) { try files.copyItem(at: item.source, to: $0) }
        } else if !matches(item, at: destination, type: type) {
            throw FileError.nameConflict
        }
        return destination.lastPathComponent
    }

    private func retire(_ item: PendingItem) throws {
        if !item.isCopiedFile {
            try files.removeItem(at: item.entry)
            return
        }
        // Mark the published record complete before deleting its local copies.
        let retired = pending.appendingPathComponent(".CaptureToDrive-\(UUID().uuidString).submitted")
        try files.moveItem(at: item.entry, to: retired)
        cleanRetiredRecord(at: retired)
    }

    private func isRetiredRecord(_ name: String) -> Bool {
        let prefix = ".CaptureToDrive-"
        let suffix = ".submitted"
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return false }
        let id = name.dropFirst(prefix.count).dropLast(suffix.count)
        return id.count == 36 && UUID(uuidString: String(id)) != nil
    }

    private func recordFiles(at entry: URL) throws -> [URL] {
        guard try itemType(at: entry) == .typeDirectory else { throw FileError.invalidPendingItem }
        let children = try files.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil)
        for child in children {
            // Finder can add .DS_Store when the user inspects a queued record.
            guard ["name", "payload", ".DS_Store"].contains(child.lastPathComponent),
                  try itemType(at: child) == .typeRegular else { throw FileError.invalidPendingItem }
        }
        return children
    }

    private func cleanRetiredRecord(at entry: URL) {
        guard let children = try? recordFiles(at: entry) else { return }
        for child in children {
            guard unlink(child.path) == 0 else { return }
        }
        // rmdir leaves any unrecognized data added during cleanup intact.
        _ = rmdir(entry.path)
    }

    private func pendingFiles() throws -> (items: [PendingItem], unreadable: Int) {
        guard let type = try itemType(at: pending) else { return ([], 0) }
        guard type == .typeDirectory else { throw FileError.invalidPendingItem }
        let entries = try files.contentsOfDirectory(at: pending, includingPropertiesForKeys: nil)
        var items: [PendingItem] = []
        var unreadable = 0
        for entry in entries {
            if isRetiredRecord(entry.lastPathComponent) {
                cleanRetiredRecord(at: entry)
                continue
            }
            do {
                if let item = try readPendingItem(at: entry) { items.append(item) }
            } catch {
                unreadable += 1
            }
        }
        return (items.sorted { $0.orderKey < $1.orderKey }, unreadable)
    }

    private func ensurePendingDirectory() throws {
        if try itemType(at: pending) == nil {
            try files.createDirectory(at: pending, withIntermediateDirectories: true)
        }
        guard try itemType(at: pending) == .typeDirectory else { throw FileError.invalidPendingItem }
    }

    private func readPendingItem(at entry: URL) throws -> PendingItem? {
        let name = entry.lastPathComponent
        if name.hasPrefix("Screenshot-"), entry.pathExtension == "png" {
            guard try itemType(at: entry) == .typeRegular else { throw FileError.invalidPendingItem }
            return PendingItem(entry: entry, source: entry, name: name)
        }
        guard name.hasPrefix("File-"), name.count > "File-".count else { return nil }
        let children = try recordFiles(at: entry)
        let source = entry.appendingPathComponent("payload")
        let metadata = entry.appendingPathComponent("name")
        let names = Set(children.map(\.lastPathComponent))
        guard names.contains("payload"), names.contains("name") else {
            throw FileError.invalidPendingItem
        }
        let handle = try FileHandle(forReadingFrom: metadata)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: 1025), bytes.count <= 1024,
              let original = String(data: bytes, encoding: .utf8), isSafeFileName(original)
        else { throw FileError.invalidPendingItem }
        return PendingItem(entry: entry, source: source, name: original)
    }

    private func isSafeFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    private func itemType(at url: URL) throws -> FileAttributeType? {
        do {
            return try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return nil
        }
    }

    private nonisolated func isInsideProfile(_ folder: URL) -> Bool {
        let files = FileManager.default
        let profilePath = profile.resolvingSymlinksInPath().standardizedFileURL.path
        let rootAttributes = try? files.attributesOfItem(atPath: profilePath)
        var components = folder.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        while !components.isEmpty {
            let path = NSString.path(withComponents: components)
            if path == profilePath { return true }
            // Filesystem identity also recognizes aliases on case-insensitive volumes.
            if let device = rootAttributes?[.systemNumber] as? NSNumber,
               let inode = rootAttributes?[.systemFileNumber] as? NSNumber,
               let attributes = try? files.attributesOfItem(atPath: path),
               attributes[.systemNumber] as? NSNumber == device,
               attributes[.systemFileNumber] as? NSNumber == inode { return true }
            components.removeLast()
        }
        return false
    }

    private func writeCompleteItem(to destination: URL, prepare: (URL) throws -> Void) throws {
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".CaptureToDrive-\(UUID().uuidString).tmp")
        defer { try? files.removeItem(at: staging) }
        try prepare(staging)
        // Publish a complete item from the same directory, without replacing an existing name.
        try files.moveItem(at: staging, to: destination)
    }
}
