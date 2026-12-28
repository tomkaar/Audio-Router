import AppKit
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Artwork supplied as image bytes by a browser tab. This cache has no network access.
@MainActor
@Observable
final class BrowserArtwork {
    struct Key: Hashable {
        let browserID: String
        let tabID: Int
        let sources: [String]

        init?(browserID: String, session: BrowserTabSession) {
            guard !session.artwork.isEmpty else { return nil }
            self.browserID = browserID
            tabID = session.tabID
            sources = session.artwork.prefix(4).map(\.src)
        }
    }

    struct Reply: Codable {
        let requestId: UUID
        let data: Data?
    }

    nonisolated static let capacity = 40
    // The browser can send a larger image to the host, which shrinks it for the local API's 64 KiB body limit.
    nonisolated static let maxDownloadBytes = 256 * 1024
    nonisolated static let maxImageBytes = 44 * 1024
    nonisolated static let maxArtworkMessageBytes = ((maxDownloadBytes + 2) / 3) * 4 + 128
    private nonisolated static let maxSourcePixels = 4096 * 1024
    private nonisolated static let maxSourceSide = 4096
    private nonisolated static let thumbnailPixels = 192
    /// The same types as the extension's `IMAGE_TYPES`. AVIF: YouTube sends it for some covers whatever the request accepts.
    private nonisolated static let imageTypes: Set<String> = [
        "public.avif", UTType.jpeg.identifier, UTType.png.identifier, UTType.webP.identifier,
    ]

    private(set) var images: [Key: NSImage] = [:]
    @ObservationIgnored private var recent: [Key] = []
    @ObservationIgnored private var pending: [UUID: Key] = [:]

    /// Reserve a slot for a visible cover. Keep only the most recently requested covers and outstanding replies.
    func request(_ key: Key) -> UUID? {
        if let index = recent.firstIndex(of: key) {
            recent.remove(at: index)
            recent.append(key)
            return nil
        }
        recent.append(key)
        if recent.count > Self.capacity { remove(recent[0]) }
        let id = UUID()
        pending[id] = key
        return id
    }

    func receive(_ reply: Reply, browserID: String) {
        guard let key = pending[reply.requestId], key.browserID == browserID else { return }
        pending[reply.requestId] = nil
        if let data = reply.data, let image = Self.thumbnail(data, limit: Self.maxImageBytes) {
            images[key] = NSImage(cgImage: image, size: .zero)
        } else {
            // A later panel visit can try again if the image could not be loaded.
            remove(key)
        }
    }

    func retain(browserID: String, keys: Set<Key>) {
        for key in recent where key.browserID == browserID && !keys.contains(key) { remove(key) }
    }

    private func remove(_ key: Key) {
        recent.removeAll { $0 == key }
        images[key] = nil
        pending = pending.filter { $0.value != key }
    }

    /// Runs on the native host's artwork queue. Smaller replies can be forwarded as already encoded.
    nonisolated static func bodyForLocalAPI(_ body: Data) -> Data? {
        guard let reply = try? JSONDecoder().decode(Reply.self, from: body) else { return nil }
        if (reply.data?.count ?? 0) <= maxImageBytes, body.count <= HTTPRequestParser.maxBodyBytes { return body }

        let image = reply.data.flatMap { thumbnail($0, limit: maxDownloadBytes) }
        let reduced = image.flatMap(relayImage)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return try? encoder.encode(Reply(requestId: reply.requestId, data: reduced))
    }

    private nonisolated static func relayImage(_ image: CGImage) -> Data? {
        for type in [UTType.png.identifier, UTType.jpeg.identifier] {
            let buffer = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(buffer, type as CFString, 1, nil) else { continue }
            let options = [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary
            CGImageDestinationAddImage(destination, image, options)
            if CGImageDestinationFinalize(destination), buffer.length <= maxImageBytes {
                return buffer as Data
            }
        }
        return nil
    }

    private nonisolated static func thumbnail(_ data: Data, limit: Int) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard data.count <= limit,
              let source = CGImageSourceCreateWithData(data as CFData, options),
              let type = CGImageSourceGetType(source), imageTypes.contains(type as String),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...maxSourceSide).contains(width),
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...min(maxSourceSide, maxSourcePixels / width)).contains(height)
        else { return nil }

        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary),
              thumbnail.width <= thumbnailPixels, thumbnail.height <= thumbnailPixels
        else { return nil }
        return thumbnail
    }
}
