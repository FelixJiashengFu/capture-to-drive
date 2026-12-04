import Foundation

public struct SyncResult: Sendable {
    public enum Problem: Sendable, Equatable {
        case writeFailed
        case nameConflict
    }

    public let available: Bool
    public let remaining: Int
    public let submitted: [String]
    public let problem: Problem?
}

public actor CaptureQueue {
    private let files = FileManager.default
    private let pending: URL

    private struct PendingItem {
        let entry: URL
        let source: URL
        let name: String

        var isCopiedFile: Bool { entry != source }
        var orderKey: Substring { entry.lastPathComponent.split(separator: "-", maxSplits: 1)[1] }

        var collisionName: String {
            let suffix = " (\(entry.lastPathComponent.suffix(12)))"
            let ext = (name as NSString).pathExtension
            let ending = ext.isEmpty ? suffix : suffix + "." + ext
            var stem = (name as NSString).deletingPathExtension
            while !stem.isEmpty, stem.utf8.count + ending.utf8.count > 255 { stem.removeLast() }
            return stem.isEmpty ? "File-\(entry.lastPathComponent.suffix(12))" : stem + ending
        }
    }

    private enum FileError: Error { case notAFile, invalidPendingItem }

    public init(profile: URL) {
        pending = profile.appendingPathComponent("Pending", isDirectory: true)
    }

    public func enqueue(_ png: Data) throws -> String {
        try files.createDirectory(at: pending, withIntermediateDirectories: true)
        let name = "Screenshot-\(newIdentifier()).png"
        let destination = pending.appendingPathComponent(name)
        try writeCompleteItem(to: destination) { try png.write(to: $0, options: .withoutOverwriting) }
        return name
    }

    public func enqueue(files sources: [URL]) -> (saved: [String], failed: [URL]) {
        var saved: [String] = []
        var failed: [URL] = []
        for source in sources {
            do { saved.append(try enqueueFile(source)) }
            catch { failed.append(source) }
        }
        return (saved, failed)
    }

    private func enqueueFile(_ url: URL) throws -> String {
        guard url.isFileURL else { throw FileError.notAFile }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let source = url.resolvingSymlinksInPath()
        guard try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw FileError.notAFile
        }
        let name = url.lastPathComponent
        try files.createDirectory(at: pending, withIntermediateDirectories: true)
        let entry = pending.appendingPathComponent("File-\(newIdentifier())", isDirectory: true)
        try writeCompleteItem(to: entry) { staging in
            try files.createDirectory(at: staging, withIntermediateDirectories: false)
            try files.copyItem(at: source, to: staging.appendingPathComponent("payload"))
            try Data(name.utf8).write(to: staging.appendingPathComponent("name"))
        }
        return name
    }

    private func newIdentifier() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        return "\(formatter.string(from: Date()))-\(suffix)"
    }

    public func submit(to target: DriveTarget?) throws -> SyncResult {
        let waiting = try pendingFiles()
        guard let target, target.isAvailable else {
            return SyncResult(available: false, remaining: waiting.count, submitted: [], problem: nil)
        }
        guard !waiting.isEmpty else {
            return SyncResult(available: true, remaining: 0, submitted: [], problem: nil)
        }

        var submitted: [String] = []
        let folder = target.folder
        do {
            if target.useArchiveSubfolder && !DriveTarget.isDirectory(folder) {
                try files.createDirectory(at: folder, withIntermediateDirectories: false)
            }
            for item in waiting {
                var destination = folder.appendingPathComponent(item.name)
                if item.isCopiedFile, files.fileExists(atPath: destination.path),
                   !files.contentsEqual(atPath: item.source.path, andPath: destination.path) {
                    destination = folder.appendingPathComponent(item.collisionName)
                }
                if files.fileExists(atPath: destination.path) {
                    guard files.contentsEqual(atPath: item.source.path, andPath: destination.path) else {
                        return SyncResult(available: true, remaining: waiting.count - submitted.count,
                                          submitted: submitted, problem: .nameConflict)
                    }
                } else {
                    try writeCompleteItem(to: destination) { try files.copyItem(at: item.source, to: $0) }
                }
                try files.removeItem(at: item.entry)
                submitted.append(destination.lastPathComponent)
            }
            return SyncResult(available: true, remaining: 0, submitted: submitted, problem: nil)
        } catch {
            return SyncResult(available: target.isAvailable, remaining: waiting.count - submitted.count,
                              submitted: submitted, problem: .writeFailed)
        }
    }

    private func pendingFiles() throws -> [PendingItem] {
        guard DriveTarget.isDirectory(pending) else { return [] }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey]
        let entries = try files.contentsOfDirectory(at: pending, includingPropertiesForKeys: Array(keys),
                                                    options: .skipsHiddenFiles)
        return try entries.compactMap { entry -> PendingItem? in
            let name = entry.lastPathComponent
            let values = try entry.resourceValues(forKeys: keys)
            if name.hasPrefix("Screenshot-"), entry.pathExtension == "png", values.isRegularFile == true {
                return PendingItem(entry: entry, source: entry, name: name)
            }
            guard name.hasPrefix("File-"), name.count > 5, values.isDirectory == true else { return nil }
            let source = entry.appendingPathComponent("payload")
            let original = try String(contentsOf: entry.appendingPathComponent("name"), encoding: .utf8)
            guard !original.isEmpty, original != ".", original != "..", !original.contains("/"),
                  !original.contains("\0"),
                  try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw FileError.invalidPendingItem
            }
            return PendingItem(entry: entry, source: source, name: original)
        }.sorted { $0.orderKey < $1.orderKey }
    }

    private func writeCompleteItem(to destination: URL, prepare: (URL) throws -> Void) throws {
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".CaptureToDrive-\(UUID().uuidString).tmp")
        defer { try? files.removeItem(at: staging) }
        try prepare(staging)
        // Renaming the complete file in the same folder publishes it without replacing a prior capture.
        try files.moveItem(at: staging, to: destination)
    }
}
