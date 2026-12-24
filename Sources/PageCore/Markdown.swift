import Foundation

/// A small markdown scanner built for live styling: it never produces a tree, only
/// ranges (UTF-16, so they line up with NSTextStorage).
public struct Line: Equatable {
    public enum Kind: Equatable {
        case blank, paragraph, heading(Int), underline, quote
        case bullet(level: Int), ordered(level: Int), task(level: Int, done: Bool)
        case rule, fence, code, meta, table, definition
        case note(String)          // `[^1]: …`
    }
    public var range: NSRange      // including the line break
    public var content: NSRange    // without it
    public var kind: Kind
    public var marker: Int         // length of the leading syntax, e.g. "## "
    public var indent: Int = 0     // leading whitespace inside `marker`, for lists

    public var isList: Bool {
        switch kind { case .bullet, .ordered, .task: return true; default: return false }
    }
    public var isVerbatim: Bool {
        switch kind { case .fence, .code, .meta, .table: return true; default: return false }
    }
    public var body: NSRange {
        NSRange(location: content.location + marker, length: content.length - marker)
    }
}

public struct Span: Equatable {
    public enum Kind: Equatable {
        case bold, italic, boldItalic, strike, code, escape
        case link(String)
        case note(String)          // `[^1]`
        case image(alt: String, url: String)
    }
    public var kind: Kind
    public var full: NSRange
    public var inner: NSRange          // what stays visible when syntax is hidden
    public var destination: NSRange?   // the URL itself, when written inline
    public var children: [Span] = []
}

public struct Definition: Equatable {
    public var url: String
    public var range: NSRange
}

public struct Markdown {
    public let chars: [UInt16]
    public private(set) var lines: [Line] = []
    public private(set) var definitions: [String: Definition] = [:]
    public private(set) var notes: [String: Int] = [:]     // footnotes, by the line that holds them

    public init(_ text: String) {
        chars = Array(text.utf16)
        scanBlocks()
    }

    // MARK: Blocks

    private mutating func scanBlocks() {
        var raw: [(NSRange, NSRange)] = []
        var start = 0
        for i in 0..<chars.count where chars[i] == .newline {
            raw.append((NSRange(location: start, length: i + 1 - start), NSRange(location: start, length: i - start)))
            start = i + 1
        }
        raw.append((NSRange(location: start, length: chars.count - start), NSRange(location: start, length: chars.count - start)))

        var fence: (char: UInt16, count: Int)?
        var inMeta = false, inTable = false
        var listIndents: [Int] = []
        lines.reserveCapacity(raw.count)

        for (index, (range, content)) in raw.enumerated() {
            let c = chars[content.location..<NSMaxRange(content)]
            func add(_ kind: Line.Kind, _ marker: Int = 0, indent: Int = 0) {
                lines.append(Line(range: range, content: content, kind: kind, marker: marker, indent: indent))
            }
            let lead = c.prefix { $0 == .space || $0 == .tab }.count
            let t = c.dropFirst(lead)

            // Front matter
            if index == 0, Self.isRun(c, "-", exactly: 3),
               raw.dropFirst().contains(where: { Self.isRun(chars[$0.1.location..<NSMaxRange($0.1)], "-", exactly: 3) }),
               raw.count > 1, Self.looksLikeMeta(chars[raw[1].1.location..<NSMaxRange(raw[1].1)]) {
                inMeta = true; add(.meta); continue
            }
            if inMeta {
                add(.meta)
                if Self.isRun(c, "-", exactly: 3) { inMeta = false }
                continue
            }

            // Fenced code
            if let open = fence {
                let run = t.prefix { $0 == open.char }.count
                if run >= open.count, t.dropFirst(run).allSatisfy({ $0 == .space }) { fence = nil; add(.fence) } else { add(.code) }
                continue
            }
            if let f = t.first, f == .tick || f == .tilde {
                let run = t.prefix { $0 == f }.count
                if run >= 3, f == .tilde || !t.dropFirst(run).contains(.tick) {
                    fence = (f, run); inTable = false; add(.fence); continue
                }
            }

            guard let first = t.first else { inTable = false; add(.blank); continue }

            // Tables
            if c.contains(.pipe) {
                if inTable { add(.table); continue }
                if index + 1 < raw.count, Self.isTableRule(chars[raw[index + 1].1.location..<NSMaxRange(raw[index + 1].1)]) {
                    inTable = true; add(.table); continue
                }
            }
            inTable = false

            // Setext headings
            if let previous = lines.last, previous.kind == .paragraph, lead < 4,
               first == .equals || first == .dash {
                let run = t.prefix { $0 == first }.count
                if t.dropFirst(run).allSatisfy({ $0 == .space }), run >= (first == .dash ? 3 : 2) {
                    lines[lines.count - 1].kind = .heading(first == .equals ? 1 : 2)
                    add(.underline); continue
                }
            }

            // Rules
            if [.dash, .star, .underscore].contains(first),
               t.allSatisfy({ $0 == first || $0 == .space }), t.filter({ $0 == first }).count >= 3 {
                listIndents = []; add(.rule); continue
            }

            // Lists
            if let item = Self.listMarker(t) {
                let column = c.prefix(lead).reduce(0) { $0 + ($1 == .tab ? 4 : 1) }
                if !(listIndents.isEmpty && column >= 4) {
                    while let last = listIndents.last, last > column { listIndents.removeLast() }
                    if listIndents.last != column { listIndents.append(column) }
                    let level = listIndents.count - 1
                    var length = item.length
                    var kind: Line.Kind = item.ordered ? .ordered(level: level) : .bullet(level: level)
                    let rest = Array(t.dropFirst(length).prefix(4))
                    if !item.ordered, rest.count >= 3, rest[0] == .open, rest[2] == .close, rest.count == 3 || rest[3] == .space,
                       rest[1] == .space || rest[1] == UInt16(ascii: "x") || rest[1] == UInt16(ascii: "X") {
                        kind = .task(level: level, done: rest[1] != .space)
                        length += min(4, rest.count)
                    }
                    add(kind, lead + length, indent: lead); continue
                }
            }

            // Indented code
            if lead > 0, listIndents.isEmpty, c.first == .tab || lead >= 4,
               lines.last.map({ $0.kind == .blank || $0.kind == .code }) ?? true {
                add(.code); continue
            }
            if lead == 0 { listIndents = [] }

            if first == .hash {
                let run = t.prefix { $0 == .hash }.count
                let after = t.dropFirst(run)
                if run <= 6, after.isEmpty || after.first == .space {
                    add(.heading(run), lead + run + (after.isEmpty ? 0 : after.prefix { $0 == .space }.count)); continue
                }
            }
            if first == .greater {
                add(.quote, lead + (t.dropFirst().first == .space ? 2 : 1)); continue
            }
            if first == .open, let n = noteMark(content.location + lead, NSMaxRange(content)), n.end < NSMaxRange(content), chars[n.end] == .colon {
                let space = chars[(n.end + 1)..<NSMaxRange(content)].prefix { $0 == .space }.count
                if notes[n.id] == nil { notes[n.id] = index }
                add(.note(n.id), n.end + 1 + space - content.location); continue
            }
            if first == .open, let d = definition(in: content, lead: lead) {
                if definitions[d.0] == nil { definitions[d.0] = d.1 }
                add(.definition); continue
            }
            add(.paragraph)
        }
    }

    private static func isRun(_ c: ArraySlice<UInt16>, _ ch: Unicode.Scalar, exactly n: Int) -> Bool {
        let v = UInt16(ch.value)
        return c.prefix { $0 == v }.count == n && c.dropFirst(n).allSatisfy { $0 == .space }
    }

    private static func looksLikeMeta(_ c: ArraySlice<UInt16>) -> Bool {
        guard let colon = c.firstIndex(of: .colon), colon > c.startIndex else { return false }
        return c[c.startIndex..<colon].allSatisfy { $0.isWord || $0 == .dash }
    }

    private static func isTableRule(_ c: ArraySlice<UInt16>) -> Bool {
        c.contains(.dash) && c.contains(.pipe) && c.allSatisfy { [.dash, .pipe, .colon, .space].contains($0) }
    }

    private static func listMarker(_ t: ArraySlice<UInt16>) -> (length: Int, ordered: Bool)? {
        guard let f = t.first else { return nil }
        if f == .dash || f == .star || f == .plus {
            return t.dropFirst().first == .space ? (2, false) : nil
        }
        let digits = t.prefix { $0 >= 48 && $0 <= 57 }.count
        guard (1...9).contains(digits) else { return nil }
        let rest = t.dropFirst(digits)
        guard rest.first == .dot || rest.first == .closeParen, rest.dropFirst().first == .space else { return nil }
        return (digits + 2, true)
    }

    /// `[^id]`
    private func noteMark(_ i: Int, _ end: Int) -> (id: String, end: Int)? {
        guard i + 3 < end, chars[i] == .open, chars[i + 1] == UInt16(ascii: "^"), let close = chars[(i + 2)..<end].firstIndex(of: .close),
              close > i + 2, !chars[(i + 2)..<close].contains(where: { $0.isSpace || $0 == .open }) else { return nil }
        return (string(i + 2, close).lowercased(), close + 1)
    }

    private func definition(in content: NSRange, lead: Int) -> (String, Definition)? {
        let end = NSMaxRange(content), start = content.location + lead
        guard let close = chars[start..<end].firstIndex(of: .close), close > start + 1,
              close + 1 < end, chars[close + 1] == .colon else { return nil }
        var i = close + 2
        while i < end, chars[i] == .space { i += 1 }
        guard i < end else { return nil }
        let id = string(start + 1, close).lowercased()
        if id.hasPrefix("^") { return nil }
        var j = i
        if chars[i] == .less {
            i += 1; j = i
            while j < end, chars[j] != .greater { j += 1 }
        } else {
            while j < end, chars[j] != .space { j += 1 }
        }
        return (id, Definition(url: string(i, j), range: NSRange(location: i, length: j - i)))
    }

    // MARK: Inline

    public func spans(for line: Line) -> [Span] {
        if line.isVerbatim { return [] }
        switch line.kind {
        case .blank, .rule, .underline, .definition: return []
        default: return scan(line.body.location, NSMaxRange(line.body))
        }
    }

    private func string(_ a: Int, _ b: Int) -> String {
        String(decoding: chars[a..<max(a, b)], as: UTF16.self)
    }

    private func range(_ a: Int, _ b: Int) -> NSRange { NSRange(location: a, length: b - a) }

    private func scan(_ start: Int, _ end: Int, links: Bool = true) -> [Span] {
        var out: [Span] = []
        var i = start
        while i < end {
            let c = chars[i]
            switch c {
            case .backslash where i + 1 < end && chars[i + 1].isPunctuation:
                out.append(Span(kind: .escape, full: range(i, i + 2), inner: range(i + 1, i + 2)))
                i += 2; continue
            case .tick:
                let n = run(i, end)
                if let close = closingTicks(i + n, end, n) {
                    out.append(Span(kind: .code, full: range(i, close + n), inner: range(i + n, close)))
                    i = close + n
                } else { i += n }
                continue
            case .bang where i + 1 < end && chars[i + 1] == .open:
                if let l = link(at: i + 1, end) {
                    out.append(Span(kind: .image(alt: string(l.text.location, NSMaxRange(l.text)), url: l.url),
                                    full: range(i, l.end), inner: l.text, destination: l.destination))
                    i = l.end; continue
                }
            case .open where links:
                // Like GitHub, a mark with no note behind it is just text.
                if let n = noteMark(i, end), notes[n.id] != nil {
                    out.append(Span(kind: .note(n.id), full: range(i, n.end), inner: range(i + 2, n.end - 1)))
                    i = n.end; continue
                }
                if let l = link(at: i, end) {
                    out.append(Span(kind: .link(l.url), full: range(i, l.end), inner: l.text, destination: l.destination,
                                    children: scan(l.text.location, NSMaxRange(l.text), links: false)))
                    i = l.end; continue
                }
            case .less:
                if let s = angle(i, end) { out.append(s); i = NSMaxRange(s.full); continue }
            case .star, .underscore, .tilde:
                let n = run(i, end)
                if let s = emphasis(i, n, end, links: links) { out.append(s); i = NSMaxRange(s.full) } else { i += n }
                continue
            case UInt16(ascii: "h") where links && (i == start || !chars[i - 1].isWord):
                if let e = bareURL(i, end) {
                    out.append(Span(kind: .link(string(i, e)), full: range(i, e), inner: range(i, e), destination: range(i, e)))
                    i = e; continue
                }
            default: break
            }
            i += 1
        }
        return out
    }

    private func run(_ i: Int, _ end: Int) -> Int {
        var j = i
        while j < end, chars[j] == chars[i] { j += 1 }
        return j - i
    }

    private func closingTicks(_ from: Int, _ end: Int, _ n: Int) -> Int? {
        var j = from
        while j < end {
            if chars[j] == .tick {
                let r = run(j, end)
                if r == n { return j }
                j += r
            } else { j += 1 }
        }
        return nil
    }

    private func emphasis(_ i: Int, _ n: Int, _ end: Int, links: Bool) -> Span? {
        let c = chars[i]
        guard n <= 3, i + n < end, !chars[i + n].isSpace else { return nil }
        if c == .tilde, n != 2 { return nil }
        if c == .underscore, i > 0, chars[i - 1].isWord { return nil }
        var j = i + n
        while j < end {
            if chars[j] == .backslash { j += 2; continue }
            if chars[j] == .tick {
                let r = run(j, end)
                j = closingTicks(j + r, end, r).map { $0 + r } ?? j + r
                continue
            }
            if chars[j] == c {
                let r = run(j, end)
                let after = j + r
                if !chars[j - 1].isSpace, r == n || (r == 3 && n < 3),
                   !(c == .underscore && after < end && chars[after].isWord) {
                    let close = after - n
                    let kind: Span.Kind = c == .tilde ? .strike : n == 1 ? .italic : n == 2 ? .bold : .boldItalic
                    return Span(kind: kind, full: range(i, after), inner: range(i + n, close),
                                children: scan(i + n, close, links: links))
                }
                j = after; continue
            }
            j += 1
        }
        return nil
    }

    private struct LinkMatch { var text: NSRange; var url: String; var destination: NSRange?; var end: Int }

    private func link(at open: Int, _ end: Int) -> LinkMatch? {
        var depth = 0, j = open
        while j < end {
            if chars[j] == .backslash { j += 2; continue }
            if chars[j] == .open { depth += 1 }
            if chars[j] == .close { depth -= 1; if depth == 0 { break } }
            j += 1
        }
        guard j < end else { return nil }
        let text = range(open + 1, j)

        if j + 1 < end, chars[j + 1] == .openParen {
            var a = j + 2, nesting = 1, b = a
            while b < end {
                if chars[b] == .backslash { b += 2; continue }
                if chars[b] == .openParen { nesting += 1 }
                if chars[b] == .closeParen { nesting -= 1; if nesting == 0 { break } }
                b += 1
            }
            guard b < end else { return nil }
            let close = b
            // Optional title
            while b > a, chars[b - 1].isSpace { b -= 1 }
            if b > a, chars[b - 1] == .quote || chars[b - 1] == .apostrophe {
                let q = chars[b - 1]
                var k = b - 2
                while k > a, chars[k] != q { k -= 1 }
                if k > a, chars[k - 1].isSpace { b = k }
            }
            while a < b, chars[a].isSpace { a += 1 }
            while b > a, chars[b - 1].isSpace { b -= 1 }
            if b - a >= 2, chars[a] == .less, chars[b - 1] == .greater { a += 1; b -= 1 }
            return LinkMatch(text: text, url: string(a, b), destination: range(a, b), end: close + 1)
        }

        // [text][id], [id][] and [id]
        var id = string(text.location, NSMaxRange(text)).lowercased(), after = j + 1
        if j + 1 < end, chars[j + 1] == .open, let c2 = chars[(j + 1)..<end].firstIndex(of: .close) {
            if c2 > j + 2 { id = string(j + 2, c2).lowercased() }
            after = c2 + 1
        }
        guard let d = definitions[id] else { return nil }
        return LinkMatch(text: text, url: d.url, destination: d.range, end: after)
    }

    private func bareURL(_ i: Int, _ end: Int) -> Int? {
        let head = string(i, min(end, i + 8))
        guard head.hasPrefix("https://") || head.hasPrefix("http://") else { return nil }
        var j = i
        while j < end, !chars[j].isSpace, chars[j] != .less, chars[j] != .greater { j += 1 }
        while j > i, [.dot, .colon, .bang, .quote, .apostrophe, .star, .underscore, UInt16(ascii: ","), UInt16(ascii: ";"), UInt16(ascii: "?")].contains(chars[j - 1])
                || (chars[j - 1] == .closeParen && !chars[i..<j].contains(.openParen)) { j -= 1 }
        return j - i > 8 ? j : nil
    }

    /// `<https://…>` and `<img src="…">`
    private func angle(_ i: Int, _ end: Int) -> Span? {
        guard let close = chars[i..<end].firstIndex(of: .greater) else { return nil }
        let body = string(i + 1, close)
        if body.hasPrefix("http://") || body.hasPrefix("https://"), !body.contains(" ") {
            return Span(kind: .link(body), full: range(i, close + 1), inner: range(i + 1, close), destination: range(i + 1, close))
        }
        guard body.lowercased().hasPrefix("img"), let src = attribute("src", i, close) else { return nil }
        let alt = attribute("alt", i, close)
        return Span(kind: .image(alt: alt.map { string($0.location, NSMaxRange($0)) } ?? "", url: string(src.location, NSMaxRange(src))),
                    full: range(i, close + 1), inner: alt ?? range(close, close), destination: src)
    }

    private func attribute(_ name: String, _ a: Int, _ b: Int) -> NSRange? {
        let s = string(a, b) as NSString
        guard let re = try? NSRegularExpression(pattern: "\\s\(name)\\s*=\\s*(\"([^\"]*)\"|'([^']*)')", options: .caseInsensitive),
              let m = re.firstMatch(in: s as String, range: NSRange(location: 0, length: s.length)) else { return nil }
        let r = m.range(at: 2).location != NSNotFound ? m.range(at: 2) : m.range(at: 3)
        return NSRange(location: r.location + a, length: r.length)
    }

    // MARK: Queries

    public struct Image: Equatable {
        public var alt: String
        public var url: String
        public var destination: NSRange
    }

    public static func images(in spans: [Span]) -> [Image] {
        spans.flatMap { s -> [Image] in
            if case let .image(alt, url) = s.kind, let d = s.destination { return [Image(alt: alt, url: url, destination: d)] }
            return images(in: s.children)
        }
    }

    public var images: [Image] { lines.flatMap { Self.images(in: spans(for: $0)) } }

    /// Everything that leads somewhere, images included.
    public var links: [(url: String, destination: NSRange)] {
        func find(_ spans: [Span]) -> [(String, NSRange)] {
            spans.flatMap { s -> [(String, NSRange)] in
                switch s.kind {
                case let .image(_, url), let .link(url): return (s.destination.map { [(url, $0)] } ?? []) + find(s.children)
                default: return find(s.children)
                }
            }
        }
        return lines.flatMap { find(spans(for: $0)) }
    }

    /// True when a line holds images and nothing else, so its alt text reads as a caption.
    public func isFigure(_ line: Line, _ spans: [Span]) -> Bool {
        guard !Self.images(in: spans).isEmpty else { return false }
        var covered = IndexSet()
        for s in spans {
            switch s.kind {
            case .image: break
            case .link where s.children.count == 1 && s.children[0].full == s.inner: break
            default: return false
            }
            covered.insert(integersIn: s.full.location..<NSMaxRange(s.full))
        }
        return (line.body.location..<NSMaxRange(line.body)).allSatisfy { covered.contains($0) || chars[$0].isSpace }
    }

    /// Anchors are named the way GitHub does it, so links keep working wherever the file goes.
    public var headings: [(title: String, level: Int, location: Int, anchor: String)] {
        var used: [String: Int] = [:]
        return lines.compactMap { l in
            guard case let .heading(n) = l.kind, l.body.length > 0 else { return nil }
            let title = plain(l), name = Self.anchor(title)
            var unique = name
            while used[unique] != nil { used[name]! += 1; unique = "\(name)-\(used[name]!)" }
            used[unique] = 0
            return (title, n, l.content.location, unique)
        }
    }

    static func anchor(_ title: String) -> String {
        title.lowercased().replacingOccurrences(of: " ", with: "-").filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    /// Where `#section` points.
    public func location(ofAnchor written: String) -> Int? {
        let name = (written.removingPercentEncoding ?? written).lowercased().precomposedStringWithCanonicalMapping
        if let h = headings.first(where: { $0.anchor.precomposedStringWithCanonicalMapping == name }) { return h.location }
        return name.isEmpty || name == "top" ? 0 : nil
    }

    /// The first place a footnote is mentioned.
    public func mention(ofNote id: String) -> Int? {
        func find(_ spans: [Span]) -> Int? {
            for s in spans { if s.kind == .note(id) { return s.full.location }; if let i = find(s.children) { return i } }
            return nil
        }
        for l in lines { if let i = find(spans(for: l)) { return i } }
        return nil
    }

    /// A nested list of links to the headings, for a contents list on the line at `location`.
    /// Leaves out the page's title, and a heading right above the list, which names it.
    public func contents(at location: Int) -> String {
        var all = headings
        if let first = all.first, first.level == 1, all.filter({ $0.level == 1 }).count == 1 { all.removeFirst() }
        if let above = lines.last(where: { $0.content.location < location && $0.kind != .blank && $0.kind != .underline }) {
            all.removeAll { $0.location == above.content.location }
        }
        var levels: [Int] = []
        return all.filter { !$0.anchor.isEmpty }.map { h in
            while let last = levels.last, last >= h.level { levels.removeLast() }
            levels.append(h.level)
            return String(repeating: "  ", count: levels.count - 1) + "- [\(Self.escape(h.title))](#\(h.anchor))"
        }.joined(separator: "\n")
    }

    /// Keeps words from being read as syntax inside a link.
    public static func escape(_ words: String) -> String {
        words.reduce(into: "") { if "\\[]*_`<~".contains($1) { $0 += "\\" }; $0.append($1) }
    }

    /// `title:` from front matter.
    var metaTitle: String? {
        for l in lines.prefix(40) where l.kind == .meta {
            let s = string(l.content.location, NSMaxRange(l.content))
            guard s.lowercased().hasPrefix("title:") else { continue }
            let t = s.dropFirst(6).trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            return t.isEmpty ? nil : t
        }
        return nil
    }

    func plain(_ line: Line) -> String {
        var hidden = IndexSet()
        func walk(_ spans: [Span]) {
            for s in spans {
                if case .note = s.kind { hidden.insert(integersIn: s.full.location..<NSMaxRange(s.full)); continue }
                hidden.insert(integersIn: s.full.location..<s.inner.location)
                hidden.insert(integersIn: NSMaxRange(s.inner)..<NSMaxRange(s.full))
                walk(s.children)
            }
        }
        walk(spans(for: line))
        let kept = (line.body.location..<NSMaxRange(line.body)).filter { !hidden.contains($0) }.map { chars[$0] }
        return String(decoding: kept, as: UTF16.self).trimmingCharacters(in: .whitespaces)
    }

    /// Joins paragraphs that were hard-wrapped at a fixed column.
    public var unwrapped: String {
        var out = ""
        for (i, l) in lines.enumerated() {
            var s = string(l.content.location, NSMaxRange(l.content))
            let next = i + 1 < lines.count ? lines[i + 1].kind : nil
            let joinable = l.kind == .paragraph || l.isList
            if joinable, next == .paragraph, !s.hasSuffix("  "), !s.hasSuffix("\\") {
                while s.last == " " { s.removeLast() }
                out += (i > 0 && isContinuation(i) ? s.trimmingCharacters(in: .whitespaces) : s) + " "
            } else {
                out += i > 0 && isContinuation(i) ? String(s.drop { $0 == " " || $0 == "\t" }) : s
                if i + 1 < lines.count { out += "\n" }
            }
        }
        return out
    }

    private func isContinuation(_ i: Int) -> Bool {
        guard lines[i].kind == .paragraph else { return false }
        let p = lines[i - 1]
        guard p.kind == .paragraph || p.isList else { return false }
        let s = string(p.content.location, NSMaxRange(p.content))
        return !s.hasSuffix("  ") && !s.hasSuffix("\\")
    }
}

extension UInt16 {
    init(ascii: Unicode.Scalar) { self = UInt16(ascii.value) }
    static let newline: UInt16 = 10, tab: UInt16 = 9, space: UInt16 = 32
    static let bang = UInt16(ascii: "!"), quote = UInt16(ascii: "\""), hash = UInt16(ascii: "#"), apostrophe = UInt16(ascii: "'")
    static let openParen = UInt16(ascii: "("), closeParen = UInt16(ascii: ")"), star = UInt16(ascii: "*"), plus = UInt16(ascii: "+")
    static let dash = UInt16(ascii: "-"), dot = UInt16(ascii: "."), colon = UInt16(ascii: ":"), less = UInt16(ascii: "<")
    static let equals = UInt16(ascii: "="), greater = UInt16(ascii: ">"), open = UInt16(ascii: "["), backslash = UInt16(ascii: "\\")
    static let close = UInt16(ascii: "]"), underscore = UInt16(ascii: "_"), tick = UInt16(ascii: "`"), pipe = UInt16(ascii: "|")
    static let tilde = UInt16(ascii: "~")

    var isSpace: Bool { self == .space || self == .tab || self == .newline }
    var isPunctuation: Bool { (33...47).contains(self) || (58...64).contains(self) || (91...96).contains(self) || (123...126).contains(self) }
    var isWord: Bool { !isSpace && !isPunctuation }
}
