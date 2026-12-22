import AppKit
import ImageIO

/// Loads local and remote images off the main thread and remembers them.
final class ImageStore {
    static let shared = ImageStore()
    static let loaded = Notification.Name("PageImageLoaded")

    enum State { case loading, failed, ready(NSImage) }
    private struct Key: Hashable { let url: URL; let modified: Date?; let pixels: Int }
    private var states: [Key: State] = [:]
    private let queue = DispatchQueue(label: "images", qos: .userInitiated, attributes: .concurrent)
    private let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 16 << 20, diskCapacity: 256 << 20)
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    private func key(_ url: URL, _ pixels: Int) -> Key {
        Key(url: url, modified: url.isFileURL ? (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date : nil, pixels: pixels)
    }

    func state(_ url: URL, pixels: Int = 2400) -> State {
        let k = key(url, pixels)
        if let s = states[k] { return s }
        states[k] = .loading
        let finish = { (image: NSImage?) in
            DispatchQueue.main.async {
                self.states[k] = image.map { .ready($0) } ?? .failed
                NotificationCenter.default.post(name: Self.loaded, object: url)
            }
        }
        if url.isFileURL {
            queue.async { finish((try? Data(contentsOf: url)).flatMap { Self.decode($0, pixels) }) }
        } else {
            session.dataTask(with: url) { data, response, _ in
                let ok = (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? true
                finish(ok ? data.flatMap { Self.decode($0, pixels) } : nil)
            }.resume()
        }
        return .loading
    }

    /// Forget failures so they are tried again (network back, file restored).
    func retry() {
        let failed = states.filter { if case .failed = $0.value { return true }; return false }
        failed.keys.forEach { states[$0] = nil }
        failed.keys.forEach { NotificationCenter.default.post(name: Self.loaded, object: $0.url) }
    }

    static func decode(_ data: Data, _ pixels: Int) -> NSImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let w = p[kCGImagePropertyPixelWidth] as? CGFloat, let h = p[kCGImagePropertyPixelHeight] as? CGFloat,
           let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: min(CGFloat(pixels), max(w, h)),
           ] as CFDictionary) {
            // Natural size, as a browser would lay it out.
            let ratio = max(w, h) / CGFloat(max(image.width, image.height))
            return NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) * ratio, height: CGFloat(image.height) * ratio))
        }
        guard let vector = NSImage(data: data), vector.isValid, vector.size.width > 0, vector.size.height > 0 else { return nil }
        return vector
    }
}
