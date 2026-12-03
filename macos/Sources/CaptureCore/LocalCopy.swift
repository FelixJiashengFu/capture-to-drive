import Foundation

/// Frees the Mac's copy of screenshots that the sync app has already uploaded, so they stay online only.
public enum LocalCopy {
    /// Returns the names that still have to wait, because their upload has not finished yet.
    /// Files that are gone, or that live in a folder no sync app manages, need nothing and are dropped.
    public static func release(_ names: [String], in folder: URL) -> [String] {
        names.filter { name in
            let file = folder.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: file.path),
                  let values = try? file.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemIsUploadedKey]),
                  values.isUbiquitousItem == true else { return false }
            guard values.ubiquitousItemIsUploaded == true else { return true }
            return (try? FileManager.default.evictUbiquitousItem(at: file)) == nil
        }
    }
}
