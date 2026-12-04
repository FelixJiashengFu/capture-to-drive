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

    func testReleaseLeavesFilesOutsideASyncFolderAlone() throws {
        let folder = try temporaryFolder()
        let file = folder.appendingPathComponent("Screenshot-test.png")
        try Data([0x89, 0x50]).write(to: file)

        XCTAssertEqual(LocalCopy.release(["Screenshot-test.png", "missing.png"], in: folder), [])
        XCTAssertEqual(try Data(contentsOf: file), Data([0x89, 0x50]))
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

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: folder) }
        return folder
    }
}
