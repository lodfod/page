import Foundation

/// The HTML posts in a Medium export.
enum Medium {
    struct Post { var title: String, date: Date?, text: String }

    /// Nil for any other web page, including the rest of what Medium exports.
    static func post(at file: URL) -> Post? {
        guard ["html", "htm"].contains(file.pathExtension.lowercased()),
              ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) < 20_000_000,
              let html = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return post(html)
    }

    static func post(_ html: String) -> Post? {
        guard html.contains("data-field=\"body\""), html.contains("h-entry") else { return nil }
        let page = Node.parse(html)
        guard let body = page.first({ $0.attributes["data-field"] == "body" }) else { return nil }
        let title = page.first { $0.has("p-name") }?.plain ?? ""
        var writer = Writer()
        writer.write(body)
        var blocks = writer.blocks
        // Posts without a title are named after their first words, which needn't be said twice.
        if !writer.titled, !title.isEmpty, !body.plain.hasPrefix(title.trimmingCharacters(in: CharacterSet(charactersIn: "… "))) {
            blocks.insert("# " + Markdown.escape(title), at: 0)
        }
        let stamp = page.first { $0.has("dt-published") }?.attributes["datetime"]
        return Post(title: title, date: stamp.flatMap(date), text: blocks.joined(separator: "\n\n") + "\n")
    }

    private static func date(_ s: String) -> Date? {
        let f = ISO8601DateFormatter()
        if let d = f.date(from: s) { return d }
        f.formatOptions.insert(.withFractionalSeconds)
        return f.date(from: s)
    }

    private struct Writer {
        var blocks: [String] = []
        var titled = false

        mutating func write(_ node: Node) {
            for n in node.children {
                switch n.tag {
                case "": if !n.plain.isEmpty { add(Self.opening(Markdown.escape(n.plain))) }
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    let words = n.inline.replacingOccurrences(of: "  \n", with: " ")
                    if n.has("graf--title"), !titled { titled = true; add("# " + words) }
                    else if n.has("graf--subtitle") { add("*\(Markdown.escape(n.plain))*") }
                    else { add((n.tag < "h4" ? "## " : "### ") + words) }
                case "p": add(Self.opening(n.inline))
                case "blockquote": add(n.inline.components(separatedBy: "\n").map { "> " + $0 }.joined(separator: "\n"))
                case "pre":
                    let code = n.raw.trimmingCharacters(in: .newlines), lang = n.attributes["data-code-block-lang"] ?? ""
                    let fence = code.contains("```") ? "````" : "```"
                    add("\(fence)\(lang)\n\(code)\n\(fence)")
                case "ul", "ol": add(list(n, "").joined(separator: "\n"))
                case "hr": if !blocks.isEmpty, blocks.last != "---" { blocks.append("---") }
                case "figure": figure(n)
                case "img", "iframe", "script": figure(Node(children: [n]))
                case "style", "noscript", "br": break
                case "a", "strong", "b", "em", "i", "code", "span": add(n.inline)
                default:
                    if n.has("graf--mixtapeEmbed"), let a = n.first({ $0.tag == "a" && !$0.plain.isEmpty }), let to = a.attributes["href"] {
                        add("[\(Markdown.escape((a.first { $0.tag == "strong" } ?? a).plain))](\(Images.safe(to)))")
                    } else { write(n) }
                }
            }
        }

        private mutating func add(_ s: String) { if s.contains(where: { !$0.isWhitespace }), !["# ", "## ", "### ", "> ", "**"].contains(s) { blocks.append(s) } }

        private func list(_ node: Node, _ lead: String) -> [String] {
            var n = 0
            return node.children.filter { $0.tag == "li" }.flatMap { item -> [String] in
                n += 1
                let mark = node.tag == "ol" ? "\(n). " : "- ", inner = lead + String(repeating: " ", count: mark.count)
                let nested = item.children.filter { ["ul", "ol"].contains($0.tag) }
                let words = Node(children: item.children.filter { !["ul", "ol"].contains($0.tag) }).inline.replacingOccurrences(of: "\n", with: "\n" + inner)
                return [lead + mark + words] + nested.flatMap { list($0, inner) }
            }
        }

        private mutating func figure(_ n: Node) {
            // Alt text can't hold links, so a caption keeps only its words.
            let caption = (n.first { $0.tag == "figcaption" }?.plain ?? "").replacingOccurrences(of: "[", with: "(").replacingOccurrences(of: "]", with: ")")
            let images = n.all { $0.tag == "img" && $0.attributes["src"] != nil }
            for (i, image) in images.enumerated() { add("![\(i == images.count - 1 ? caption : "")](\(Images.safe(image.attributes["src"]!)))") }
            guard images.isEmpty, let embed = n.first({ ["iframe", "script"].contains($0.tag) && $0.attributes["src"] != nil }) else { return }
            var to = embed.attributes["src"]!
            if to.hasPrefix("//") { to = "https:" + to }
            if to.contains("gist.github.com"), to.hasSuffix(".js") { to.removeLast(3) }
            add("[\(caption.isEmpty ? "Embedded content" : Markdown.escape(caption))](\(Images.safe(to)))")
        }

        /// Keeps a paragraph's first characters from making it a heading, list or quote.
        private static func opening(_ s: String) -> String {
            if s.range(of: "^(#{1,6}\\s|[-+]\\s|>|[-=]{2,}\\s*$)", options: .regularExpression) != nil { return "\\" + s }
            if let r = s.range(of: "^\\d{1,9}(?=[.)]\\s)", options: .regularExpression) { return s[r] + "\\" + s[r.upperBound...] }
            return s
        }
    }
}

/// Just enough HTML for a tidy, machine-written page.
final class Node {
    let tag: String, attributes: [String: String], text: String
    private(set) var children: [Node]

    init(_ tag: String = "", _ attributes: [String: String] = [:], text: String = "", children: [Node] = []) {
        self.tag = tag; self.attributes = attributes; self.text = text; self.children = children
    }

    static func parse(_ html: String) -> Node {
        let s = html as NSString, root = Node("root")
        let tags = try! NSRegularExpression(pattern: "<!--[\\s\\S]*?-->|<![^>]*>|<(/?)([a-zA-Z][a-zA-Z0-9]*)((?:[^>\"']++|\"[^\"]*+\"|'[^']*+')*+)>")
        let pairs = try! NSRegularExpression(pattern: "([a-zA-Z_:][-a-zA-Z0-9_:.]*)(?:\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+)))?")
        let void: Set<String> = ["br", "hr", "img", "meta", "link", "input", "source", "wbr", "area", "base", "col", "embed", "track"]
        var open = [root], at = 0
        func words(upTo end: Int) {
            guard end > at else { return }
            open.last!.children.append(Node(text: decode(s.substring(with: NSRange(location: at, length: end - at)))))
        }
        while let m = tags.firstMatch(in: html, range: NSRange(location: at, length: s.length - at)) {
            words(upTo: m.range.location); at = NSMaxRange(m.range)
            guard m.range(at: 2).location != NSNotFound else { continue }
            let tag = s.substring(with: m.range(at: 2)).lowercased()
            if m.range(at: 1).length > 0 {
                if let i = open.lastIndex(where: { $0.tag == tag }), i > 0 { open.removeSubrange(i...) }
                continue
            }
            let inside = s.substring(with: m.range(at: 3)), n = inside as NSString
            var attributes: [String: String] = [:]
            for p in pairs.matches(in: inside, range: NSRange(location: 0, length: n.length)) {
                let value = (2...4).map { p.range(at: $0) }.first { $0.location != NSNotFound }
                attributes[n.substring(with: p.range(at: 1)).lowercased()] = value.map { decode(n.substring(with: $0)) } ?? ""
            }
            let node = Node(tag, attributes)
            open.last!.children.append(node)
            if tag == "script" || tag == "style" {
                let end = s.range(of: "</\(tag)", options: .caseInsensitive, range: NSRange(location: at, length: s.length - at))
                at = end.location == NSNotFound ? s.length : end.location
            } else if !void.contains(tag), !inside.hasSuffix("/") { open.append(node) }
        }
        words(upTo: s.length)
        return root
    }

    private static let entities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "hellip": "…", "mdash": "—",
                                   "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "copy": "©", "middot": "·", "bull": "•"]
    private static let entity = try! NSRegularExpression(pattern: "&(?:#(\\d{1,7})|#[xX]([0-9a-fA-F]{1,6})|([a-zA-Z]+));")

    private static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let s = text as NSString, out = NSMutableString(string: text)
        for m in entity.matches(in: text, range: NSRange(location: 0, length: s.length)).reversed() {
            func group(_ i: Int) -> String? { m.range(at: i).location == NSNotFound ? nil : s.substring(with: m.range(at: i)) }
            let code = group(1).flatMap { UInt32($0) } ?? group(2).flatMap { UInt32($0, radix: 16) }
            if let new = code.flatMap(Unicode.Scalar.init).map({ String(Character($0)) }) ?? group(3).flatMap({ entities[$0] }) { out.replaceCharacters(in: m.range, with: new) }
        }
        return out as String
    }

    func has(_ name: String) -> Bool { attributes["class"]?.split(separator: " ").contains(Substring(name)) == true }
    func all(_ test: (Node) -> Bool) -> [Node] { (test(self) ? [self] : []) + children.flatMap { $0.all(test) } }
    func first(_ test: (Node) -> Bool) -> Node? {
        if test(self) { return self }
        for c in children { if let n = c.first(test) { return n } }
        return nil
    }

    /// Text as written, with line breaks.
    var raw: String { tag == "br" ? "\n" : text + children.map(\.raw).joined() }
    /// The words, on one line.
    var plain: String { raw.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// Markdown for text with emphasis, code and links in it.
    var inline: String {
        var s = Node.inline(children)
        while let r = s.range(of: "[ \\t]+\\n[ \\t]*(?=\\n)|^\\s+|\\s+$", options: .regularExpression) { s.removeSubrange(r) }
        return s
    }

    private static func inline(_ nodes: [Node]) -> String {
        // `<b>a</b><b>b</b>` has to become one run of bold.
        var joined: [Node] = []
        for n in nodes {
            if let last = joined.last, last.tag == n.tag, ["strong", "b", "em", "i", "code"].contains(n.tag) {
                joined[joined.count - 1] = Node(n.tag, children: last.children + n.children)
            } else { joined.append(n) }
        }
        return joined.map { n in
            switch n.tag {
            case "": return Markdown.escape(n.text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression))
            case "br": return "  \n"
            case "strong", "b": return wrap(inline(n.children), "**")
            case "em", "i": return wrap(inline(n.children), "*")
            case "code":
                let code = n.raw.replacingOccurrences(of: "\n", with: " ")
                return code.isEmpty ? "" : code.contains("`") ? "`` \(code) ``" : "`\(code)`"
            case "a":
                let words = inline(n.children)
                guard let to = n.attributes["href"], !to.isEmpty, words.contains(where: { !$0.isWhitespace }) else { return words }
                return wrap(words, "[", "](\(Images.safe(to)))")
            case "script", "style": return ""
            default: return inline(n.children)
            }
        }.joined()
    }

    /// Marks have to touch the words they apply to.
    private static func wrap(_ s: String, _ open: String, _ close: String? = nil) -> String {
        let head = s.prefix(while: \.isWhitespace), rest = s.dropFirst(head.count)
        guard !rest.isEmpty else { return s }
        let tail = String(rest.reversed().prefix(while: \.isWhitespace).reversed())
        return head + open + rest.dropLast(tail.count) + (close ?? open) + tail
    }
}
