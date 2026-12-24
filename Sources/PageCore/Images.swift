import Foundation

public enum ImageLocation: Equatable {
    case local(URL), remote(URL)

    /// Resolves what an author wrote (`https://…`, `photo.png`, `/abs/path`, `~/x`, `file://…`).
    public init?(_ written: String, base: URL?) {
        let s = written.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("data:") {
            guard let u = URL(string: s) ?? URL(string: s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "") else { return nil }
            self = .remote(u); return
        }
        if lower.hasPrefix("//"), let u = URL(string: "https:" + s) { self = .remote(u); return }
        if lower.hasPrefix("file:") {
            guard let u = URL(string: s) else { return nil }
            self = .local(u.standardizedFileURL); return
        }
        func file(_ path: String) -> URL? {
            let p = (path as NSString).expandingTildeInPath
            if p.hasPrefix("/") { return URL(fileURLWithPath: p).standardizedFileURL }
            return base.map { $0.appendingPathComponent(p).standardizedFileURL }
        }
        if let raw = file(s), FileManager.default.fileExists(atPath: raw.path) { self = .local(raw); return }
        guard let u = file(s.removingPercentEncoding ?? s) else { return nil }
        self = .local(u)
    }
}

public enum Images {
    public static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "avif", "heic", "svg", "tiff", "tif", "bmp"]

    public static func escape(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "()'\"<>")
        return path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path
    }

    /// Keeps a URL from ending the markdown link it is written into.
    public static func safe(_ url: String) -> String {
        url.replacingOccurrences(of: " ", with: "%20").replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
    }

    /// Relative when the file sits under the article's folder, absolute otherwise.
    public static func path(to file: URL, from base: URL?) -> String {
        let f = file.standardizedFileURL.path
        if let b = base?.standardizedFileURL.path, f.hasPrefix(b + "/") { return escape(String(f.dropFirst(b.count + 1))) }
        return escape(f)
    }

    /// Relative wherever the file is, climbing out of the folder if need be.
    static func relative(_ file: URL, from folder: URL) -> String {
        let f = file.standardizedFileURL.pathComponents, b = folder.standardizedFileURL.pathComponents
        let shared = zip(f, b).prefix { $0 == $1 }.count
        let path = (Array(repeating: "..", count: b.count - shared) + f.dropFirst(shared)).joined(separator: "/")
        return escape(path).replacingOccurrences(of: ":", with: "%3A")
    }

    public static func rewrite(_ text: String, _ edits: [(NSRange, String)]) -> String {
        let s = NSMutableString(string: text)
        for (r, new) in edits.sorted(by: { $0.0.location > $1.0.location }) { s.replaceCharacters(in: r, with: new) }
        return s as String
    }
}

/// One local file an article uses, however many times it appears.
public struct LocalImage {
    public let file: URL
    public let name: String             // unique inside the exported images folder
    public let ranges: [NSRange]
    public var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    public static func all(in text: String, base: URL?) -> [LocalImage] {
        var order: [URL] = [], ranges: [URL: [NSRange]] = [:]
        for image in Markdown(text).images {
            guard case let .local(file)? = ImageLocation(image.url, base: base) else { continue }
            if ranges[file] == nil { order.append(file) }
            if !(ranges[file, default: []].contains(image.destination)) { ranges[file, default: []].append(image.destination) }
        }
        var taken = Set<String>()
        return order.map { file in
            let stem = file.deletingPathExtension().lastPathComponent, ext = file.pathExtension
            var name = file.lastPathComponent, n = 2
            while !taken.insert(name.lowercased()).inserted {
                name = ext.isEmpty ? "\(stem)-\(n)" : "\(stem)-\(n).\(ext)"; n += 1
            }
            return LocalImage(file: file, name: name, ranges: ranges[file]!)
        }
    }
}

/// Where each local image should point. Empty means "copy it into images/".
public struct Relink {
    public var base = ""
    public var links: [URL: String] = [:]
    public init() {}

    public func destination(for image: LocalImage) -> String? {
        let own = (links[image.file] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { return own.hasSuffix("/") ? own + Images.escape(image.name) : Images.safe(own) }
        let b = base.trimmingCharacters(in: .whitespacesAndNewlines)
        return b.isEmpty ? nil : (b.hasSuffix("/") ? b : b + "/") + Images.escape(image.name)
    }

    /// Spreads a pasted list of URLs over the images: by file name first, then in order.
    /// Accepts bare URLs or whole markdown image links, one or many per line.
    public mutating func assign(pasted: String, to images: [LocalImage], startingAt start: Int = 0) -> Int {
        let re = try! NSRegularExpression(pattern: "https?://[^\\s<>\"')\\]]+")
        let s = pasted as NSString
        var urls = re.matches(in: pasted, range: NSRange(location: 0, length: s.length)).map { s.substring(with: $0.range) }
        let total = urls.count
        var left = images
        func stem(_ s: String) -> String { ((s.removingPercentEncoding ?? s) as NSString).deletingPathExtension.lowercased() }
        for exact in [true, false] {
            urls.removeAll { url in
                let remote = stem(URL(string: url)?.lastPathComponent ?? "")
                guard !remote.isEmpty, let i = left.firstIndex(where: {
                    exact ? stem($0.name) == remote : stem($0.name).count > 3 && remote.contains(stem($0.name))
                }) else { return false }
                links[left.remove(at: i).file] = url
                return true
            }
        }
        // Only guess by position for images from the current row down.
        let below = Set(images.dropFirst(start).map(\.file))
        for (image, url) in zip(left.filter { below.contains($0.file) }, urls) { links[image.file] = url }
        return total
    }
}

public enum Exporter {
    public enum Failure: LocalizedError {
        case wouldReplaceSource
        public var errorDescription: String? { "That would replace the article you’re exporting from." }
        public var recoverySuggestion: String? { "Choose another name or folder." }
    }

    public static func relinked(_ text: String, base: URL?, _ relink: Relink) -> String {
        Images.rewrite(text, LocalImage.all(in: text, base: base).flatMap { i in
            relink.destination(for: i).map { d in i.ranges.map { ($0, d) } } ?? []
        })
    }

    /// Whether anything still needs copying, i.e. the export is a folder and not a lone file.
    public static func needsFolder(_ images: [LocalImage], _ relink: Relink) -> Bool {
        images.contains { $0.exists && relink.destination(for: $0) == nil }
    }

    /// Writes `<destination>/<name>.md` plus `images/`, or a single file when every image is hosted.
    /// Anything already there goes to the Trash, never away for good.
    public static func write(_ text: String, source: URL?, base: URL?, relink: Relink, to destination: URL) throws {
        let fm = FileManager.default
        let images = LocalImage.all(in: text, base: base)
        let target = destination.standardizedFileURL.resolvingSymlinksInPath().path
        for file in [source].compactMap({ $0 }) + images.map(\.file) {
            let p = file.standardizedFileURL.resolvingSymlinksInPath().path
            if p == target || p.hasPrefix(target + "/") { throw Failure.wouldReplaceSource }
        }

        let folder = needsFolder(images, relink)
        var edits: [(NSRange, String)] = []
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? fm.removeItem(at: staging) }
        let staged = staging.appendingPathComponent("export")
        if folder { try fm.createDirectory(at: staged.appendingPathComponent("images"), withIntermediateDirectories: true) }

        for image in images {
            if let d = relink.destination(for: image) {
                edits += image.ranges.map { ($0, d) }
            } else if image.exists {
                try fm.copyItem(at: image.file.resolvingSymlinksInPath(), to: staged.appendingPathComponent("images/\(image.name)"))
                edits += image.ranges.map { ($0, "images/" + Images.escape(image.name)) }
            }
        }
        let data = Data(Images.rewrite(text, edits).utf8)
        let name = destination.lastPathComponent
        try data.write(to: folder ? staged.appendingPathComponent(name + ".md") : staged)
        if fm.fileExists(atPath: destination.path) { try fm.trashItem(at: destination, resultingItemURL: nil) }
        try fm.moveItem(at: staged, to: destination)
    }
}
