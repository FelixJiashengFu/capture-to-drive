import AppKit
import ImageIO
import UniformTypeIdentifiers

struct ClipboardImage {
    let id = UUID()
    let preview: CGImage
    let payload: Payload

    struct Payload: Sendable {
        let data: Data
        let alreadyPNG: Bool

        func encodedPNG() throws -> Data {
            if alreadyPNG { return data }

            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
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
    static func read(from board: NSPasteboard = .general) -> ClipboardImage? {
        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = board.data(forType: type), let capture = decode(data) {
                return capture
            }
        }
        return NSImage(pasteboard: board)?.tiffRepresentation.flatMap(decode)
    }

    private static func decode(_ bytes: Data) -> ClipboardImage? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let isPNG = (CGImageSourceGetType(source) as String?) == UTType.png.identifier
        return ClipboardImage(preview: image, payload: Payload(data: bytes, alreadyPNG: isPNG))
    }
}
