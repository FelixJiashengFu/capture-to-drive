import AppKit
import ImageIO
import UniformTypeIdentifiers

struct CaptureImage: Sendable {
    let id = UUID()
    let preview: CGImage
    let payload: Payload

    struct Payload: Sendable {
        let data: Data
        let alreadyPNG: Bool

        func encodedPNG() throws -> Data {
            if alreadyPNG { return data }

            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CaptureImage.decodePixels(from: source) else {
                throw ImageError.invalidData
            }
            let output = NSMutableData()
            guard let encoder = CGImageDestinationCreateWithData(output as CFMutableData, UTType.png.identifier as CFString, 1, nil) else {
                throw ImageError.encodingFailed
            }
            CGImageDestinationAddImage(encoder, image, nil)
            guard CGImageDestinationFinalize(encoder) else { throw ImageError.encodingFailed }
            return output as Data
        }
    }

    enum ImageError: Error {
        case invalidData
        case encodingFailed
    }

    @MainActor
    static func read(from board: NSPasteboard = .general) -> CaptureImage? {
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = board.data(forType: type), let capture = decode(data) {
                return capture
            }
        }
        return NSImage(pasteboard: board)?.tiffRepresentation.flatMap(decode)
    }

    static func read(file url: URL) throws -> CaptureImage {
        let canAccess = url.startAccessingSecurityScopedResource()
        defer { if canAccess { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
              let capture = decode(try Data(contentsOf: url)) else { throw ImageError.invalidData }
        return capture
    }

    private static func decode(_ bytes: Data) -> CaptureImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = decodePixels(from: source) else { return nil }
        let isPNG = (CGImageSourceGetType(source) as String?) == UTType.png.identifier
        return CaptureImage(preview: image, payload: Payload(data: bytes, alreadyPNG: isPNG))
    }

    private static func decodePixels(from source: CGImageSource) -> CGImage? {
        if let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let orientation = metadata[kCGImagePropertyOrientation] as? Int, (2...8).contains(orientation),
           let width = metadata[kCGImagePropertyPixelWidth] as? Int,
           let height = metadata[kCGImagePropertyPixelHeight] as? Int {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height)
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
