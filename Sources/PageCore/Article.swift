import Foundation

/// What the library shows for one file.
public struct Article: Equatable {
    public var file: URL
    public var modified: Date
    public var title: String
    public var excerpt = ""
    public var image: ImageLocation?
    public var words = 0
    public var text = ""
    public var minutes: Int { max(1, Int((Double(words) / 238).rounded())) }

    public init(file: URL, modified: Date, text: String?) {
        self.file = file; self.modified = modified
        title = file.deletingPathExtension().lastPathComponent
        guard let text else { return }
        self.text = text
        words = text.split(whereSeparator: \.isWhitespace).count

        // The opening is enough for a summary, however long the article is.
        let m = Markdown(String(text.prefix(12_000)).replacingOccurrences(of: "\r\n", with: "\n"))
        let titleLine = m.lines.firstIndex { if case .heading = $0.kind { return $0.body.length > 0 }; return false }
        if let meta = m.metaTitle { title = meta } else if let i = titleLine { title = m.plain(m.lines[i]) }

        // The code around the words in MDX says nothing about the page.
        let isMDX = file.pathExtension.lowercased() == "mdx"
        var opening: [String] = [], inCode = false
        for (i, line) in m.lines.enumerated() where i != titleLine {
            let spans = m.spans(for: line)
            if image == nil, let first = Markdown.images(in: spans).first { image = ImageLocation(first.url, base: file.deletingLastPathComponent()) }
            if isMDX {
                if line.kind != .paragraph { inCode = false } else if i == 0 || m.lines[i - 1].kind != .paragraph {
                    inCode = m.plain(line).range(of: "^(import\\s.*['\"{]|export\\s+(const|let|function|default|\\{|\\*)|<[A-Za-z/>]|\\{)", options: .regularExpression) != nil
                }
                if inCode { continue }
            }
            guard excerpt.isEmpty else { if image != nil { break }; continue }
            if line.kind == .paragraph, !m.isFigure(line, spans) { opening.append(m.plain(line)) } else if !opening.isEmpty { excerpt = opening.joined(separator: " ") }
        }
        if excerpt.isEmpty { excerpt = opening.joined(separator: " ") }
        excerpt = String(excerpt.prefix(320))
    }

    public func matches(_ query: String) -> Bool {
        [title, text].contains { $0.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

public enum Shelf {
    public static let extensions: Set<String> = ["md", "markdown", "mdown", "mdx", "txt"]
    static let limit = 5000

    /// Every article under a folder, newest first. Unchanged files are reused from `known`.
    public static func scan(_ folder: URL, known: [Article] = []) -> [Article] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .fileSizeKey, .ubiquitousItemDownloadingStatusKey]
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let old = Dictionary(known.map { ($0.file, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [Article] = []
        for case let url as URL in walk {
            if url.lastPathComponent == "node_modules" { walk.skipDescendants(); continue }
            guard extensions.contains(url.pathExtension.lowercased()), let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
            let file = url.standardizedFileURL, date = v.contentModificationDate ?? .distantPast
            if let same = old[file], same.modified == date { out.append(same) } else {
                // Don't pull files down from iCloud just to list them.
                let here = v.ubiquitousItemDownloadingStatus.map { $0 == .current } ?? true
                let readable = here && (v.fileSize ?? 0) < 4_000_000
                out.append(Article(file: file, modified: date, text: readable ? (try? Data(contentsOf: file)).flatMap(decode) : nil))
            }
            if out.count == limit { break }
        }
        return out.sorted { $0.modified > $1.modified }
    }

    /// Creates `<title>.md` with the title as its heading.
    public static func create(_ title: String, in folder: URL) throws -> URL {
        let url = free(title, in: folder)
        try Data("# \(title.trimmingCharacters(in: .whitespacesAndNewlines))\n\n".utf8).write(to: url, options: .withoutOverwriting)
        return url
    }

    /// Text files from elsewhere aren't always UTF-8.
    public static func decode(_ data: Data) -> String? {
        if let s = String(data: data, encoding: .utf8) { return s }
        var s: NSString?
        return NSString.stringEncoding(for: data, encodingOptions: nil, convertedString: &s, usedLossyConversion: nil) == 0 ? nil : s as String?
    }

    static func name(for title: String) -> String {
        let clean = title.components(separatedBy: CharacterSet(charactersIn: "/:\\\n")).joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return clean.isEmpty ? "Untitled" : String(clean.prefix(80)).trimmingCharacters(in: .whitespaces)
    }

    /// A file name for a title that nothing in the folder is using.
    public static func free(_ title: String, in folder: URL) -> URL {
        let name = name(for: title)
        var url = folder.appendingPathComponent(name + ".md"), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("\(name) \(n).md"); n += 1 }
        return url
    }
}
