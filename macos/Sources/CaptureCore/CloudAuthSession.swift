import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Storage must be OS-protected. A nil write removes the whole record, including the client secret.
public protocol CloudAuthStorage: Sendable {
    func read(_ provider: CloudProvider) throws -> Data?
    func write(_ data: Data?, for provider: CloudProvider) throws
}

private final class AuthHTTP: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    static func send(_ request: URLRequest) async throws -> (Int, Data) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 25
        config.timeoutIntervalForResource = 45
        let session = URLSession(configuration: config, delegate: AuthHTTP(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == request.url else { return (0, Data()) }
        return (http.statusCode, data)
    }
}

private struct Credentials: Codable, Sendable {
    let client: CloudAuthClient
    let account: CloudAccount
    let access: String
    let refresh: String
    let expires: Date

    static func valid(_ token: String) -> Bool {
        !token.isEmpty && token.utf8.count <= 32768 && token.utf8.allSatisfy { (33...126).contains($0) }
    }
}

public actor CloudAuthSession {
    typealias Sender = @Sendable (URLRequest) async throws -> (Int, Data)
    private let storage: CloudAuthStorage
    private let send: Sender
    private var connecting: [CloudProvider: Task<CloudAccount, Error>] = [:]
    private var refreshing: [CloudProvider: Task<Credentials, Error>] = [:]

    public init(storage: CloudAuthStorage) {
        self.init(storage: storage, send: { try await AuthHTTP.send($0) })
    }

    init(storage: CloudAuthStorage, send: @escaping Sender) {
        self.storage = storage
        self.send = send
    }

    public func account(_ provider: CloudProvider) throws -> CloudAccount? {
        try load(provider)?.account
    }

    #if os(macOS)
    public func connect(_ client: CloudAuthClient, open: @escaping @MainActor @Sendable (URL) -> Bool) async throws -> CloudAccount {
        try await signIn(client) { try await CloudAuthLoopback().authorize(client, open: open) }
    }
    #endif

    func signIn(_ client: CloudAuthClient, authorize: @escaping @Sendable () async throws -> CloudAuthGrant) async throws -> CloudAccount {
        let provider = client.provider
        try ensureActive(provider)
        guard connecting[provider] == nil else { throw CloudFailure("正在连接 \(provider.title)，请完成浏览器授权。") }
        let login = Task {
            let grant = try await authorize()
            let current = try await exchange(client, grant)
            try ensureActive(provider)
            try save(current)
            refreshing.removeValue(forKey: provider)?.cancel()
            return current.account
        }
        connecting[provider] = login
        defer { if connecting[provider] == login { connecting[provider] = nil } }
        return try await withTaskCancellationHandler { try await login.value } onCancel: { login.cancel() }
    }

    public func disconnect(_ provider: CloudProvider) throws {
        connecting.removeValue(forKey: provider)?.cancel()
        refreshing.removeValue(forKey: provider)?.cancel()
        try storage.write(nil, for: provider)
    }

    public func token(for account: CloudAccount, forceRefresh: Bool) async throws -> String {
        let provider = account.provider
        try ensureActive(provider)
        let changed = CloudFailure("请重新连接提交时使用的 \(provider.title) 账号。", requiresLogin: true)
        guard let stored = try load(provider), account.matches(stored.account) else { throw changed }

        // Share one rotation per provider. Disconnect/replacement cancels the old writer before it can save.
        let operation: Task<Credentials, Error>
        if let existing = refreshing[provider] {
            operation = existing
        } else {
            if !forceRefresh, stored.expires.timeIntervalSinceNow > 60 { return stored.access }
            operation = Task {
                let next = try await exchange(stored.client, .refresh(stored.refresh))
                guard !Task.isCancelled, account.matches(next.account), account.matches(try self.account(provider))
                else { throw changed }
                try save(next)
                return next
            }
            refreshing[provider] = operation
        }
        defer { if refreshing[provider] == operation { refreshing[provider] = nil } }
        let updated = try await operation.value
        try ensureActive(provider)
        guard !operation.isCancelled, account.matches(updated.account) else { throw changed }
        return updated.access
    }

    private func ensureActive(_ provider: CloudProvider) throws {
        if Task.isCancelled { throw CloudFailure("已取消 \(provider.title) 授权操作。") }
    }

    private func load(_ provider: CloudProvider) throws -> Credentials? {
        guard let data = try storage.read(provider) else { return nil }
        guard let stored = try? JSONDecoder().decode(Credentials.self, from: data),
              stored.client.provider == provider, stored.account.provider == provider,
              stored.account.id.hasPrefix(stored.client.id + ":"),
              Credentials.valid(stored.access), Credentials.valid(stored.refresh) else {
            throw CloudFailure("\(provider.title) 授权记录无效，请断开后重新连接。", requiresLogin: true)
        }
        return stored
    }

    private func save(_ credentials: Credentials) throws {
        guard let data = try? JSONEncoder().encode(credentials) else { throw CloudFailure("无法保存授权，请重新连接。") }
        try storage.write(data, for: credentials.client.provider)
    }

    private func response(_ request: URLRequest, for provider: CloudProvider) async throws -> Data {
        let offline = CloudFailure("暂时无法连接 \(provider.title)，请稍后重试。", retryable: true)
        try ensureActive(provider)
        let status: Int, body: Data
        do { (status, body) = try await send(request) }
        catch { try ensureActive(provider); throw offline }
        try ensureActive(provider)
        switch status {
        case 200 where body.count <= 256 * 1024: return body
        case 408, 429, 500...599: throw offline
        case 300...399: throw CloudFailure("已拒绝 \(provider.title) 授权服务的意外重定向。")
        case 403: throw CloudFailure("\(provider.title) 拒绝访问，请检查应用权限和组织策略。")
        case 400, 401:
            let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
            if json?["error"] as? String == "invalid_client" {
                throw CloudFailure("\(provider.title) 客户端配置无效，请检查桌面应用配置后重新连接。", requiresLogin: true)
            }
            throw CloudFailure("\(provider.title) 授权无效或已过期，请重新连接。", requiresLogin: true)
        default: throw CloudFailure("\(provider.title) 授权响应异常，请稍后重试。")
        }
    }

    private func exchange(_ client: CloudAuthClient, _ grant: CloudAuthGrant) async throws -> Credentials {
        struct Tokens: Decodable {
            let accessToken: String, tokenType: String, expiresIn: Int
            let refreshToken: String?, scope: String?
        }
        let data = try await response(client.tokenRequest(grant), for: client.provider)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let invalid = CloudFailure("\(client.provider.title) 授权不完整，请重新连接并允许所需权限。", requiresLogin: true)
        guard let tokens = try? decoder.decode(Tokens.self, from: data), tokens.tokenType.lowercased() == "bearer",
              Credentials.valid(tokens.accessToken), tokens.expiresIn > 0 else { throw invalid }
        if let scope = tokens.scope {
            let granted = scope.split(separator: " ")
            let graphScope = "https://graph.microsoft.com/" + client.driveScope
            guard granted.contains(Substring(client.driveScope)) ||
                    (client.provider == .oneDrive && granted.contains(Substring(graphScope))) else { throw invalid }
        }
        var refresh = tokens.refreshToken
        if case let .refresh(previous) = grant, refresh == nil { refresh = previous }
        guard let refresh, Credentials.valid(refresh) else { throw invalid }
        let expires = Date().addingTimeInterval(TimeInterval(tokens.expiresIn))
        let profile = try await response(client.accountRequest(access: tokens.accessToken), for: client.provider)
        return Credentials(client: client, account: try client.account(from: profile), access: tokens.accessToken,
                           refresh: refresh, expires: expires)
    }
}
