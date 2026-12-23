import Foundation
import XCTest
@testable import CaptureCore

final class CaptureQueueTests: XCTestCase {
    func testPendingCaptureSurvivesReopenAndSubmitsWhenDriveReturns() async throws {
        let root = try temporaryFolder()
        let profile = root.appendingPathComponent("Profile")
        let myDrive = root.appendingPathComponent("My Drive")
        let target = DriveTarget(root: myDrive, useArchiveSubfolder: true)
        let pixels = Data([0x89, 0x50, 0x4E, 0x47])
        let original = CaptureQueue(profile: profile)

        let name = try await original.enqueue(pixels)
        let disconnected = try await original.submit(to: target)
        XCTAssertEqual(disconnected.remaining, 1)
        XCTAssertFalse(disconnected.available)
        XCTAssertFalse(FileManager.default.fileExists(atPath: myDrive.path))

        try FileManager.default.createDirectory(at: myDrive, withIntermediateDirectories: false)
        let reopened = CaptureQueue(profile: profile)
        let submitted = try await reopened.submit(to: target)
        XCTAssertTrue(submitted.available)
        XCTAssertEqual(submitted.remaining, 0)
        XCTAssertEqual(submitted.submitted, [name])
        XCTAssertEqual(try Data(contentsOf: target.folder.appendingPathComponent(name)), pixels)

        let next = try await reopened.enqueue(pixels)
        let second = try await reopened.submit(to: target)
        XCTAssertNotEqual(next, name)
        XCTAssertEqual(second.submitted, [next])
        XCTAssertEqual(second.remaining, 0)
    }

    func testRetryNeverOverwritesADifferentExistingFile() async throws {
        let root = try temporaryFolder()
        let output = root.appendingPathComponent("Destination")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let target = DriveTarget(root: output, useArchiveSubfolder: false)
        let queue = CaptureQueue(profile: root.appendingPathComponent("Profile"))
        let capture = Data([1, 2, 3])
        let name = try await queue.enqueue(capture)
        let destination = output.appendingPathComponent(name)
        let other = Data([4, 5, 6])
        try other.write(to: destination)

        let conflicted = try await queue.submit(to: target)
        XCTAssertEqual(conflicted.problem, .nameConflict)
        XCTAssertEqual(conflicted.remaining, 1)
        XCTAssertEqual(try Data(contentsOf: destination), other)

        try capture.write(to: destination)
        let alreadyCopied = try await queue.submit(to: target)
        XCTAssertNil(alreadyCopied.problem)
        XCTAssertEqual(alreadyCopied.remaining, 0)
        XCTAssertEqual(alreadyCopied.submitted, [name])
    }

    func testCopiedFileSurvivesReopenWithItsNameAndBytes() async throws {
        let root = try temporaryFolder()
        let profile = root.appendingPathComponent("Profile")
        let output = root.appendingPathComponent("Drive")
        let target = DriveTarget(root: output, useArchiveSubfolder: false)
        let source = root.appendingPathComponent("实验资料.zip")
        let bytes = Data([0x50, 0x4B, 0x03, 0x04, 0x00])
        try bytes.write(to: source)

        let queue = CaptureQueue(profile: profile)
        let queued = await queue.enqueue(files: [source, root])
        XCTAssertEqual(queued.saved, [source.lastPathComponent])
        XCTAssertEqual(queued.failed, [root])
        let disconnected = try await queue.submit(to: target)
        XCTAssertEqual(disconnected.remaining, 1)
        try FileManager.default.removeItem(at: source)

        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let reopened = CaptureQueue(profile: profile)
        let submitted = try await reopened.submit(to: target)
        XCTAssertEqual(submitted.submitted, [source.lastPathComponent])
        XCTAssertEqual(submitted.remaining, 0)
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(source.lastPathComponent)), bytes)
    }

    func testFolderModeRejectsReplacedPreviewButRetriesMissingFile() async throws {
        let root = try temporaryFolder()
        let queue = CaptureQueue(profile: root.appendingPathComponent("Profile"))
        let source = root.appendingPathComponent("changed.txt")
        let missing = root.appendingPathComponent("offline.txt")
        try Data([1]).write(to: source)
        let previews = [CloudSource(source), CloudSource(missing)]
        try Data([2]).write(to: source, options: .atomic)
        let initial = await queue.enqueue(previews: previews)
        XCTAssertEqual(initial.failed, [source, missing])
        XCTAssertTrue(initial.saved.isEmpty)
        try Data([3]).write(to: missing)
        let retry = await queue.enqueue(previews: previews)
        XCTAssertEqual(retry.failed, [source])
        XCTAssertEqual(retry.saved, [missing.lastPathComponent])
        let pending = try await queue.pendingCount()
        XCTAssertEqual(pending, 1)
    }

    func testCopiedFileWithADifferentSameNameIsArchivedSeparately() async throws {
        let root = try temporaryFolder()
        let output = root.appendingPathComponent("Drive")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let source = root.appendingPathComponent("notes.txt")
        let existing = output.appendingPathComponent(source.lastPathComponent)
        try Data([1]).write(to: existing)
        try Data([2]).write(to: source)
        let queue = CaptureQueue(profile: root.appendingPathComponent("Profile"))
        let queued = await queue.enqueue(files: [source])
        XCTAssertTrue(queued.failed.isEmpty)

        let submitted = try await queue.submit(to: DriveTarget(root: output, useArchiveSubfolder: false))
        let name = try XCTUnwrap(submitted.submitted.first)
        XCTAssertNotEqual(name, source.lastPathComponent)
        XCTAssertTrue(name.hasSuffix(".txt"))
        XCTAssertEqual(try Data(contentsOf: existing), Data([1]))
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(name)), Data([2]))
        XCTAssertEqual(submitted.remaining, 0)
    }

    func testInvalidAndConflictingQueueEntriesDoNotBlockOtherSubmissions() async throws {
        let root = try temporaryFolder()
        let profile = root.appendingPathComponent("Profile")
        let pending = profile.appendingPathComponent("Pending")
        let output = root.appendingPathComponent("Drive")
        let bad = pending.appendingPathComponent("File-2000-01-01_000000-broken")
        let conflict = "Screenshot-2000-01-01_000001-conflict.png"
        let valid = "Screenshot-2000-01-01_000002-valid.png"
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        try Data([1]).write(to: pending.appendingPathComponent(conflict))
        try Data([2]).write(to: output.appendingPathComponent(conflict))
        try Data([3]).write(to: pending.appendingPathComponent(valid))

        let queue = CaptureQueue(profile: profile)
        let report = try await queue.submit(to: DriveTarget(root: output, useArchiveSubfolder: false))

        XCTAssertEqual(report.submitted, [valid])
        XCTAssertEqual(report.remaining, 2)
        XCTAssertEqual(report.unreadable, 1)
        XCTAssertEqual(report.problem, .nameConflict)
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(conflict)), Data([2]))
        XCTAssertEqual(try Data(contentsOf: pending.appendingPathComponent(conflict)), Data([1]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bad.path))
        XCTAssertEqual(try Data(contentsOf: output.appendingPathComponent(valid)), Data([3]))
    }

    func testApplicationDataCannotBeChosenAsADestination() async throws {
        let root = try temporaryFolder()
        let profile = root.appendingPathComponent("Profile")
        let queue = CaptureQueue(profile: profile)
        let png = Data([1, 2, 3])
        let name = try await queue.enqueue(png)
        let pending = profile.appendingPathComponent("Pending")
        let alias = root.appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: pending)

        for path in [profile, pending, alias] {
            let target = DriveTarget(root: path, useArchiveSubfolder: false)
            XCTAssertFalse(queue.permitsDestination(target))
            let report = try await queue.submit(to: target)
            XCTAssertEqual(report.problem, .invalidDestination)
            XCTAssertEqual(report.remaining, 1)
            XCTAssertFalse(report.available)
        }
        let sibling = root.appendingPathComponent("ProfileBackup")
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: false)
        for path in [root, sibling] {
            XCTAssertTrue(queue.permitsDestination(DriveTarget(root: path, useArchiveSubfolder: false)))
        }
        XCTAssertEqual(try Data(contentsOf: pending.appendingPathComponent(name)), png)
    }

    func testDestinationLinkToQueuedScreenshotIsNotAnExistingCopy() async throws {
        let root = try temporaryFolder()
        let profile = root.appendingPathComponent("Profile")
        let output = root.appendingPathComponent("Drive")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let queue = CaptureQueue(profile: profile)
        let png = Data([1, 2, 3])
        let name = try await queue.enqueue(png)
        let staged = profile.appendingPathComponent("Pending").appendingPathComponent(name)
        try FileManager.default.createSymbolicLink(at: output.appendingPathComponent(name), withDestinationURL: staged)

        let report = try await queue.submit(to: DriveTarget(root: output, useArchiveSubfolder: false))
        XCTAssertEqual(report.problem, .nameConflict)
        XCTAssertEqual(report.remaining, 1)
        XCTAssertEqual(try Data(contentsOf: staged), png)
    }

    func testRetryRecognizesPreviouslyPublishedSuffixedCopy() async throws {
        let root = try temporaryFolder()
        let profile = root.appendingPathComponent("Profile")
        let output = root.appendingPathComponent("Drive")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        let source = root.appendingPathComponent("notes.txt")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: source)
        let queue = CaptureQueue(profile: profile)
        let enqueued = await queue.enqueue(files: [source])
        XCTAssertTrue(enqueued.failed.isEmpty)
        let entries = try FileManager.default.contentsOfDirectory(atPath: profile.appendingPathComponent("Pending").path)
        let first = try XCTUnwrap(entries.first)
        let published = "notes (\(first.suffix(12))).txt"
        try bytes.write(to: output.appendingPathComponent(published))

        let report = try await queue.submit(to: DriveTarget(root: output, useArchiveSubfolder: false))
        XCTAssertEqual(report.submitted, [published])
        XCTAssertEqual(report.remaining, 0)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [published])
    }

    func testAutomaticArchiveDirectoryRejectsAnExistingSymlink() async throws {
        let root = try temporaryFolder()
        let drive = root.appendingPathComponent("My Drive")
        let external = root.appendingPathComponent("Other Folder")
        for folder in [drive, external] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        let target = DriveTarget(root: drive, useArchiveSubfolder: true)
        try FileManager.default.createSymbolicLink(at: target.folder, withDestinationURL: external)
        let profile = root.appendingPathComponent("Profile")
        let queue = CaptureQueue(profile: profile)
        let bytes = Data([1, 2, 3])
        let name = try await queue.enqueue(bytes)

        let report = try await queue.submit(to: target)

        XCTAssertEqual(report.problem, .invalidDestination)
        XCTAssertEqual(report.remaining, 1)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: external.path).isEmpty)
        XCTAssertEqual(try Data(contentsOf: profile.appendingPathComponent("Pending").appendingPathComponent(name)), bytes)
    }

    func testMalformedFileRecordsKeepTheirContentsAndDoNotBlockValidFiles() async throws {
        let root = try temporaryFolder()
        let queue = CaptureQueue(profile: root)
        let pending = root.appendingPathComponent("Pending")
        let output = try temporaryFolder()
        let valid = try await queue.enqueue(Data([1]))
        let extra = pending.appendingPathComponent("File-extra")
        let oversized = pending.appendingPathComponent("File-oversized")
        for record in [extra, oversized] {
            try FileManager.default.createDirectory(at: record, withIntermediateDirectories: false)
            try Data([2]).write(to: record.appendingPathComponent("payload"))
        }
        try Data("notes.txt".utf8).write(to: extra.appendingPathComponent("name"))
        let backup = extra.appendingPathComponent("previous-version.txt")
        try Data([3]).write(to: backup)
        try Data(repeating: 65, count: 4096).write(to: oversized.appendingPathComponent("name"))

        let report = try await queue.submit(to: DriveTarget(root: output, useArchiveSubfolder: false))
        XCTAssertEqual(report.submitted, [valid])
        XCTAssertEqual(report.unreadable, 2)
        XCTAssertEqual(report.remaining, 2)
        XCTAssertEqual(try Data(contentsOf: backup), Data([3]))
        XCTAssertEqual(try Data(contentsOf: extra.appendingPathComponent("payload")), Data([2]))
        XCTAssertEqual(try Data(contentsOf: oversized.appendingPathComponent("payload")), Data([2]))
    }

    func testReopenCleansOnlyRecognizableRetiredFileRecords() async throws {
        let root = try temporaryFolder()
        let pending = root.appendingPathComponent("Pending")
        let record = pending.appendingPathComponent(".CaptureToDrive-\(UUID().uuidString).submitted")
        let partial = pending.appendingPathComponent(".CaptureToDrive-\(UUID().uuidString).submitted")
        let unexpected = pending.appendingPathComponent(".CaptureToDrive-\(UUID().uuidString).submitted")
        let unrelated = pending.appendingPathComponent(".CaptureToDrive-private.submitted")
        let link = pending.appendingPathComponent(".CaptureToDrive-\(UUID().uuidString).submitted")
        let external = try temporaryFolder()
        for folder in [record, partial, unexpected, unrelated, external] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("notes.txt".utf8).write(to: folder.appendingPathComponent("name"))
        }
        try Data([1]).write(to: record.appendingPathComponent("payload"))
        try Data([1]).write(to: record.appendingPathComponent(".DS_Store"))
        let otherData = unexpected.appendingPathComponent("user-file")
        try Data([2]).write(to: otherData)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: external)

        let report = try await CaptureQueue(profile: root).submit(to: nil)
        XCTAssertEqual(report.remaining, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: record.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial.path))
        XCTAssertEqual(try Data(contentsOf: otherData), Data([2]))
        for folder in [unexpected, unrelated, link, external] {
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("name")), Data("notes.txt".utf8))
        }
    }

    func testDiscoveryFindsFileProviderAndLegacyMounts() throws {
        let root = try temporaryFolder()
        let cloud = root.appendingPathComponent("CloudStorage")
        let volumes = root.appendingPathComponent("Volumes")
        let modern = cloud.appendingPathComponent("GoogleDrive-test@example.invalid/My Drive")
        let legacy = volumes.appendingPathComponent("GoogleDrive/我的云端硬盘")
        let unrelated = cloud.appendingPathComponent("OneDrive-Test/My Drive")
        for url in [modern, legacy, unrelated] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }

        let found = DriveDiscovery.find(cloudStorage: cloud, volumes: volumes)
        XCTAssertEqual(Set(found.map { $0.root.path }), Set([modern.path, legacy.path]))
        XCTAssertTrue(found.allSatisfy { $0.folder.lastPathComponent == "截图归档" })
    }

    func testSyncSuggestionsAreSpecificToTheChosenDestination() throws {
        let home = try temporaryFolder()
        let volumes = home.appendingPathComponent("Volumes")
        let baidu = home.appendingPathComponent("Library/CloudStorage/BaiduNetdisk-account")
        let ali = volumes.appendingPathComponent("阿里云盘")
        let weiyun = home.appendingPathComponent("微云同步盘")
        let unrelated = home.appendingPathComponent("BaiduNetdiskDownload")
        for folder in [baidu, ali, weiyun, unrelated] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent("百度网盘"), withDestinationURL: baidu)
        try Data([1]).write(to: home.appendingPathComponent("Weiyun"))
        // Enumerated paths may start with /private/var while the test fixture uses /var.
        // Compare device and inode, keeping the exact count and rejecting links in place of the directory.
        func identity(_ url: URL) throws -> [NSNumber] {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attributes[.type] as? FileAttributeType, .typeDirectory)
            return [try XCTUnwrap(attributes[.systemNumber] as? NSNumber),
                    try XCTUnwrap(attributes[.systemFileNumber] as? NSNumber)]
        }
        for (mode, expected) in [(CloudDestination.baiduPan, baidu), (.aliPan, ali), (.weiyun, weiyun)] {
            let matches = DriveDiscovery.suggestions(for: mode, home: home, volumes: volumes)
            XCTAssertEqual(try matches.map(identity), [try identity(expected)])
        }
        XCTAssertTrue(DriveDiscovery.suggestions(for: .folder, home: home, volumes: volumes).isEmpty)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }
}
