import Foundation

/// Forgiving matching for names: parts of words, initials, missing letters and small typos.
public struct Fuzzy {
    public struct Match: Equatable {
        public var score: Double            // about 0 to 130
        public var ranges: [NSRange]        // what to emphasise in the title
    }

    /// Text prepared once, so that searching it on every keystroke stays cheap.
    public struct Text {
        let units: [UInt16], starts: [Bool]
        public init(_ s: String) {
            let units = Fuzzy.fold(s)
            self.units = units
            starts = units.indices.map { i in units[i].isLetterLike && (i == 0 || !units[i - 1].isLetterLike) }
        }
    }

    public let terms: [[UInt16]]
    private let whole: [UInt16]

    public init(_ query: String) {
        whole = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        terms = whole.split(separator: .space).map(Array.init)
    }

    /// Every term has to be found, in the title or else in `context`, such as the folder's name.
    public func match(_ title: Text, context: Text? = nil) -> Match? {
        guard !terms.isEmpty else { return nil }
        var total = 0.0, ranges: [NSRange] = [], inTitle = false
        for term in terms {
            if let m = Self.find(term, in: title) { total += m.score; ranges += m.ranges; inTitle = true }
            else if let context, Self.position(of: term, in: context) != nil { total += 20 }
            else { return nil }
        }
        var score = total / Double(terms.count)
        if !inTitle { score -= 10 }
        if title.units == whole { score += 30 } else if title.units.starts(with: whole) { score += 10 }
        return Match(score: score - min(5, Double(title.units.count) / 20), ranges: Self.merged(ranges))
    }

    // MARK: One term

    private static func find(_ q: [UInt16], in t: Text) -> Match? {
        if let at = position(of: q, in: t) {
            let score: Double = at == 0 ? 100 : t.starts[at] ? 80 : 50
            return Match(score: score, ranges: [NSRange(location: at, length: q.count)])
        }
        return scattered(q, t) ?? misspelt(q, t)
    }

    /// Where the term appears as it is, preferring the start of a word.
    private static func position(of q: [UInt16], in t: Text) -> Int? {
        guard q.count <= t.units.count else { return nil }
        var inside: Int?
        for i in 0...(t.units.count - q.count) where t.units[i] == q[0] && t.units[i..<(i + q.count)].elementsEqual(q) {
            if t.starts[i] { return i }
            inside = inside ?? i
        }
        return inside
    }

    /// Letters in order, worth something only when most of them start words or sit together.
    private static func scattered(_ q: [UInt16], _ t: Text) -> Match? {
        let n = t.units.count
        guard q.count > 1, q.count <= n else { return nil }
        let none = Int.min / 2
        var best = [[Int]](repeating: [Int](repeating: none, count: n), count: q.count)
        var from = [[Int]](repeating: [Int](repeating: -1, count: n), count: q.count)
        for i in q.indices {
            var top = none, topAt = -1      // the best place for the letter before, not right beside this one
            for j in i..<n {
                if i > 0, j >= 2, best[i - 1][j - 2] > top { top = best[i - 1][j - 2]; topAt = j - 2 }
                guard t.units[j] == q[i] else { continue }
                let here = t.starts[j] ? 8 : 0
                if i == 0 { best[i][j] = here; continue }
                let beside = j > 0 ? best[i - 1][j - 1] : none
                if beside > none, beside + max(here, 6) >= top + here { best[i][j] = beside + max(here, 6); from[i][j] = j - 1 }
                else if top > none { best[i][j] = top + here; from[i][j] = topAt }
            }
        }
        guard var j = best[q.count - 1].indices.max(by: { best[q.count - 1][$0] < best[q.count - 1][$1] }) else { return nil }
        let score = best[q.count - 1][j]
        guard score >= q.count * 5 else { return nil }
        var ranges: [NSRange] = []
        for i in q.indices.reversed() { ranges.append(NSRange(location: j, length: 1)); j = from[i][j] }
        return Match(score: 10 + 35 * Double(score) / Double(q.count * 8), ranges: ranges)
    }

    /// A word that is one slip away: a letter wrong, missing, added or swapped. Two in long words.
    private static func misspelt(_ q: [UInt16], _ t: Text) -> Match? {
        guard q.count >= 4 else { return nil }
        let allowed = q.count >= 8 ? 2 : 1
        var found: (slips: Int, range: NSRange)?
        for i in t.starts.indices where t.starts[i] && t.units[i] == q[0] {
            let word = t.units[i...].prefix { $0.isLetterLike }
            for length in max(1, q.count - allowed)...(q.count + allowed) where length <= word.count {
                let d = distance(q, Array(word.prefix(length)))
                if d <= allowed, d < found?.slips ?? .max { found = (d, NSRange(location: i, length: length)) }
            }
        }
        return found.map { Match(score: 16 - 4 * Double($0.slips), ranges: [$0.range]) }
    }

    private static func distance(_ a: [UInt16], _ b: [UInt16]) -> Int {
        var before = [Int](), last = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + [Int](repeating: 0, count: b.count)
            for j in stride(from: 1, through: b.count, by: 1) {
                row[j] = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], before[j - 2] + 1) }
            }
            before = last; last = row
        }
        return last[b.count]
    }

    // MARK: Helpers

    /// Lowercase without accents, one unit for each unit of the original so ranges line up.
    private static func fold(_ s: String) -> [UInt16] {
        let raw = Array(s.utf16)
        if raw.allSatisfy({ $0 < 128 }) { return raw.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 == .tab || $0 == .newline ? .space : $0 } }
        return s.flatMap { c -> [UInt16] in
            let n = c.utf16.count, plain = Array(String(c).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).utf16.prefix(n))
            return c.isWhitespace ? [UInt16](repeating: .space, count: n) : plain + [UInt16](repeating: 0, count: n - plain.count)
        }
    }

    private static func merged(_ ranges: [NSRange]) -> [NSRange] {
        var set = IndexSet()
        for r in ranges { set.insert(integersIn: r.location..<NSMaxRange(r)) }
        return set.rangeView.map { NSRange(location: $0.lowerBound, length: $0.count) }
    }

    // MARK: Inside pages

    public struct Passage: Equatable {
        public var words: String            // as the page writes them
        public var snippet: String
        public var mark: NSRange            // of `words` in `snippet`
        public var isPhrase: Bool
    }

    /// Where a page's text says what was typed: as a phrase, or else each of the words somewhere.
    public static func passage(_ query: String, in text: String) -> Passage? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines), words = q.split(whereSeparator: \.isWhitespace)
        guard q.count > 1 else { return nil }
        let phrase = text.range(of: q, options: options)
        var hit = phrase
        if hit == nil, words.count > 1 {
            for w in words.sorted(by: { $0.count > $1.count }) {
                guard let r = text.range(of: w, options: options) else { return nil }
                hit = hit ?? r
            }
        }
        guard let hit else { return nil }
        let line = text.lineRange(for: hit)
        func bare(_ s: Substring) -> String { s.filter { $0 != "*" && $0 != "`" } }
        let from = text.index(hit.lowerBound, offsetBy: -24, limitedBy: line.lowerBound) ?? line.lowerBound
        let to = text.index(hit.upperBound, offsetBy: 90, limitedBy: line.upperBound) ?? line.upperBound
        // Start on a whole word.
        let start = from == line.lowerBound ? from : text[from..<hit.lowerBound].firstIndex(where: \.isWhitespace).map { text.index(after: $0) } ?? hit.lowerBound
        let lead = (from == line.lowerBound ? "" : "…") + bare(text[start..<hit.lowerBound].drop { "#>-*+ \t".contains($0) })
        let found = String(text[hit])
        return Passage(words: found, snippet: lead + found + bare(text[hit.upperBound..<max(to, hit.upperBound)]).trimmingCharacters(in: .newlines),
                       mark: NSRange(location: lead.utf16.count, length: found.utf16.count), isPhrase: phrase != nil)
    }
}

private extension UInt16 {
    var isLetterLike: Bool { self != 0 && isWord && !(0x2010...0x2027).contains(self) }
}
