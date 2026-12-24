import Foundation

/// Runs `change` on the parts of a line that aren't inline code.
private func outsideCode(_ line: String, _ change: (String) -> String) -> String {
    guard line.contains("`") else { return change(line) }
    let s = line as NSString, re = try! NSRegularExpression(pattern: "(?<!`)(`+)(?!`).*?(?<!`)\\1(?!`)")
    var out = "", at = 0
    for m in re.matches(in: line, range: NSRange(location: 0, length: s.length)) {
        out += change(s.substring(with: NSRange(location: at, length: m.range.location - at))) + s.substring(with: m.range)
        at = NSMaxRange(m.range)
    }
    return out + change(s.substring(from: at))
}

private extension String {
    func replacing(_ pattern: String, _ change: (_ groups: [String]) -> String) -> String {
        let s = self as NSString, re = try! NSRegularExpression(pattern: pattern)
        var out = "", at = 0
        for m in re.matches(in: self, range: NSRange(location: 0, length: s.length)) {
            out += s.substring(with: NSRange(location: at, length: m.range.location - at))
            out += change((0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : s.substring(with: m.range(at: $0)) })
            at = NSMaxRange(m.range)
        }
        return out + s.substring(from: at)
    }
}

private extension Markdown {
    /// Each line without its break, and whether it is prose rather than code or front matter.
    var parts: [(text: String, prose: Bool)] {
        lines.map { l in
            let prose: Bool
            switch l.kind { case .code, .fence, .meta: prose = false; default: prose = true }
            return (String(decoding: chars[l.content.location..<NSMaxRange(l.content)], as: UTF16.self), prose)
        }
    }
}

/// Notion's “Markdown & CSV” export.
enum Notion {
    /// `Trip notes 0123…cdef` into its title and id. `rest` is the `_all` some tables end with.
    static func split(_ name: String) -> (title: String, id: String, rest: String)? {
        guard let r = name.range(of: " [0-9a-f]{32}(_all)?$", options: .regularExpression), r.lowerBound > name.startIndex else { return nil }
        let tail = name[r].dropFirst()
        return (String(name[..<r.lowerBound]), String(tail.prefix(32)), String(tail.dropFirst(32)))
    }

    /// The page a `notion.so` link leads to.
    static func id(inLink url: String) -> String? {
        guard url.range(of: "^https?://([a-z0-9-]+\\.)?notion\\.(so|site|com)/", options: .regularExpression) != nil else { return nil }
        let path = url.prefix { $0 != "?" && $0 != "#" }.replacingOccurrences(of: "([0-9a-f]{8})-([0-9a-f]{4})-([0-9a-f]{4})-([0-9a-f]{4})-([0-9a-f]{12})$", with: "$1$2$3$4$5", options: .regularExpression)
        guard let r = path.range(of: "(?<![0-9a-f])[0-9a-f]{32}$", options: .regularExpression) else { return nil }
        return String(path[r])
    }

    static func convert(_ text: String) -> String { callouts(captions(text)) }

    /// Notion writes a caption twice, and uses the file's name when there is none.
    private static func captions(_ text: String) -> String {
        let m = Markdown(text)
        var edits: [(NSRange, String)] = []
        for (i, line) in m.lines.enumerated() {
            let spans = m.spans(for: line)
            for s in spans {
                guard case let .image(alt, url) = s.kind, !alt.isEmpty, s.destination != nil else { continue }
                let name = ((url.removingPercentEncoding ?? url) as NSString).lastPathComponent
                if [name, (name as NSString).deletingPathExtension, "Untitled"].contains(alt) { edits.append((s.inner, "")); continue }
                guard spans.count == 1, m.isFigure(line, spans), let next = m.lines[(i + 1)...].first(where: { $0.kind != .blank }), next.kind == .paragraph,
                      m.plain(next) == alt || String(decoding: m.chars[next.content.location..<NSMaxRange(next.content)], as: UTF16.self) == alt else { continue }
                edits.append((NSRange(location: NSMaxRange(line.content), length: NSMaxRange(next.content) - NSMaxRange(line.content)), ""))
            }
        }
        return Images.rewrite(text, edits)
    }

    /// `<aside>` becomes a quote, and a toggle its heading and contents.
    private static func callouts(_ text: String) -> String {
        guard text.contains("<aside>") || text.contains("<details") else { return text }
        let parts = Markdown(text).parts
        var out: [String] = [], i = 0
        while i < parts.count {
            let (line, prose) = parts[i]
            let bare = line.trimmingCharacters(in: .whitespaces)
            guard prose else { out.append(line); i += 1; continue }
            if bare.hasPrefix("<aside>"), let end = parts[i...].firstIndex(where: { $0.prose && $0.text.trimmingCharacters(in: .whitespaces).hasSuffix("</aside>") }) {
                let lead = String(line.prefix { $0 == " " || $0 == "\t" })
                var inside = parts[i...end].map { $0.text.hasPrefix(lead) ? String($0.text.dropFirst(lead.count)) : $0.text }
                inside[0] = String(inside[0].dropFirst(7))
                inside[inside.count - 1] = inside.last!.replacingOccurrences(of: "</aside>", with: "")
                func blank(_ s: String) -> Bool { s.allSatisfy(\.isWhitespace) }
                while let f = inside.first, blank(f) { inside.removeFirst() }
                while let l = inside.last, blank(l) { inside.removeLast() }
                // The icon sits on a line of its own.
                if inside.count > 2, blank(inside[1]), inside[0].count <= 2, !inside[0].contains(where: { $0.isLetter || $0.isASCII && $0.isNumber }) {
                    inside.replaceSubrange(0...2, with: [inside[0] + " " + inside[2]])
                }
                out += inside.map { lead + (blank($0) ? ">" : "> " + $0) }
                i = end + 1; continue
            }
            let open = outsideCode(line) { $0.replacing("</?details[^>]*>") { _ in "" }.replacing("<summary>(.*?)</summary>") { g in
                let t = g[1].trimmingCharacters(in: .whitespaces)
                return t.isEmpty || t.contains("**") ? t : "**\(t)**"
            } }
            if open == line || !open.allSatisfy(\.isWhitespace) { out.append(open) }
            i += 1
        }
        return out.joined(separator: "\n")
    }
}

enum Obsidian {
    /// Turns wiki links into ordinary ones. `everything` is for pages from a vault; elsewhere only links
    /// that lead somewhere are touched, since `[[…]]` may just be text.
    static func convert(_ text: String, everything: Bool, find: (String) -> (path: String, file: URL)?) -> String {
        guard everything || text.contains("[[") else { return text }
        let parts = Markdown(text).parts
        let marks = parts.filter(\.prose).reduce(0) { n, p in var c = n; _ = outsideCode(p.text) { c += $0.components(separatedBy: "%%").count - 1; return $0 }; return c }
        var inComment = false
        return parts.map { line, prose in
            guard prose else { return line }
            var line = line
            if everything {
                line = line.replacing("^(\\s*(?:>\\s*)+)\\[!([^\\]\\s|]+)[^\\]]*\\][+-]?\\s*(.*)$") { g in
                    let title = g[3].isEmpty ? g[2].replacingOccurrences(of: "-", with: " ").capitalized : g[3]
                    return g[1] + (title.contains("**") ? title : "**\(title)**")
                }
                line = line.replacing("(^|\\s+)\\^[A-Za-z0-9-]+\\s*$") { _ in "" }
            }
            return outsideCode(line) { s in
                var s = s.replacing("(!?)\\[\\[([^\\[\\]]+)\\]\\]") { link($0, everything, find) }
                guard everything else { return s }
                s = s.replacing("!\\[(?:([^\\]|]*)\\|)?\\d+(?:x\\d+)?\\]\\(") { "![\($0[1])](" }
                s = s.replacing("==(?=\\S)([^=]+?)(?<=\\S)==") { $0[1].contains("*") ? $0[1] : "**\($0[1])**" }
                if marks > 0, marks % 2 == 0 {
                    s = s.replacing("%%") { _ in inComment.toggle(); return inComment ? "<!--" : "-->" }
                }
                return s
            }
        }.joined(separator: "\n")
    }

    /// `[[Page#Heading|words]]`, or `![[file|size]]`.
    private static func link(_ g: [String], _ everything: Bool, _ find: (String) -> (path: String, file: URL)?) -> String {
        let bits = g[2].replacingOccurrences(of: "\\|", with: "|").components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
        let way = bits[0].components(separatedBy: "#"), name = way[0].trimmingCharacters(in: .whitespaces)
        let isSize = { (s: String) in s.range(of: "^\\d+(x\\d+)?$", options: .regularExpression) != nil }
        let given = bits.dropFirst().filter { !(g[1] == "!" && isSize($0)) }.joined(separator: " ")
        let section = way.count > 1 && !way.last!.hasPrefix("^") ? way.last!.trimmingCharacters(in: .whitespaces) : ""
        let anchor = section.isEmpty ? "" : "#" + Images.escape(Markdown.anchor(section))
        let short = (name as NSString).lastPathComponent
        let words = Markdown.escape(!given.isEmpty ? given : name.isEmpty ? section : section.isEmpty ? short : "\(short) > \(section)")

        if name.isEmpty { return !everything ? g[0] : anchor.isEmpty ? words : "[\(words)](\(anchor))" }
        let found = find(name)
        if g[1] == "!", Images.extensions.contains((found?.file.pathExtension ?? (name as NSString).pathExtension).lowercased()) {
            guard found != nil || everything else { return g[0] }
            return "![\(Markdown.escape(given))](\(found?.path ?? Images.escape(name)))"
        }
        if let found { return "[\(words)](\(found.path)\(anchor))" }
        if everything, Importer.attachments.contains((name as NSString).pathExtension.lowercased()) { return "[\(words)](\(Images.escape(name)))" }
        return everything ? words : g[0]
    }
}
