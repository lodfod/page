import Foundation

/// Copies pages, and the files that belong with them, into the library. Originals are only
/// read, and nothing already in the library is replaced.
public enum Importer {
    public struct Result: Equatable {
        public var pages = 0, files = 0, missing = 0, failed = 0, left = 0, alreadyThere = 0
        public init() {}

        public var summary: String {
            func count(_ n: Int, _ one: String) -> String { "\(n.formatted()) \(one)\(n == 1 ? "" : "s")" }
            var parts: [String] = []
            if pages > 0 { parts.append("Added \(count(pages, "page"))" + (files > 0 ? " and \(count(files, "file"))" : "")) }
            if missing > 0 { parts.append("\(count(missing, "linked file")) missing") }
            if failed > 0 { parts.append("\(count(failed, "file")) couldn’t be copied") }
            if parts.isEmpty { return alreadyThere > 0 ? "Already in your library" : "No pages there" }
            if left > 0 { parts.append("\(count(left, "other file")) left out") }
            return parts.joined(separator: ", ")
        }
    }

    /// What comes along with pages. Code, caches and the like stay behind.
    public static let attachments: Set<String> = Images.extensions.union([
        "pdf", "doc", "docx", "pages", "rtf", "rtfd", "odt", "epub", "xls", "xlsx", "numbers", "ods", "csv", "tsv",
        "ppt", "pptx", "key", "odp", "mp3", "m4a", "wav", "aiff", "flac", "ogg", "mp4", "mov", "m4v", "webm", "mkv", "avi",
        "zip", "psd", "ai", "sketch", "fig",
    ])

    /// Everything worth offering in an open panel.
    public static let choosable = Shelf.extensions.union(["html", "zip"])

    public static func run(_ sources: [URL], into library: URL) -> Result {
        let job = ImportJob(library.standardizedFileURL.resolvingSymlinksInPath())
        defer { job.cleanUp() }
        job.plan(sources)
        job.copy()
        return job.result
    }
}

/// First decides where everything goes, then copies, so links can follow whatever was renamed.
private final class ImportJob {
    struct Page { var source: URL, target: URL, post: Medium.Post? }

    let library: URL
    var result = Importer.Result()
    private var pages: [Page] = [], files: [(source: URL, target: URL)] = [], loose: [URL] = []
    private var targets: [String: URL] = [:]          // by where a file came from
    private var notion: [String: URL] = [:]           // by Notion's page id
    private var reserved = Set<String>(), stems: [String: String] = [:], brought = Set<String>()
    private var vaults: [URL: Vault?] = [:], indexes: [URL: Vault] = [:]
    private lazy var planned = Vault(files: pages.map(\.source) + files.map(\.source))
    private var temporary: [URL] = []
    private let fm = FileManager.default

    init(_ library: URL) { self.library = library }
    func cleanUp() { temporary.forEach { try? fm.removeItem(at: $0) } }

    // MARK: Planning

    func plan(_ sources: [URL]) {
        var seen = Set<URL>()
        let all = sources.map { $0.standardizedFileURL.resolvingSymlinksInPath() }.filter { seen.insert($0).inserted }
        // A file selected along with its folder comes in with the folder.
        for source in all where !all.contains(where: { $0 != source && holds($0, source) }) {
            if source == library || holds(library, source) { result.alreadyThere += 1; continue }
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: source.path, isDirectory: &isFolder) else { result.failed += 1; continue }
            let ext = source.pathExtension.lowercased()
            if isFolder.boolValue {
                plan(folder: source, name: source.lastPathComponent)
            } else if ext == "zip" {
                guard let folder = unpack([source]) else { result.failed += 1; continue }
                let inside = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles))?.filter { $0.lastPathComponent != "__MACOSX" } ?? []
                // Most archives hold one folder, which is the one to keep.
                if inside.count == 1, (try? inside[0].resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    plan(folder: inside[0].standardizedFileURL, name: inside[0].lastPathComponent)
                } else { plan(folder: folder, name: source.deletingPathExtension().lastPathComponent) }
            } else if Shelf.extensions.contains(ext) {
                add(source, to: library, under: "")
            } else if let post = Medium.post(at: source) {
                add(source, to: library, under: "", post)
            } else if Importer.attachments.contains(ext) { loose.append(source) }
        }
    }

    private func plan(folder: URL, name: String, unpacking: Bool = true) {
        let found = look(in: folder)
        guard !found.pages.isEmpty else {
            // Notion puts archives inside its archive.
            let zips = found.files.filter { $0.pathExtension.lowercased() == "zip" }
            if unpacking, !zips.isEmpty, let inside = unpack(zips) { plan(folder: inside, name: name, unpacking: false) }
            return
        }
        result.left += found.left
        let home = free(Self.tidy(name), in: library)
        reserve(home)
        func place(_ file: URL) -> (dir: URL, under: String) {
            var new = home, old = home.path
            for part in file.path.dropFirst(folder.path.count + 1).split(separator: "/").dropLast().map(String.init) {
                new.appendPathComponent(stem(part, under: old)); old += "/" + part
            }
            return (new, old)
        }
        for (page, post) in found.pages { let p = place(page); add(page, to: p.dir, under: p.under, post) }
        for file in found.files {
            let p = place(file), target = named(file, in: p.dir, under: p.under)
            files.append((file, target)); targets[key(file)] = target
        }
    }

    private func add(_ page: URL, to dir: URL, under: String, _ post: Medium.Post? = nil) {
        let target = post.map { free(Shelf.name(for: $0.title) + ".md", in: dir) } ?? named(page, in: dir, under: under)
        reserve(target)
        pages.append(Page(source: page, target: target, post: post))
        targets[key(page)] = target
        if let id = Notion.split(page.deletingPathExtension().lastPathComponent)?.id { notion[id] = target }
    }

    private func look(in folder: URL) -> (pages: [(URL, Medium.Post?)], files: [URL], left: Int) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isPackageKey]
        guard let walk = fm.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return ([], [], 0) }
        var pages: [(URL, Medium.Post?)] = [], files: [URL] = [], left = 0
        for case let url as URL in walk {
            let file = url.standardizedFileURL, ext = file.pathExtension.lowercased()
            if ["node_modules", "__MACOSX"].contains(file.lastPathComponent) || file.path == library.path { walk.skipDescendants(); continue }
            let v = try? url.resourceValues(forKeys: keys), regular = v?.isRegularFile == true
            guard regular || v?.isPackage == true else { continue }
            if regular, Shelf.extensions.contains(ext) { pages.append((file, nil)) }
            else if regular, let post = Medium.post(at: file) { pages.append((file, post)) }
            else if Importer.attachments.contains(ext) { files.append(file) }
            else { left += 1 }
        }
        return (pages, files, left)
    }

    private func unpack(_ zips: [URL]) -> URL? {
        let dir = fm.temporaryDirectory.appendingPathComponent("Page-" + UUID().uuidString)
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: true)) != nil else { return nil }
        temporary.append(dir)
        for zip in zips {
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-x", "-k", zip.path, dir.path]
            ditto.standardError = FileHandle.nullDevice
            guard (try? ditto.run()) != nil else { return nil }
            ditto.waitUntilExit()
            guard ditto.terminationStatus == 0 else { return nil }
        }
        return dir.standardizedFileURL.resolvingSymlinksInPath()
    }

    // MARK: Names

    /// Exports name their folder after an id, which says nothing on a shelf.
    private static func tidy(_ name: String) -> String {
        if name.lowercased().hasPrefix("medium-export") { return "Medium" }
        if name.range(of: "ExportBlock-|^(Export-)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-", options: .regularExpression) != nil { return "Notion" }
        return Notion.split(name)?.title ?? name
    }

    /// Drops Notion's id from a name. A page and the folder of its subpages keep matching names.
    private func stem(_ name: String, under parent: String) -> String {
        guard let n = Notion.split(name) else { return name }
        let mine = "\(parent)/\(n.title) \(n.id)"
        if let known = stems[mine] { return known + n.rest }
        var stem = n.title, i = 2
        while !reserved.insert("stem:\(parent)/\(stem)".lowercased()).inserted { stem = "\(n.title) \(i)"; i += 1 }
        stems[mine] = stem
        return stem + n.rest
    }

    private func named(_ file: URL, in dir: URL, under parent: String) -> URL {
        let ext = file.pathExtension
        let target = free(stem(file.deletingPathExtension().lastPathComponent, under: parent) + (ext.isEmpty ? "" : "." + ext), in: dir, ext: ext)
        reserve(target)
        return target
    }

    private func free(_ name: String, in dir: URL, ext: String? = nil) -> URL {
        let ext = ext ?? (name.hasSuffix(".md") ? "md" : ""), stem = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var url = dir.appendingPathComponent(name), n = 2
        while fm.fileExists(atPath: url.path) || reserved.contains(key(url)) {
            url = dir.appendingPathComponent("\(stem) \(n)" + (ext.isEmpty ? "" : "." + ext)); n += 1
        }
        return url
    }

    private func reserve(_ url: URL) { reserved.insert(key(url)) }
    private func key(_ url: URL) -> String { url.path.precomposedStringWithCanonicalMapping.lowercased() }
    private func holds(_ folder: URL, _ file: URL) -> Bool { file.path.hasPrefix(folder.path == "/" ? "/" : folder.path + "/") }

    // MARK: Copying

    func copy() {
        for file in files { attempt { try place(file.source, at: file.target) } }
        for page in pages { attempt { try write(page) } }
        guard result.pages > 0 else { return }
        for file in loose where !brought.contains(key(file)) { attempt { _ = try bring(file, beside: library) } }
    }

    private func attempt(_ work: () throws -> Void) { do { try work() } catch { result.failed += 1 } }

    private func write(_ page: Page) throws {
        let here = page.target.deletingLastPathComponent()
        let data = try Data(contentsOf: page.source)
        var out = data
        if let original = Shelf.decode(data) {
            let text = page.post?.text ?? converted(original, page.source)
            let edits = moves(in: text, of: page, to: here)
            if text != original || !edits.isEmpty { out = Data(Images.rewrite(text, edits).utf8) }
        }
        try fm.createDirectory(at: here, withIntermediateDirectories: true)
        try out.write(to: page.target, options: .withoutOverwriting)
        // Keeps the library in the order things were written, not the order they arrived.
        if let date = page.post?.date ?? (try? fm.attributesOfItem(atPath: page.source.path))?[.modificationDate] as? Date {
            try? fm.setAttributes([.modificationDate: date], ofItemAtPath: page.target.path)
        }
        result.pages += 1
    }

    private func converted(_ original: String, _ source: URL) -> String {
        guard source.pathExtension.lowercased() != "txt" else { return original }
        let plain = original.replacingOccurrences(of: "\r\n", with: "\n")
        var text = plain
        if Notion.split(source.deletingPathExtension().lastPathComponent) != nil { text = Notion.convert(text) }
        let vault = vault(around: source.deletingLastPathComponent()), folder = source.deletingLastPathComponent()
        text = Obsidian.convert(text, everything: vault != nil) { name in
            guard let file = (vault ?? self.planned).find(name, from: folder) else { return nil }
            let isPage = Shelf.extensions.contains(file.pathExtension.lowercased())
            // A page that isn't coming along can't be linked to.
            return isPage && self.targets[self.key(file)] == nil ? nil : (Images.relative(file, from: folder), file)
        }
        return text == plain ? original : text
    }

    /// Links that need to change now that things have moved.
    private func moves(in text: String, of page: Page, to here: URL) -> [(NSRange, String)] {
        let old = page.source.deletingLastPathComponent()
        var edits: [(NSRange, String)] = [], done = Set<Int>(), missing = Set<String>()
        for link in Markdown(text).links where done.insert(link.destination.location).inserted {
            if let id = Notion.id(inLink: link.url), let target = notion[id] {
                edits.append((link.destination, Images.relative(target, from: here))); continue
            }
            let lower = link.url.lowercased()
            if lower.hasPrefix("#") || lower.hasPrefix("//") { continue }
            if lower.range(of: "^[a-z][a-z0-9+.-]*:", options: .regularExpression) != nil, !lower.hasPrefix("file:") { continue }

            var written = link.url, section = ""
            guard case var .local(file)? = ImageLocation(written, base: old) else { continue }
            if !fm.fileExists(atPath: file.path), let cut = written.firstIndex(where: { $0 == "#" || $0 == "?" }),
               case let .local(f)? = ImageLocation(String(written[..<cut]), base: old) {
                section = String(written[cut...]); written = String(written[..<cut]); file = f
            }
            if !fm.fileExists(atPath: file.path), let found = vault(around: old)?.find(written.removingPercentEncoding ?? written, from: old) { file = found }

            let new: URL
            if let target = targets[key(file)] { new = target } else {
                guard Importer.attachments.contains(file.pathExtension.lowercased()) else { continue }
                guard fm.fileExists(atPath: file.path) else { missing.insert(key(file)); continue }
                do { new = try bring(file, beside: here) } catch { result.failed += 1; continue }
            }
            // Links that still lead to the right file stay as they were written.
            if case let .local(u)? = ImageLocation(written, base: here), key(u) == key(new) { continue }
            edits.append((link.destination, Images.relative(new, from: here) + section))
        }
        result.missing += missing.count
        return edits
    }

    private func place(_ file: URL, at target: URL) throws {
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: file.resolvingSymlinksInPath(), to: target)
        result.files += 1
    }

    /// Puts a file from elsewhere into `images/` or `files/` beside the page, once.
    private func bring(_ file: URL, beside here: URL) throws -> URL {
        if holds(library, file) { return file }
        brought.insert(key(file))
        let ext = file.pathExtension
        let dir = here.appendingPathComponent(Images.extensions.contains(ext.lowercased()) ? "images" : "files")
        let same = dir.appendingPathComponent(file.lastPathComponent)
        if fm.contentsEqual(atPath: file.resolvingSymlinksInPath().path, andPath: same.path) { return same }
        let target = free(file.lastPathComponent, in: dir, ext: ext)
        try place(file, at: target)
        return target
    }

    // MARK: Vaults

    /// The Obsidian vault a folder is in, if any.
    private func vault(around folder: URL) -> Vault? {
        if let known = vaults[folder] { return known }
        var at = folder, found: Vault?
        while at.path != "/", at.path != NSHomeDirectory() {
            var isFolder: ObjCBool = false
            if fm.fileExists(atPath: at.appendingPathComponent(".obsidian").path, isDirectory: &isFolder), isFolder.boolValue {
                found = indexes[at] ?? Vault(folder: at)
                indexes[at] = found
                break
            }
            at.deleteLastPathComponent()
        }
        vaults[folder] = .some(found)
        return found
    }
}

/// Finds files by name alone, the way wiki links are written.
struct Vault {
    private var names: [String: [URL]] = [:]

    init(files: [URL]) { for f in files { names[Self.fold(f.lastPathComponent), default: []].append(f) } }

    init(folder: URL) {
        let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        self.init(files: (walk?.allObjects as? [URL] ?? []).map(\.standardizedFileURL).filter { !$0.pathExtension.isEmpty })
    }

    private static func fold(_ s: String) -> String { s.precomposedStringWithCanonicalMapping.lowercased() }

    /// The one in the same folder, or else the one closest to the top.
    func find(_ written: String, from folder: URL) -> URL? {
        let path = Self.fold(written).split(separator: "/").filter { $0 != "." && $0 != ".." }.joined(separator: "/")
        guard let last = path.split(separator: "/").last else { return nil }
        for ext in ["", ".md", ".mdx", ".markdown"] {
            let found = (names[last + ext] ?? []).filter { Self.fold($0.path).hasSuffix("/" + path + ext) }
            if let near = found.first(where: { $0.deletingLastPathComponent().path == folder.path }) { return near }
            if let top = found.min(by: { ($0.pathComponents.count, $0.path) < ($1.pathComponents.count, $1.path) }) { return top }
        }
        return nil
    }
}
