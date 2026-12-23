import CaptureCore
import Foundation

extension CloudProgress {
    @MainActor
    func status(count: Int) -> CaptureModel.Status {
        if complete {
            if let part = parts.first, case .sync(let destination, _) = part.output,
               case .saved(let receipt) = part.state {
                return .init(title: "已写入\(destination.title)同步文件夹",
                             detail: "\(receipt.name) · 请在网盘客户端确认云端同步进度。")
            }
            let names = parts.compactMap { part -> String? in
                if case .cloud = part.output { return part.output.title }
                return nil
            }
            let copy = parts.count > names.count ? "  ·  已保留本地副本" : ""
            return .init(title: "已上传到 " + names.joined(separator: " 和 ") + copy, detail: name)
        }
        var failed = false
        let detail = parts.map { part in
            let title = part.output.title
            switch part.state {
            case .waiting: return title + " 等待中"
            case .sending: return title + " 处理中"
            case .saved: return title + " 已完成"
            case .failed(let error):
                failed = true
                return title + "：" + error.message + (error.retryable ? "（将自动重试）" : "")
            }
        }.joined(separator: "  ·  ")
        let title = failed ? "\(count) 项未完成 · 待重试内容仅在内存中" : "正在归档 · 还有 \(count) 项"
        return .init(title: title, detail: detail, needsAttention: failed)
    }

    var syncTarget: (destination: CloudDestination, folder: URL)? {
        guard let part = parts.first, case .sync(let destination, let folder) = part.output else { return nil }
        return (destination, folder)
    }
}

extension CloudSession {
    /// Never hand an arbitrary response URL (or signed upload address) to the system browser.
    func recentLink(for provider: CloudProvider) -> URL? {
        let parts = submissionReport?.parts ?? []
        for part in parts {
            guard case .cloud(let account) = part.output, account.provider == provider,
                  account.matches(accounts[provider]), case .saved(let receipt) = part.state,
                  let url = receipt.webURL, url.scheme == "https", url.user == nil, url.password == nil,
                  url.port == nil, let host = url.host?.lowercased() else { continue }
            switch provider {
            case .google where ["drive.google.com", "docs.google.com"].contains(host): return url
            case .oneDrive where ["onedrive.live.com", "1drv.ms"].contains(host) || host.hasSuffix(".sharepoint.com"): return url
            default: continue
            }
        }
        return nil
    }
}
