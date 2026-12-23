import XCTest

final class CloudChecksTests: XCTestCase {
    func testMemoryOnlyArchiveAndPerDestinationRecovery() async throws {
        try await verifyCloudArchive()
    }

    func testDesktopAuthorizationAndAccountBinding() async throws {
        try await verifyCloudAuth()
    }

    func testProviderProtocolsAndLostAcknowledgements() async throws {
        try await verifyCloudUpload()
    }
}
