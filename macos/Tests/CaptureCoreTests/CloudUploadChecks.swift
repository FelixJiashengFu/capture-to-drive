import Foundation
@testable import CaptureCore

func verifyCloudUpload() async throws {
    let google = CloudAccount(provider: .google, id: "account-g", label: "G")
    let one = CloudAccount(provider: .oneDrive, id: "account-m", label: "M")
    let file = CloudFile(name: "截图 #1.png", contentType: "image/png", data: Data([0, 1, 255]))
    for service in [google, one] {
        let denied = CloudUploader { request in
            precondition(request.url?.scheme == "https")
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only")
            return UploadResponse(401, data: Data("secret-error-body".utf8))
        }
        for token in ["", "bad\r\nheader", "test-only"] {
            do {
                _ = try await denied.upload(file, to: service, token: token)
                preconditionFailure("An invalid credential must not succeed")
            } catch let error as CloudFailure {
                precondition(error.requiresLogin && !error.retryable)
                precondition(!error.message.contains("secret") && !error.message.contains("test-only"))
            }
        }
    }

    // Scripted at the HTTP boundary; nil simulates a lost response. No URLSession is created.
    actor Tape {
        private let replies: [UploadResponse?]
        private var seen: [UploadRequest] = []

        init(_ replies: [UploadResponse?]) { self.replies = replies }

        func reply(_ request: UploadRequest) throws -> UploadResponse {
            precondition(seen.count < replies.count, "Unexpected extra HTTP request")
            seen.append(request)
            guard let response = replies[seen.count - 1] else { throw URLError(.networkConnectionLost) }
            return response
        }

        func requests() -> [UploadRequest] {
            precondition(seen.count == replies.count, "Not all expected requests were sent")
            return seen
        }
    }

    func client(_ tape: Tape) -> CloudUploader { CloudUploader { try await tape.reply($0) } }
    func json(_ value: [String: Any], _ status: Int = 200) throws -> UploadResponse {
        try UploadResponse(status, data: JSONSerialization.data(withJSONObject: value))
    }
    func body(_ request: UploadRequest) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
    }
    func failure(_ uploader: CloudUploader, _ service: CloudAccount, _ item: CloudFile,
                 retryable: Bool = false, login: Bool = false) async throws {
        do {
            _ = try await uploader.upload(item, to: service, token: "simulated")
            preconditionFailure("An incomplete or invalid upload must not succeed")
        } catch let error as CloudFailure {
            precondition(error.requiresLogin == login && error.retryable == retryable)
            precondition(!error.message.contains("secret") && !error.message.contains("simulated"))
        }
    }

    let mark = ["captureToDrive": "archive-v1"]
    let folder: [String: Any] = ["id": "archive", "name": "截图归档", "appProperties": mark,
                                 "mimeType": "application/vnd.google-apps.folder", "trashed": false]
    let folders = try json(["files": [folder]])
    let generated = try json(["ids": ["reserved"]])
    func driveItem(_ item: CloudFile) -> [String: Any] {
        ["id": "reserved", "name": item.name, "parents": ["archive"], "size": String(item.data.count),
         "trashed": false, "mimeType": item.contentType, "appProperties": ["captureId": item.id.uuidString.lowercased()],
         "webViewLink": "https://drive.google.com/file/d/reserved/view"]
    }
    let empty = CloudFile(name: "空白.txt", contentType: "application/octet-stream", data: Data())
    do {
        var unmarked = folder
        unmarked["id"] = "wrong"
        unmarked["appProperties"] = nil
        let archiveID = try json(["ids": ["archive"]])
        let tape = Tape([try json(["files": [unmarked]]), archiveID, try json(folder), generated, try json(driveItem(empty), 201)])
        let receipt = try await client(tape).upload(empty, to: google, token: "test")
        precondition(receipt.id == "reserved" && receipt.name == empty.name && receipt.webURL?.host == "drive.google.com")
        let requests = await tape.requests()
        precondition(requests.allSatisfy { $0.url?.host == "www.googleapis.com" })
        let query = requests[0].url!.query!.removingPercentEncoding!
        precondition(requests[0].httpMethod == "GET" && query.contains("'root' in parents"))
        precondition(query.contains("appProperties") && query.contains("archive-v1") && query.contains("trashed = false"))
        precondition(query.contains("incompleteSearch") && query.contains("orderBy=createdTime"))
        let created = try body(requests[2])
        precondition(created["parents"] as? [String] == ["root"] && created["appProperties"] as? [String: String] == mark)
        precondition(created["id"] as? String == "archive")
        precondition(requests[3].url!.path == "/drive/v3/files/generateIds")
        let metadata = try body(requests[4])
        precondition(requests[4].httpMethod == "POST" && requests[4].url!.path == "/drive/v3/files")
        precondition(metadata["id"] as? String == "reserved" && metadata["parents"] as? [String] == ["archive"])
        precondition(metadata["appProperties"] as? [String: String] == ["captureId": empty.id.uuidString.lowercased()])
    }

    // 5 MiB is a multiple of both 256 KiB (Drive) and 320 KiB (Graph).
    let chunk = 5 * 1024 * 1024
    let large = CloudFile(name: "归档 #1.png", contentType: "image/png",
                          data: Data(repeating: 27, count: chunk) + file.data)
    let googleURL = "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&upload_id=secret"
    let session = UploadResponse(200, location: googleURL)
    let accepted = UploadResponse(308, range: "bytes=0-\(chunk - 1)")
    do {
        let final = try json(driveItem(large))
        let tape = Tape([folders, generated, session, accepted, nil, final])
        let upload = client(tape)
        try await failure(upload, google, large, retryable: true)
        let receipt = try await upload.upload(large, to: google, token: "renewed")
        precondition(receipt.id == "reserved")
        _ = try await upload.upload(large, to: google, token: "renewed")
        let requests = await tape.requests()
        precondition(requests[2].httpMethod == "POST" && requests[2].url?.path == "/upload/drive/v3/files")
        precondition(requests[2].url!.query!.contains("uploadType=resumable"))
        precondition(requests[2].value(forHTTPHeaderField: "X-Upload-Content-Type") == large.contentType)
        precondition(requests[2].value(forHTTPHeaderField: "X-Upload-Content-Length") == String(large.data.count))
        precondition(requests[3].url?.absoluteString == googleURL && requests[3].httpMethod == "PUT")
        precondition(requests[3].value(forHTTPHeaderField: "Content-Range") == "bytes 0-\(chunk-1)/\(chunk+3)")
        precondition(requests[4].value(forHTTPHeaderField: "Content-Range") == "bytes \(chunk)-\(chunk+2)/\(chunk+3)")
        precondition(requests[3].value(forHTTPHeaderField: "Authorization") == nil)
        precondition(requests[3].httpBody! + requests[4].httpBody! == large.data)
        precondition(requests[5].httpMethod == "GET" && requests[5].url?.path == "/drive/v3/files/reserved")
        precondition(requests[5].value(forHTTPHeaderField: "Authorization") == "Bearer renewed")
    }
    do {
        let tape = Tape([folders, generated, session, nil, UploadResponse(404), folders, accepted, try json(driveItem(large))])
        let upload = client(tape)
        try await failure(upload, google, large, retryable: true)
        _ = try await upload.upload(large, to: google, token: "renewed")
        let requests = await tape.requests()
        precondition(requests[6].httpMethod == "PUT" && requests[6].httpBody?.isEmpty == true)
        precondition(requests[6].value(forHTTPHeaderField: "Content-Range") == "bytes */\(chunk + 3)")
        precondition(requests[7].httpBody == file.data)
    }
    do {
        let tape = Tape([folders, generated, session, nil, UploadResponse(404), folders, UploadResponse(404), session,
                         try json(driveItem(file), 201)])
        let upload = client(tape)
        try await failure(upload, google, file, retryable: true)
        _ = try await upload.upload(file, to: google, token: "renewed")
        let requests = await tape.requests()
        let replacement = try body(requests[7])
        precondition(replacement["id"] as? String == "reserved" && requests[8].httpBody == file.data)
    }
    for wrong in ["http://www.googleapis.com/upload/drive/v3/files", "https://www.googleapis.com.attacker.invalid/u",
                  "https://me@www.googleapis.com/upload/drive/v3/files", "https://www.googleapis.com/not-upload"] {
        try await failure(client(Tape([folders, generated, UploadResponse(200, location: wrong)])), google, file)
    }
    for key in ["id", "parents", "size", "appProperties", "name", "trashed"] {
        var incomplete = driveItem(file)
        incomplete[key] = nil
        try await failure(client(Tape([folders, generated, session, try json(incomplete)])), google, file)
    }
    try await failure(client(Tape([folders, generated, session, try json(driveItem(file), 202)])), google, file)
    // The name, size and capture ID can all be correct even when the content is wrong.
    do {
        var metadata = driveItem(file)
        metadata["sha256Checksum"] = String(repeating: "0", count: 64)
        try await failure(client(Tape([folders, generated, session, try json(metadata)])), google, file)
        #if canImport(CryptoKit)
        metadata["sha256Checksum"] = "26a66b061e8f48f39927c312f25293959729eee95978e2892d49d3512a5cc092"
        let tape = Tape([folders, generated, session, try json(metadata)])
        _ = try await client(tape).upload(file, to: google, token: "test")
        let requests = await tape.requests()
        precondition(requests[2].url?.query?.contains("sha256Checksum") == true)
        #endif
    }

    let appRoot = try json(["id": "folder!123", "folder": [:], "specialFolder": ["name": "approot"]])
    let conflict = try json(["error": ["code": "nameAlreadyExists"]], 409)
    func graphItem(_ item: CloudFile, name: String? = nil, hash: String? = nil) -> [String: Any] {
        let hashes = hash.map { ["quickXorHash": $0] } ?? [:]
        return ["id": "one!123", "name": name ?? item.name, "size": item.data.count, "file": ["hashes": hashes],
                "parentReference": ["id": "folder!123"], "webUrl": "https://example-my.sharepoint.com/my/document"]
    }
    do {
        let renamed = "空白 (\(empty.id.uuidString.lowercased())).txt"
        let tape = Tape([appRoot, conflict, try json(graphItem(empty, name: renamed), 201)])
        let receipt = try await client(tape).upload(empty, to: one, token: "test")
        precondition(receipt.name == renamed && receipt.id == "one!123")
        let requests = await tape.requests()
        precondition(requests[0].url?.path == "/v1.0/me/drive/special/approot")
        precondition(requests.allSatisfy { $0.url?.host == "graph.microsoft.com" })
        for (request, name) in zip(requests.dropFirst(), [empty.name, renamed]) {
            precondition(request.httpMethod == "PUT" && request.httpBody?.isEmpty == true)
            precondition(request.url?.path == "/v1.0/me/drive/items/folder!123:/\(name):/content")
            precondition(request.url?.query?.removingPercentEncoding == "@microsoft.graph.conflictBehavior=fail")
        }
    }
    do {
        let tape = Tape([appRoot, nil, appRoot, try json(graphItem(empty, hash: "AAAAAAAAAAAAAAAAAAAAAAAAAAA="))])
        let upload = client(tape)
        try await failure(upload, one, empty, retryable: true)
        _ = try await upload.upload(empty, to: one, token: "test")
        let requests = await tape.requests()
        precondition(requests.last?.httpMethod == "GET" && requests.last?.url?.path.hasSuffix(empty.name) == true)
    }
    try await failure(client(Tape([try json(["id": "other", "folder": [:]])])), one, empty)
    try await failure(client(Tape([appRoot, conflict, conflict])), one, empty)

    let graphURL = "https://sn3302.up.1drv.com/up/id?sig=secret"
    let graphSession = try json(["uploadUrl": graphURL])
    let progress = try json(["nextExpectedRanges": ["\(chunk)-"]], 202)
    do {
        let wrong = try json(graphItem(file, hash: "AAAAAAAAAAAAAAAAAAAAAAAAAAA="), 201)
        try await failure(client(Tape([appRoot, graphSession, wrong])), one, file)
        let correct = try json(graphItem(file, hash: "AAjAPwAAAAAAAAAAAwAAAAAAAAA="), 201)
        _ = try await client(Tape([appRoot, graphSession, correct])).upload(file, to: one, token: "test")
    }
    do {
        let tape = Tape([appRoot, graphSession, progress, try json(graphItem(large), 201)])
        let receipt = try await client(tape).upload(large, to: one, token: "test")
        precondition(receipt.name == large.name && receipt.webURL?.host == "example-my.sharepoint.com")
        let requests = await tape.requests()
        let create = requests[1]
        precondition(create.httpMethod == "POST" && create.url?.host == "graph.microsoft.com")
        precondition(create.url?.path == "/v1.0/me/drive/items/folder!123:/\(large.name):/createUploadSession")
        precondition(create.url!.absoluteString.contains("%20%23") && create.url?.fragment == nil)
        let info = try body(create)["item"] as? [String: String]
        precondition(info?["@microsoft.graph.conflictBehavior"] == "fail" && info?["name"] == large.name)
        for request in requests.suffix(2) {
            precondition(request.httpMethod == "PUT" && request.url?.absoluteString == graphURL)
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            precondition(request.value(forHTTPHeaderField: "Content-Length") == String(request.httpBody!.count))
        }
        precondition(requests[2].value(forHTTPHeaderField: "Content-Range") == "bytes 0-\(chunk-1)/\(chunk+3)")
        precondition(requests[3].value(forHTTPHeaderField: "Content-Range") == "bytes \(chunk)-\(chunk+2)/\(chunk+3)")
        precondition(requests[2].httpBody! + requests[3].httpBody! == large.data)
    }
    do {
        let tape = Tape([appRoot, graphSession, nil, appRoot, try json(["nextExpectedRanges": ["\(chunk)-"]]),
                         try json(graphItem(large))])
        let upload = client(tape)
        try await failure(upload, one, large, retryable: true)
        _ = try await upload.upload(large, to: one, token: "test")
        let requests = await tape.requests()
        precondition(requests[4].httpMethod == "GET" && requests[4].value(forHTTPHeaderField: "Authorization") == nil)
        precondition(requests[5].httpBody == file.data)
    }
    do {
        // Another writer won the collision race *at commit*, not at session creation.
        let name = "截图 #1 (\(file.id.uuidString.lowercased())).png"
        let tape = Tape([appRoot, graphSession, conflict, graphSession, try json(graphItem(file, name: name))])
        let receipt = try await client(tape).upload(file, to: one, token: "test")
        precondition(receipt.name == name)
        let requests = await tape.requests()
        let second = try body(requests[3])["item"] as? [String: String]
        precondition(second?["name"] == name && second?["@microsoft.graph.conflictBehavior"] == "fail")
    }
    do {
        let recovered = try json(graphItem(file, hash: "AAjAPwAAAAAAAAAAAwAAAAAAAAA="))
        let tape = Tape([appRoot, graphSession, nil, appRoot, recovered])
        let upload = client(tape)
        try await failure(upload, one, file, retryable: true)
        let receipt = try await upload.upload(file, to: one, token: "new")
        precondition(receipt.name == file.name)
        let requests = await tape.requests()
        precondition(requests[4].url?.host == "graph.microsoft.com" && requests[4].httpMethod == "GET")
    }
    for hash: String? in [nil, "AAAAAAAAAAAAAAAAAAAAAAAAAAA="] {
        let tape = Tape([appRoot, graphSession, nil, appRoot, try json(graphItem(file, hash: hash))])
        let upload = client(tape)
        try await failure(upload, one, file, retryable: true)
        try await failure(upload, one, file)
        _ = await tape.requests()
    }
    for bad in ["http://a.up.1drv.com/up", "https://evilsharepoint.com/up", "https://b.sharepoint.com:444/u",
                "https://sn3302.up.1drv.com@attacker.invalid/u", "https://a.up.1drv.com.attacker.invalid/u"] {
        try await failure(client(Tape([appRoot, try json(["uploadUrl": bad])])), one, file)
    }
    for invalid in [try json(graphItem(file), 202), try json(["id": "alone"], 201), UploadResponse(204)] {
        try await failure(client(Tape([appRoot, graphSession, invalid])), one, file)
    }

    for service in [google, one] {
        for code in [408, 429, 500, 502, 503, 504] {
            try await failure(client(Tape([UploadResponse(code)])), service, file, retryable: true)
        }
        for code in [301, 307, 400, 403, 404, 413, 507] {
            try await failure(client(Tape([UploadResponse(code, location: "https://attacker.invalid/")])), service, file)
        }
    }
    for code in ["rateLimitExceeded", "userRateLimitExceeded"] {
        let response = try json(["error": ["errors": [["reason": code]], "message": "secret"]], 403)
        try await failure(client(Tape([response])), google, file, retryable: true)
    }
    do {
        let quota = try json(["error": ["errors": [["reason": "storageQuotaExceeded"]]]], 403)
        do {
            _ = try await client(Tape([quota])).upload(file, to: google, token: "test")
            preconditionFailure("A quota failure is not upload success")
        } catch let error as CloudFailure { precondition(!error.retryable && error.message.contains("空间")) }
    }
    do {
        let tape = Tape([appRoot, graphSession, UploadResponse(401), appRoot, UploadResponse(404), graphSession,
                         try json(graphItem(file))])
        let upload = client(tape)
        try await failure(upload, one, file, login: true)
        _ = try await upload.upload(file, to: one, token: "renewed")
        let requests = await tape.requests()
        precondition(requests[5].value(forHTTPHeaderField: "Authorization") == "Bearer renewed")
    }
    do {
        let reply = try json(["error": ["code": "resourceModified"]], 409)
        try await failure(client(Tape([appRoot, graphSession, reply])), one, file, retryable: true)
    }
    do {
        var g = driveItem(file)
        g["webViewLink"] = "https://drive.google.com.attacker.invalid/"
        var m = graphItem(file)
        m["webUrl"] = "https://user:secret@tenant.sharepoint.com/doc"
        let tape = Tape([folders, generated, session, try json(g), appRoot, graphSession, try json(m),
                         UploadResponse(401), UploadResponse(401)])
        let upload = client(tape)
        let gr = try await upload.upload(file, to: google, token: "test")
        let mr = try await upload.upload(file, to: one, token: "test")
        precondition(gr.webURL == nil && mr.webURL == nil)
        let wrongUser = CloudAccount(provider: .google, id: "different", label: google.label)
        try await failure(upload, wrongUser, file)
        let changed = CloudFile(id: file.id, name: file.name, contentType: file.contentType, data: Data([0, 1, 0]))
        try await failure(upload, one, changed)
        await upload.forget(file.id)
        try await failure(upload, google, file, login: true)
        try await failure(upload, one, file, login: true)
        _ = await tape.requests()
    }

    do {
        let incomplete = try json(["files": [], "incompleteSearch": true])
        try await failure(client(Tape([incomplete])), google, file, retryable: true)
        var other = folder
        other["id"] = "elsewhere"
        let tape = Tape([folders, generated, session, nil, UploadResponse(404), try json(["files": [other]])])
        let upload = client(tape)
        try await failure(upload, google, file, retryable: true)
        try await failure(upload, google, file)
        _ = await tape.requests()
        let newRoot = try json(["id": "elsewhere", "folder": [:], "specialFolder": ["name": "approot"]])
        let moved = Tape([appRoot, graphSession, nil, newRoot])
        let again = client(moved)
        try await failure(again, one, file, retryable: true)
        try await failure(again, one, file)
        _ = await moved.requests()
    }
    for route in ["/doc?sIg=hidden", "/_api/upload", "/doc?authkey=hidden", "/doc?tempauth=hidden",
                  "/doc?access_token=hidden", "/doc?%74oken=hidden", "/%5Fapi/upload", "/doc#token=hidden"] {
        var g = driveItem(file)
        g["webViewLink"] = "https://drive.google.com" + route
        var m = graphItem(file)
        m["webUrl"] = "https://tenant.sharepoint.com" + route
        let upload = client(Tape([folders, generated, session, try json(g), appRoot, graphSession, try json(m)]))
        let gr = try await upload.upload(file, to: google, token: "test")
        let mr = try await upload.upload(file, to: one, token: "test")
        precondition(gr.webURL == nil && mr.webURL == nil)
    }
    do {
        let tape = Tape([folders, generated, session, UploadResponse(409), try json(driveItem(file))])
        let receipt = try await client(tape).upload(file, to: google, token: "test")
        precondition(receipt.id == "reserved")
        let requests = await tape.requests()
        precondition(requests.last?.url?.path == "/drive/v3/files/reserved")
    }

    // Suspend a Drive request across an actor re-entry. A second Drive upload may not reach HTTP,
    // but OneDrive must be able to progress and release the suspended request.
    actor Gate {
        var waiting: CheckedContinuation<Void, Never>?
        var release: CheckedContinuation<Void, Never>?

        func started() async {
            if release == nil { await withCheckedContinuation { waiting = $0 } }
        }

        func reply(_ request: UploadRequest) async -> UploadResponse {
            if request.url?.host == "www.googleapis.com" {
                precondition(release == nil, "Concurrent uploads to the same provider")
                waiting?.resume()
                await withCheckedContinuation { release = $0 }
                return UploadResponse(503)
            }
            precondition(release != nil)
            release?.resume()
            return UploadResponse(401)
        }
    }
    let gate = Gate()
    let concurrent = CloudUploader { await gate.reply($0) }
    let first = Task { try await concurrent.upload(file, to: google, token: "test") }
    await gate.started()
    try await failure(concurrent, google, large, retryable: true)
    try await failure(concurrent, one, file, login: true)
    do {
        _ = try await first.value
        preconditionFailure("Suspended Drive request should fail")
    } catch let error as CloudFailure { precondition(error.retryable) }
}
