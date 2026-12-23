import Foundation

/// Deliberately separate from driveTarget, which is a v1 folder, not consent to a backup.
@MainActor
public struct ArchiveOptions {
    private let preferences: UserDefaults
    private static let modeKey = "archiveDestination"
    private static let copyKey = "cloudCopyFolder"
    private static func syncKey(_ mode: CloudDestination) -> String { "syncFolder." + mode.rawValue }

    public private(set) var destination: CloudDestination
    public private(set) var copyFolder: URL?
    public private(set) var syncFolders: [CloudDestination: URL] = [:]
    public var syncFolder: URL? { syncFolders[destination] }

    public init(preferences: UserDefaults) {
        self.preferences = preferences
        destination = CloudDestination(saved: preferences.string(forKey: Self.modeKey))
        if let path = preferences.string(forKey: Self.copyKey), path.hasPrefix("/") {
            copyFolder = URL(fileURLWithPath: path, isDirectory: true)
        }
        for mode in CloudDestination.allCases where mode.isSync {
            if let path = preferences.string(forKey: Self.syncKey(mode)), path.hasPrefix("/"), !path.contains("\0") {
                syncFolders[mode] = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            }
        }
    }

    public mutating func select(_ destination: CloudDestination) {
        self.destination = destination
        preferences.set(destination.rawValue, forKey: Self.modeKey)
    }

    public mutating func setCopyFolder(_ folder: URL?) {
        copyFolder = folder
        if let folder {
            preferences.set(folder.path, forKey: Self.copyKey)
        } else {
            preferences.removeObject(forKey: Self.copyKey)
        }
    }

    /// A sync folder belongs only to the selected service. Never reuse the legacy Drive or copy setting.
    public mutating func setSyncFolder(_ folder: URL?) {
        guard destination.isSync else { return }
        let key = Self.syncKey(destination)
        if let folder {
            guard folder.isFileURL else { return }
            let target = folder.resolvingSymlinksInPath().standardizedFileURL
            syncFolders[destination] = target
            preferences.set(target.path, forKey: key)
        } else {
            syncFolders[destination] = nil
            preferences.removeObject(forKey: key)
        }
    }
}
