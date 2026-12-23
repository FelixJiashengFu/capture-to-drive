import Foundation
@testable import CaptureCore

func verifyCloudAuth() async throws {
    func rejects(_ body: () async throws -> Void) async throws -> CloudFailure {
        do { try await body(); preconditionFailure("无效的授权请求不应成功") }
        catch let failure as CloudFailure { return failure }
    }

    let googleID = "123-example.apps.googleusercontent.com"
    let guid = "11111111-AAAA-2222-BBBB-333333333333"
    let missing = try CloudAuthClient.configured(.google, environment: [:], publisherID: nil)
    precondition(missing == nil)
    let google = try CloudAuthClient.configured(.google, environment: [
        "CAPTURE_TO_DRIVE_GOOGLE_CLIENT_ID": googleID,
        "CAPTURE_TO_DRIVE_GOOGLE_CLIENT_SECRET": "demo+&="
    ], publisherID: "ignored")!
    let desktop = Data(#"{"installed":{"client_id":"\#(googleID)","client_secret":"demo+&=","token_uri":"https://invalid.example/"}}"#.utf8)
    let imported = try CloudAuthClient.googleDesktop(desktop)
    precondition(imported == google && imported.secret == "demo+&=")
    let microsoft = try CloudAuthClient.configured(.oneDrive, environment: [:], publisherID: guid)!
    precondition(microsoft.id == guid.lowercased() && microsoft.secret == nil)
    let fromEnvironment = try CloudAuthClient.configured(.oneDrive, environment: [
        "CAPTURE_TO_DRIVE_MICROSOFT_CLIENT_ID": guid, "CAPTURE_TO_DRIVE_GOOGLE_CLIENT_SECRET": "unused"
    ], publisherID: "ignored")
    precondition(fromEnvironment == microsoft)
    _ = try await rejects { _ = try CloudAuthClient.googleDesktop(Data(#"{"web":{}}"#.utf8)) }
    _ = try await rejects { _ = try CloudAuthClient(.google, id: "wrong.example") }
    _ = try await rejects { _ = try CloudAuthClient(.oneDrive, id: "not-a-guid") }

    #if os(macOS)
    func query(_ url: URL) -> [String: String] {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }
    let attempt = CloudAuthAttempt(client: google, port: 4567)
    let other = CloudAuthAttempt(client: microsoft, port: 7654)
    let g = query(attempt.authorizationURL), m = query(other.authorizationURL)
    precondition(attempt.authorizationURL.host == "accounts.google.com")
    precondition(g["redirect_uri"] == "http://127.0.0.1:4567/" && g["access_type"] == "offline")
    precondition(g["scope"] == "https://www.googleapis.com/auth/drive.file" && g["client_secret"] == nil)
    precondition(other.authorizationURL.host == "login.microsoftonline.com")
    precondition(m["redirect_uri"] == "http://localhost:7654/")
    precondition(m["scope"] == "offline_access Files.ReadWrite.AppFolder")
    precondition(g["state"] != m["state"] && attempt.verifier != other.verifier)
    precondition(attempt.verifier.count == 43 && g["state"]?.count == 43)
    precondition(g["code_challenge_method"] == "S256" && m["code_challenge_method"] == "S256")
    precondition(g["code_challenge"] == CloudAuthAttempt.challenge(for: attempt.verifier))
    // RFC 7636, Appendix B
    let vector = CloudAuthAttempt.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
    precondition(vector == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")

    let state = "state=" + g["state"]!
    func callback(_ query: String, host: String = "127.0.0.1:4567", path: String = "/") throws -> String? {
        try attempt.code(in: "GET \(path)?\(query) HTTP/1.1\r\nHost: \(host)\r\n\r\n")
    }
    let good = state + "&code=test%2B%26%3D"
    let encoded = try callback(good)
    precondition(encoded == "test+&=")
    let rejected = try [callback("code=x"), callback("state=wrong&code=x"), callback(good + "&" + state),
                        callback(good + "&code=x"), callback(good, host: "other.example:4567"),
                        callback(good, path: "/another"), callback(good + "&error=access_denied")]
    precondition(rejected.allSatisfy { $0 == nil })
    let denied = try await rejects { _ = try callback(state + "&error=access_denied&error_description=private") }
    precondition(denied.message.contains("取消") && !denied.message.contains("private"))
    #endif

    let code = CloudAuthGrant.code("test+&=", verifier: "verifier", redirectURI: "http://127.0.0.1:4567/")
    let exchange = imported.tokenRequest(code)
    precondition(exchange.url?.absoluteString == "https://oauth2.googleapis.com/token" && exchange.httpMethod == "POST")
    let form = String(decoding: exchange.httpBody!, as: UTF8.self)
    precondition(form.contains("code=test%2B%26%3D") && form.contains("client_secret=demo%2B%26%3D"))
    precondition(form.contains("code_verifier=verifier") && form.contains("grant_type=authorization_code"))
    let refresh = microsoft.tokenRequest(.refresh("refresh-A"))
    precondition(refresh.url?.absoluteString == "https://login.microsoftonline.com/common/oauth2/v2.0/token")
    let msForm = String(decoding: refresh.httpBody!, as: UTF8.self)
    precondition(!msForm.contains("client_secret") && msForm.contains("grant_type=refresh_token"))
    precondition(msForm.contains("refresh_token=refresh-A") && msForm.contains("Files.ReadWrite.AppFolder"))

    let user = Data(#"{"user":{"permissionId":"1234567890","emailAddress":"test@example.invalid"}}"#.utf8)
    let drive = Data(#"{"id":"folder-id","parentReference":{"driveId":"drive-id"}}"#.utf8)
    let account = try google.account(from: user)
    precondition(account.id.contains(googleID) && account.id.contains("1234567890"))
    precondition(account.label.contains("test@example.invalid"))
    let newClient = try CloudAuthClient(.google, id: "123-other.apps.googleusercontent.com").account(from: user)
    precondition(!account.matches(newClient))
    let untrustedName = Data(#"{"user":{"permissionId":"1234567890","displayName":"bad\nname"}}"#.utf8)
    let sanitized = try google.account(from: untrustedName)
    precondition(account.matches(sanitized) && !sanitized.label.contains("bad"))
    let oneDrive = try microsoft.account(from: drive)
    precondition(oneDrive.id.contains(microsoft.id) && oneDrive.id.contains("drive-id"))
    let fallback = try microsoft.account(from: Data(#"{"id":"folder-id"}"#.utf8))
    precondition(!oneDrive.matches(fallback) && !fallback.label.isEmpty)
    _ = try await rejects { _ = try google.account(from: Data(#"{"user":{"displayName":"unverified"}}"#.utf8)) }
    _ = try await rejects { _ = try microsoft.account(from: Data(#"{"id_token":"unverified"}"#.utf8)) }

    #if os(macOS)
    let timeout = try await rejects {
        _ = try await CloudAuthLoopback().authorize(google, timeout: .milliseconds(60)) { _ in true }
    }
    precondition(timeout.message.contains("超时"))
    let cancelled = Task { try await CloudAuthLoopback().authorize(microsoft) { _ in true } }
    cancelled.cancel()
    let stopped = try await rejects { _ = try await cancelled.value }
    precondition(stopped.message.contains("取消"))

    // Synthetic browser only: local HTTP, no sign-in and no provider request.
    for client in [google, microsoft] {
        let (urls, browser) = AsyncStream.makeStream(of: URL.self)
        let listening = Task {
            defer { browser.finish() }
            return try await CloudAuthLoopback().authorize(client, timeout: .seconds(5)) { url in
                browser.yield(url)
                return true
            }
        }
        for await url in urls {
            let fields = query(url)
            let base = fields["redirect_uri"]!
            precondition(base.hasPrefix(client == google ? "http://127.0.0.1:" : "http://localhost:"))
            let session = URLSession(configuration: .ephemeral)
            defer { session.invalidateAndCancel() }
            for state in ["reject", fields["state"]!] {
                let callback = URL(string: base + "?state=" + state + "&code=synthetic")!
                let (body, response) = try await session.data(from: callback)
                precondition((response as? HTTPURLResponse)?.statusCode == (state == "reject" ? 400 : 200))
                precondition(!String(decoding: body, as: UTF8.self).contains("synthetic"))
            }
        }
        guard case .code("synthetic", _, _) = try await listening.value else { preconditionFailure() }
    }
    #endif

    final class Memory: CloudAuthStorage, @unchecked Sendable {
        private let lock = NSLock()
        private var records: [CloudProvider: Data] = [:]
        func read(_ provider: CloudProvider) -> Data? { lock.withLock { records[provider] } }
        func write(_ data: Data?, for provider: CloudProvider) { lock.withLock { records[provider] = data } }
    }
    actor Service {
        var replies: [(Int, Data)] = []
        var lastForm = ""
        func enqueue(_ responses: (Int, Data)...) { replies.append(contentsOf: responses) }
        func answer(_ body: Data?) -> (Int, Data) {
            if let body { lastForm = String(decoding: body, as: UTF8.self) }
            precondition(!replies.isEmpty, "不应发起网络请求")
            return replies.removeFirst()
        }
    }
    let memory = Memory(), service = Service()
    let auth = CloudAuthSession(storage: memory) { request in
        if request.httpMethod == "GET" {
            precondition(request.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true)
            precondition(["www.googleapis.com", "graph.microsoft.com"].contains(request.url!.host))
        }
        return await service.answer(request.httpBody)
    }
    let first = Data(#"{"access_token":"a","token_type":"Bearer","expires_in":3600,"refresh_token":"old"}"#.utf8)
    let scoped = Data(#"{"access_token":"a","token_type":"Bearer","expires_in":3600,"refresh_token":"old","scope":"https://www.googleapis.com/auth/drive.file"}"#.utf8)
    let graph = Data(#"{"access_token":"a","token_type":"Bearer","expires_in":3600,"refresh_token":"old","scope":"https://graph.microsoft.com/Files.ReadWrite.AppFolder"}"#.utf8)
    let rotated = Data(#"{"access_token":"b","token_type":"bearer","expires_in":1,"refresh_token":"new"}"#.utf8)
    let retained = Data(#"{"access_token":"c","token_type":"Bearer","expires_in":3600}"#.utf8)
    await service.enqueue((200, scoped), (200, user))
    let signedIn = try await auth.signIn(google) { code }
    let renamed = CloudAccount(provider: .google, id: signedIn.id, label: "新昵称")
    let cached = try await auth.token(for: renamed, forceRefresh: false)
    precondition(cached == "a" && signedIn.matches(account))
    let interrupted = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await auth.token(for: renamed, forceRefresh: false)
    }
    _ = try await rejects { _ = try await interrupted.value }
    await service.enqueue((200, rotated), (200, user), (200, retained), (200, user))
    let refreshed = try await auth.token(for: account, forceRefresh: true)
    let automatic = try await auth.token(for: renamed, forceRefresh: false)
    let latest = await service.lastForm
    precondition(refreshed == "b" && automatic == "c" && latest.contains("refresh_token=new"))

    let invalid = Data(#"{"error":"invalid_grant","error_description":"private"}"#.utf8)
    await service.enqueue((400, invalid), (429, invalid), (307, invalid), (200, retained))
    let expired = try await rejects { _ = try await auth.token(for: account, forceRefresh: true) }
    let limited = try await rejects { _ = try await auth.token(for: account, forceRefresh: true) }
    let redirect = try await rejects { _ = try await auth.signIn(google) { code } }
    let incomplete = try await rejects { _ = try await auth.signIn(google) { code } }
    precondition(expired.requiresLogin && limited.retryable && !redirect.retryable && incomplete.requiresLogin)
    precondition(!expired.message.contains("private"))

    let replacement = Data(#"{"user":{"permissionId":"another","emailAddress":"test@example.invalid"}}"#.utf8)
    await service.enqueue((200, first), (200, replacement), (200, first), (200, replacement))
    let switched = try await rejects { _ = try await auth.token(for: account, forceRefresh: true) }
    let preserved = try await auth.account(.google)
    precondition(switched.requiresLogin && account.matches(preserved))
    let current = try await auth.signIn(google) { code }
    let wrong = try await rejects { _ = try await auth.token(for: account, forceRefresh: false) }
    precondition(wrong.requiresLogin && !current.matches(account))
    await service.enqueue((200, graph), (200, drive))
    let secondService = try await auth.signIn(microsoft) { code }
    try await auth.disconnect(.google)
    let restored = try await CloudAuthSession(storage: memory).account(.oneDrive)
    precondition(memory.read(.google) == nil && oneDrive.matches(secondService) && oneDrive.matches(restored))

    // A late response must never recreate removed credentials.
    let (pending, gate) = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
    let delayed = CloudAuthSession(storage: memory) { request in
        if request.httpMethod == "POST" {
            await withCheckedContinuation { continuation in
                gate.yield(continuation)
                gate.finish()
            }
            return (200, rotated)
        }
        return (200, drive)
    }
    let late = Task {
        defer { gate.finish() }
        return try await delayed.token(for: oneDrive, forceRefresh: true)
    }
    for await reply in pending {
        try await delayed.disconnect(.oneDrive)
        reply.resume()
    }
    _ = try await rejects { _ = try await late.value }
    precondition(memory.read(.oneDrive) == nil)

    let invalidScope = Data(#"{"access_token":"a","token_type":"Bearer","expires_in":3600,"refresh_token":"old","scope":"https://graph.microsoft.com/https://www.googleapis.com/auth/drive.file"}"#.utf8)
    let malformed = CloudAuthSession(storage: memory) { request in
        (200, request.httpMethod == "POST" ? invalidScope : user)
    }
    _ = try await rejects { _ = try await malformed.signIn(google) { code } }
}
