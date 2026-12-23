import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

private let drive = "/v1.0/me/drive"

private struct GraphItem: Decodable {
    struct Parent: Decodable { let id: String }
    struct File: Decodable { let hashes: Hashes? }
    struct Hashes: Decodable { let quickXorHash: String?; let sha1Hash: String? }
    let id: String
    let name: String
    let size: Int
    let file: File
    let parentReference: Parent?
    let webUrl: String?
}

extension CloudUploader {
    // https://learn.microsoft.com/en-us/graph/onedrive-sharepoint-appfolder
    func oneDrive(_ intent: Intent, _ http: UploadHTTP) async throws -> CloudReceipt {
        struct AppRoot: Decodable {
            struct Folder: Decodable {}
            struct Special: Decodable { let name: String }
            let id: String
            let folder: Folder
            let specialFolder: Special
        }
        let folder = try await http.api(drive + "/special/approot").decoded(AppRoot.self)
        guard folder.specialFolder.name == "approot", UploadHTTP.validID(folder.id) else {
            throw CloudFailure("无法确认 OneDrive 的应用专属文件夹，请检查访问权限。")
        }
        let parent = folder.id
        guard intent.parent == nil || intent.parent == parent else {
            throw CloudFailure("OneDrive 应用文件夹已变更，请检查原账号和目录。")
        }
        intent.parent = parent
        while true {
            let name = try graphName(intent.file, renamed: intent.renamed)
            let path = try drive + "/items/\(parent):/" + UploadHTTP.encoded(name)
            let wasUncertain = intent.unconfirmed
            if wasUncertain {
                let found = try await http.api(path + "?$select=id,name,size,file,parentReference,webUrl", allowed: [200, 404])
                if found.status == 200 { return try graphReceipt(found, intent, name, recovering: true) }
            }
            let response: UploadResponse
            if intent.file.data.isEmpty {
                // Unlike createUploadSession, PUT defaults to replace. The annotation belongs in the URL.
                // https://learn.microsoft.com/en-us/graph/api/resources/driveitem?view=graph-rest-1.0#instance-attributes
                intent.unconfirmed = true
                response = try await http.api(path + ":/content?@microsoft.graph.conflictBehavior=fail",
                                              method: "PUT", body: Data(),
                                              headers: ["Content-Type": intent.file.contentType, "Content-Length": "0"],
                                              allowed: [200, 201, 409])
            } else {
                response = try await graphUpload(intent, http, path, name)
            }
            if response.status != 409 { return try graphReceipt(response, intent, name, recovering: false) }
            guard response.serviceCode == "nameAlreadyExists" else {
                throw CloudFailure("OneDrive 文件状态已变化，请稍后重试。", retryable: true)
            }
            // A conflict after a lost response could be our own file becoming visible. Never create a second copy.
            if wasUncertain { throw CloudFailure("OneDrive 尚未确认原文件，请稍后重试。", retryable: true) }
            intent.unconfirmed = false
            intent.session = nil
            guard !intent.renamed else { throw CloudFailure("OneDrive 中已有同名文件，请更改文件名。") }
            intent.renamed = true
        }
    }

    // https://learn.microsoft.com/en-us/graph/api/driveitem-createuploadsession?view=graph-rest-1.0
    private func graphUpload(_ intent: Intent, _ http: UploadHTTP, _ path: String, _ name: String) async throws -> UploadResponse {
        struct Session: Decodable { let uploadUrl: String }
        let total = intent.file.data.count
        var offset = 0
        if let url = intent.session {
            let status = try await http.probe(url, total: total)
            if status.status == 200 {
                offset = try graphOffset(status, limit: intent.sentEnd)
            } else {
                intent.session = nil
            }
        }
        if intent.session == nil {
            let item = ["@microsoft.graph.conflictBehavior": "fail", "name": name]
            let created = try await http.api(path + ":/createUploadSession", method: "POST",
                                             body: UploadHTTP.json(["item": item]), headers: UploadHTTP.jsonHeaders,
                                             allowed: [200, 409])
            if created.status == 409 { return created }
            intent.session = try http.sessionURL(created.decoded(Session.self).uploadUrl)
        }
        guard let url = intent.session else { throw UploadResponse.unverified }
        while offset < total {
            intent.sentEnd = min(offset + UploadHTTP.chunkSize, total)
            if intent.sentEnd == total { intent.unconfirmed = true }
            let response = try await http.put(url, file: intent.file, range: offset..<intent.sentEnd)
            switch response.status {
            case 200, 201, 409: return response
            case 202:
                offset = try graphOffset(response, limit: intent.sentEnd)
                guard offset == intent.sentEnd && offset < total else {
                    throw CloudFailure("上传未完成，请重试。", retryable: true)
                }
            default:
                if response.status != 416 { intent.session = nil }
                throw CloudFailure("OneDrive 上传会话中断，请重试。", retryable: true)
            }
        }
        throw UploadResponse.unverified
    }

    private func graphOffset(_ response: UploadResponse, limit: Int) throws -> Int {
        struct Status: Decodable { let nextExpectedRanges: [String] }
        let ranges = try response.decoded(Status.self).nextExpectedRanges
        guard let range = ranges.first, let dash = range.firstIndex(of: "-"),
              let start = Int(range[..<dash]), (0...limit).contains(start) else { throw UploadResponse.unverified }
        return start
    }

    private func graphReceipt(_ response: UploadResponse, _ intent: Intent, _ name: String,
                              recovering: Bool) throws -> CloudReceipt {
        let item = try response.decoded(GraphItem.self)
        guard UploadHTTP.validID(item.id), item.id != intent.parent, item.name == name,
              item.size == intent.file.data.count, item.parentReference == nil || item.parentReference?.id == intent.parent else {
            throw UploadResponse.unverified
        }
        // Fresh responses may omit hashes. If present, they must agree, even on a 201.
        let hashes = item.file.hashes
        if recovering && item.parentReference?.id != intent.parent { throw UploadResponse.unverified }
        if recovering || hashes?.sha1Hash != nil || hashes?.quickXorHash != nil {
            guard hashes?.match(intent.file.data) == true else {
                throw CloudFailure("无法核实 OneDrive 中的文件内容。未覆盖或重复创建，请检查后重试。")
            }
        }
        let link = UploadHTTP.viewer(item.webUrl, provider: .oneDrive)
        return CloudReceipt(id: item.id, name: item.name, webURL: link)
    }
}

// https://learn.microsoft.com/en-us/graph/onedrive-addressing-driveitems
private func graphName(_ file: CloudFile, renamed: Bool) throws -> String {
    let invalid = CharacterSet(charactersIn: "\"*:<>?/\\|")
    var name = file.name.components(separatedBy: invalid).joined(separator: "_")
        .trimmingCharacters(in: .whitespacesAndNewlines)
    while name.last == "." { name.removeLast() }
    if name.isEmpty { name = "归档" }
    let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 } ?? name.endIndex
    let suffix = (renamed ? " (\(file.id.uuidString.lowercased()))" : "") + name[dot...]
    var stem = String(name[..<dot])
    while !stem.isEmpty && stem.utf16.count + suffix.utf16.count > 255 { stem.removeLast() }
    guard !stem.isEmpty else { throw CloudFailure("文件名过长，请缩短文件名。") }
    return stem + suffix
}

private extension GraphItem.Hashes {
    func match(_ bytes: Data) -> Bool {
        #if canImport(CryptoKit)
        if let hash = sha1Hash, !hash.isEmpty {
            return hash.lowercased() == Insecure.SHA1.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        }
        #endif
        // Only quickXorHash is available on both OneDrive account types. This is a content check, not authentication.
        // https://learn.microsoft.com/en-us/onedrive/developer/code-snippets/quickxorhash
        guard let expected = quickXorHash else { return false }
        var folds = [UInt8](repeating: 0, count: 160)
        bytes.withUnsafeBytes { raw in
            for i in raw.indices { folds[i % 160] ^= raw[i] }
        }
        var hash = [UInt8](repeating: 0, count: 20)
        for (index, byte) in folds.enumerated() {
            let bit = index * 11 % 160
            hash[bit / 8] ^= byte << (bit % 8)
            hash[(bit / 8 + 1) % 20] ^= byte >> (8 - bit % 8)
        }
        for i in 0..<8 { hash[12 + i] ^= UInt8(truncatingIfNeeded: bytes.count >> (8 * i)) }
        return Data(hash).base64EncodedString() == expected
    }
}
