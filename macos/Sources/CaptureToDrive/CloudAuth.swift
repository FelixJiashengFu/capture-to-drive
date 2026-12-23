import AppKit
import CaptureCore
import Security
import UniformTypeIdentifiers

@MainActor
final class CloudAuth {
    private let session = CloudAuthSession(storage: CloudKeychain())

    func account(_ provider: CloudProvider) async throws -> CloudAccount? {
        try await session.account(provider)
    }

    func connect(_ provider: CloudProvider) async throws -> CloudAccount {
        let key = provider == .google ? "GoogleDriveClientID" : "OneDriveClientID"
        let published = Bundle.main.object(forInfoDictionaryKey: key) as? String
        let client: CloudAuthClient
        if let configured = try CloudAuthClient.configured(provider, environment: ProcessInfo.processInfo.environment,
                                                           publisherID: published) {
            client = configured
        } else if provider == .google {
            client = try await Self.readDesktopClient(chooseDesktopJSON())
        } else {
            client = try microsoftClient()
        }
        return try await session.connect(client) { NSWorkspace.shared.open($0) }
    }

    func disconnect(_ provider: CloudProvider) async throws {
        try await session.disconnect(provider)
    }

    func token(for account: CloudAccount, forceRefresh: Bool) async throws -> String {
        try await session.token(for: account, forceRefresh: forceRefresh)
    }

    private func chooseDesktopJSON() throws -> URL {
        let panel = NSOpenPanel()
        panel.title = "连接 Google Drive"
        panel.message = "请在 Google Cloud 启用 Drive API，下载 OAuth 客户端（桌面应用）JSON 并在此选择。授权凭据只保存在本机钥匙串。"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "导入并登录"
        guard panel.runModal() == .OK, let url = panel.url else { throw CloudFailure("已取消连接 Google Drive。") }
        return url
    }

    private nonisolated static func readDesktopClient(_ url: URL) async throws -> CloudAuthClient {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let invalid = CloudFailure("无法读取 Google Drive 配置，请选择下载的桌面应用 JSON（不超过 64 KB）。")
        guard url.isFileURL, let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              info.isRegularFile == true, let size = info.fileSize, size <= 65536,
              let file = try? FileHandle(forReadingFrom: url) else { throw invalid }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 65537), data.count == size else { throw invalid }
        return try CloudAuthClient.googleDesktop(data)
    }

    private func microsoftClient() throws -> CloudAuthClient {
        let alert = NSAlert()
        alert.messageText = "连接 OneDrive"
        alert.informativeText = "在 Microsoft Entra 注册应用，选择“移动和桌面应用程序”，重定向 URI 填 http://localhost。请输入应用程序（客户端）ID，不要输入密码或令牌。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 360, height: 24))
        field.placeholderString = "应用程序（客户端）ID · GUID"
        field.setAccessibilityLabel("Microsoft Entra 客户端 ID")
        alert.accessoryView = field
        alert.addButton(withTitle: "继续登录")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { throw CloudFailure("已取消连接 OneDrive。") }
        return try CloudAuthClient(.oneDrive, id: field.stringValue)
    }
}

// The ad-hoc app has no provisioned access group. Use the login Keychain, not iCloud sync.
// https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains
private struct CloudKeychain: CloudAuthStorage {
    private func query(_ provider: CloudProvider) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.felixjiashengfu.capturetodrive.oauth",
         kSecAttrAccount as String: provider.rawValue]
    }

    func read(_ provider: CloudProvider) throws -> Data? {
        var search = query(provider)
        search[kSecReturnData as String] = true
        search[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(search as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw failure(provider) }
        return data
    }

    func write(_ data: Data?, for provider: CloudProvider) throws {
        var item = query(provider)
        guard let data else {
            let status = SecItemDelete(item as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw failure(provider) }
            return
        }
        let value = [kSecValueData as String: data]
        var status = SecItemUpdate(item as CFDictionary, value as CFDictionary)
        if status == errSecItemNotFound {
            item[kSecValueData as String] = data
            item[kSecAttrLabel as String] = "截图归档 · \(provider.title)"
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw failure(provider) }
    }

    private func failure(_ provider: CloudProvider) -> CloudFailure {
        CloudFailure("无法在本机钥匙串中存取 \(provider.title) 授权，请解锁钥匙串并允许访问后重试。")
    }
}
