import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// An intent survives automatic retries and a token refresh, not a process restart.
public actor CloudUploader {
    final class Intent {
        let account: String
        let file: CloudFile
        var parent: String?
        var googleID: String?
        var newFolderID: String?
        var session: URL?
        var sentEnd = 0
        var renamed = false
        var unconfirmed = false
        var receipt: CloudReceipt?

        init(_ file: CloudFile, _ account: CloudAccount) {
            self.file = file
            self.account = account.id
        }
    }

    private let send: UploadHTTP.Send
    private var active: Set<CloudProvider> = []
    private var intents: [UUID: [CloudProvider: Intent]] = [:]

    public init() { send = UploadHTTP.live() }
    init(send: @escaping UploadHTTP.Send) { self.send = send }

    /// Call after all selected outputs have finished or the item has been discarded.
    public func forget(_ id: UUID) { intents[id] = nil }

    public func upload(_ file: CloudFile, to account: CloudAccount, token: String) async throws -> CloudReceipt {
        let provider = account.provider
        guard !account.id.isEmpty, !token.isEmpty, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw CloudFailure("请重新连接原账号。", requiresLogin: true)
        }
        guard !file.name.isEmpty, file.name != ".", file.name != "..", !file.name.contains("/"),
              file.name.rangeOfCharacter(from: .controlCharacters) == nil,
              file.contentType.utf8.allSatisfy({ (33...126).contains($0) }),
              file.contentType.contains("/"), !file.contentType.lowercased().hasPrefix("application/vnd.google-apps"),
              file.data.count <= 128 * 1024 * 1024 else {
            throw CloudFailure("请检查文件名和文件大小（最多 128 MiB）。")
        }
        // Actor methods can interleave at each network await. Keep one writer per provider.
        guard active.insert(provider).inserted else {
            throw CloudFailure("该网盘正在上传，请稍后重试。", retryable: true)
        }
        defer { active.remove(provider) }
        let intent = intents[file.id]?[provider] ?? Intent(file, account)
        guard intent.account == account.id, intent.file.name == file.name, intent.file.contentType == file.contentType,
              intent.file.data == file.data else { throw CloudFailure("请使用原账号和原文件重试。") }
        if let receipt = intent.receipt { return receipt }
        intents[file.id, default: [:]][provider] = intent
        let http = UploadHTTP(provider: provider, token: token, send: send)
        let receipt: CloudReceipt
        do {
            switch provider {
            case .google: receipt = try await google(intent, http)
            case .oneDrive: receipt = try await oneDrive(intent, http)
            }
        } catch let failure as CloudFailure where failure.requiresLogin {
            intent.session = nil
            throw failure
        }
        intent.receipt = receipt
        intent.session = nil
        return receipt
    }
}

typealias UploadRequest = URLRequest

struct UploadResponse: Sendable {
    let status: Int
    let data: Data
    let location: String?
    let range: String?

    init(_ status: Int, data: Data = Data(), location: String? = nil, range: String? = nil) {
        self.status = status
        self.data = data
        self.location = location
        self.range = range
    }

    static let unverified = CloudFailure("无法核实网盘回执，请重试。")

    func decoded<T: Decodable>(_ type: T.Type) throws -> T {
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw Self.unverified }
        return value
    }

    // Classify structured service codes only. Never display raw HTTP, URLs or response messages.
    var serviceCode: String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = object["error"] as? [String: Any] else { return nil }
        if let reasons = error["errors"] as? [[String: Any]], let reason = reasons.first?["reason"] as? String {
            return reason
        }
        return error["code"] as? String
    }

    func check(_ allowed: [Int]) throws {
        if allowed.contains(status) { return }
        if status == 401 { throw CloudFailure("授权已失效，请重新连接原账号。", requiresLogin: true) }
        let unavailable = CloudFailure("网盘暂时不可用，请稍后重试。", retryable: true)
        let full = CloudFailure("网盘空间不足，请释放空间后重试。")
        switch serviceCode {
        case "rateLimitExceeded", "userRateLimitExceeded", "backendError", "activityLimitReached": throw unavailable
        case "storageQuotaExceeded", "quotaLimitReached", "insufficientStorage": throw full
        case "dailyLimitExceeded": throw CloudFailure("网盘今日请求额度已用尽，请稍后再试。")
        default: break
        }
        switch status {
        case 400: throw CloudFailure("网盘未接受文件，请检查文件名和上传设置。")
        case 403: throw CloudFailure("网盘权限不足，请检查应用的文件访问权限。")
        case 404: throw CloudFailure("未找到网盘目标文件夹，请检查后重试。")
        case 413: throw CloudFailure("网盘无法接收这么大的文件。")
        case 507: throw full
        case 408, 409, 423, 425, 429, 500...599: throw unavailable
        default: throw Self.unverified
        }
    }
}

struct UploadHTTP: Sendable {
    typealias Send = @Sendable (UploadRequest) async throws -> UploadResponse
    let provider: CloudProvider
    let token: String
    let send: Send

    static let jsonHeaders = ["Content-Type": "application/json; charset=UTF-8"]

    static func json(_ fields: [String: Any]) throws -> Data {
        guard let data = try? JSONSerialization.data(withJSONObject: fields) else { throw UploadResponse.unverified }
        return data
    }

    static func encoded(_ value: String) throws -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        guard let encoded = value.addingPercentEncoding(withAllowedCharacters: safe) else { throw UploadResponse.unverified }
        return encoded
    }

    static func validID(_ value: String) -> Bool {
        !value.isEmpty && value != "." && value != ".." && value.utf8.count <= 512 &&
        value.utf8.allSatisfy { (65...90).contains($0) || (97...122).contains($0) ||
            (48...57).contains($0) || [33, 45, 46, 95].contains($0) }
    }

    private static func trusted(_ value: String?, hostAllowed: (String) -> Bool) -> URL? {
        guard let value, !value.contains("\\"), let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443, url.fragment == nil,
              let host = url.host?.lowercased(), hostAllowed(host) else { return nil }
        let authority = value.dropFirst("https://".count).prefix { !"/?#".contains($0) }.lowercased()
        guard authority == host || authority == host + ":443" else { return nil }
        return url
    }

    // Only human-facing viewer links can leave the transport. Never expose preauthenticated URLs.
    static func viewer(_ raw: String?, provider: CloudProvider) -> URL? {
        let link = trusted(raw) { host in
            switch provider {
            case .google: return host == "drive.google.com" || host == "docs.google.com"
            case .oneDrive: return host == "onedrive.live.com" || host.hasSuffix(".sharepoint.com")
            }
        }
        let allowed = ["id", "cid", "resid", "parent", "usp", "sourcedoc", "file", "action", "web", "d", "csf"]
        guard let link, let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              !parts.path.lowercased().split(separator: "/").contains("_api"),
              !parts.path.lowercased().hasPrefix("/upload/"),
              (parts.queryItems ?? []).allSatisfy({ allowed.contains($0.name.lowercased()) }) else { return nil }
        return link
    }

    static func live() -> Send {
        // https://developer.apple.com/documentation/foundation/urlsessionconfiguration/ephemeral
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config, delegate: NoUploadRedirect(), delegateQueue: nil)
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw UploadResponse.unverified }
            return UploadResponse(http.statusCode, data: data, location: http.value(forHTTPHeaderField: "Location"),
                                  range: http.value(forHTTPHeaderField: "Range"))
        }
    }

    func api(_ path: String, method: String = "GET", body: Data? = nil,
             headers: [String: String] = [:], allowed: [Int] = [200]) async throws -> UploadResponse {
        let host = provider == .google ? "www.googleapis.com" : "graph.microsoft.com"
        guard let url = URL(string: "https://" + host + path), url.host == host else { throw UploadResponse.unverified }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.allHTTPHeaderFields = headers
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        return try await execute(request, allowed)
    }

    // Session URLs are capabilities. Never attach the OAuth token, even on a status probe.
    func sessionURL(_ raw: String?) throws -> URL {
        let url = Self.trusted(raw) { host in
            switch provider {
            case .google: return host == "www.googleapis.com"
            case .oneDrive: return host.hasSuffix(".up.1drv.com") || host.hasSuffix(".sharepoint.com")
            }
        }
        guard let url, !url.path.isEmpty,
              provider != .google || url.path == "/upload/drive/v3/files" else {
            throw CloudFailure("网盘返回的上传地址不安全，已停止上传。")
        }
        return url
    }

    func probe(_ url: URL, total: Int) async throws -> UploadResponse {
        var request = URLRequest(url: url)
        if provider == .google {
            request.httpMethod = "PUT"
            request.httpBody = Data()
            request.setValue("0", forHTTPHeaderField: "Content-Length")
            request.setValue("bytes */\(total)", forHTTPHeaderField: "Content-Range")
            return try await execute(request, [200, 201, 308, 404, 410])
        }
        return try await execute(request, [200, 404, 410])
    }

    // Input must be a nonempty chunk. Use multiples of both 256 KiB and 320 KiB except for the tail.
    static let chunkSize = 5 * 1024 * 1024

    func put(_ url: URL, file: CloudFile, range: Range<Int>) async throws -> UploadResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        let start = file.data.startIndex
        request.httpBody = file.data.subdata(in: start + range.lowerBound ..< start + range.upperBound)
        let contentRange = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(file.data.count)"
        request.setValue(contentRange, forHTTPHeaderField: "Content-Range")
        request.setValue(String(range.count), forHTTPHeaderField: "Content-Length")
        request.setValue(file.contentType, forHTTPHeaderField: "Content-Type")
        let allowed = provider == .google ? [200, 201, 308, 404, 409, 410] : [200, 201, 202, 404, 409, 410, 416]
        let response = try await execute(request, allowed)
        if response.status == 200 || response.status == 201 {
            guard range.upperBound == file.data.count else { throw UploadResponse.unverified }
        }
        return response
    }

    private func execute(_ request: UploadRequest, _ allowed: [Int]) async throws -> UploadResponse {
        do {
            try Task.checkCancellation()
            let response = try await send(request)
            try response.check(allowed)
            return response
        } catch let failure as CloudFailure { throw failure }
        catch { throw CloudFailure("网络连接中断，请稍后重试。", retryable: true) }
    }
}

private final class NoUploadRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
