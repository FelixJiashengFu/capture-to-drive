import Foundation

public struct DriveTarget: Codable, Equatable, Sendable {
    public let root: URL
    public let useArchiveSubfolder: Bool

    public init(root: URL, useArchiveSubfolder: Bool) {
        self.root = root.standardizedFileURL
        self.useArchiveSubfolder = useArchiveSubfolder
    }

    public var folder: URL {
        useArchiveSubfolder ? root.appendingPathComponent("截图归档", isDirectory: true) : root
    }

    public var isAvailable: Bool {
        Self.isDirectory(root)
    }

    static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return url.isFileURL && FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
            && directory.boolValue
    }
}

public enum DriveDiscovery {
    private static let myDriveNames = [
        "My Drive", "我的云端硬盘", "我的雲端硬碟", "我的雲端硬盤", "マイドライブ", "내 드라이브"
    ]

    public static func find() -> [DriveTarget] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return find(
            cloudStorage: home.appendingPathComponent("Library/CloudStorage", isDirectory: true),
            volumes: URL(fileURLWithPath: "/Volumes", isDirectory: true)
        )
    }

    static func find(cloudStorage: URL, volumes: URL) -> [DriveTarget] {
        let accounts = (try? FileManager.default.contentsOfDirectory(
            at: cloudStorage, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        let fileProviderRoots = accounts.filter { url in
            let name = url.lastPathComponent.lowercased()
            return name == "googledrive" || name.hasPrefix("googledrive-")
        }
        let legacyRoots = ["GoogleDrive", "Google Drive"].map {
            volumes.appendingPathComponent($0, isDirectory: true)
        }

        var visited: Set<URL> = []
        return (fileProviderRoots + legacyRoots).compactMap { root in
            let folders = myDriveNames.map { root.appendingPathComponent($0, isDirectory: true) }
            guard let myDrive = folders.first(where: DriveTarget.isDirectory),
                  visited.insert(myDrive.resolvingSymlinksInPath()).inserted else { return nil }
            return DriveTarget(root: myDrive, useArchiveSubfolder: true)
        }
    }
}
