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

    public init(profile: URL) {
        pending = profile.appendingPathComponent("Pending", isDirectory: true)
    }

    public func enqueue(_ png: Data) throws -> String {
        try files.createDirectory(at: pending, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmmss"
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        let name = "Screenshot-\(formatter.string(from: Date()))-\(suffix).png"
        let destination = pending.appendingPathComponent(name)
        try writeCompleteFile(to: destination) { try png.write(to: $0, options: .withoutOverwriting) }
        return name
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
            for source in waiting {
                let name = source.lastPathComponent
                let destination = folder.appendingPathComponent(name)
                if files.fileExists(atPath: destination.path) {
                    guard files.contentsEqual(atPath: source.path, andPath: destination.path) else {
                        return SyncResult(available: true, remaining: waiting.count - submitted.count,
                                          submitted: submitted, problem: .nameConflict)
                    }
                } else {
                    try writeCompleteFile(to: destination) { try files.copyItem(at: source, to: $0) }
                }
                try files.removeItem(at: source)
                submitted.append(name)
            }
            return SyncResult(available: true, remaining: 0, submitted: submitted, problem: nil)
        } catch {
            return SyncResult(available: target.isAvailable, remaining: waiting.count - submitted.count,
                              submitted: submitted, problem: .writeFailed)
        }
    }

    private func pendingFiles() throws -> [URL] {
        guard DriveTarget.isDirectory(pending) else { return [] }
        return try files.contentsOfDirectory(at: pending, includingPropertiesForKeys: [.isRegularFileKey],
                                              options: .skipsHiddenFiles)
            .filter { entry in
                entry.lastPathComponent.hasPrefix("Screenshot-") && entry.pathExtension == "png"
                    && (try? entry.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func writeCompleteFile(to destination: URL, prepare: (URL) throws -> Void) throws {
        let staging = destination.deletingLastPathComponent()
            .appendingPathComponent(".CaptureToDrive-\(UUID().uuidString).tmp")
        defer { try? files.removeItem(at: staging) }
        try prepare(staging)
        // Renaming the complete file in the same folder publishes it without replacing a prior capture.
        try files.moveItem(at: staging, to: destination)
    }
}
