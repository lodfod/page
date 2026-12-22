import AppKit

/// Draws what markdown syntax stands for: images, bullets, bars and code panels.
final class PageLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    override init() { super.init(); delegate = self; allowsNonContiguousLayout = false }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Hidden syntax

    func layoutManager(_ lm: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>, properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>, font: NSFont, forGlyphRange range: NSRange) -> Int {
        guard let s = textStorage else { return 0 }
        var p = Array(UnsafeBufferPointer(start: properties, count: range.length))
        var changed = false
        for i in 0..<range.length where !p[i].contains(.controlCharacter) && s.attribute(.hidden, at: characterIndexes[i], effectiveRange: nil) != nil {
            p[i] = .controlCharacter; changed = true
        }
        guard changed else { return 0 }
        lm.setGlyphs(glyphs, properties: p, characterIndexes: characterIndexes, font: font, forGlyphRange: range)
        return range.length
    }

    // Zero-width rather than .null: null glyphs at the start of a line fall outside its fragment.
    func layoutManager(_ lm: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction, forControlCharacterAt i: Int) -> NSLayoutManager.ControlCharacterAction {
        textStorage?.attribute(.hidden, at: i, effectiveRange: nil) != nil ? .zeroAdvancement : action
    }

    // MARK: Images

    static let gap: CGFloat = 12
    private static let placeholder = NSSize(width: 10_000, height: 160)

    /// Lays images out like inline boxes: side by side while they fit, then wrapping.
    func frames(for urls: [NSURL], width: CGFloat) -> (rects: [NSRect], height: CGFloat) {
        var rows: [[NSSize]] = [[]], x: CGFloat = 0
        for url in urls {
            var size = Self.placeholder
            if case let .ready(image) = ImageStore.shared.state(url as URL) { size = image.size }
            let fit = min(1, width / size.width)
            size = size.width > 5_000 ? NSSize(width: width, height: size.height) : NSSize(width: size.width * fit, height: size.height * fit)
            if x > 0, x + size.width > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append(size)
            x += size.width + Self.gap
        }
        var rects: [NSRect] = [], y: CGFloat = 0
        for row in rows {
            var x = (width - row.reduce(0) { $0 + $1.width } - Self.gap * CGFloat(row.count - 1)) / 2
            for s in row { rects.append(NSRect(x: x, y: y, width: s.width, height: s.height)); x += s.width + Self.gap }
            y += (row.map(\.height).max() ?? 0) + Self.gap
        }
        return (rects, y)
    }

    private func images(startingAt character: Int) -> [NSURL]? {
        guard let s = textStorage, character < s.length,
              character == 0 || (s.string as NSString).character(at: character - 1) == 10 else { return nil }
        return s.attribute(.images, at: character, effectiveRange: nil) as? [NSURL]
    }

    func layoutManager(_ lm: NSLayoutManager, shouldSetLineFragmentRect rect: UnsafeMutablePointer<NSRect>, lineFragmentUsedRect used: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>, in container: NSTextContainer, forGlyphRange glyphs: NSRange) -> Bool {
        guard let urls = images(startingAt: characterIndexForGlyph(at: glyphs.location)) else { return false }
        let h = frames(for: urls, width: container.size.width).height
        rect.pointee.size.height += h
        used.pointee.origin.y += h
        baselineOffset.pointee += h
        return true
    }

    /// The image a click landed on, in container coordinates.
    func image(at p: NSPoint) -> (character: Int, index: Int)? {
        guard let container = textContainers.first, numberOfGlyphs > 0 else { return nil }
        var fragment = NSRange()
        let line = lineFragmentRect(forGlyphAt: glyphIndex(for: p, in: container), effectiveRange: &fragment)
        let c = characterIndexForGlyph(at: fragment.location)
        guard let urls = images(startingAt: c),
              let i = frames(for: urls, width: container.size.width).rects.firstIndex(where: { $0.offsetBy(dx: 0, dy: line.minY).contains(p) }) else { return nil }
        return (c, i)
    }

    func imageRect(_ character: Int, _ index: Int) -> NSRect? {
        guard let container = textContainers.first, let urls = images(startingAt: character) else { return nil }
        let line = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: character), effectiveRange: nil)
        let rects = frames(for: urls, width: container.size.width).rects
        return rects.indices.contains(index) ? rects[index].offsetBy(dx: 0, dy: line.minY) : nil
    }

    /// The selected image, which gets a ring.
    var chosen: (character: Int, index: Int)?

    // MARK: Drawing

    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        if let s = textStorage, let container = textContainers.first, s.length > 0 { decorate(s, container, glyphs, origin) }
        super.drawBackground(forGlyphRange: glyphs, at: origin)
    }

    private func decorate(_ s: NSTextStorage, _ container: NSTextContainer, _ glyphs: NSRange, _ origin: NSPoint) {
        let k = Theme.scale, width = container.size.width, all = NSRange(location: 0, length: s.length)
        let chars = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)

        var i = chars.location
        while i < NSMaxRange(chars) {
            var r = NSRange()
            let kind = s.attribute(.block, at: i, longestEffectiveRange: &r, in: all) as? String
            defer { i = max(i + 1, NSMaxRange(r)) }
            guard let kind else { continue }
            let g = glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            guard g.length > 0 else { continue }
            let first = lineFragmentRect(forGlyphAt: g.location, effectiveRange: nil)
            let last = lineFragmentRect(forGlyphAt: NSMaxRange(g) - 1, effectiveRange: nil)
            let box = NSRect(x: origin.x, y: origin.y + first.minY, width: width, height: last.maxY - first.minY)
            switch kind {
            case "code":
                Theme.fill.setFill()
                NSBezierPath(roundedRect: box, xRadius: 10, yRadius: 10).fill()
            case "quote":
                Theme.ink.setFill()
                NSRect(x: box.minX, y: box.minY + 1, width: 3, height: box.height - 9 * k).fill()
            default:
                Theme.faint.setFill()
                for d in -1...1 {
                    NSBezierPath(ovalIn: NSRect(x: box.midX - 1.75 + CGFloat(d) * 20, y: box.midY - 5, width: 3.5, height: 3.5)).fill()
                }
            }
        }

        s.enumerateAttribute(.chip, in: chars) { value, r, _ in
            guard value != nil, let font = s.attribute(.font, at: r.location, effectiveRange: nil) as? NSFont else { return }
            let g = glyphRange(forCharacterRange: r, actualCharacterRange: nil)
            enumerateLineFragments(forGlyphRange: g) { line, _, container, all, _ in
                let part = NSIntersectionRange(all, g)
                guard part.length > 0 else { return }
                let text = self.boundingRect(forGlyphRange: part, in: container)
                let base = line.minY + self.location(forGlyphAt: part.location).y
                let box = NSRect(x: origin.x + text.minX - 3, y: origin.y + base - font.ascender - 2, width: text.width + 6, height: font.ascender - font.descender + 4)
                Theme.fill.setFill()
                NSBezierPath(roundedRect: box, xRadius: 5, yRadius: 5).fill()
            }
        }

        s.enumerateAttribute(.mark, in: chars) { value, r, _ in
            guard let mark = value as? String else { return }
            let g = glyphIndexForCharacter(at: r.location)
            let line = lineFragmentRect(forGlyphAt: g, effectiveRange: nil), at = location(forGlyphAt: g)
            let x = origin.x + line.minX + at.x, base = origin.y + line.minY + at.y
            if mark == "dot" {
                Theme.ink.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + 6 * k, y: base - 8.5 * k, width: 5 * k, height: 5 * k)).fill()
                return
            }
            let box = NSBezierPath(roundedRect: NSRect(x: x + 1, y: base - 14 * k, width: 15 * k, height: 15 * k), xRadius: 4.5 * k, yRadius: 4.5 * k)
            if mark == "todo" { Theme.faint.setStroke(); box.lineWidth = 1.2; box.stroke(); return }
            Theme.ink.setFill(); box.fill()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: x + 5 * k, y: base - 6.5 * k))
            tick.line(to: NSPoint(x: x + 7.7 * k, y: base - 3.7 * k))
            tick.line(to: NSPoint(x: x + 12.3 * k, y: base - 9.6 * k))
            tick.lineWidth = 1.6 * k; tick.lineCapStyle = .round; tick.lineJoinStyle = .round
            Theme.page.setStroke(); tick.stroke()
        }

        enumerateLineFragments(forGlyphRange: glyphs) { rect, _, _, g, _ in
            guard let urls = self.images(startingAt: self.characterIndexForGlyph(at: g.location)) else { return }
            let start = self.characterIndexForGlyph(at: g.location)
            for (i, (url, frame)) in zip(urls, self.frames(for: urls, width: width).rects).enumerated() {
                let r = frame.offsetBy(dx: origin.x, dy: origin.y + rect.minY)
                self.draw(url as URL, in: r)
                if let c = self.chosen, c.character == start, c.index == i {
                    let ring = NSBezierPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), xRadius: 6, yRadius: 6)
                    NSColor.controlAccentColor.setStroke(); ring.lineWidth = 3; ring.stroke()
                }
            }
        }
    }

    private func draw(_ url: URL, in r: NSRect) {
        let state = ImageStore.shared.state(url)
        if case let .ready(image) = state {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.imageInterpolation = .high
            let radius: CGFloat = r.height > 60 ? 8 : 0
            NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).addClip()
            image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        Theme.fill.setFill()
        NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill()
        guard case .failed = state else { return }
        let name = url.lastPathComponent
        let text = NSAttributedString(string: url.isFileURL ? "\(name) isn’t there" : "\(name.isEmpty ? url.host ?? "Image" : name) didn’t load",
                                      attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.muted])
        let size = text.size()
        text.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
    }
}
