import Foundation

public enum CloudProvider: String, CaseIterable, Codable, Sendable {
    case google, oneDrive

    public var title: String { self == .google ? "Google Drive" : "OneDrive" }
}

public enum CloudDestination: String, CaseIterable, Sendable {
    case google, oneDrive, both, baiduPan, aliPan, weiyun, folder

    public init(saved: String?) {
        self = saved.flatMap(Self.init(rawValue:)) ?? .google
    }

    public var providers: [CloudProvider] {
        switch self {
        case .google: return [.google]
        case .oneDrive: return [.oneDrive]
        case .both: return [.google, .oneDrive]
        case .baiduPan, .aliPan, .weiyun, .folder: return []
        }
    }

    /// A user-selected local folder watched by a separate sync or backup client.
    public var isSync: Bool {
        switch self {
        case .baiduPan, .aliPan, .weiyun: return true
        case .google, .oneDrive, .both, .folder: return false
        }
    }

    public var title: String {
        switch self {
        case .both: return "双云 · Google Drive + OneDrive"
        case .folder: return "仅保存到文件夹"
        case .google: return CloudProvider.google.title
        case .oneDrive: return CloudProvider.oneDrive.title
        case .baiduPan: return "百度网盘"
        case .aliPan: return "阿里云盘"
        case .weiyun: return "腾讯微云"
        }
    }

    public var website: URL? {
        switch self {
        case .baiduPan: return URL(string: "https://pan.baidu.com/")
        case .aliPan: return URL(string: "https://www.alipan.com/")
        case .weiyun: return URL(string: "https://www.weiyun.com/")
        default: return nil
        }
    }

    public var downloadPage: URL? {
        switch self {
        case .baiduPan: return URL(string: "https://pan.baidu.com/download")
        case .aliPan: return URL(string: "https://www.alipan.com/download")
        case .weiyun: return URL(string: "https://www.weiyun.com/download.html")
        default: return nil
        }
    }
}

public struct CloudAccount: Codable, Sendable, Equatable {
    public let provider: CloudProvider
    /// Unique within the provider and bound to the OAuth client; never use the display name for routing.
    public let id: String
    public let label: String

    public init(provider: CloudProvider, id: String, label: String) {
        self.provider = provider
        self.id = id
        self.label = label
    }

    public func matches(_ current: CloudAccount?) -> Bool {
        current?.provider == provider && current?.id == id
    }
}

/// Immutable across both destinations and all retries of one submission.
public struct CloudFile: Sendable {
    public let id: UUID
    public let name: String
    public let contentType: String
    public let data: Data

    public init(id: UUID = UUID(), name: String, contentType: String, data: Data) {
        self.id = id
        self.name = name
        self.contentType = contentType
        self.data = data
    }
}

public struct CloudReceipt: Equatable, Sendable {
    public let id: String
    public let name: String
    public let webURL: URL?

    public init(id: String, name: String, webURL: URL? = nil) {
        self.id = id
        self.name = name
        self.webURL = webURL
    }
}

/// Messages are shown directly in the UI: never include raw OAuth/HTTP responses.
public struct CloudFailure: LocalizedError, Sendable {
    public let message: String
    public let retryable: Bool
    public let requiresLogin: Bool
    public var errorDescription: String? { message }

    public init(_ message: String, retryable: Bool = false, requiresLogin: Bool = false) {
        self.message = message
        self.retryable = retryable
        self.requiresLogin = requiresLogin
    }
}
