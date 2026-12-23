import Foundation

/// Deliberately separate from driveTarget, which is a v1 folder, not consent to a backup.
@MainActor
public struct ArchiveOptions {
    private let preferences: UserDefaults
    private static let modeKey = "archiveDestination"
    private static let copyKey = "cloudCopyFolder"

    public private(set) var destination: CloudDestination
    public private(set) var copyFolder: URL?

    public init(preferences: UserDefaults) {
        self.preferences = preferences
        destination = CloudDestination(saved: preferences.string(forKey: Self.modeKey))
        if let path = preferences.string(forKey: Self.copyKey), path.hasPrefix("/") {
            copyFolder = URL(fileURLWithPath: path, isDirectory: true)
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
}
