import Foundation

/// Copies pages, and the pictures they use, into the library. Originals are only read,
/// and nothing already in the library is replaced.
public enum Importer {
    public struct Result: Equatable {
        public var pages = 0, missing = 0, failed = 0, alreadyThere = 0
        public init() {}

        public var summary: String {
            func count(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(one)\(n == 1 ? "" : "s")" }
            var parts: [String] = []
            if pages > 0 { parts.append("Added \(count(pages, "page"))") }
            if missing > 0 { parts.append("\(count(missing, "image")) missing") }
            if failed > 0 { parts.append("\(count(failed, "file")) couldn’t be copied") }
            if parts.isEmpty { return alreadyThere > 0 ? "Already in your library" : "No Markdown files there" }
            return parts.joined(separator: ", ")
        }
    }

    public static func run(_ sources: [URL], into library: URL) -> Result {
        let library = library.standardizedFileURL.resolvingSymlinksInPath()
        var result = Result(), seen = Set<URL>()
        let all = sources.map { $0.standardizedFileURL.resolvingSymlinksInPath() }.filter { seen.insert($0).inserted }
        // A file selected along with its folder comes in with the folder.
        for source in all where !all.contains(where: { $0 != source && holds($0, source) }) {
            if source == library || holds(library, source) { result.alreadyThere += 1; continue }
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: source.path, isDirectory: &isFolder) else { result.failed += 1; continue }
            guard isFolder.boolValue else {
                if isPage(source) { copy(source, to: free(source.lastPathComponent, in: library), from: nil, library, &result) }
                continue
            }
            let pages = pages(in: source, except: library)
            guard !pages.isEmpty else { continue }
            let home = free(source.lastPathComponent, in: library, folder: true)
            for page in pages { copy(page, to: moved(page, source, home), from: (source, home), library, &result) }
        }
        return result
    }

    private static func isPage(_ f: URL) -> Bool { Shelf.extensions.contains(f.pathExtension.lowercased()) }
    private static func holds(_ folder: URL, _ file: URL) -> Bool { file.path.hasPrefix(folder.path == "/" ? "/" : folder.path + "/") }
    private static func moved(_ file: URL, _ old: URL, _ new: URL) -> URL { new.appendingPathComponent(String(file.path.dropFirst(old.path.count + 1))) }

    private static func pages(in folder: URL, except library: URL) -> [URL] {
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let url as URL in walk {
            let file = url.standardizedFileURL
            if file.lastPathComponent == "node_modules" || file.path == library.path { walk.skipDescendants(); continue }
            if isPage(file), (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { out.append(file) }
        }
        return out
    }

    private static func free(_ name: String, in dir: URL, folder: Bool = false) -> URL {
        let ext = folder ? "" : (name as NSString).pathExtension, stem = folder ? name : (name as NSString).deletingPathExtension
        var url = dir.appendingPathComponent(name), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = dir.appendingPathComponent("\(stem) \(n)" + (ext.isEmpty ? "" : "." + ext)); n += 1 }
        return url
    }

    private static func copy(_ page: URL, to target: URL, from moving: (old: URL, new: URL)?, _ library: URL, _ result: inout Result) {
        let fm = FileManager.default, here = target.deletingLastPathComponent()
        do {
            let data = try Data(contentsOf: page)
            try fm.createDirectory(at: here, withIntermediateDirectories: true)
            var edits: [(NSRange, String)] = []
            let text = String(data: data, encoding: .utf8)
            for image in text.map({ LocalImage.all(in: $0, base: page.deletingLastPathComponent()) }) ?? [] where Images.extensions.contains(image.file.pathExtension.lowercased()) {
                guard image.exists else { result.missing += 1; continue }
                let kept = moving.map { holds($0.old, image.file) } ?? false
                do {
                    let new = try kept ? place(image.file, at: moved(image.file, moving!.old, moving!.new)) : bring(image.file, beside: here, library)
                    // Links that still lead to the right file stay as they were written.
                    for r in image.ranges {
                        let written = (text! as NSString).substring(with: r)
                        if case let .local(u)? = ImageLocation(written, base: here), u.path == new.path { continue }
                        edits.append((r, Images.path(to: new, from: here)))
                    }
                } catch { result.failed += 1 }
            }
            try (edits.isEmpty ? data : Data(Images.rewrite(text!, edits).utf8)).write(to: target, options: .withoutOverwriting)
            // Keeps the library in the order things were written, not the order they arrived.
            if let date = (try? fm.attributesOfItem(atPath: page.path))?[.modificationDate] { try? fm.setAttributes([.modificationDate: date], ofItemAtPath: target.path) }
            result.pages += 1
        } catch { result.failed += 1 }
    }

    private static func place(_ image: URL, at target: URL) throws -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) { return target }     // brought by an earlier page
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: image.resolvingSymlinksInPath(), to: target)
        return target
    }

    /// Puts a picture from elsewhere into `images/` beside the page, once.
    private static func bring(_ image: URL, beside here: URL, _ library: URL) throws -> URL {
        if holds(library, image) { return image }
        let fm = FileManager.default, dir = here.appendingPathComponent("images"), real = image.resolvingSymlinksInPath()
        let same = dir.appendingPathComponent(image.lastPathComponent)
        if fm.contentsEqual(atPath: real.path, andPath: same.path) { return same }
        return try place(image, at: free(image.lastPathComponent, in: dir))
    }
}
