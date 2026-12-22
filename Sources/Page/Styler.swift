import AppKit
import PageCore

extension NSAttributedString.Key {
    static let hidden = NSAttributedString.Key("page.hidden")     // syntax that takes no space
    static let images = NSAttributedString.Key("page.images")     // [URL?] drawn above the line
    static let block = NSAttributedString.Key("page.block")       // "code", "quote" or "rule"
    static let mark = NSAttributedString.Key("page.mark")         // bullet drawn over a list marker
    static let chip = NSAttributedString.Key("page.chip")         // inline code
    static let target = NSAttributedString.Key("page.target")     // link destination
    static let note = NSAttributedString.Key("page.note")         // the footnote a number leads to
    static let mention = NSAttributedString.Key("page.mention")   // the footnote whose number leads back
}

/// Turns scanned markdown into attributes. The text itself is never altered.
struct Styler {
    let markdown: Markdown
    let base: URL?

    static func paragraph(spacing: CGFloat = 9, before: CGFloat = 0, first: CGFloat = 0, head: CGFloat = 0) -> NSMutableParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = spacing * Theme.scale
        p.paragraphSpacingBefore = before * Theme.scale
        p.firstLineHeadIndent = first; p.headIndent = head
        return p
    }
    static let titleGap: CGFloat = 13
    static let noteSize: CGFloat = 16.5
    static var body: [NSAttributedString.Key: Any] {
        [.font: Theme.serif(Theme.bodySize), .foregroundColor: Theme.ink, .paragraphStyle: paragraph()]
    }

    func apply(_ index: Int, active: Bool, to s: NSTextStorage) {
        let line = markdown.lines[index]
        let k = Theme.scale
        var a = Self.body
        var size = Theme.bodySize, bold = false, italic = false
        let marker = NSRange(location: line.content.location, length: line.marker)

        switch line.kind {
        case .blank:
            // The gap between paragraphs, unless it's an empty line being written on.
            if active { break }
            if index > 0, case let .heading(n) = markdown.lines[index - 1].kind {
                a[.font] = Theme.serif((n == 1 ? Self.titleGap : 7) * k); a[.paragraphStyle] = Self.paragraph(spacing: 0)
            } else {
                a[.font] = Theme.serif(11 * k); a[.paragraphStyle] = Self.paragraph(spacing: 2)
            }
        case let .heading(n):
            bold = true
            size = [40, 27, 22][min(n, 3) - 1] * k
            a[.font] = Theme.serif(size, bold: true)
            a[.kern] = n == 1 ? -0.6 * k : n == 2 ? -0.3 * k : 0
            a[.paragraphStyle] = Self.paragraph(spacing: n == 1 ? 3 : 4, before: index == 0 ? 0 : n == 1 ? 34 : n == 2 ? 32 : 20)
        case .quote:
            italic = true
            a[.font] = Theme.serif(size, italic: true)
            a[.block] = "quote"
            a[.paragraphStyle] = Self.paragraph(first: 23 * k, head: 23 * k)
        case .code, .fence:
            a[.font] = Theme.mono(14.5 * k)
            a[.block] = "code"
            a[.paragraphStyle] = Self.paragraph(spacing: 6, first: 20 * k, head: 20 * k)
            if line.kind == .fence { a[.foregroundColor] = active ? Theme.faint : NSColor.clear; a[.font] = Theme.mono(12 * k) }
        case .meta, .table:
            a[.font] = Theme.mono(13.5 * k)
            a[.paragraphStyle] = Self.paragraph(spacing: 7)
            if line.kind == .meta { a[.foregroundColor] = Theme.faint }
        case .definition, .underline:
            a[.font] = Theme.mono(13 * k); a[.foregroundColor] = Theme.faint
            if line.kind == .underline, !active { a[.foregroundColor] = NSColor.clear; a[.font] = Theme.mono(4) }
        case .rule:
            a[.foregroundColor] = active ? Theme.faint : NSColor.clear
            if !active { a[.block] = "rule" }
        case let .bullet(level), let .ordered(level), let .task(level, _):
            let indent = CGFloat(level) * 28 * k
            a[.paragraphStyle] = Self.paragraph(spacing: 8, before: 5, first: indent, head: indent + 28 * k)
        case .note:
            size = Self.noteSize * k
            a[.font] = Theme.serif(size); a[.foregroundColor] = Theme.muted
            a[.paragraphStyle] = Self.paragraph(spacing: 6, head: 28 * k)
        case .paragraph: break
        }
        s.setAttributes(a, range: line.range)

        if line.isList { styleMarker(line, marker, size, s) } else if case let .note(id) = line.kind, !active { styleNote(id, line, marker, size, s) } else if marker.length > 0 {
            if active { s.addAttribute(.foregroundColor, value: Theme.faint, range: marker) } else { s.addAttribute(.hidden, value: true, range: marker) }
        }

        let spans = markdown.spans(for: line)
        for span in spans { style(span, s, size, bold, italic, active) }
        if case .task(_, true) = line.kind {
            s.addAttributes([.foregroundColor: Theme.faint, .strikethroughStyle: 1], range: line.body)
        }

        let images = Markdown.images(in: spans)
        guard !images.isEmpty else { return }
        s.addAttribute(.images, value: images.map { image -> NSURL in
            switch ImageLocation(image.url, base: base) {
            case let .local(u)?, let .remote(u)?: return u as NSURL
            case nil: return NSURL(fileURLWithPath: "/" + image.url)
            }
        }, range: line.range)
        guard markdown.isFigure(line, spans) else { return }
        // The alt text becomes a centred caption; the source shows while you're on the line.
        let caption = Self.paragraph(spacing: 4)
        caption.alignment = .center
        s.addAttribute(.paragraphStyle, value: caption, range: line.range)
        if active {
            caption.lineBreakMode = .byCharWrapping
            s.addAttributes([.font: Theme.mono(12.5 * k), .foregroundColor: Theme.muted], range: line.content)
        } else if images.count > 1 || images[0].alt.isEmpty {
            s.removeAttribute(.hidden, range: line.content)
            caption.lineBreakMode = .byClipping
            s.addAttributes([.font: Theme.mono(1), .foregroundColor: NSColor.clear, .underlineStyle: 0], range: line.range)
        } else {
            s.addAttributes([.font: NSFont.systemFont(ofSize: 14 * k), .foregroundColor: Theme.muted, .underlineStyle: 0], range: line.content)
        }
    }

    /// Hides "- " and gives it a fixed-width gutter so wrapped lines align with the first.
    private func styleMarker(_ line: Line, _ marker: NSRange, _ size: CGFloat, _ s: NSTextStorage) {
        let gutter = 28 * Theme.scale
        if line.indent > 0 { s.addAttribute(.hidden, value: true, range: NSRange(location: marker.location, length: line.indent)) }
        let visible = NSRange(location: marker.location + line.indent, length: marker.length - line.indent)
        let last = NSRange(location: NSMaxRange(visible) - 1, length: 1)
        var shown = (s.string as NSString).substring(with: visible)
        switch line.kind {
        case .bullet, .task:
            shown = " "
            s.addAttribute(.foregroundColor, value: NSColor.clear, range: visible)
            s.addAttribute(.hidden, value: true, range: NSRange(location: visible.location, length: visible.length - 1))
            if case let .task(_, done) = line.kind { s.addAttribute(.mark, value: done ? "done" : "todo", range: last) } else { s.addAttribute(.mark, value: "dot", range: last) }
        default:
            s.addAttribute(.foregroundColor, value: Theme.muted, range: visible)
        }
        let width = (shown as NSString).size(withAttributes: [.font: Theme.serif(size)]).width
        s.addAttribute(.kern, value: max(0, gutter - width), range: last)
    }

    /// Leaves only the footnote's number, in the same gutter a list uses.
    private func styleNote(_ id: String, _ line: Line, _ marker: NSRange, _ size: CGFloat, _ s: NSTextStorage) {
        let text = (s.string as NSString), open = text.range(of: "[^", range: marker), close = text.range(of: "]:", range: marker)
        let number = NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open))
        s.addAttribute(.hidden, value: true, range: NSRange(location: marker.location, length: number.location - marker.location))
        s.addAttribute(.hidden, value: true, range: NSRange(location: close.location, length: NSMaxRange(marker) - close.location))
        s.addAttribute(.mention, value: id, range: number)
        let width = (text.substring(with: number) as NSString).size(withAttributes: [.font: Theme.serif(size)]).width
        s.addAttribute(.kern, value: max(8, 28 * Theme.scale - width), range: text.rangeOfComposedCharacterSequence(at: NSMaxRange(number) - 1))
    }

    private func style(_ span: Span, _ s: NSTextStorage, _ size: CGFloat, _ bold: Bool, _ italic: Bool, _ active: Bool) {
        var bold = bold, italic = italic
        switch span.kind {
        case .bold: bold = true
        case .italic: italic.toggle()
        case .boldItalic: bold = true; italic = true
        case .strike: s.addAttribute(.strikethroughStyle, value: 1, range: span.inner)
        case .code:
            s.addAttributes([.font: Theme.mono(size * 0.8), .chip: true, .kern: 0], range: span.inner)
        case let .link(url):
            s.addAttributes([.underlineStyle: 1, .underlineColor: Theme.faint, .target: url], range: span.inner)
        case let .note(id):
            s.addAttribute(.note, value: id, range: span.inner)
            if !active {
                s.addAttributes([.font: Theme.serif(size * 0.66, bold: bold), .baselineOffset: size * 0.34, .kern: 1.5 * Theme.scale, .underlineStyle: 0], range: span.inner)
            }
        case .image: s.addAttribute(.foregroundColor, value: Theme.muted, range: span.inner)
        case .escape: break
        }
        switch span.kind {
        case .bold, .italic, .boldItalic: s.addAttribute(.font, value: Theme.serif(size, bold: bold, italic: italic), range: span.inner)
        default: break
        }
        for child in span.children { style(child, s, size, bold, italic, active) }

        let head = NSRange(location: span.full.location, length: span.inner.location - span.full.location)
        let tail = NSRange(location: NSMaxRange(span.inner), length: NSMaxRange(span.full) - NSMaxRange(span.inner))
        for r in [head, tail] where r.length > 0 {
            if active { s.addAttributes([.foregroundColor: Theme.faint, .underlineStyle: 0], range: r) } else { s.addAttribute(.hidden, value: true, range: r) }
        }
    }
}
