import AppKit
import PageCore

/// A floating panel over the page. Click away or press Escape to close it.
class Overlay: NSView {
    var onClose: () -> Void = {}
    var focus: NSView? { nil }
    let panel = NSView()
    private let surface = Surface(Theme.raised, radius: 14, stroke: Theme.hairline)

    init(width: CGFloat, top: CGFloat) {
        super.init(frame: .zero)
        panel.wantsLayer = true
        panel.shadow = NSShadow()
        panel.layer?.shadowColor = NSColor.black.cgColor
        panel.layer?.shadowOpacity = 0.16
        panel.layer?.shadowRadius = 28
        panel.layer?.shadowOffset = CGSize(width: 0, height: 10)   // the window content is flipped
        add(panel, to: self)
        add(surface, to: panel)
        let w = panel.widthAnchor.constraint(equalToConstant: width)
        w.priority = .defaultHigh
        NSLayoutConstraint.activate([
            w, panel.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40),
            panel.centerXAnchor.constraint(equalTo: centerXAnchor),
            panel.topAnchor.constraint(equalTo: topAnchor, constant: top),
            panel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -20),
        ] + pin(surface, to: panel))
    }
    required init?(coder: NSCoder) { fatalError() }

    func add(_ v: NSView, to parent: NSView) { v.translatesAutoresizingMaskIntoConstraints = false; parent.addSubview(v) }
    func pin(_ v: NSView, to p: NSView) -> [NSLayoutConstraint] {
        [v.topAnchor.constraint(equalTo: p.topAnchor), v.bottomAnchor.constraint(equalTo: p.bottomAnchor),
         v.leadingAnchor.constraint(equalTo: p.leadingAnchor), v.trailingAnchor.constraint(equalTo: p.trailingAnchor)]
    }

    override func mouseDown(with event: NSEvent) {
        if !panel.frame.contains(convert(event.locationInWindow, from: nil)) { onClose() }
    }
    override func scrollWheel(with event: NSEvent) {}
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func cancelOperation(_ sender: Any?) { onClose() }

    static func field(_ size: CGFloat) -> NSTextField {
        let f = NSTextField()
        f.isBordered = false; f.drawsBackground = false; f.focusRingType = .none
        f.font = .systemFont(ofSize: size); f.textColor = Theme.ink
        f.cell?.isScrollable = true; f.cell?.wraps = false
        f.cell?.usesSingleLineMode = true
        return f
    }
}

// MARK: - Command palette

final class Palette: Overlay, NSTextFieldDelegate {
    struct Item {
        var title: String, detail: String, symbol: String, keys = "", always: Bool, run: () -> Void
    }
    private let field = Overlay.field(17)
    private let list = PaletteList()
    private let items: [Item]
    override var focus: NSView? { field }
    var placeholder: String {
        get { field.placeholderString ?? "" }
        set { field.placeholderAttributedString = NSAttributedString(string: newValue, attributes: [.foregroundColor: Theme.faint, .font: field.font!]) }
    }

    init(items: [Item], footer: String) {
        self.items = items
        super.init(width: 560, top: 96)
        field.delegate = self
        field.setAccessibilityLabel("Search")
        let foot = label(footer, 11.5, Theme.faint)
        let footGap: CGFloat = footer.isEmpty ? 0 : 6, footInset: CGFloat = footer.isEmpty ? 0 : -12
        add(field, to: panel); add(list, to: panel); add(foot, to: panel)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: panel.topAnchor, constant: 17),
            field.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            field.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -20),
            list.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 14),
            list.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 8),
            list.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -8),
            foot.topAnchor.constraint(equalTo: list.bottomAnchor, constant: footGap),
            foot.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            foot.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: footInset),
        ])
        list.onRun = { [weak self] in self?.run($0) }
        list.items = items.filter(\.always)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func run(_ item: Item) { onClose(); item.run() }

    func controlTextDidChange(_ n: Notification) {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { list.items = items.filter(\.always); return }
        var scored: [(order: Int, score: Int, item: Item)] = []
        for (i, item) in items.enumerated() {
            if let score = Self.score(q, item.title) { scored.append((i, score, item)) }
        }
        scored.sort { a, b in a.score == b.score ? a.order < b.order : a.score > b.score }
        list.items = scored.map(\.item)
    }

    /// Letters in order; better when they start words or sit together.
    static func score(_ query: String, _ title: String) -> Int? {
        let q = Array(query.lowercased().filter { !$0.isWhitespace }), t = Array(title.lowercased())
        if title.lowercased().hasPrefix(query.lowercased()) { return 1000 }
        if let r = title.lowercased().range(of: query.lowercased()) {
            return 500 - title.lowercased().distance(from: title.lowercased().startIndex, to: r.lowerBound)
        }
        var i = 0, score = 0, last = -2
        for (j, c) in t.enumerated() where i < q.count && c == q[i] {
            score += j == last + 1 ? 6 : j == 0 || !t[j - 1].isLetter ? 8 : 0
            last = j; i += 1
        }
        return i == q.count && score >= q.count * 4 ? score : nil
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(moveUp(_:)): list.move(-1)
        case #selector(moveDown(_:)): list.move(1)
        case #selector(insertTab(_:)): list.move(1)
        case #selector(insertBacktab(_:)): list.move(-1)
        case #selector(insertNewline(_:)): if let item = list.current { run(item) }
        case #selector(cancelOperation(_:)): onClose()
        default: return false
        }
        return true
    }
}

final class PaletteList: NSView {
    var onRun: (Palette.Item) -> Void = { _ in }
    var items: [Palette.Item] = [] { didSet { selected = 0; top = 0; height.constant = rowHeight * CGFloat(min(items.count, visible)) + 2; needsDisplay = true } }
    private var selected = 0 { didSet { announce() } }
    private var top = 0
    static let visible = 9
    private let rowHeight: CGFloat = 36, visible = PaletteList.visible
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)
    var current: Palette.Item? { items.indices.contains(selected) ? items[selected] : nil }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        height.isActive = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    private func announce() {
        guard let item = current, let window else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: item.title])
    }

    func move(_ d: Int) {
        guard !items.isEmpty else { return }
        selected = (selected + d + items.count) % items.count
        top = min(max(top, selected - visible + 1), selected)
        needsDisplay = true
    }

    private func row(_ e: NSEvent) -> Int? {
        let i = top + Int(convert(e.locationInWindow, from: nil).y / rowHeight)
        return items.indices.contains(i) ? i : nil
    }
    override func mouseMoved(with e: NSEvent) { if let i = row(e), i != selected { selected = i; needsDisplay = true } }
    override func mouseDown(with e: NSEvent) { if let i = row(e) { onRun(items[i]) } }
    override func scrollWheel(with e: NSEvent) {
        let d = e.scrollingDeltaY
        guard abs(d) > 1, items.count > visible else { return }
        top = max(0, min(items.count - visible, top + (d < 0 ? 1 : -1))); needsDisplay = true
    }

    override func draw(_ dirty: NSRect) {
        for (n, i) in (top..<min(items.count, top + visible)).enumerated() {
            let item = items[i], r = NSRect(x: 0, y: CGFloat(n) * rowHeight, width: bounds.width, height: rowHeight)
            if i == selected { Theme.selected.setFill(); NSBezierPath(roundedRect: r, xRadius: 9, yRadius: 9).fill() }
            if let icon = NSImage(systemSymbolName: item.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12.5, weight: .regular).applying(.init(hierarchicalColor: Theme.muted))) {
                icon.draw(in: NSRect(x: 22 - icon.size.width / 2, y: r.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height),
                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            let right = keys(item.keys, in: r)
            let title = NSMutableAttributedString(string: item.title, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: Theme.ink])
            if !item.detail.isEmpty { title.append(NSAttributedString(string: "   " + item.detail, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.faint])) }
            title.draw(with: NSRect(x: 42, y: r.midY - 9, width: right - 54, height: 20), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }

    /// Draws keycaps from the right edge and returns where they begin.
    private func keys(_ s: String, in r: NSRect) -> CGFloat {
        var x = r.maxX - 10
        for k in s.reversed() {
            let t = NSAttributedString(string: String(k), attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium), .foregroundColor: Theme.muted])
            let size = t.size(), w = max(20, size.width + 9)
            x -= w
            let cap = NSBezierPath(roundedRect: NSRect(x: x, y: r.midY - 10, width: w, height: 20), xRadius: 5.5, yRadius: 5.5)
            Theme.fill.setFill(); cap.fill()
            Theme.hairline.setStroke(); cap.lineWidth = 0.5; cap.stroke()
            t.draw(at: NSPoint(x: x + (w - size.width) / 2, y: r.midY - size.height / 2))
            x -= 3
        }
        return x
    }
}

// MARK: - Find

final class FindBar: Overlay, NSTextFieldDelegate {
    private let field = Overlay.field(15)
    private let count = label("", 12, Theme.faint)
    private unowned let editor: Editor
    private let remember: (String) -> Void
    private var matches: [NSRange] = [], index = 0
    override var focus: NSView? { field }

    init(editor: Editor, query: String, remember: @escaping (String) -> Void) {
        self.editor = editor; self.remember = remember
        super.init(width: 360, top: 52)
        field.delegate = self
        field.stringValue = query
        field.placeholderAttributedString = NSAttributedString(string: "Find in this article", attributes: [.foregroundColor: Theme.faint, .font: field.font!])
        count.setContentCompressionResistancePriority(.required, for: .horizontal)
        add(field, to: panel); add(count, to: panel)
        NSLayoutConstraint.activate([
            field.topAnchor.constraint(equalTo: panel.topAnchor, constant: 13), field.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -13),
            field.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 18),
            field.trailingAnchor.constraint(equalTo: count.leadingAnchor, constant: -10),
            count.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -18), count.centerYAnchor.constraint(equalTo: field.centerYAnchor),
        ])
        if !query.isEmpty { DispatchQueue.main.async { self.search() } }
    }
    required init?(coder: NSCoder) { fatalError() }
    // Let the page scroll and stay clickable behind the bar.
    override func hitTest(_ p: NSPoint) -> NSView? { let v = super.hitTest(p); return v === self ? nil : v }
    override func resetCursorRects() {}

    func controlTextDidChange(_ n: Notification) { search() }
    private func search() {
        remember(field.stringValue)
        matches = editor.matches(for: field.stringValue)
        let at = editor.selectedRange().location
        index = matches.firstIndex { $0.location >= at } ?? 0
        show()
    }
    func step(_ d: Int) {
        guard !matches.isEmpty else { NSSound.beep(); return }
        index = (index + d + matches.count) % matches.count
        show()
    }
    private func show() {
        count.stringValue = field.stringValue.isEmpty ? "" : matches.isEmpty ? "None" : "\(index + 1) of \(matches.count)"
        if matches.indices.contains(index) { editor.reveal(matches[index]) }
        editor.highlight(matches, current: index)
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(moveUp(_:)): step(-1)
        case #selector(moveDown(_:)): step(1)
        case #selector(insertNewline(_:)): step(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)
        case #selector(cancelOperation(_:)): onClose()
        default: return false
        }
        return true
    }
}

// MARK: - Relink

/// Every local image with a place to put its hosted URL. Blank fields are copied along.
final class RelinkPanel: Overlay, NSTextFieldDelegate {
    private let images: [LocalImage]
    private let done: (Relink) -> Void
    private let exports: Bool
    private var relink = Relink()
    private let base = Overlay.field(13)
    private var fields: [NSTextField] = []
    private let status = label("", 12, Theme.muted)
    private let scroll = NSScrollView()
    override var focus: NSView? { images.count > 1 ? base : fields.first }

    init(images: [LocalImage], action: String, done: @escaping (Relink) -> Void) {
        self.images = images; self.done = done; exports = action == "Export"
        super.init(width: 620, top: 80)
        let stack = FlippedStack()
        stack.orientation = .vertical; stack.spacing = 4; stack.alignment = .leading
        for image in images {
            let f = Overlay.field(13)
            fields.append(f)
            stack.addArrangedSubview(row(image, f))
        }
        let title = label("Image links", 15, Theme.ink, .semibold)
        let hint = label("Paste a URL beside an image, or a whole list of URLs at once.", 12.5, Theme.muted)
        let basePill = pill(base, "Folder URL for all, e.g. https://cdn.example.com/post/")
        base.setAccessibilityLabel("Folder URL for all images")
        let button = PillButton("\(action)  ⌘↩") { [weak self] in self?.finish() }

        scroll.documentView = stack
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.scrollerStyle = .overlay
        stack.translatesAutoresizingMaskIntoConstraints = false
        for v in [title, hint, basePill, scroll, status, button] { add(v, to: panel) }
        let fit = scroll.heightAnchor.constraint(equalTo: stack.heightAnchor)
        fit.priority = .defaultLow
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: panel.topAnchor, constant: 20), title.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 22),
            hint.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4), hint.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: panel.trailingAnchor, constant: -22),
            basePill.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 16),
            basePill.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 22), basePill.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -22),
            scroll.topAnchor.constraint(equalTo: basePill.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: basePill.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: basePill.trailingAnchor),
            scroll.heightAnchor.constraint(lessThanOrEqualToConstant: 340), scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 44), fit,
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.widthAnchor),
            button.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 16), button.trailingAnchor.constraint(equalTo: basePill.trailingAnchor),
            button.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -18),
            status.centerYAnchor.constraint(equalTo: button.centerYAnchor), status.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -12),
        ])
        if images.count == 1 {
            basePill.isHidden = true
            basePill.heightAnchor.constraint(equalToConstant: 0).isActive = true
        }
        let order = (images.count > 1 ? [base] : []) + fields
        for (a, b) in zip(order, order.dropFirst() + order.prefix(1)) { a.nextKeyView = b }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func pill(_ f: NSTextField, _ placeholder: String) -> NSView {
        let box = Surface(Theme.fill, radius: 8)
        f.delegate = self
        f.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: Theme.faint, .font: f.font!])
        add(f, to: box)
        let h = box.heightAnchor.constraint(equalToConstant: 34)
        h.priority = .defaultHigh
        NSLayoutConstraint.activate([h, f.centerYAnchor.constraint(equalTo: box.centerYAnchor),
                                     f.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 11), f.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -11)])
        return box
    }

    private func row(_ image: LocalImage, _ field: NSTextField) -> NSView {
        let row = NSView(), thumb = Thumbnail(image.file)
        let name = label(image.exists ? image.name : image.name + " (missing)", 13, image.exists ? Theme.ink : Theme.warning)
        name.toolTip = image.file.path
        field.setAccessibilityLabel("URL for \(image.name)")
        let box = pill(field, "")
        for v in [thumb, name, box] { add(v, to: row) }
        NSLayoutConstraint.activate([
            row.widthAnchor.constraint(equalToConstant: 576).withPriority(.defaultHigh), row.heightAnchor.constraint(equalToConstant: 44),
            thumb.leadingAnchor.constraint(equalTo: row.leadingAnchor), thumb.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 36), thumb.heightAnchor.constraint(equalToConstant: 36),
            name.leadingAnchor.constraint(equalTo: thumb.trailingAnchor, constant: 12), name.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            name.widthAnchor.constraint(equalToConstant: 170),
            box.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 12), box.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            box.centerYAnchor.constraint(equalTo: row.centerYAnchor),
        ])
        return row
    }

    private func refresh() {
        relink.base = base.stringValue
        for (image, f) in zip(images, fields) {
            relink.links[image.file] = f.stringValue
            var blank = relink; blank.links[image.file] = nil
            let fallback = blank.destination(for: image) ?? (!exports ? "Unchanged" : image.exists ? "images/" + image.name : "Unchanged")
            f.placeholderAttributedString = NSAttributedString(string: fallback, attributes: [.foregroundColor: Theme.faint, .font: f.font!])
        }
        let linked = images.filter { relink.destination(for: $0) != nil }.count
        let copied = images.filter { relink.destination(for: $0) == nil && $0.exists }.count
        let missing = images.count - linked - copied
        var parts: [String] = []
        if linked > 0 { parts.append("\(linked) linked") }
        if copied > 0 { parts.append(exports ? "\(copied) copied to images/" : "\(copied) left local") }
        if missing > 0 { parts.append("\(missing) missing") }
        status.stringValue = parts.joined(separator: " · ")
    }

    func controlTextDidChange(_ n: Notification) { refresh() }

    private var editing: Int? {
        guard let e = window?.firstResponder as? NSTextView, let f = e.delegate as? NSTextField else { return nil }
        return fields.firstIndex(of: f) ?? (f === base ? -1 : nil)
    }

    private func move(_ d: Int) {
        guard let i = editing else { return }
        let lowest = images.count > 1 ? -1 : 0, next = min(max(i + d, lowest), fields.count - 1)
        let f = next < 0 ? base : fields[next]
        window?.makeFirstResponder(f)
        if next >= 0 { f.superview?.superview?.scrollToVisible(f.superview!.superview!.bounds) }
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(moveUp(_:)): move(-1)
        case #selector(moveDown(_:)), #selector(insertNewline(_:)): move(1)
        case #selector(cancelOperation(_:)): onClose()
        default: return false
        }
        return true
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .shift, .option, .control])
        if mods == .command, e.keyCode == 36 || e.keyCode == 76 { finish(); return true }
        if mods == .command, e.charactersIgnoringModifiers == "v", let i = editing,
           let s = NSPasteboard.general.string(forType: .string), s.components(separatedBy: "http").count > 2 {
            refresh()
            _ = relink.assign(pasted: s, to: images, startingAt: max(0, i))
            for (image, f) in zip(images, fields) { f.stringValue = relink.links[image.file] ?? "" }
            refresh()
            return true
        }
        return super.performKeyEquivalent(with: e)
    }

    private func finish() { refresh(); done(relink) }
}

private extension NSLayoutConstraint {
    func withPriority(_ p: NSLayoutConstraint.Priority) -> NSLayoutConstraint { priority = p; return self }
}
private final class FlippedStack: NSStackView { override var isFlipped: Bool { true } }

private final class Thumbnail: Surface {
    private let url: URL
    init(_ url: URL) {
        self.url = url
        super.init(Theme.fill, radius: 7)
        layer?.masksToBounds = true
        layer?.contentsGravity = .resizeAspectFill
        load()
        NotificationCenter.default.addObserver(self, selector: #selector(load), name: ImageStore.loaded, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func load() { if case let .ready(image) = ImageStore.shared.state(url) { layer?.contents = image } }
}

final class PillButton: Surface {
    private let run: () -> Void
    init(_ title: String, run: @escaping () -> Void) {
        self.run = run
        super.init(Theme.ink, radius: 16)
        let l = label(title, 13, Theme.page, .medium)
        l.setContentCompressionResistancePriority(.required, for: .horizontal)
        l.translatesAutoresizingMaskIntoConstraints = false
        addSubview(l)
        NSLayoutConstraint.activate([heightAnchor.constraint(equalToConstant: 32), l.centerYAnchor.constraint(equalTo: centerYAnchor),
                                     l.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), l.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)])
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { run() } }
    override func mouseDown(with e: NSEvent) {}
    override func accessibilityPerformPress() -> Bool { run(); return true }
}
