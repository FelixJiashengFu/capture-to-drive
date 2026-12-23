#if os(macOS)
import Foundation
import Network

/// One listener per authorization. Only open the browser once the OS has reserved the port.
@MainActor
final class CloudAuthLoopback {
    private var pending: CheckedContinuation<CloudAuthGrant, Error>?
    private var attempt: CloudAuthAttempt?
    private var clients: [NWConnection] = []

    func authorize(_ client: CloudAuthClient, timeout: Duration = .seconds(180),
                   open: @escaping @MainActor @Sendable (URL) -> Bool) async throws -> CloudAuthGrant {
        let cancelled = CloudFailure("已取消 \(client.provider.title) 授权。")
        guard !Task.isCancelled else { throw cancelled }
        let failed = CloudFailure("无法启动本机授权回调，请重新连接 \(client.provider.title)。")
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        parameters.requiredInterfaceType = .loopback
        parameters.acceptLocalOnly = true
        guard let listener = try? NWListener(using: parameters) else { throw failed }
        let deadline = Task {
            try await Task.sleep(for: timeout)
            finish(.failure(CloudFailure("\(client.provider.title) 授权超时，请重新连接。")))
        }
        defer {
            deadline.cancel()
            listener.cancel()
            clients.forEach { $0.cancel() }
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                listener.newConnectionHandler = { [weak self] connection in
                    Task { @MainActor in self?.accept(connection) }
                }
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    Task { @MainActor in
                        guard let self, self.pending != nil else { return }
                        switch state {
                        case .ready where self.attempt == nil:
                            guard let port = listener?.port?.rawValue else { return self.finish(.failure(failed)) }
                            let attempt = CloudAuthAttempt(client: client, port: port)
                            self.attempt = attempt
                            if !open(attempt.authorizationURL) {
                                self.finish(.failure(CloudFailure("无法打开系统浏览器，请检查默认浏览器设置。")))
                            }
                        case .failed, .cancelled: self.finish(.failure(failed))
                        default: break
                        }
                    }
                }
                listener.start(queue: .main)
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(cancelled)) }
        }
    }

    private func finish(_ result: Result<CloudAuthGrant, Error>) {
        pending?.resume(with: result)
        pending = nil
    }

    private func accept(_ connection: NWConnection) {
        guard pending != nil, clients.count < 8, case let .hostPort(.ipv4(address), _) = connection.endpoint,
              address.rawValue == IPv4Address.loopback.rawValue else { return connection.cancel() }
        clients.append(connection)
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak connection] in connection?.cancel() }
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        let limit = 16 * 1024
        connection.receive(minimumIncompleteLength: 1, maximumLength: limit - buffer.count) { [weak self] part, _, end, error in
            Task { @MainActor in
                guard let self, self.pending != nil else { return connection.cancel() }
                let data = buffer + (part ?? Data())
                let marker = data.range(of: Data("\r\n\r\n".utf8))
                if marker == nil, error == nil, !end, data.count < limit, data.count > buffer.count {
                    return self.read(connection, data)
                }
                self.clients.removeAll { $0 === connection }
                guard let marker, let attempt = self.attempt, error == nil else { return connection.cancel() }
                let header = String(decoding: data[..<marker.lowerBound], as: UTF8.self)
                do {
                    guard let code = try attempt.code(in: header) else { return self.reply(connection, valid: false) }
                    self.reply(connection, valid: true)
                    self.finish(.success(.code(code, verifier: attempt.verifier, redirectURI: attempt.redirectURI)))
                } catch {
                    self.reply(connection, valid: true)
                    self.finish(.failure(error))
                }
            }
        }
    }

    private func reply(_ connection: NWConnection, valid: Bool) {
        let status = valid ? "200 OK" : "400 Bad Request"
        let body = valid ? "已收到授权响应，请返回「截图归档」查看结果。" : "授权请求无效。"
        let headers = ["HTTP/1.1 \(status)", "Content-Type: text/plain; charset=utf-8", "Cache-Control: no-store",
                       "Referrer-Policy: no-referrer", "Content-Security-Policy: default-src 'none'",
                       "Connection: close", "Content-Length: \(body.utf8.count)", "", body]
        let response = Data(headers.joined(separator: "\r\n").utf8)
        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
    }
}
#endif
