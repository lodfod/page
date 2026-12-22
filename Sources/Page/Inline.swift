import AppKit

/// A small raised panel that sits in the page and scrolls with it. Never takes the caret away.
class FloatingPanel: NSView {
    let surface = Surface(Theme.raised, radius: 11, stroke: Theme.hairline)
    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        shadow = NSShadow()
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.14
        layer?.shadowRadius = 14
        layer?.shadowOffset = CGSize(width: 0, height: 5)
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) {}
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

/// One row of buttons, which can turn into a field for a URL.
final class InlineBar: FloatingPanel, NSTextFieldDelegate {
    enum Item {
        case button(String, symbol: String, title: String? = nil, on: Bool = false, run: () -> Void)
        case label(String)
        case separator
    }
    static let height: CGFloat = 38
    private(set) var field: NSTextField?
    private var commit: (String) -> Void = { _ in }
    private var cancel: () -> Void = {}
    /// Lets suggestions follow what is typed, and have the arrow keys first.
    var typed: ((String) -> Void)?
    var keys: ((Selector) -> Bool)?
    var buttons: [BarButton] { surface.subviews.compactMap { $0 as? BarButton } }

    func show(_ items: [Item]) {
        field = nil
        surface.subviews.forEach { $0.removeFromSuperview() }
        var x: CGFloat = 4
        for item in items {
            switch item {
            case let .button(name, symbol, title, on, run):
                let b = BarButton(name, symbol, title, on, run)
                b.setFrameOrigin(NSPoint(x: x, y: 4))
                surface.addSubview(b); x += b.frame.width + 2
            case let .label(s):
                let l = label(s, 12, Theme.faint)
                l.sizeToFit()
                l.setFrameOrigin(NSPoint(x: x + 7, y: (Self.height - l.frame.height) / 2))
                surface.addSubview(l); x += l.frame.width + 14
            case .separator:
                let line = Surface(Theme.hairline)
                line.frame = NSRect(x: x + 3, y: 11, width: 1, height: 16)
                surface.addSubview(line); x += 9
            }
        }
        setFrameSize(NSSize(width: x + 2, height: Self.height))
    }

    func ask(_ placeholder: String, _ value: String, cancel: @escaping () -> Void, commit: @escaping (String) -> Void) {
        self.commit = commit; self.cancel = cancel; typed = nil; keys = nil
        surface.subviews.forEach { $0.removeFromSuperview() }
        let f = Overlay.field(13.5)
        f.stringValue = value
        f.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [.foregroundColor: Theme.faint, .font: f.font!])
        f.setAccessibilityLabel(placeholder)
        f.delegate = self
        let hint = label("↩", 13, Theme.faint)
        hint.sizeToFit()
        setFrameSize(NSSize(width: 340, height: Self.height))
        f.frame = NSRect(x: 12, y: 10, width: 340 - 24 - hint.frame.width - 8, height: 19)
        hint.setFrameOrigin(NSPoint(x: 340 - 12 - hint.frame.width, y: 11))
        surface.addSubview(f); surface.addSubview(hint)
        field = f
        window?.makeFirstResponder(f)
    }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        if keys?(s) == true { return true }
        switch s {
        case #selector(insertNewline(_:)): answer(c.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
        case #selector(cancelOperation(_:)): let back = cancel; finish(); back()
        default: return false
        }
        return true
    }
    func answer(_ value: String) { let done = commit; finish(); done(value) }
    func controlTextDidChange(_ n: Notification) { if let field { typed?(field.stringValue) } }
    /// Clicking elsewhere leaves things as they were.
    func controlTextDidEndEditing(_ n: Notification) { if field != nil { typed?(""); finish(); removeFromSuperview() } }
    private func finish() { field?.delegate = nil; field = nil }
}

final class BarButton: NSView {
    let name: String
    private(set) var isOn: Bool
    private let symbol: String, title: String?, run: () -> Void
    private var hover = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }

    init(_ name: String, _ symbol: String, _ title: String?, _ on: Bool, _ run: @escaping () -> Void) {
        self.name = name; self.symbol = symbol; self.title = title; self.run = run; isOn = on
        let text = title.map { ($0 as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13)]).width + 34 }
        super.init(frame: NSRect(x: 0, y: 0, width: ceil(text ?? 33), height: 30))
        toolTip = name
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title ?? name)
        if title == nil { setAccessibilityValue(on ? "on" : "off") }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirty: NSRect) {
        if isOn || hover { (isOn ? Theme.selected : Theme.fill).setFill(); NSBezierPath(roundedRect: bounds, xRadius: 7, yRadius: 7).fill() }
        if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: isOn ? .semibold : .regular).applying(.init(hierarchicalColor: Theme.ink))) {
            let mid = title == nil ? bounds.midX : 15
            icon.draw(in: NSRect(x: mid - icon.size.width / 2, y: bounds.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height),
                      from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        guard let title else { return }
        let s = NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: Theme.ink])
        s.draw(at: NSPoint(x: 27, y: bounds.midY - s.size().height / 2))
    }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }
    override func mouseDown(with e: NSEvent) {}
    override func mouseUp(with e: NSEvent) { if bounds.contains(convert(e.locationInWindow, from: nil)) { run() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    override func accessibilityPerformPress() -> Bool { run(); return true }
}

/// What "/" offers on an empty line, or the headings "#" offers in a link.
final class SlashMenu: FloatingPanel {
    let list = PaletteList()
    let sections: Bool
    private let items: [(words: String, item: Palette.Item)]

    init(_ items: [(words: String, item: Palette.Item)], sections: Bool = false, onRun: @escaping (Palette.Item) -> Void) {
        self.items = items; self.sections = sections
        super.init()
        list.onRun = onRun
        list.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: surface.topAnchor, constant: 5),
            list.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 5), list.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -5),
        ])
        _ = filter("")
    }
    required init?(coder: NSCoder) { fatalError() }

    /// False when nothing matches.
    func filter(_ query: String) -> Bool {
        let q = query.lowercased()
        let hits = items.filter { q.isEmpty || $0.words.split(separator: " ").contains { sections ? $0.contains(q) : $0.hasPrefix(q) } }.map(\.item)
        guard !hits.isEmpty else { return false }
        list.items = hits
        setFrameSize(NSSize(width: 290, height: CGFloat(min(hits.count, PaletteList.visible)) * 36 + 10))
        return true
    }
}
