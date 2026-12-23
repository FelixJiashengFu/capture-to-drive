import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if os(macOS)
import CryptoKit
#endif

public struct CloudAuthClient: Codable, Equatable, Sendable {
    let provider: CloudProvider
    let id: String
    let secret: String?

    public init(_ provider: CloudProvider, id: String, secret: String? = nil) throws {
        self.provider = provider
        let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        switch provider {
        case .google:
            let pattern = "^[a-zA-Z0-9_-]+[.]apps[.]googleusercontent[.]com$"
            guard id.utf8.count <= 255, id.range(of: pattern, options: .regularExpression) != nil else {
                throw CloudFailure("Google Drive 客户端 ID 无效，请检查桌面应用配置。")
            }
            self.id = id
            if let secret, !secret.isEmpty {
                guard secret.utf8.count <= 1024, secret.utf8.allSatisfy({ (33...126).contains($0) }) else {
                    throw CloudFailure("Google Drive 客户端配置无效，请重新下载桌面应用 JSON。")
                }
                self.secret = secret
            } else {
                self.secret = nil
            }
        case .oneDrive:
            guard let client = UUID(uuidString: id) else {
                throw CloudFailure("OneDrive 需要 Microsoft Entra 应用程序（客户端）ID，格式为 GUID。")
            }
            self.id = client.uuidString.lowercased()
            self.secret = nil
        }
    }

    public static func configured(_ provider: CloudProvider, environment: [String: String],
                                  publisherID: String?) throws -> Self? {
        let key = provider == .google ? "CAPTURE_TO_DRIVE_GOOGLE_CLIENT_ID" : "CAPTURE_TO_DRIVE_MICROSOFT_CLIENT_ID"
        let candidates = [environment[key], publisherID].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard let id = candidates.first(where: { !$0.isEmpty }) else { return nil }
        let secret = provider == .google ? environment["CAPTURE_TO_DRIVE_GOOGLE_CLIENT_SECRET"] : nil
        return try Self(provider, id: id, secret: secret)
    }

    // Read credentials only. The file must never be able to redirect a browser or token request.
    public static func googleDesktop(_ data: Data) throws -> Self {
        struct Download: Decodable {
            struct Desktop: Decodable { let clientId: String; let clientSecret: String? }
            let installed: Desktop
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard data.count <= 65536, let desktop = try? decoder.decode(Download.self, from: data).installed else {
            throw CloudFailure("请选择从 Google Cloud 下载的桌面应用 OAuth 客户端 JSON（installed）。")
        }
        return try Self(.google, id: desktop.clientId, secret: desktop.clientSecret)
    }

    var driveScope: String {
        provider == .google ? "https://www.googleapis.com/auth/drive.file" : "Files.ReadWrite.AppFolder"
    }

    var scope: String {
        provider == .google ? driveScope : "offline_access " + driveScope
    }
}

#if os(macOS)
// https://developers.google.com/identity/protocols/oauth2/native-app
// https://learn.microsoft.com/en-us/entra/identity-platform/v2-oauth2-auth-code-flow
struct CloudAuthAttempt {
    private let client: CloudAuthClient
    private let authority: String
    private let state = nonce()
    let verifier = nonce()
    var redirectURI: String { "http://\(authority)/" }

    init(client: CloudAuthClient, port: UInt16) {
        self.client = client
        let host = client.provider == .google ? "127.0.0.1" : "localhost"
        authority = "\(host):\(port)"
    }

    var authorizationURL: URL {
        let google = client.provider == .google
        let endpoint = google ? "https://accounts.google.com/o/oauth2/v2/auth"
                              : "https://login.microsoftonline.com/common/oauth2/v2.0/authorize"
        var url = URLComponents(string: endpoint)!
        var fields = [
            "response_type": "code", "client_id": client.id, "redirect_uri": redirectURI,
            "scope": client.scope, "state": state, "code_challenge": Self.challenge(for: verifier),
            "code_challenge_method": "S256", "prompt": google ? "select_account consent" : "select_account"
        ]
        if google { fields["access_type"] = "offline" }
        url.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        return url.url!
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func nonce() -> String {
        base64URL(Data((0..<32).map { _ in UInt8.random(in: 0...255) }))
    }

    static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    // Unrelated local traffic must neither satisfy nor cancel a pending sign-in.
    func code(in header: String) throws -> String? {
        let lines = header.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
        guard request.count == 3, request[0] == "GET", request[2] == "HTTP/1.1",
              request[1].hasPrefix("/?"), !request[1].contains("#"), hosts.count == 1,
              hosts[0].dropFirst(5).trimmingCharacters(in: .whitespaces).lowercased() == authority else { return nil }

        var fields: [String: String] = [:]
        for field in request[1].dropFirst(2).split(separator: "&") {
            let pair = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2, let key = pair[0].removingPercentEncoding, fields[key] == nil,
                  let value = pair[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding else { return nil }
            fields[key] = value
        }
        guard fields["state"] == state else { return nil }
        if let error = fields["error"] {
            guard fields["code"] == nil else { return nil }
            if error == "access_denied" { throw CloudFailure("已取消 \(client.provider.title) 授权。") }
            throw CloudFailure("\(client.provider.title) 授权失败，请检查应用配置和账号权限后重新连接。")
        }
        guard let code = fields["code"], !code.isEmpty, code.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return code
    }
}
#endif

enum CloudAuthGrant: Sendable {
    case code(String, verifier: String, redirectURI: String)
    case refresh(String)
}

extension CloudAuthClient {
    func tokenRequest(_ grant: CloudAuthGrant) -> URLRequest {
        let endpoint = provider == .google ? "https://oauth2.googleapis.com/token"
                                           : "https://login.microsoftonline.com/common/oauth2/v2.0/token"
        var fields = ["client_id": id]
        switch grant {
        case let .code(code, verifier, redirectURI):
            fields["grant_type"] = "authorization_code"
            fields["code"] = code
            fields["code_verifier"] = verifier
            fields["redirect_uri"] = redirectURI
        case let .refresh(token):
            fields["grant_type"] = "refresh_token"
            fields["refresh_token"] = token
        }
        if provider == .google { fields["client_secret"] = secret }
        else { fields["scope"] = scope }

        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let form = fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: safe)!)" }
        var request = URLRequest(url: URL(string: endpoint)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(form.joined(separator: "&").utf8)
        return request
    }

    func accountRequest(access: String) -> URLRequest {
        let endpoint = provider == .google
            ? "https://www.googleapis.com/drive/v3/about?fields=user(permissionId,emailAddress,displayName)"
            : "https://graph.microsoft.com/v1.0/me/drive/special/approot?$select=id,parentReference,createdBy"
        var request = URLRequest(url: URL(string: endpoint)!)
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        return request
    }

    // Bind to an authenticated Drive API response, never an unverified id_token or display name.
    func account(from data: Data) throws -> CloudAccount {
        let failure = CloudFailure("无法确认 \(provider.title) 账号，请检查应用权限后重新连接。", requiresLogin: true)
        typealias Object = [String: Any]
        guard let response = try? JSONSerialization.jsonObject(with: data) as? Object else { throw failure }
        let kind: String, remoteID: String?, name: String?
        switch provider {
        case .google:
            let user = response["user"] as? Object
            kind = "user"
            remoteID = user?["permissionId"] as? String
            name = user?["emailAddress"] as? String ?? user?["displayName"] as? String
        case .oneDrive:
            let drive = (response["parentReference"] as? Object)?["driveId"] as? String
            kind = drive == nil ? "folder" : "drive"
            remoteID = drive ?? response["id"] as? String
            let creator = (response["createdBy"] as? Object)?["user"] as? Object
            name = creator?["displayName"] as? String
        }
        guard let remoteID, !remoteID.isEmpty, remoteID.utf8.count <= 512,
              remoteID.utf8.allSatisfy({ (33...126).contains($0) }) else { throw failure }
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let safeName = !label.isEmpty && label.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil
        let display = safeName ? String(label.prefix(56)) : provider.title
        return CloudAccount(provider: provider, id: "\(id):\(kind):\(remoteID)",
                            label: "\(display) · …\(remoteID.suffix(8))")
    }
}
