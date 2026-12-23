import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

private let files = "/drive/v3/files"
private let fields = "id,name,mimeType,parents,size,appProperties,trashed,sha256Checksum,webViewLink"
private let folderType = "application/vnd.google-apps.folder"
private let folderMark = ["captureToDrive": "archive-v1"]

private struct DriveItem: Decodable {
    let id: String
    let name: String
    let mimeType: String
    let trashed: Bool
    let appProperties: [String: String]?
    let parents: [String]?
    let size: String?
    let sha256Checksum: String?
    let webViewLink: String?

    var isArchive: Bool {
        UploadHTTP.validID(id) && name == "截图归档" && mimeType == folderType && !trashed &&
        appProperties?["captureToDrive"] == folderMark["captureToDrive"]
    }
}

extension CloudUploader {
    // Private appProperties, not the display name, identify the destination.
    // https://developers.google.com/workspace/drive/api/guides/search-files
    private func archiveFolder(_ intent: Intent, _ http: UploadHTTP) async throws -> String {
        struct Page: Decodable {
            let files: [DriveItem]
            let nextPageToken: String?
            let incompleteSearch: Bool?
        }
        let query = "'root' in parents and trashed = false and mimeType = '\(folderType)' and name = '截图归档' " +
            "and appProperties has { key='captureToDrive' and value='archive-v1' }"
        let search = files + "?spaces=drive&orderBy=createdTime&fields=nextPageToken,incompleteSearch,files(\(fields))"
        let path = try search + "&q=" + UploadHTTP.encoded(query)
        var pagePath = path
        var pages = Set<String>()
        while true {
            let page = try await http.api(pagePath).decoded(Page.self)
            guard page.incompleteSearch != true else {
                throw CloudFailure("暂时无法确认 Google Drive 归档文件夹，请稍后重试。", retryable: true)
            }
            for folder in page.files where folder.isArchive {
                if intent.parent == nil || intent.parent == folder.id { return folder.id }
            }
            guard let next = page.nextPageToken, !next.isEmpty else { break }
            guard pages.count < 50, pages.insert(next).inserted else { throw UploadResponse.unverified }
            pagePath = try path + "&pageToken=" + UploadHTTP.encoded(next)
        }
        guard intent.parent == nil else { throw CloudFailure("原 Google Drive 归档目录已变更，请检查后重试。") }
        if intent.newFolderID == nil { intent.newFolderID = try await reserveID(http) }
        guard let id = intent.newFolderID else { throw UploadResponse.unverified }
        let metadata = try UploadHTTP.json(["id": id, "name": "截图归档", "parents": ["root"],
                                            "mimeType": folderType, "appProperties": folderMark])
        let folder = try await http.api(files + "?fields=" + fields, method: "POST", body: metadata,
                                        headers: UploadHTTP.jsonHeaders, allowed: [200, 201]).decoded(DriveItem.self)
        guard folder.isArchive, folder.id == id else { throw UploadResponse.unverified }
        return folder.id
    }

    private func reserveID(_ http: UploadHTTP) async throws -> String {
        struct Generated: Decodable { let ids: [String] }
        let result = try await http.api(files + "/generateIds?count=1&space=drive").decoded(Generated.self)
        guard result.ids.count == 1, let id = result.ids.first, UploadHTTP.validID(id) else {
            throw UploadResponse.unverified
        }
        return id
    }

    private func lookupGoogle(_ intent: Intent, _ http: UploadHTTP) async throws -> CloudReceipt? {
        guard let id = intent.googleID else { return nil }
        let found = try await http.api(files + "/\(id)?fields=" + fields, allowed: [200, 404])
        return found.status == 200 ? try googleReceipt(found, intent) : nil
    }

    // https://developers.google.com/workspace/drive/api/guides/create-file
    // Keep the pre-generated ID even if the last request times out. A repeated create cannot overwrite.
    func google(_ intent: Intent, _ http: UploadHTTP) async throws -> CloudReceipt {
        if let found = try await lookupGoogle(intent, http) { return found }
        let parent = try await archiveFolder(intent, http)
        intent.parent = parent
        if intent.googleID == nil { intent.googleID = try await reserveID(http) }
        guard let id = intent.googleID, id != parent else { throw UploadResponse.unverified }
        let file = intent.file
        let metadata = try UploadHTTP.json(["name": file.name, "mimeType": file.contentType, "id": id,
                                            "parents": [parent], "appProperties": ["captureId": file.id.uuidString.lowercased()]])
        let response: UploadResponse
        if file.data.isEmpty {
            response = try await http.api(files + "?fields=" + fields, method: "POST", body: metadata,
                                          headers: UploadHTTP.jsonHeaders, allowed: [200, 201, 409])
        } else {
            response = try await uploadGoogleBytes(intent, http, metadata)
        }
        if response.status == 409 {
            intent.session = nil
            if let found = try await lookupGoogle(intent, http) { return found }
            throw CloudFailure("Google Drive 尚未确认文件，请稍后重试。", retryable: true)
        }
        return try googleReceipt(response, intent)
    }

    // https://developers.google.com/workspace/drive/api/guides/manage-uploads#resumable
    private func uploadGoogleBytes(_ intent: Intent, _ http: UploadHTTP, _ metadata: Data) async throws -> UploadResponse {
        let file = intent.file
        let total = file.data.count
        var offset = 0
        if let url = intent.session {
            let probe = try await http.probe(url, total: total)
            switch probe.status {
            case 200, 201: return probe
            case 404, 410: intent.session = nil
            default: offset = try googleOffset(probe, limit: intent.sentEnd)
            }
        }
        if intent.session == nil {
            var headers = UploadHTTP.jsonHeaders
            headers["X-Upload-Content-Type"] = file.contentType
            headers["X-Upload-Content-Length"] = String(total)
            let path = "/upload" + files + "?uploadType=resumable&fields=" + fields
            let created = try await http.api(path, method: "POST", body: metadata, headers: headers, allowed: [200, 409])
            if created.status == 409 { return created }
            intent.session = try http.sessionURL(created.location)
            intent.sentEnd = 0
        }
        guard let url = intent.session else { throw UploadResponse.unverified }
        while offset < total {
            intent.sentEnd = min(offset + UploadHTTP.chunkSize, total)
            let response = try await http.put(url, file: file, range: offset..<intent.sentEnd)
            switch response.status {
            case 200, 201, 409: return response
            case 404, 410:
                intent.session = nil
                throw CloudFailure("上传会话已失效，请重试。", retryable: true)
            default:
                offset = try googleOffset(response, limit: intent.sentEnd)
                guard offset == intent.sentEnd && offset < total else {
                    throw CloudFailure("上传未完成，请重试。", retryable: true)
                }
            }
        }
        throw UploadResponse.unverified
    }

    private func googleOffset(_ response: UploadResponse, limit: Int) throws -> Int {
        guard let range = response.range else { return 0 }
        guard range.hasPrefix("bytes=0-"), let last = Int(range.dropFirst(8)), (0..<limit).contains(last) else {
            throw UploadResponse.unverified
        }
        return last + 1
    }

    private func googleReceipt(_ response: UploadResponse, _ intent: Intent) throws -> CloudReceipt {
        let item = try response.decoded(DriveItem.self)
        let file = intent.file
        guard let parent = intent.parent, item.parents == [parent], item.id == intent.googleID,
              item.name == file.name, item.size == String(file.data.count), !item.trashed, item.mimeType != folderType,
              item.appProperties?["captureId"] == file.id.uuidString.lowercased() else { throw UploadResponse.unverified }
        if let checksum = item.sha256Checksum {
            #if canImport(CryptoKit)
            let actual = SHA256.hash(data: file.data).map { String(format: "%02x", $0) }.joined()
            guard checksum.lowercased() == actual else { throw UploadResponse.unverified }
            #else
            throw UploadResponse.unverified
            #endif
        }
        let link = UploadHTTP.viewer(item.webViewLink, provider: .google)
        return CloudReceipt(id: item.id, name: item.name, webURL: link)
    }
}
