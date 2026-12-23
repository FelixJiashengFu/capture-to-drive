import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public extension CloudFile {
    static func screenshot(_ png: Data) -> CloudFile {
        CloudFile(name: "Screenshot-\(CaptureQueue.newIdentifier()).png", contentType: "image/png", data: png)
    }
}

/// Capture just the source identity during preview, then read it once after the user submits.
public struct CloudSource: Sendable {
    public let url: URL
    private let version: Version?

    private struct Version: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let seconds: Int
        let nanos: Int

        init(_ value: stat) {
            device = value.st_dev
            inode = value.st_ino
            size = value.st_size
            #if canImport(Darwin)
            seconds = value.st_mtimespec.tv_sec
            nanos = value.st_mtimespec.tv_nsec
            #else
            seconds = value.st_mtim.tv_sec
            nanos = value.st_mtim.tv_nsec
            #endif
        }
    }

    public init(_ url: URL) {
        self.url = url
        #if os(macOS)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #endif
        var info = stat()
        version = url.isFileURL && lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
            ? Version(info) : nil
    }

    /// Keep large folder-mode files on disk. A file absent at preview can be retried when it appears.
    func verifiedForDiskCopy() throws -> CloudSource {
        let current = CloudSource(url)
        guard let live = current.version, version == nil || version == live else {
            throw CloudFailure("文件不可读或已发生变化，请重新复制并粘贴。")
        }
        return current
    }

    public func snapshot(limit: Int) throws -> CloudFile {
        let invalid = CloudFailure("请选择可读取的普通文件。")
        let tooLarge = CloudFailure("超出内存队列的剩余空间（共 128 MiB）。请稍后重试或使用文件夹模式。")
        guard url.isFileURL, let version, limit >= 0 else { throw invalid }
        #if os(macOS)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #endif
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw invalid }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var before = stat()
        guard fstat(fd, &before) == 0, (before.st_mode & S_IFMT) == S_IFREG, before.st_size >= 0 else { throw invalid }
        let changed = CloudFailure("文件在预览后发生变化，请重新复制并粘贴。")
        guard Version(before) == version else { throw changed }
        guard before.st_size <= limit else { throw tooLarge }
        var bytes = Data()
        bytes.reserveCapacity(Int(before.st_size))
        while let chunk = try input.read(upToCount: min(1024 * 1024, limit - bytes.count + 1)), !chunk.isEmpty {
            guard chunk.count <= limit - bytes.count else { throw tooLarge }
            bytes.append(chunk)
        }
        var after = stat()
        guard fstat(fd, &after) == 0, before.st_size == bytes.count, Version(after) == version else { throw changed }
        return CloudFile(name: url.lastPathComponent, contentType: "application/octet-stream", data: bytes)
    }
}
